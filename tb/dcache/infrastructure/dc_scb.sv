class dc_scb extends uvm_scoreboard;
    `uvm_component_utils(dc_scb)

    uvm_analysis_imp #(dc_event, dc_scb) analysis_export;

    dc_model model;

    bit                actual_bus_pending;
    bit                actual_bus_matches_plan;
    longint unsigned   actual_bus_id;
    longint unsigned   actual_bus_op_id;
    dc_event_kind_e    actual_bus_kind;
    dc_addr_t          actual_bus_addr;
    int unsigned actual_wb_next_beat;
    dc_line_t    actual_wb_line;
    dc_line_t    actual_wb_expected_line;
    longint unsigned epoch;
    bit saw_reset;

    int unsigned expected_cpu_req_count;
    int unsigned expected_cpu_done_count;
    int unsigned expected_fetch_count;
    int unsigned expected_ack_count;
    int unsigned expected_store_count;
    int unsigned expected_flush_count;
    int unsigned expected_writeback_count;
    int unsigned expected_wb_beat_count;
    int unsigned expected_cbo_count; // Normally completed CBOs, not LOADs.
    int unsigned expected_kill_count, expected_cpu_reset_count;
    int unsigned expected_bus_reset_count, expected_reset_writeback_count;
    int unsigned expected_reset_count;
    // -1 preserves existing tests' request==completion STORE/FLUSH contract.
    int expected_store_req_count, expected_flush_req_count;

    int unsigned writeback_count;
    int unsigned wb_beat_count;
    int unsigned cpu_req_count;
    int unsigned cpu_done_count;
    int unsigned fetch_count;
    int unsigned ack_count;
    int unsigned store_req_count;
    int unsigned store_done_count;
    int unsigned flush_req_count;
    int unsigned flush_done_count;
    int unsigned cpu_compare_count;
    int unsigned wb_line_compare_count;
    int unsigned cbo_req_count, cbo_done_count;
    int unsigned kill_count, cpu_reset_count, bus_reset_count;
    int unsigned reset_writeback_count, reset_count;

    // Opt-in 06E faults affect this subscriber only; never mutate published events.
    bit inject_expected_byte;
    bit inject_drop_wb_beat;
    bit fault_injected;
    string recent_events[$];

    /*
        The structure of this scoreboard:
        1. uvm_analysis_imp #(dc_event, dc_scb) analysis_export;
        2. parameters
        3. new function
        4. build_phase. This part contains the initializations of the
        parameters defined.
        5. write function.
        6. check_phase. This part contains really massive if-else checks.

        It is a real scoreboard, isn't it? It cares about counters.
    */


    function new(string name = "dc_scb",
                 uvm_component parent = null);
        super.new(name, parent);

        analysis_export = new("analysis_export", this);
    endfunction


    function void build_phase(uvm_phase phase);
        super.build_phase(phase);

        model = new();

        actual_bus_pending      = 1'b0;
        actual_bus_matches_plan = 1'b0;
        actual_bus_id           = 0;
        actual_bus_op_id        = 0;
        actual_bus_kind         = DC_EV_BUS_FETCH;
        actual_bus_addr         = '0;
        actual_wb_next_beat = 0;
        actual_wb_line      = '0;
        actual_wb_expected_line = '0;

        expected_cpu_req_count  = 2;
        expected_cpu_done_count = 2;
        expected_fetch_count    = 1;
        expected_ack_count      = 1;
        expected_store_count    = 0;
        expected_flush_count    = 0;
        expected_writeback_count = 0;
        expected_wb_beat_count   = 0;
        expected_cbo_count = 0;
        expected_kill_count = 0;
        expected_cpu_reset_count = 0;
        expected_bus_reset_count = 0;
        expected_reset_writeback_count = 0;
        expected_reset_count = 0;
        expected_store_req_count = -1;
        expected_flush_req_count = -1;

        cpu_req_count  = 0;
        cpu_done_count = 0;
        fetch_count    = 0;
        ack_count      = 0;
        store_req_count  = 0;
        store_done_count = 0;
        flush_req_count  = 0;
        flush_done_count = 0;
        writeback_count = 0;
        wb_beat_count   = 0;
        cpu_compare_count = 0;
        wb_line_compare_count = 0;
        cbo_req_count = 0;
        cbo_done_count = 0;
        kill_count = 0;
        cpu_reset_count = 0;
        bus_reset_count = 0;
        reset_writeback_count = 0;
        reset_count = 0;
        epoch = 0;
        saw_reset = 0;
        inject_expected_byte = 1'b0;
        inject_drop_wb_beat = 1'b0;
        fault_injected = 1'b0;
    endfunction


    // Drain describes outstanding work, not whether the scenario sent enough ops.
    // check_phase owns expected counts and still rejects missing/extra operations.
    function bit is_idle();
        return !model.pending.valid &&
               (model.bus_plan.size() == 0) &&
               (model.flush_plan.size() == 0) &&
               !actual_bus_pending;
    endfunction

    virtual function void write(dc_event ev);

        // Keep value snapshots, never mutable event handles, for failure diagnosis.
        recent_events.push_back($sformatf(
            "cycle=%0d epoch=%0d kind=%0d op_id=%0d bus_id=%0d addr=%h set=%0d tag=%h word=%0d beat=%0d data=%h",
            ev.cycle, ev.epoch, ev.kind, ev.op_id, ev.bus_id, ev.addr, set_index(ev.addr),
            tag_of(ev.addr), ev.addr[OFFSET_BITS-1:WORD_OFFSET_BITS], ev.beat_index, ev.data));
        if (recent_events.size() > 16)
            void'(recent_events.pop_front());

        // Reset alone advances the epoch. An old terminal event cannot close
        // a new request that happens to reuse the same op_id/bus_id.
        if (ev.kind == DC_EV_RESET) begin
            if ((!saw_reset && ev.epoch != 0) ||
                (saw_reset && ev.epoch != epoch + 1)) begin
                `uvm_error("DC_EPOCH", "RESET epoch did not advance exactly once")
                return;
            end
        end
        else if (ev.epoch != epoch) begin
            `uvm_error("DC_EPOCH", $sformatf(
                "Stale/wrong epoch event: got=%0d active=%0d kind=%0d",
                ev.epoch, epoch, ev.kind))
            return;
        end

        if (inject_drop_wb_beat && !fault_injected &&
            (ev.kind == DC_EV_BUS_BEAT) && (ev.beat_index == 3)) begin
            fault_injected = 1'b1;
            `uvm_info("DC_INJECT", $sformatf(
                "Dropping one SCB WB beat: op=%0d bus=%0d beat=%0d",
                ev.op_id, ev.bus_id, ev.beat_index), UVM_LOW)
            return;
        end

        case (ev.kind)

            DC_EV_CPU_REQUEST: begin
                cpu_req_count++;

                if (ev.op == DC_OP_STORE)
                    store_req_count++;
                if (ev.op == DC_OP_FLUSH_ALL)
                    flush_req_count++;
                if (is_cbo(ev.op)) cbo_req_count++;

                if (!model.begin_op(ev))
                    `uvm_error(
                        "DC_SCB",
                        $sformatf(
                            "Model rejected CPU request: op_id=%0d op=%0d addr=%h",
                            ev.op_id,
                            ev.op,
                            ev.addr
                        )
                    )
            end

            /*
                For a CPU req, we need to check the operation type:
                1. If it is a store operation, increase the counter.
                2. If it is a flush operation, do the same.

                Then we should dispatch the begin_op method of the model.
            */


            DC_EV_BUS_FETCH: begin
                fetch_count++;

                if (actual_bus_pending) begin
                    `uvm_error(
                        "DC_SCB",
                        $sformatf(
                            "New bus request observed while bus #%0d is pending",
                            actual_bus_id
                        )
                    )
                end
                else begin
                    actual_bus_pending      = 1'b1;
                    actual_bus_matches_plan = 1'b0;
                    actual_bus_id           = ev.bus_id;
                    actual_bus_op_id        = ev.op_id;
                    actual_bus_kind         = ev.kind;
                    actual_bus_addr         = ev.addr;

                    if (ev.bus_id == 0)
                        `uvm_error(
                            "DC_SCB",
                            "BUS_FETCH has invalid bus_id=0"
                        )

                    if (ev.op_id == 0)
                        `uvm_error(
                            "DC_SCB",
                            "BUS_FETCH has invalid op_id=0"
                        )

                    if (!model.pending.valid)
                        `uvm_error(
                            "DC_SCB",
                            "BUS_FETCH observed without a pending CPU operation"
                        )
                    else if (model.bus_plan.size() == 0)
                        `uvm_error(
                            "DC_SCB",
                            $sformatf(
                                "Unexpected BUS_FETCH for empty bus plan op_id=%0d",
                                model.pending.op_id
                            )
                        )
                    else begin
                        if (ev.op_id != model.pending.op_id)
                            `uvm_error(
                                "DC_SCB",
                                $sformatf(
                                    "BUS_FETCH op ownership mismatch: got op_id=%0d expected %0d",
                                    ev.op_id,
                                    model.pending.op_id
                                )
                            )

                        if (ev.kind != model.bus_plan[0].kind)
                            `uvm_error(
                                "DC_SCB",
                                $sformatf(
                                    "BUS_FETCH kind mismatch: got %0d expected %0d",
                                    ev.kind,
                                    model.bus_plan[0].kind
                                )
                            )

                        if (ev.addr != model.bus_plan[0].addr)
                            `uvm_error(
                                "DC_SCB",
                                $sformatf(
                                    "BUS_FETCH address mismatch: got %h expected %h",
                                    ev.addr,
                                    model.bus_plan[0].addr
                                )
                            )

                        if ((ev.op_id == model.pending.op_id) &&
                            (ev.kind  == model.bus_plan[0].kind) &&
                            (ev.addr  == model.bus_plan[0].addr)) begin
                            actual_bus_matches_plan = 1'b1;
                        end
                    end
                end
            end

            /*
                If it is a fetch operation:
                1. Since this is an operation directly related to the bus, we
                should first check if there is a pending operation, and we
                should not, apparently, allow it when a new fetch operation
                occurs while an unfinished operation is still there.
                2. Then we set the actual_bus_pending to high, and do the
                routine assignments.
                3. An interesting check is about whether the CPU is pending the
                bus with this operation. Think: should the model be at pending
                state when a fetch operation happens? Yes! Why should we fetch
                if the CPU never requests?
                4. After that, we check whether the current event matches the
                one in the bus_plan.
            */


            DC_EV_BUS_WRITEBACK: begin
                int matched_index;

                writeback_count++;

                if (actual_bus_pending) begin
                    `uvm_error(
                        "DC_SCB",
                        $sformatf(
                            "New bus request observed while bus #%0d is pending",
                            actual_bus_id
                        )
                    )
                end
                else begin
                    actual_bus_pending      = 1'b1;
                    actual_bus_matches_plan = 1'b0;
                    actual_bus_id           = ev.bus_id;
                    actual_bus_op_id        = ev.op_id;
                    actual_bus_kind         = ev.kind;
                    actual_bus_addr         = ev.addr;
                    actual_wb_next_beat     = 0;
                    actual_wb_line          = '0;
                    actual_wb_expected_line = '0;

                    if (ev.bus_id == 0)
                        `uvm_error(
                            "DC_SCB",
                            "BUS_WRITEBACK has invalid bus_id=0"
                        )

                    if (ev.op_id == 0)
                        `uvm_error(
                            "DC_SCB",
                            "BUS_WRITEBACK has invalid op_id=0"
                        )

                    if (!model.pending.valid)
                        `uvm_error(
                            "DC_SCB",
                            "BUS_WRITEBACK observed without a pending CPU operation"
                        )
                    else if (model.pending.op == DC_OP_FLUSH_ALL) begin
                        matched_index = -1;
                        foreach (model.flush_plan[i]) begin
                            if (model.flush_plan[i].addr == ev.addr) begin
                                matched_index = i;
                                break;
                            end
                        end

                        if (ev.op_id != model.pending.op_id)
                            `uvm_error(
                                "DC_SCB",
                                $sformatf(
                                    "Flush WRITEBACK ownership mismatch: got op_id=%0d expected %0d",
                                    ev.op_id, model.pending.op_id
                                )
                            )

                        if (matched_index < 0)
                            `uvm_error(
                                "DC_SCB",
                                $sformatf(
                                    "Extra or duplicate flush WRITEBACK: op_id=%0d addr=%h",
                                    ev.op_id, ev.addr
                                )
                            )
                        else if ((ev.bus_id != 0) &&
                                 (ev.op_id == model.pending.op_id)) begin
                            actual_wb_expected_line = model.flush_plan[matched_index].line;
                            actual_bus_matches_plan = 1'b1;
                        end
                    end
                    else if (model.bus_plan.size() == 0)
                        `uvm_error(
                            "DC_SCB",
                            $sformatf(
                                "Unexpected BUS_WRITEBACK for empty bus plan op_id=%0d",
                                model.pending.op_id
                            )
                        )
                    else begin
                        if (ev.op_id != model.pending.op_id)
                            `uvm_error(
                                "DC_SCB",
                                $sformatf(
                                    "BUS_WRITEBACK op ownership mismatch: got op_id=%0d expected %0d",
                                    ev.op_id,
                                    model.pending.op_id
                                )
                            )

                        if (ev.kind != model.bus_plan[0].kind)
                            `uvm_error(
                                "DC_SCB",
                                $sformatf(
                                    "BUS_WRITEBACK kind mismatch: got %0d expected %0d",
                                    ev.kind,
                                    model.bus_plan[0].kind
                                )
                            )

                        if (ev.addr != model.bus_plan[0].addr)
                            `uvm_error(
                                "DC_SCB",
                                $sformatf(
                                    "BUS_WRITEBACK address mismatch: got %h expected %h",
                                    ev.addr,
                                    model.bus_plan[0].addr
                                )
                            )

                        if ((ev.op_id == model.pending.op_id) &&
                            (ev.kind  == model.bus_plan[0].kind) &&
                            (ev.addr  == model.bus_plan[0].addr)) begin
                            actual_wb_expected_line = model.bus_plan[0].line;
                            actual_bus_matches_plan = 1'b1;
                        end
                    end
                end
            end


            DC_EV_BUS_BEAT: begin
                dc_word_t expected_beat;

                wb_beat_count++;

                if (!actual_bus_pending) begin
                    `uvm_error(
                        "DC_SCB",
                        "BUS_BEAT observed without a pending actual bus transaction"
                    )
                end
                else if (actual_bus_kind != DC_EV_BUS_WRITEBACK) begin
                    `uvm_error(
                        "DC_SCB",
                        "BUS_BEAT observed for a non-writeback bus transaction"
                    )
                end
                else begin
                    if (ev.bus_id != actual_bus_id)
                        `uvm_error(
                            "DC_SCB",
                            $sformatf(
                                "BUS_BEAT bus ownership mismatch: got bus_id=%0d expected %0d",
                                ev.bus_id,
                                actual_bus_id
                            )
                        )

                    if (ev.op_id != actual_bus_op_id)
                        `uvm_error(
                            "DC_SCB",
                            $sformatf(
                                "BUS_BEAT op ownership mismatch: got op_id=%0d expected %0d",
                                ev.op_id,
                                actual_bus_op_id
                            )
                        )

                    if (ev.addr != actual_bus_addr)
                        `uvm_error(
                            "DC_SCB",
                            $sformatf(
                                "BUS_BEAT address mismatch: got %h expected %h",
                                ev.addr,
                                actual_bus_addr
                            )
                        )

                    if (ev.beat_index != actual_wb_next_beat)
                        `uvm_error(
                            "DC_SCB",
                            $sformatf(
                                "BUS_BEAT order mismatch: got beat=%0d expected %0d",
                                ev.beat_index,
                                actual_wb_next_beat
                            )
                        )

                    if (!actual_bus_matches_plan) begin
                        `uvm_error(
                            "DC_SCB",
                            "BUS_BEAT observed without a matched WRITEBACK plan"
                        )
                    end
                    else begin
                        expected_beat = actual_wb_expected_line[
                            ev.beat_index*WORDLEN +: WORDLEN
                        ];

                        if (ev.data !== expected_beat)
                            `uvm_error(
                                "DC_SCB",
                                $sformatf(
                                    "WRITEBACK beat mismatch: bus=%0d beat=%0d got=%h expected=%h",
                                    ev.bus_id,
                                    ev.beat_index,
                                    ev.data,
                                    expected_beat
                                )
                            )
                    end

                    actual_wb_line[
                        ev.beat_index*WORDLEN +: WORDLEN
                    ] = ev.data;
                    actual_wb_next_beat++;
                end
            end


            DC_EV_BUS_ACK: begin
                bit commit_ok;

                ack_count++;

                if (!actual_bus_pending) begin
                    `uvm_error(
                        "DC_SCB",
                        "BUS_ACK observed without a pending actual bus transaction"
                    )
                end
                else if ((ev.bus_id != actual_bus_id) ||
                         (ev.op_id  != actual_bus_op_id) ||
                         (ev.addr   != actual_bus_addr)) begin
                    `uvm_error(
                        "DC_SCB",
                        $sformatf(
                            "BUS_ACK ownership mismatch: got bus=%0d op=%0d addr=%h, expected bus=%0d op=%0d addr=%h",
                            ev.bus_id,
                            ev.op_id,
                            ev.addr,
                            actual_bus_id,
                            actual_bus_op_id,
                            actual_bus_addr
                        )
                    )
                end
                else begin
                    if (actual_bus_kind == DC_EV_BUS_WRITEBACK) begin
                        if (actual_wb_next_beat != NUM_BEATS)
                            `uvm_error(
                                "DC_SCB",
                                $sformatf(
                                    "WRITEBACK ACK after %0d beats, expected %0d",
                                    actual_wb_next_beat,
                                    NUM_BEATS
                                )
                            )

                        if (actual_bus_matches_plan) begin
                            wb_line_compare_count++;
                            if (actual_wb_line !== actual_wb_expected_line)
                                `uvm_error(
                                    "DC_SCB",
                                    $sformatf(
                                        "WRITEBACK line mismatch at ACK: bus=%0d addr=%h",
                                        actual_bus_id,
                                        actual_bus_addr
                                    )
                                )
                        end
                    end

                    if (!actual_bus_matches_plan)
                        `uvm_error(
                            "DC_SCB",
                            $sformatf(
                                "BUS_ACK cannot commit unmatched bus #%0d",
                                actual_bus_id
                            )
                        )
                    else begin
                        if ((actual_bus_kind == DC_EV_BUS_WRITEBACK) &&
                            (model.pending.op == DC_OP_FLUSH_ALL))
                            commit_ok = model.complete_flush_bus(actual_bus_addr);
                        else
                            commit_ok = model.complete_bus();

                        if (!commit_ok)
                            `uvm_error(
                                "DC_SCB",
                                $sformatf(
                                    "Model failed to complete bus #%0d",
                                    actual_bus_id
                                )
                            )
                    end

                    actual_bus_pending      = 1'b0;
                    actual_bus_matches_plan = 1'b0;
                    actual_wb_next_beat     = 0;
                    actual_wb_line          = '0;
                    actual_wb_expected_line = '0;
                end
            end


            DC_EV_CPU_COMPLETE: begin
                bit finish_ok;
                dc_word_t expected_data;

                cpu_done_count++;
                if (ev.op == DC_OP_STORE)
                    store_done_count++;
                if (ev.op == DC_OP_FLUSH_ALL)
                    flush_done_count++;
                if (is_cbo(ev.op)) cbo_done_count++;

                finish_ok = 1'b0;

                if (!model.pending.valid) begin
                    `uvm_error(
                        "DC_SCB",
                        $sformatf(
                            "CPU_COMPLETE observed without pending operation: op_id=%0d",
                            ev.op_id
                        )
                    )
                end
                else begin
                    if (ev.op_id != model.pending.op_id)
                        `uvm_error(
                            "DC_SCB",
                            $sformatf(
                                "CPU_COMPLETE op_id mismatch: got %0d expected %0d",
                                ev.op_id,
                                model.pending.op_id
                            )
                        )

                    if (ev.op != model.pending.op)
                        `uvm_error(
                            "DC_SCB",
                            $sformatf(
                                "CPU_COMPLETE op mismatch: got %0d expected %0d",
                                ev.op,
                                model.pending.op
                            )
                        )

                    if (ev.addr != model.pending.addr)
                        `uvm_error(
                            "DC_SCB",
                            $sformatf(
                                "CPU_COMPLETE address mismatch: got %h expected %h",
                                ev.addr,
                                model.pending.addr
                            )
                        )

                    if (model.bus_plan.size() != 0)
                        `uvm_error(
                            "DC_SCB",
                            $sformatf(
                                "CPU_COMPLETE arrived with %0d bus plan entries remaining",
                                model.bus_plan.size()
                            )
                        )

                    if (actual_bus_pending)
                        `uvm_error(
                            "DC_SCB",
                            $sformatf(
                                "CPU_COMPLETE arrived while bus #%0d is still pending",
                                actual_bus_id
                            )
                        )

                    if (model.flush_plan.size() != 0)
                        `uvm_error(
                            "DC_SCB",
                            $sformatf(
                                "CPU_COMPLETE arrived with %0d flush entries remaining",
                                model.flush_plan.size()
                            )
                        )

                    case (model.pending.op)
                        DC_OP_LOAD: begin
                            cpu_compare_count++;
                            expected_data = model.pending.expected_data;
                            if (inject_expected_byte && !fault_injected) begin
                                // Corrupt a local comparison copy, not Model memory or cache state.
                                expected_data[7:0] = expected_data[7:0] ^ 8'h01;
                                fault_injected = 1'b1;
                                `uvm_info("DC_INJECT", $sformatf(
                                    "Corrupting one expected byte: op=%0d addr=%h",
                                    ev.op_id, ev.addr), UVM_LOW)
                            end
                            if (ev.data !== expected_data)
                                `uvm_error(
                                    "DC_SCB",
                                    $sformatf(
                                        "Load mismatch at %h: got %h expected %h",
                                        ev.addr,
                                        ev.data,
                                        expected_data
                                    )
                                )
                        end

                        DC_OP_STORE: begin
                            // STORE completion has no CPU read-data comparison.
                        end

                        DC_OP_FLUSH_ALL: begin
                            // Completion requires every planned writeback to be ACKed.
                        end

                        DC_OP_CBO_INVAL,
                        DC_OP_CBO_CLEAN,
                        DC_OP_CBO_FLUSH,
                        DC_OP_CBO_ZERO: begin
                            // CBO completion has no CPU read-data comparison.
                            // Ownership/plans are checked above; Model commits below.
                        end

                        default: begin
                            `uvm_error(
                                "DC_SCB",
                                $sformatf(
                                    "Unsupported pending CPU op at completion: op=%0d",
                                    model.pending.op
                                )
                            )
                        end
                    endcase

                    finish_ok = model.finish_op(ev.op_id);
                    if (!finish_ok)
                        `uvm_error(
                            "DC_SCB",
                            $sformatf(
                                "Model failed to finish CPU operation op_id=%0d",
                                ev.op_id
                            )
                        )

                end

            end


            DC_EV_CPU_KILL: begin
                if (actual_bus_pending || !model.pending.valid ||
                    ev.epoch != model.pending.epoch ||
                    ev.op_id != model.pending.op_id ||
                    ev.op != model.pending.op || ev.addr != model.pending.addr) begin
                    `uvm_error("DC_SCB", "CPU_KILL ownership/window mismatch")
                end
                else if (!model.cancel_op(ev.epoch, ev.op_id)) begin
                    `uvm_error("DC_SCB", "Model rejected CPU_KILL after a committed effect")
                end
                else kill_count++;
            end

            DC_EV_RESET: begin
                if (saw_reset) reset_count++;
                saw_reset = 1;
                if (model.pending.valid) cpu_reset_count++;
                if (actual_bus_pending) begin
                    bus_reset_count++;
                    if (actual_bus_kind == DC_EV_BUS_WRITEBACK)
                        reset_writeback_count++;
                end
                epoch = ev.epoch;
                // reset_state preserves expected_mem, including old ACKed WB.
                model.reset_state();
                actual_bus_pending      = 1'b0;
                actual_bus_matches_plan = 1'b0;
                actual_bus_id           = 0;
                actual_bus_op_id        = 0;
                actual_bus_addr         = '0;
                actual_wb_next_beat     = 0;
                actual_wb_line          = '0;
                actual_wb_expected_line = '0;
            end


            default: begin
                `uvm_error(
                    "DC_SCB",
                    $sformatf(
                        "Unknown event kind observed: %0d",
                        ev.kind
                    )
                )
            end

        endcase
    endfunction


    function void check_phase(uvm_phase phase);
        super.check_phase(phase);

        if ((inject_expected_byte || inject_drop_wb_beat) && !fault_injected)
            `uvm_error("DC_INJECT", "Selected checker fault was never injected; use a matching scenario")

        if (cpu_compare_count !=
            (expected_cpu_done_count - expected_store_count - expected_flush_count - expected_cbo_count))
            `uvm_error("DC_SCB", "CPU read-data comparison count does not match expected LOAD count")

        if (wb_line_compare_count != expected_writeback_count - expected_reset_writeback_count)
            `uvm_error("DC_SCB", "WRITEBACK line comparison count does not match expected WB count")

        if (cbo_done_count != expected_cbo_count ||
            kill_count != expected_kill_count ||
            cpu_reset_count != expected_cpu_reset_count ||
            bus_reset_count != expected_bus_reset_count ||
            reset_writeback_count != expected_reset_writeback_count ||
            reset_count != expected_reset_count)
            `uvm_error("DC_SCB", $sformatf(
                "S4 terminal counts: cbo=%0d/%0d kill=%0d/%0d cpu_reset=%0d/%0d bus_reset=%0d/%0d wb_reset=%0d/%0d resets=%0d/%0d",
                cbo_done_count, expected_cbo_count, kill_count, expected_kill_count,
                cpu_reset_count, expected_cpu_reset_count, bus_reset_count, expected_bus_reset_count,
                reset_writeback_count, expected_reset_writeback_count, reset_count, expected_reset_count))

        if (cpu_req_count != cpu_done_count + kill_count + cpu_reset_count)
            `uvm_error("DC_SCB", "CPU requests do not balance complete/kill/reset terminals")
        if (fetch_count + writeback_count != ack_count + bus_reset_count)
            `uvm_error("DC_SCB", "Bus requests do not balance ACK/reset terminals")

        if (cpu_req_count != expected_cpu_req_count)
            `uvm_error(
                "DC_SCB",
                $sformatf(
                    "Expected %0d CPU requests, got %0d",
                    expected_cpu_req_count,
                    cpu_req_count
                )
            )

        if (cpu_done_count != expected_cpu_done_count)
            `uvm_error(
                "DC_SCB",
                $sformatf(
                    "Expected %0d CPU completions, got %0d",
                    expected_cpu_done_count,
                    cpu_done_count
                )
            )

        if (fetch_count != expected_fetch_count)
            `uvm_error(
                "DC_SCB",
                $sformatf(
                    "Expected %0d fetches, got %0d",
                    expected_fetch_count,
                    fetch_count
                )
            )

        if (ack_count != expected_ack_count)
            `uvm_error(
                "DC_SCB",
                $sformatf(
                    "Expected %0d ACKs, got %0d",
                    expected_ack_count,
                    ack_count
                )
            )

        if (writeback_count != expected_writeback_count)
            `uvm_error(
                "DC_SCB",
                $sformatf(
                    "Expected %0d writebacks, got %0d",
                    expected_writeback_count,
                    writeback_count
                )
            )

        if (wb_beat_count != expected_wb_beat_count)
            `uvm_error(
                "DC_SCB",
                $sformatf(
                    "Expected %0d writeback beats, got %0d",
                    expected_wb_beat_count,
                    wb_beat_count
                )
            )

        if (store_req_count != ((expected_store_req_count < 0) ?
                               expected_store_count : expected_store_req_count))
            `uvm_error(
                "DC_SCB",
                $sformatf(
                    "Expected %0d STORE requests, got %0d",
                    (expected_store_req_count < 0) ? expected_store_count : expected_store_req_count,
                    store_req_count
                )
            )

        if (store_done_count != expected_store_count)
            `uvm_error(
                "DC_SCB",
                $sformatf(
                    "Expected %0d STORE completions, got %0d",
                    expected_store_count,
                    store_done_count
                )
            )

        if (flush_req_count != ((expected_flush_req_count < 0) ?
                               expected_flush_count : expected_flush_req_count))
            `uvm_error(
                "DC_SCB",
                $sformatf(
                    "Expected %0d FLUSH_ALL requests, got %0d",
                    (expected_flush_req_count < 0) ? expected_flush_count : expected_flush_req_count, flush_req_count
                )
            )

        if (flush_done_count != expected_flush_count)
            `uvm_error(
                "DC_SCB",
                $sformatf(
                    "Expected %0d FLUSH_ALL completions, got %0d",
                    expected_flush_count, flush_done_count
                )
            )

        if (model.pending.valid)
            `uvm_error(
                "DC_SCB",
                "Model still has a pending CPU operation at end of test"
            )

        if (model.bus_plan.size() != 0)
            `uvm_error(
                "DC_SCB",
                $sformatf(
                    "Model still has %0d bus plan entries at end of test",
                    model.bus_plan.size()
                )
            )

        if (model.flush_plan.size() != 0)
            `uvm_error(
                "DC_SCB",
                $sformatf(
                    "Model still has %0d flush entries at end of test",
                    model.flush_plan.size()
                )
            )

        if (actual_bus_pending)
            `uvm_error(
                "DC_SCB",
                $sformatf(
                    "Actual bus #%0d is still pending at end of test",
                    actual_bus_id
                )
            )

    endfunction

    function void report_phase(uvm_phase phase);
        uvm_report_server report_server;

        super.report_phase(phase);
        // Comparison counts record checks executed, including failed comparisons.
        `uvm_info(
            "DC_SUMMARY",
            $sformatf({"cpu_req=%0d cpu_done=%0d stores=%0d flushes=%0d ",
                       "fetch=%0d wb=%0d beats=%0d ack=%0d ",
                       "cpu_compares=%0d wb_line_compares=%0d ",
                       "cpu_pending=%0b bus_plan=%0d flush_plan=%0d bus_pending=%0b"},
                      cpu_req_count, cpu_done_count, store_done_count, flush_done_count,
                      fetch_count, writeback_count, wb_beat_count, ack_count,
                      cpu_compare_count, wb_line_compare_count,
                      model.pending.valid, model.bus_plan.size(), model.flush_plan.size(),
                      actual_bus_pending),
            UVM_LOW
        )
        if (cbo_req_count != 0 || kill_count != 0 || reset_count != 0)
            `uvm_info("DC_S4_SUMMARY", $sformatf(
                "epoch=%0d cbo_req=%0d cbo_done=%0d kill=%0d cpu_reset=%0d bus_reset=%0d wb_reset=%0d resets=%0d",
                epoch, cbo_req_count, cbo_done_count, kill_count, cpu_reset_count,
                bus_reset_count, reset_writeback_count, reset_count), UVM_LOW)
        report_server = uvm_report_server::get_server();
        if ((report_server.get_severity_count(UVM_ERROR) != 0) ||
            (report_server.get_severity_count(UVM_FATAL) != 0)) begin
            foreach (recent_events[i])
                `uvm_info("DC_HISTORY", recent_events[i], UVM_LOW)
        end
    endfunction

endclass
