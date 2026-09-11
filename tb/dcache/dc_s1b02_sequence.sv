class dc_s1b02_sequence extends dc_base_sequence;
  `uvm_object_utils(dc_s1b02_sequence)

  function new(string name = "dc_s1b02_sequence");
    super.new(name);
  endfunction

  task body();
    `uvm_info(
      get_type_name(),
      "Starting 1B-02 Step 1: LOAD -> STORE hit -> LOAD",
      UVM_HIGH
    )

    `uvm_do_with(req, {
      op         == DC_OP_LOAD;
      addr       == TEST_LOAD_ADDR;
      gap_cycles == 0;
    })

    `uvm_do_with(req, {
      op         == DC_OP_STORE;
      addr       == TEST_LOAD_ADDR;
      wdata      == 64'hA7B6_C5D4_E3F2_9180;
      mask       == 8'b0101_1010;
      gap_cycles == 0;
    })

    `uvm_do_with(req, {
      op         == DC_OP_LOAD;
      addr       == TEST_LOAD_ADDR;
      gap_cycles == 0;
    })
  endtask

endclass
