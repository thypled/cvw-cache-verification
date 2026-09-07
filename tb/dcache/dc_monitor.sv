class dc_monitor extends uvm_monitor;
    `uvm_component_utils(dc_monitor)

    virtual dc_if vif;
    uvm_analysis_port #(dc_event) ap;

    longint unsigned cycle;
    bit bus_pending;
    bit last_begin_toggle;
    bit last_done_toggle;
    dc_addr_t active_cpu_addr;
    dc_op_e active_cpu_op;

    function new(string name = "dc_monitor",
                 uvm_component parent = null);
        super.new(name, parent);
        ap = new("ap", this);
    endfunction

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);

        if (!uvm_config_db #(virtual dc_if)::get(
                this, "", "vif", vif))
            `uvm_fatal("DC_MON", "Failed to get virtual dc_if")
    endfunction

    task run_phase(uvm_phase phase);
        dc_event ev;

        forever begin
            @(vif.mon_cb);
            cycle++;

            if (vif.mon_cb.reset) begin
                bus_pending = 0;
                last_begin_toggle = vif.mon_cb.tb_op_begin_toggle;
                last_done_toggle  = vif.mon_cb.tb_op_done_toggle;
                active_cpu_addr   = '0;
                active_cpu_op     = DC_OP_LOAD;
                continue;
            end

            // CPU request begins
            if (vif.mon_cb.tb_op_begin_toggle != last_begin_toggle) begin
                active_cpu_addr = vif.mon_cb.PAdr;
                active_cpu_op   = vif.mon_cb.tb_op;

                ev = dc_event::type_id::create("cpu_begin");
                ev.kind  = DC_EV_CPU_REQUEST;
                ev.op    = active_cpu_op;
                ev.addr  = active_cpu_addr;
                ev.cycle = cycle;
                ap.write(ev);
            end
            last_begin_toggle = vif.mon_cb.tb_op_begin_toggle;

            // New bus fetch only once, even if CacheBusRW stays high.
            if (!bus_pending &&
                vif.mon_cb.CacheBusRW == 2'b10) begin

                ev = dc_event::type_id::create("bus_fetch");
                ev.kind  = DC_EV_BUS_FETCH;
                ev.addr  = vif.mon_cb.CacheBusAdr;
                ev.cycle = cycle;
                ap.write(ev);

                bus_pending = 1;
            end

            // Whole-line transaction ACK
            if (bus_pending && vif.mon_cb.CacheBusAck) begin
                ev = dc_event::type_id::create("bus_ack");
                ev.kind  = DC_EV_BUS_ACK;
                ev.addr  = vif.mon_cb.CacheBusAdr;
                ev.cycle = cycle;
                ap.write(ev);

                bus_pending = 0;
            end

            // CPU completion
            if (vif.mon_cb.tb_op_done_toggle != last_done_toggle) begin
                ev = dc_event::type_id::create("cpu_done");
                ev.kind  = DC_EV_CPU_COMPLETE;
                ev.op    = active_cpu_op;
                ev.addr  = active_cpu_addr;
                ev.data  = vif.mon_cb.ReadDataWord;
                ev.cycle = cycle;
                ap.write(ev);
            end
            last_done_toggle = vif.mon_cb.tb_op_done_toggle;
        end
    endtask

endclass
