class dc_s1b_sequence extends dc_base_sequence;
    `uvm_object_utils(dc_s1b_sequence)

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

    endtask

endclass
