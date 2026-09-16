class dc_s1b04c_sequence extends dc_base_sequence;
  `uvm_object_utils(dc_s1b04c_sequence)

  localparam dc_addr_t A0 = 56'h0000_0000_0000_0180;
  localparam dc_addr_t A1 = 56'h0000_0000_0000_1180;
  localparam dc_addr_t A2 = 56'h0000_0000_0000_2180;
  localparam dc_addr_t A3 = 56'h0000_0000_0000_3180;
  localparam dc_addr_t A4 = 56'h0000_0000_0000_4180;
  localparam dc_addr_t A0_W3 = A0 + 56'h18;

  function new(string name = "dc_s1b04c_sequence");
    super.new(name);
  endfunction

  task automatic load_word(input dc_addr_t a);
    `uvm_do_with(req, {
      op         == DC_OP_LOAD;
      addr       == local::a;
      gap_cycles == 0;
    })
  endtask

  task automatic store_word(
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
  endtask

  task body();
    `uvm_info(
      get_type_name(),
      "Starting 1B-04C: writeback memory closure and refetch reuse",
      UVM_HIGH
    )

    // Recreate the 04B dirty-victim history.
    load_word(A0);
    load_word(A1);
    load_word(A2);
    load_word(A3);

    store_word(
      A0_W3,
      64'hA7B6_C5D4_E3F2_9180,
      8'h5A
    );
    load_word(A1);
    load_word(A2);

    // Evict dirty A0, write it back, and fetch A4.
    load_word(A4);

    // A0 must now refetch from the writeback-updated external memory.
    load_word(A0_W3);

    // The refetched line must behave as an ordinary resident line.
    store_word(
      A0_W3,
      64'h1122_3344_5566_7788,
      8'hA5
    );
    load_word(A0_W3);
  endtask

endclass
