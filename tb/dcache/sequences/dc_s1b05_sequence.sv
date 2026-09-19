class dc_s1b05_sequence extends dc_base_sequence;
  `uvm_object_utils(dc_s1b05_sequence)

  localparam dc_addr_t S0     = 56'h0000_0000_0000_1000;
  localparam dc_addr_t S32    = 56'h0000_0000_0000_1800;
  localparam dc_addr_t S63_T0 = 56'h0000_0000_0000_0FC0;
  localparam dc_addr_t S63_T1 = 56'h0000_0000_0000_1FC0;
  localparam dc_addr_t S63_T2 = 56'h0000_0000_0000_2FC0;
  localparam dc_addr_t S63_T3 = 56'h0000_0000_0000_3FC0;

  function new(string name = "dc_s1b05_sequence");
    super.new(name);
  endfunction

  task automatic load_word(input dc_addr_t a);
    `uvm_do_with(req, {
      op         == DC_OP_LOAD;
      addr       == local::a;
      gap_cycles == 0;
    })
  endtask

  task automatic store_word(input dc_addr_t a, input dc_word_t d);
    `uvm_do_with(req, {
      op         == DC_OP_STORE;
      addr       == local::a;
      wdata      == local::d;
      mask       == 8'hFF;
      gap_cycles == 0;
    })
  endtask

  task automatic flush_all();
    `uvm_do_with(req, {
      op         == DC_OP_FLUSH_ALL;
      addr       == 0;
      wdata      == 0;
      mask       == 0;
      gap_cycles == 0;
    })
  endtask

  task body();
    `uvm_info(
      get_type_name(),
      "Starting 1B-05: flush dirty set, retain cache data, then flush clean cache",
      UVM_HIGH
    )

    load_word(S0);
    store_word(S0 + 56'h08, 64'h1023_4567_89AB_CDEF);

    load_word(S32);
    store_word(S32 + 56'h20, 64'hFEDC_BA98_7654_3210);

    // Lowest-invalid-way allocation places T3 at the final scan entry: set63/way3.
    load_word(S63_T0);
    load_word(S63_T1);
    load_word(S63_T2);
    load_word(S63_T3);
    store_word(S63_T3 + 56'h38, 64'hA5C3_7E19_2468_BDF0);

    // Three dirty lines must be written back, in any order.
    flush_all();

    // All four loads must hit, including the unmodified clean line T1.
    load_word(S0 + 56'h08);
    load_word(S32 + 56'h20);
    load_word(S63_T3 + 56'h38);
    load_word(S63_T1);

    // The first flush cleared dirty bits: no further writeback is permitted.
    flush_all();
  endtask

endclass
