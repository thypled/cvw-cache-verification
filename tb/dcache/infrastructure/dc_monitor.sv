class dc_monitor extends uvm_monitor;
    `uvm_component_utils(dc_monitor)

    virtual dc_if vif;
    uvm_analysis_port #(dc_event) ap;

    longint unsigned cycle;
    bit cpu_pending;
    bit bus_pending;
    bit last_begin_toggle;
    bit last_done_toggle;
    bit in_reset, saw_reset;
    longint unsigned epoch;

    longint unsigned next_op_id;
    longint unsigned active_op_id;
    dc_addr_t active_cpu_addr;
    dc_op_e active_cpu_op;
    dc_word_t active_cpu_wdata;
    dc_mask_t active_cpu_mask;

    longint unsigned next_bus_id;
    longint unsigned active_bus_id;
    longint unsigned active_bus_op_id;
    dc_event_kind_e active_bus_kind;
    dc_addr_t active_bus_addr;
    longint unsigned active_bus_epoch;

    function new(string name = "dc_monitor",
                 uvm_component parent = null);
        super.new(name, parent);
        ap = new("ap", this);
        epoch = 0;
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);

        if (!uvm_config_db #(virtual dc_if)::get(
                this, "", "vif", vif))
            `uvm_fatal("DC_MON", "Failed to get virtual dc_if")
    endfunction

    function bit is_idle();
        return !cpu_pending && !bus_pending && !in_reset;
    endfunction

    task run_phase(uvm_phase phase);
        dc_event ev;
        bit had_bus;
        bit began_cpu;

        forever begin
            @(vif.mon_cb);
            cycle++;

            if (vif.mon_cb.reset) begin
                if (!in_reset) begin
                    if (saw_reset) epoch++;
                    ev = dc_event::type_id::create("reset_event");
                    ev.kind = DC_EV_RESET;
                    ev.epoch = epoch;
                    ev.cycle = cycle;
                    ap.write(ev);
                    saw_reset = 1;
                end
                in_reset = 1;
                cpu_pending = 0;
                bus_pending = 0;

                last_begin_toggle = vif.mon_cb.tb_op_begin_toggle;
                last_done_toggle  = vif.mon_cb.tb_op_done_toggle;

                next_op_id        = 1;
                active_op_id      = 0;
                active_cpu_addr   = '0;
                active_cpu_op     = DC_OP_LOAD;
                active_cpu_wdata  = '0;
                active_cpu_mask   = '0;

                next_bus_id       = 1;
                active_bus_id     = 0;
                active_bus_op_id  = 0;
                active_bus_addr   = '0;
                active_bus_epoch  = epoch;
                continue;
            end
            in_reset = 0;

            // All fields below come from mon_cb's immutable #1step snapshot.
            // Never reuse new M pins for an old completion or old bus ACK.
            had_bus = bus_pending;
            if (had_bus) publish_bus_service();

            // CPU completion
            if (vif.mon_cb.tb_op_done_toggle != last_done_toggle) begin
                if (!cpu_pending)
                    `uvm_fatal("DC_MON", "CPU completion without pending ownership")
                if (bus_pending)
                    `uvm_fatal("DC_MON", "CPU completion before bus ACK")
                ev = dc_event::type_id::create("cpu_done");
                ev.kind  = DC_EV_CPU_COMPLETE;
                ev.epoch = epoch;
                ev.op_id = active_op_id;
                ev.op    = active_cpu_op;
                ev.addr  = active_cpu_addr;
                ev.data  = vif.mon_cb.tb_op_done_data;
                ev.cycle = cycle;
                ap.write(ev);

                cpu_pending = 1'b0;
            end
            last_done_toggle = vif.mon_cb.tb_op_done_toggle;

            // CPU request begins
            began_cpu = (vif.mon_cb.tb_op_begin_toggle != last_begin_toggle);
            if (began_cpu) begin
                if (cpu_pending)
                    `uvm_error(
                        "DC_MON",
                        "New CPU request observed while previous request is pending"
                    )

                check_cbo_request(vif.mon_cb.tb_op, vif.mon_cb.CMOpM,
                                  vif.mon_cb.CacheRW);

                active_op_id     = next_op_id++;
                active_cpu_addr  = vif.mon_cb.PAdr;
                active_cpu_op    = vif.mon_cb.tb_op;
                active_cpu_wdata = vif.mon_cb.WriteData;
                active_cpu_mask  = vif.mon_cb.ByteMask;
                cpu_pending      = 1'b1;

                ev = dc_event::type_id::create("cpu_begin");
                ev.kind  = DC_EV_CPU_REQUEST;
                ev.epoch = epoch;
                ev.op_id = active_op_id;
                ev.op    = active_cpu_op;
                ev.addr  = active_cpu_addr;
                ev.wdata = active_cpu_wdata;
                ev.mask  = active_cpu_mask;
                ev.cycle = cycle;
                ap.write(ev);
            end
            last_begin_toggle = vif.mon_cb.tb_op_begin_toggle;

            if (vif.mon_cb.FlushStage) begin
                // Only the first action edge is an authorized M-kill window.
                // Never suppress a real bus request to make a kill appear safe.
                if (!began_cpu || !cpu_pending || bus_pending ||
                    vif.mon_cb.InvalidateFlushStage !== 1'b1 ||
                    vif.mon_cb.CacheCommitted !== 1'b0 ||
                    vif.mon_cb.CacheBusRW !== 2'b00 ||
                    vif.mon_cb.CacheBusAck !== 1'b0 ||
                    vif.mon_cb.tb_bus_beat_valid !== 1'b0 ||
                    active_cpu_op == DC_OP_FLUSH_ALL)
                    `uvm_fatal("DC_KILL_WINDOW", "Kill is outside the first-action, bus-free window")
                ev = dc_event::type_id::create("cpu_kill");
                ev.kind = DC_EV_CPU_KILL;
                ev.epoch = epoch;
                ev.op_id = active_op_id;
                ev.op = active_cpu_op;
                ev.addr = active_cpu_addr;
                ev.cycle = cycle;
                ap.write(ev);
                cpu_pending = 0;
            end

            // New bus transaction only once, even if CacheBusRW stays high.
            if (!bus_pending && (|vif.mon_cb.CacheBusRW)) begin
                case (vif.mon_cb.CacheBusRW)
                    2'b10: active_bus_kind = DC_EV_BUS_FETCH;
                    2'b01: active_bus_kind = DC_EV_BUS_WRITEBACK;
                    default: begin
                        `uvm_error(
                            "DC_MON",
                            $sformatf(
                                "Unsupported CacheBusRW encoding: %b",
                                vif.mon_cb.CacheBusRW
                            )
                        )
                    end
                endcase

                if (vif.mon_cb.CacheBusRW == 2'b10 ||
                    vif.mon_cb.CacheBusRW == 2'b01) begin
                    if (!cpu_pending)
                        `uvm_fatal("DC_MON", "Bus request without CPU ownership")
                    active_bus_id    = next_bus_id++;
                    active_bus_op_id = active_op_id;
                    active_bus_addr  = vif.mon_cb.CacheBusAdr;
                    active_bus_epoch = epoch;

                    ev = dc_event::type_id::create("bus_begin");
                    ev.kind   = active_bus_kind;
                    ev.epoch  = active_bus_epoch;
                    ev.bus_id = active_bus_id;
                    ev.op_id  = active_bus_op_id;
                    ev.addr   = active_bus_addr;
                    ev.cycle  = cycle;
                    ap.write(ev);

                    bus_pending = 1'b1;
                end
            end

            if (!had_bus) publish_bus_service();
        end
    endtask

    // Check declared CBO ownership against the same immutable pin snapshot
    // used for CPU_REQUEST. No prediction fields are added to the raw event.
    function void check_cbo_request(
        input dc_op_e op,
        input logic [3:0] cmo,
        input logic [1:0] cache_rw
    );
        logic [3:0] cmo_encoding;
        case (op)
            DC_OP_CBO_INVAL: cmo_encoding = 4'b0001;
            DC_OP_CBO_CLEAN: cmo_encoding = 4'b0010;
            DC_OP_CBO_FLUSH: cmo_encoding = 4'b0100;
            DC_OP_CBO_ZERO:  cmo_encoding = 4'b1000;
            default: return;
        endcase

        if (cmo !== cmo_encoding || cache_rw !== 2'b00)
            `uvm_fatal("DC_MON", $sformatf(
                "CBO request pin mismatch: op=%0d CMOpM=%b expected=%b CacheRW=%b expected=00",
                op, cmo, cmo_encoding, cache_rw))
        if (op == DC_OP_CBO_ZERO &&
            (vif.mon_cb.WriteData !== dc_word_t'('0) ||
             vif.mon_cb.ByteMask !== dc_mask_t'('1)))
            `uvm_fatal("DC_MON", "CBO ZERO requires zero WriteData and full ByteMask")
    endfunction

    task publish_bus_service();
        dc_event ev;
        // A responder pulse represents one actually captured writeback word.
        if (vif.mon_cb.tb_bus_beat_valid) begin
            if (!bus_pending) begin
                `uvm_error(
                    "DC_MON",
                    "BUS_BEAT observed without pending bus transaction"
                )
            end
            else if (active_bus_kind != DC_EV_BUS_WRITEBACK) begin
                `uvm_error(
                    "DC_MON",
                    "BUS_BEAT observed for a non-writeback bus transaction"
                )
            end
            else begin
                ev = dc_event::type_id::create("bus_beat");
                ev.kind       = DC_EV_BUS_BEAT;
                ev.epoch      = active_bus_epoch;
                ev.bus_id     = active_bus_id;
                ev.op_id      = active_bus_op_id;
                ev.addr       = active_bus_addr;
                ev.beat_index = vif.mon_cb.tb_bus_beat_index;
                ev.data       = vif.mon_cb.tb_bus_beat_data;
                ev.cycle      = cycle;
                ap.write(ev);
            end
        end

        // Whole-line transaction ACK
        if (!bus_pending && vif.mon_cb.CacheBusAck)
            `uvm_error("DC_MON", "BUS_ACK observed without pending bus ownership")
        if (bus_pending && vif.mon_cb.CacheBusAck) begin
            ev = dc_event::type_id::create("bus_ack");
            ev.kind   = DC_EV_BUS_ACK;
            ev.epoch  = active_bus_epoch;
            ev.bus_id = active_bus_id;
            ev.op_id  = active_bus_op_id;
            ev.addr   = active_bus_addr;
            ev.cycle  = cycle;
            ap.write(ev);

            bus_pending = 1'b0;
        end

    endtask

endclass
