class dc_sv01_sequence extends dc_base_sequence;
    `uvm_object_utils(dc_sv01_sequence)

    dc_op_e   op;
    dc_addr_t addr;

    function new(string name = "dc_sv01_sequence");
        super.new(name);

        op   = DC_OP_LOAD;
        addr = TEST_LOAD_ADDR;
    endfunction

    task body();

        `uvm_info(get_type_name(),
                  "Starting dc_sv01_sequence",
                  UVM_HIGH)

        // First load: cold miss -> refill
        `uvm_do_with(req, {
            op   == local::op;
            addr == local::addr;
        })

        // Second load: same-line hit
        `uvm_do_with(req, {
            op   == local::op;
            addr == local::addr;
        })

    endtask

endclass