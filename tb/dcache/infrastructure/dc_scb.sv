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

    function new(string name = "dc_scb",
                 uvm_component parent = null);
        super.new(name, parent);

        analysis_export = new("analysis_export", this);
    endfunction


    function void build_phase(uvm_phase phase);
        super.build_phase(phase);

        model = new();

        clear_bus_transaction();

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


    function void clear_bus_transaction();
        actual_bus_pending      = 1'b0;
        actual_bus_matches_plan = 1'b0;
        actual_bus_id           = 0;
        actual_bus_op_id        = 0;
        actual_bus_kind         = DC_EV_BUS_FETCH;
        actual_bus_addr         = '0;
        actual_wb_next_beat     = 0;
        actual_wb_line          = '0;
        actual_wb_expected_line = '0;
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

            DC_EV_BUS_FETCH,
            DC_EV_BUS_WRITEBACK: begin
                bit is_writeback;
                bit flush_writeback;
                bit mismatch = 1'b0;
                int matched_index;
                string kind_name;

                is_writeback = (ev.kind == DC_EV_BUS_WRITEBACK);
                kind_name = is_writeback ? "BUS_WRITEBACK" : "BUS_FETCH";
                if (is_writeback)
                    writeback_count++;
                else
                    fetch_count++;

                if (actual_bus_pending) begin
                    `uvm_error("DC_SCB", $sformatf(
                        "New bus request observed while bus #%0d is pending", actual_bus_id))
                    return;
                end

                actual_bus_pending = 1'b1;
                actual_bus_id      = ev.bus_id;
                actual_bus_op_id   = ev.op_id;
                actual_bus_kind    = ev.kind;
                actual_bus_addr    = ev.addr;

                // An unknown comparison result cannot establish a match.
                if ((ev.bus_id != 0) !== 1'b1) begin
                    `uvm_error("DC_SCB", $sformatf("%s has invalid bus_id=%0d", kind_name, ev.bus_id))
                    mismatch = 1'b1;
                end
                if ((ev.op_id != 0) !== 1'b1) begin
                    `uvm_error("DC_SCB", $sformatf("%s has invalid op_id=%0d", kind_name, ev.op_id))
                    mismatch = 1'b1;
                end
                if (!model.pending.valid) begin
                    `uvm_error("DC_SCB", $sformatf("%s observed without a pending CPU operation", kind_name))
                    return;
                end

                flush_writeback = is_writeback && (model.pending.op == DC_OP_FLUSH_ALL);
                if (!flush_writeback && model.bus_plan.size() == 0) begin
                    `uvm_error("DC_SCB", $sformatf(
                        "Unexpected %s for empty bus plan op_id=%0d", kind_name, model.pending.op_id))
                    return;
                end
                if ((ev.op_id == model.pending.op_id) !== 1'b1) begin
                    `uvm_error("DC_SCB", $sformatf(
                        "%s op ownership mismatch: got op_id=%0d expected %0d",
                        flush_writeback ? "Flush WRITEBACK" : kind_name, ev.op_id, model.pending.op_id))
                    mismatch = 1'b1;
                end

                if (flush_writeback) begin
                    matched_index = -1;
                    foreach (model.flush_plan[i]) begin
                        if (model.flush_plan[i].addr == ev.addr) begin
                            matched_index = i;
                            break;
                        end
                    end
                    if (matched_index < 0) begin
                        `uvm_error("DC_SCB", $sformatf(
                            "Extra or duplicate flush WRITEBACK: op_id=%0d addr=%h", ev.op_id, ev.addr))
                        mismatch = 1'b1;
                    end
                end
                else begin
                    if ((ev.kind == model.bus_plan[0].kind) !== 1'b1) begin
                        `uvm_error("DC_SCB", $sformatf(
                            "%s kind mismatch: got %0d expected %0d", kind_name, ev.kind, model.bus_plan[0].kind))
                        mismatch = 1'b1;
                    end
                    if ((ev.addr == model.bus_plan[0].addr) !== 1'b1) begin
                        `uvm_error("DC_SCB", $sformatf(
                            "%s address mismatch: got %h expected %h", kind_name, ev.addr, model.bus_plan[0].addr))
                        mismatch = 1'b1;
                    end
                end

                if (mismatch)
                    return;

                if (flush_writeback)
                    actual_wb_expected_line = model.flush_plan[matched_index].line;
                else if (is_writeback)
                    actual_wb_expected_line = model.bus_plan[0].line;
                actual_bus_matches_plan = 1'b1;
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
                    if (actual_bus_kind == DC_EV_BUS_WRITEBACK &&
                        actual_wb_next_beat != NUM_BEATS)
                        `uvm_error("DC_SCB", $sformatf(
                            "WRITEBACK ACK after %0d beats, expected %0d", actual_wb_next_beat, NUM_BEATS))

                    if (!actual_bus_matches_plan)
                        `uvm_error("DC_SCB", $sformatf("BUS_ACK cannot commit unmatched bus #%0d", actual_bus_id))
                    else begin
                        if (actual_bus_kind == DC_EV_BUS_WRITEBACK) begin
                            wb_line_compare_count++;
                            if (actual_wb_line !== actual_wb_expected_line)
                                `uvm_error("DC_SCB", $sformatf(
                                    "WRITEBACK line mismatch at ACK: bus=%0d addr=%h", actual_bus_id, actual_bus_addr))
                        end

                        if ((actual_bus_kind == DC_EV_BUS_WRITEBACK) &&
                            (model.pending.op == DC_OP_FLUSH_ALL))
                            commit_ok = model.complete_flush_bus(actual_bus_addr);
                        else
                            commit_ok = model.complete_bus();

                        if (!commit_ok)
                            `uvm_error("DC_SCB", $sformatf("Model failed to complete bus #%0d", actual_bus_id))
                    end

                    clear_bus_transaction();
                end
            end


            DC_EV_CPU_COMPLETE: begin
                dc_word_t expected_data;

                cpu_done_count++;
                if (ev.op == DC_OP_STORE)
                    store_done_count++;
                if (ev.op == DC_OP_FLUSH_ALL)
                    flush_done_count++;
                if (is_cbo(ev.op)) cbo_done_count++;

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

                    if (model.pending.op == DC_OP_LOAD) begin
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
                    else if (((model.pending.op inside {DC_OP_STORE, DC_OP_FLUSH_ALL}) ||
                              is_cbo(model.pending.op)) !== 1'b1)
                        `uvm_error("DC_SCB", $sformatf(
                            "Unsupported pending CPU op at completion: op=%0d", model.pending.op))

                    if (!model.finish_op(ev.op_id))
                        `uvm_error("DC_SCB", $sformatf(
                            "Model failed to finish CPU operation op_id=%0d", ev.op_id))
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
                clear_bus_transaction();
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


    function void check_count(input string name, input int unsigned actual, input int unsigned expected);
        if (actual != expected)
            `uvm_error("DC_SCB", $sformatf("Expected %0d %s, got %0d", expected, name, actual))
    endfunction

    function void check_phase(uvm_phase phase);
        int unsigned expected_store_requests;
        int unsigned expected_flush_requests;

        super.check_phase(phase);

        expected_store_requests = (expected_store_req_count < 0) ? expected_store_count : expected_store_req_count;
        expected_flush_requests = (expected_flush_req_count < 0) ? expected_flush_count : expected_flush_req_count;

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

        check_count("CPU requests", cpu_req_count, expected_cpu_req_count);
        check_count("CPU completions", cpu_done_count, expected_cpu_done_count);
        check_count("fetches", fetch_count, expected_fetch_count);
        check_count("ACKs", ack_count, expected_ack_count);
        check_count("writebacks", writeback_count, expected_writeback_count);
        check_count("writeback beats", wb_beat_count, expected_wb_beat_count);
        check_count("STORE requests", store_req_count, expected_store_requests);
        check_count("STORE completions", store_done_count, expected_store_count);
        check_count("FLUSH_ALL requests", flush_req_count, expected_flush_requests);
        check_count("FLUSH_ALL completions", flush_done_count, expected_flush_count);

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
