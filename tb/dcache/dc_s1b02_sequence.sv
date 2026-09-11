class dc_s1b02_sequence extends dc_base_sequence;
  `uvm_object_utils(dc_s1b02_sequence)

  function new(string name = "dc_s1b02_sequence");
    super.new(name);
  endfunction

  task automatic store_then_load(
    input dc_addr_t a,
    input dc_word_t d,
    input dc_mask_t m
  );
    `uvm_do_with(req, {
      op         == DC_OP_STORE;
      addr       == local::a;
      wdata      == local::d;
      mask       == local::m;
      gap_cycles == 0;
    })

    `uvm_do_with(req, {
      op         == DC_OP_LOAD;
      addr       == local::a;
      gap_cycles == 0;
    })
  endtask

  task body();
    `uvm_info(
      get_type_name(),
      "Starting 1B-02 Step 2: ByteMask matrix",
      UVM_HIGH
    )

    // One and only cold miss; all following accesses stay in this line.
    `uvm_do_with(req, {
      op         == DC_OP_LOAD;
      addr       == TEST_LINE_ADDR;
      gap_cycles == 0;
    })

    // Zero mask comes first so clean -> dirty is exercised explicitly.
    store_then_load(56'h78, 64'h1020_3040_5060_7080, 8'h00);

    // Exercise every individual byte lane.
    store_then_load(56'h40, 64'h1112_1314_1516_1718, 8'h01);
    store_then_load(56'h40, 64'h2122_2324_2526_2728, 8'h02);
    store_then_load(56'h40, 64'h3132_3334_3536_3738, 8'h04);

    store_then_load(56'h58, 64'h4142_4344_4546_4748, 8'h08);
    store_then_load(56'h58, 64'h5152_5354_5556_5758, 8'h10);
    store_then_load(56'h58, 64'h6162_6364_6566_6768, 8'h20);

    store_then_load(56'h78, 64'h7172_7374_7576_7778, 8'h40);
    store_then_load(56'h78, 64'h8182_8384_8586_8788, 8'h80);

    // Full and alternating masks complete the mask classes.
    store_then_load(56'h40, 64'h9192_9394_9596_9798, 8'hFF);
    store_then_load(56'h58, 64'hA1A2_A3A4_A5A6_A7A8, 8'h55);
    store_then_load(56'h78, 64'hB1B2_B3B4_B5B6_B7B8, 8'hAA);
  endtask

endclass
