class dc_s1b_sequence extends dc_base_sequence;
    `uvm_object_utils(dc_s1b_sequence)

    localparam dc_addr_t HIGH_TAG_ADDR = TEST_LOAD_ADDR ^ 56'h80_0000_0000_0000;

    function new(string name = "dc_s1b_sequence");
        super.new(name);
    endfunction

    task body();

        `uvm_info(get_type_name(),
                  "Starting dc_s1b_sequence",
                  UVM_HIGH)

        // Cold miss -> refill.
        `uvm_do_with(req, {
            op   == DC_OP_LOAD;
            addr == TEST_LOAD_ADDR;
        })

        // Same-line hit -> no bus transaction.
        `uvm_do_with(req, {
            op   == DC_OP_LOAD;
            addr == TEST_LOAD_ADDR;
        })

        // Different-line cold miss -> second refill.
        `uvm_do_with(req, {
            op   == DC_OP_LOAD;
            addr == SECOND_LOAD_ADDR;
        })

        // Same set/word as TEST_LOAD_ADDR, but only physical address bit 55 differs.
        `uvm_do_with(req, {
            op   == DC_OP_LOAD;
            addr == HIGH_TAG_ADDR;
        })

        // The low-tag line must remain resident and retain its original data.
        `uvm_do_with(req, {
            op   == DC_OP_LOAD;
            addr == TEST_LOAD_ADDR;
        })

    endtask

endclass
