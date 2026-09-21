class dc_driver extends uvm_driver #(dc_item);
    `uvm_component_utils(dc_driver)

    virtual dc_if vif;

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
    endfunction


    function void build_phase(uvm_phase phase);
        super.build_phase(phase);

        if (!uvm_config_db #(virtual dc_if)::get(
                this, "", "vif", vif)) begin
            `uvm_fatal("DC_DRV", "Failed to get virtual dc_if")
        end
    endfunction


    task run_phase(uvm_phase phase);
        dc_word_t returned_data;

        forever begin

            seq_item_port.get_next_item(req);

            `uvm_info(
                "DC_DRV",
                $sformatf("Driving op=%0d addr=%h",
                          req.op, req.addr),
                UVM_HIGH
            )

            case (req.op)

                DC_OP_LOAD: begin
                    vif.cpu_load(req.addr, returned_data);
                end

                DC_OP_STORE: begin
                    vif.cpu_store(req.addr, req.wdata, req.mask);
                end

                DC_OP_FLUSH_ALL: begin
                    vif.cpu_flush_all();
                end

                default: begin
                    `uvm_fatal(
                        "DC_DRV",
                        $sformatf(
                            "Unsupported operation in current dcache driver: op=%0d",
                            req.op
                        )
                    )
                end

            endcase

            // Extra idle cycles after retirement; the BFM's safe setup is retained.
            repeat (req.gap_cycles) @(negedge vif.clk);
            seq_item_port.item_done();

        end
    endtask

endclass
