class dc_s1b03_sequence extends dc_base_sequence;
  `uvm_object_utils(dc_s1b03_sequence)

  localparam dc_addr_t STORE_MISS_ADDR =
      56'h0000_0000_0000_10D8;

  function new(string name = "dc_s1b03_sequence");
    super.new(name);
  endfunction

  task body();
    `uvm_info(
      get_type_name(),
      "Starting 1B-03 Step 1: cold STORE miss",
      UVM_HIGH
    )

    `uvm_do_with(req, {
      op         == DC_OP_STORE;
      addr       == STORE_MISS_ADDR;
      wdata      == 64'hA7B6_C5D4_E3F2_9180;
      mask       == 8'h5A;
      gap_cycles == 0;
    })

    `uvm_do_with(req, {
      op         == DC_OP_LOAD;
      addr       == STORE_MISS_ADDR;
      gap_cycles == 0;
    })
  endtask

endclass
