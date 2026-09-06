class dc_sv01_sequence extends uvm_sequence;
    `uvm_object_utils(dc_sv01_sequence)

    rand dc_op_e op;
    rand dc_addr_t addr;

    function new(string name = "dc_sv01_sequence");
        super.new(name);
    endfunction

    task body();
        `uvm_info("Starting dc_sv01_sequence", UVM_HIGH)
        `uvm_do_with(req, {
            addr = local::addr;
            op   = local::op;
        })
        get_response(rsp);
        
    endtask
endclass