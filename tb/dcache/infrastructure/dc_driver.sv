class dc_driver extends uvm_driver #(dc_item);
    `uvm_component_utils(dc_driver)

    virtual dc_if vif;
    bit e_promised;
    bit e_tag_ready, e_data_ready;
    dc_addr_t e_primed_addr;
    dc_op_e previous_op;
    realtime handoff_time;
    int unsigned pipe_requests, adjacent_handoffs, setup_bubbles, held_cycles;
    int unsigned cbo_ready_edges, cbo_held_cycles, e_cancel_count;
    int unsigned kill_count, reset_abort_count;
    bit item_active;

    /*
        The structure of this driver:
        1. vif
        2. constructor
        3. build_phase -- mainly to get the vif
        4. run_phase, the things inside are:
            a. everything except some declaration happens in a forever loop
            b. seq_item_port.get_next_item(req)
            c. do something according to the type of the request
            d. seq_item_port.item_done()
    */

    function new(string name = "dc_driver",
                 uvm_component parent = null);
        super.new(name, parent);
        e_promised = 1'b0;
        e_primed_addr = '0;
    endfunction


    function void build_phase(uvm_phase phase);
        super.build_phase(phase);

        if (!uvm_config_db #(virtual dc_if)::get(
                this, "", "vif", vif)) begin
            `uvm_fatal("DC_DRV", "Failed to get virtual dc_if")
        end
    endfunction


    // Only one sequencer item is owned at a time. The E slot contains an
    // address promise, never an accepted CPU transaction or model prediction.
    task drive_pipeline(dc_item item);
        dc_word_t latched_data;
        bit reuse_e;
        bit cbo, cbo_hold_started;
        int unsigned elapsed, holds_left;

        cbo = is_cbo(item.op);
        if (!(item.op inside {DC_OP_LOAD, DC_OP_STORE}) && !cbo)
            `uvm_fatal("DC_PIPE_CFG", "Pipelined profile supports LOAD/STORE/CBO only")
        if (item.stall_cycles < 0 || item.stall_cycles > 3)
            `uvm_fatal("DC_PIPE_CFG", "stall_cycles must be in [0,3]")
        if (item.e_preview_valid && item.gap_cycles != 0)
            `uvm_fatal("DC_PIPE_CFG", "An E preview requires gap_cycles=0")
        if (item.cbo_stall_cycles < 0 || item.cbo_stall_cycles > 3 ||
            (!cbo && item.cbo_stall_cycles != 0) ||
            (cbo && item.stall_cycles != 0))
            `uvm_fatal("DC_PIPE_CFG", "CBO holds use cbo_stall_cycles in [0,3], not stall_cycles")
        if (item.cancel_e_preview && !item.e_preview_valid)
            `uvm_fatal("DC_PIPE_CFG", "E cancellation requires an E preview")
        if (item.kill_before_effect &&
            (item.e_preview_valid || item.stall_cycles != 0 || item.cbo_stall_cycles != 0))
            `uvm_fatal("DC_PIPE_CFG", "First-edge kill cannot promise E or hold M")

        reuse_e = e_promised && e_tag_ready && ($realtime == handoff_time);
        if (item.op == DC_OP_LOAD)
            reuse_e &= e_data_ready && (previous_op != DC_OP_STORE);
        if (cbo) reuse_e &= e_data_ready;
        if (item.require_e_reuse && !reuse_e)
            `uvm_fatal("DC_PIPE_REUSE", "Required E read/handoff is missing; no repair bubble allowed")

        if (!reuse_e) begin
            setup_bubbles++;
            @(negedge vif.clk);
            vif.CacheRW = 2'b00;
            vif.CMOpM = 4'b0000;
            vif.Stall = 1'b0;
            vif.PAdr = cbo ? item.addr : '0;
            vif.ByteMask = '0;
            vif.WriteData = '0;
            vif.NextSet = item.addr[11:0];
            // A real enabled array edge, rather than time spent on the pins.
            @(vif.mon_cb);
            if (vif.mon_cb.tb_cache_en !== 1'b1 ||
                vif.mon_cb.tb_tag_read_set !== set_index(item.addr) ||
                vif.mon_cb.tb_data_read_set !== set_index(item.addr))
                `uvm_fatal("DC_PIPE_SETUP", "E setup did not reach enabled arrays")
            @(negedge vif.clk);
        end
        else adjacent_handoffs++;

        e_promised = 0;
        pipe_requests++;
        vif.PAdr = item.addr;
        vif.CacheRW = cbo ? 2'b00 : ((item.op == DC_OP_LOAD) ? 2'b10 : 2'b01);
        vif.CMOpM = cbo_encoding(item.op);
        vif.WriteData = (item.op == DC_OP_STORE) ? item.wdata : '0;
        vif.ByteMask = (item.op == DC_OP_CBO_ZERO) ? '1 :
                       ((item.op == DC_OP_STORE) ? item.mask : '0);
        vif.NextSet = item.e_preview_valid ? item.e_preview_addr[11:0] : item.addr[11:0];
        vif.Stall = (item.stall_cycles != 0);
        vif.FlushStage = item.kill_before_effect;
        vif.InvalidateFlushStage = item.kill_before_effect;
        vif.tb_op = item.op;
        vif.tb_op_begin_toggle = ~vif.tb_op_begin_toggle;
        `uvm_info("DC_PIPE", $sformatf(
            "M begin op=%0d addr=%h E_valid=%0b E_addr=%h reuse=%0b holds=%0d",
            item.op, item.addr, item.e_preview_valid, item.e_preview_addr,
            reuse_e, item.stall_cycles), UVM_HIGH)

        elapsed = 0;
        holds_left = item.stall_cycles;
        cbo_hold_started = 0;
        forever begin
            // Completion qualification and LOAD data belong to the SAME
            // pre-posedge snapshot. NBA may switch SRAM output to the E set.
            @(vif.mon_cb);
            elapsed++;
            if (elapsed > ((item.op == DC_OP_LOAD || cbo) ?
                           LOAD_TIMEOUT_CYCLES : STORE_TIMEOUT_CYCLES))
                `uvm_fatal("DC_PIPE_TIMEOUT", $sformatf("M timeout addr=%h", item.addr))
            if (item.kill_before_effect) begin
                // No transfer may be accepted in this deliberately narrow
                // cancellation window. Monitor publishes REQUEST then KILL.
                if (vif.mon_cb.CacheCommitted !== 1'b0 ||
                    vif.mon_cb.CacheBusRW !== 2'b00 ||
                    vif.mon_cb.CacheBusAck !== 1'b0 ||
                    vif.mon_cb.tb_bus_beat_valid !== 1'b0)
                    `uvm_fatal("DC_KILL_WINDOW", "First-edge kill overlaps committed/bus activity")
                @(negedge vif.clk);
                withdraw_m();
                vif.NextSet = '0;
                e_promised = 0;
                e_tag_ready = 0;
                e_data_ready = 0;
                kill_count++;
                return;
            end
            if (holds_left != 0) begin
                // LOAD/STORE hold ACCESS; CBO holds ADDRESS_SETUP after its
                // effect/WB. Both require a real release posedge afterwards.
                if (vif.mon_cb.CacheStall !== 1'b0 ||
                    vif.mon_cb.CacheCommitted !== (cbo ? 1'b1 : 1'b0))
                    `uvm_fatal("DC_PIPE_STALL", "External Stall is outside its allowed phase")
                holds_left--;
                if (cbo) cbo_held_cycles++;
                else held_cycles++;
                @(negedge vif.clk);
                if (holds_left == 0) vif.Stall = 1'b0;
                continue;
            end
            if (vif.mon_cb.CacheStall === 1'b0 && vif.mon_cb.Stall === 1'b0) begin
                if (cbo && item.cbo_stall_cycles != 0 && !cbo_hold_started)
                    `uvm_fatal("DC_PIPE_STALL", "Requested CBO hold never reached ADDRESS_SETUP")
                if (cbo) cbo_ready_edges++;
                latched_data = (item.op == DC_OP_LOAD) ? vif.mon_cb.ReadDataWord : '0;
                // These controls describe reads at this edge, not earlier
                // reads which may have since been displaced by refill/WB.
                e_tag_ready = item.e_preview_valid &&
                    (vif.mon_cb.tb_cache_en === 1'b1) &&
                    (vif.mon_cb.tb_tag_read_set === set_index(item.e_preview_addr));
                e_data_ready = item.e_preview_valid &&
                    (vif.mon_cb.tb_cache_en === 1'b1) &&
                    (vif.mon_cb.tb_data_read_set === set_index(item.e_preview_addr));
                break;
            end
            @(negedge vif.clk);
            if (cbo && !cbo_hold_started && item.cbo_stall_cycles != 0 &&
                vif.CacheStall === 1'b0 && vif.CacheCommitted === 1'b1) begin
                vif.Stall = 1'b1;
                holds_left = item.cbo_stall_cycles;
                cbo_hold_started = 1;
            end
        end

        @(negedge vif.clk);
        vif.tb_op_done_data = latched_data;
        vif.tb_op_done_toggle = ~vif.tb_op_done_toggle;
        // Withdraw M even if the sequence never supplies another item. A new
        // item can replace it in this same negedge after item_done() returns.
        withdraw_m();
        e_promised = item.e_preview_valid && !item.cancel_e_preview;
        if (item.cancel_e_preview) e_cancel_count++;
        e_primed_addr = item.e_preview_addr;
        previous_op = item.op;
        handoff_time = $realtime;
        if (!e_promised) vif.NextSet = '0;
    endtask

    task withdraw_m();
        vif.CacheRW = 2'b00;
        vif.CMOpM = 4'b0000;
        vif.FlushCache = 1'b0;
        vif.Stall = 1'b0;
        vif.FlushStage = 1'b0;
        vif.InvalidateFlushStage = 1'b0;
        vif.PAdr = '0;
        vif.ByteMask = '0;
        vif.WriteData = '0;
    endtask

    task drive_item(dc_item item);
        dc_word_t returned_data;
        if (item.pipelined) drive_pipeline(item);
        else begin
            case (item.op)
                DC_OP_LOAD: vif.cpu_load(item.addr, returned_data);
                DC_OP_STORE: vif.cpu_store(item.addr, item.wdata, item.mask);
                DC_OP_FLUSH_ALL: vif.cpu_flush_all();
                DC_OP_CBO_INVAL, DC_OP_CBO_CLEAN,
                DC_OP_CBO_FLUSH, DC_OP_CBO_ZERO: vif.cpu_cbo(item.op, item.addr);
                default: `uvm_fatal("DC_DRV", $sformatf("Unsupported op=%0d", item.op))
            endcase
        end
        repeat (item.gap_cycles) @(negedge vif.clk);
    endtask

    task run_phase(uvm_phase phase);
        bit reset_aborted;
        // Reset also invalidates an E promise while get_next_item() is idle;
        // the per-item waiter below only owns an actively driven M item.
        fork
            forever begin
                @(posedge vif.reset);
                e_promised = 0;
                e_tag_ready = 0;
                e_data_ready = 0;
            end
        join_none
        forever begin
            seq_item_port.get_next_item(req);
            item_active = 1;
            wait (vif.reset === 1'b0);
            `uvm_info("DC_DRV", $sformatf("Driving op=%0d addr=%h", req.op, req.addr), UVM_HIGH)
            if (e_promised && (!req.pipelined || req.addr !== e_primed_addr))
                `uvm_fatal("DC_PIPE_PROMISE", $sformatf(
                    "E preview must be consumed by pipelined addr=%h; got profile=%0b addr=%h",
                    e_primed_addr, req.pipelined, req.addr))
            if (!req.pipelined && (req.e_preview_valid || req.stall_cycles != 0 ||
                req.cbo_stall_cycles != 0 || req.require_e_reuse ||
                req.cancel_e_preview || req.kill_before_effect))
                `uvm_fatal("DC_PIPE_CFG", "E/Stall/kill opt-ins require pipelined=1")

            reset_aborted = 0;
            fork : drive_or_reset
                drive_item(req);
                begin
                    wait (vif.reset === 1'b1);
                    reset_aborted = 1;
                end
            join_any
            disable drive_or_reset;
            if (reset_aborted) begin
                withdraw_m();
                vif.NextSet = '0;
                e_promised = 0;
                e_tag_ready = 0;
                e_data_ready = 0;
                reset_abort_count++;
            end
            seq_item_port.item_done();
            item_active = 0;
        end
    endtask

    function bit is_idle();
        return !item_active && !e_promised && (vif.reset === 1'b0);
    endfunction

    function void check_phase(uvm_phase phase);
        super.check_phase(phase);
        if (e_promised)
            `uvm_error("DC_PIPE_PROMISE", "Sequence ended with an unconsumed E preview")
    endfunction

    function void report_phase(uvm_phase phase);
        super.report_phase(phase);
        if (pipe_requests != 0)
            `uvm_info("DC_PIPE_SUMMARY", $sformatf(
                "requests=%0d adjacent=%0d setup=%0d held_cycles=%0d",
                pipe_requests, adjacent_handoffs, setup_bubbles, held_cycles), UVM_LOW)
    endfunction
endclass
