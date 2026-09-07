class dc_scb extends uvm_scoreboard;
    `uvm_component_utils(dc_scb)

    uvm_analysis_imp #(dc_event, dc_scb) analysis_export;

    dc_line_t expected_line;

    int unsigned cpu_req_count;
    int unsigned cpu_done_count;
    int unsigned fetch_count;
    int unsigned ack_count;

    bit sv01_done;


    function new(string name = "dc_scb",
                 uvm_component parent = null);
        super.new(name, parent);

        analysis_export = new("analysis_export", this);
    endfunction


    function void build_phase(uvm_phase phase);
        super.build_phase(phase);

        expected_line = '0;

        for (int i = 0; i < NUM_BEATS; i++) begin
            expected_line[i*WORDLEN +: WORDLEN] =
                reference_word(i);
        end

        cpu_req_count  = 0;
        cpu_done_count = 0;
        fetch_count    = 0;
        ack_count      = 0;
        sv01_done      = 0;
    endfunction


    function void write(dc_event ev);

        case (ev.kind)

            DC_EV_CPU_REQUEST: begin
                cpu_req_count++;

                if (ev.op != DC_OP_LOAD)
                    `uvm_error(
                        "DC_SCB",
                        $sformatf(
                            "Unexpected CPU op: %0d",
                            ev.op
                        )
                    )

                if (ev.addr != TEST_LOAD_ADDR)
                    `uvm_error(
                        "DC_SCB",
                        $sformatf(
                            "Unexpected load address: got %h expected %h",
                            ev.addr,
                            TEST_LOAD_ADDR
                        )
                    )

                if (cpu_req_count > 2)
                    `uvm_error(
                        "DC_SCB",
                        "More than two CPU requests observed in SV01"
                    )
            end


            DC_EV_BUS_FETCH: begin
                fetch_count++;

                if (ev.addr != TEST_LINE_ADDR)
                    `uvm_error(
                        "DC_SCB",
                        $sformatf(
                            "Wrong fetch address: got %h expected %h",
                            ev.addr,
                            TEST_LINE_ADDR
                        )
                    )

                if (fetch_count > 1)
                    `uvm_error(
                        "DC_SCB",
                        "Unexpected extra cache-line fetch"
                    )
            end


            DC_EV_BUS_ACK: begin
                ack_count++;

                if (ack_count > 1)
                    `uvm_error(
                        "DC_SCB",
                        "Unexpected extra bus ACK"
                    )
            end


            DC_EV_CPU_COMPLETE: begin
                dc_word_t expected_data;

                cpu_done_count++;

                expected_data =
                    expected_word(ev.addr, expected_line);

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

                //
                // First completion must have gone through refill.
                //
                if (cpu_done_count == 1) begin

                    if (fetch_count != 1)
                        `uvm_error(
                            "DC_SCB",
                            $sformatf(
                                "First load completed with fetch_count=%0d, expected 1",
                                fetch_count
                            )
                        )

                    if (ack_count != 1)
                        `uvm_error(
                            "DC_SCB",
                            $sformatf(
                                "First load completed with ack_count=%0d, expected 1",
                                ack_count
                            )
                        )
                end

                //
                // Second completion must be a same-line hit:
                // counters must still be exactly one.
                //
                else if (cpu_done_count == 2) begin

                    if (fetch_count != 1)
                        `uvm_error(
                            "DC_SCB",
                            $sformatf(
                                "Second load caused extra fetch: count=%0d",
                                fetch_count
                            )
                        )

                    if (ack_count != 1)
                        `uvm_error(
                            "DC_SCB",
                            $sformatf(
                                "Second load caused extra ACK: count=%0d",
                                ack_count
                            )
                        )

                    sv01_done = 1'b1;
                end

                else begin
                    `uvm_error(
                        "DC_SCB",
                        "More than two CPU completions observed"
                    )
                end
            end


            default: begin
                // Ignore event kinds not used by SV01.
            end

        endcase
    endfunction


    function void check_phase(uvm_phase phase);
        super.check_phase(phase);

        if (cpu_req_count != 2)
            `uvm_error(
                "DC_SCB",
                $sformatf(
                    "Expected 2 CPU requests, got %0d",
                    cpu_req_count
                )
            )

        if (cpu_done_count != 2)
            `uvm_error(
                "DC_SCB",
                $sformatf(
                    "Expected 2 CPU completions, got %0d",
                    cpu_done_count
                )
            )

        if (fetch_count != 1)
            `uvm_error(
                "DC_SCB",
                $sformatf(
                    "Expected 1 fetch, got %0d",
                    fetch_count
                )
            )

        if (ack_count != 1)
            `uvm_error(
                "DC_SCB",
                $sformatf(
                    "Expected 1 ACK, got %0d",
                    ack_count
                )
            )

        if (!sv01_done)
            `uvm_error(
                "DC_SCB",
                "SV01 did not reach normal completion"
            )

    endfunction

endclass