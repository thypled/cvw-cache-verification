class dc_s1b03_sequence extends dc_base_sequence;
  `uvm_object_utils(dc_s1b03_sequence)

  localparam dc_addr_t STORE_A_LINE =
      56'h0000_0000_0000_10C0;

  localparam dc_addr_t STORE_A_ADDR =
      56'h0000_0000_0000_10D8;

  localparam dc_addr_t STORE_B_ADDR =
      56'h0000_0000_0000_1178;

  function new(string name = "dc_s1b03_sequence");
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
    dc_addr_t load_addr;

    `uvm_info(
      get_type_name(),
      "Starting 1B-03 Step 2: refill line readback and zero-mask miss",
      UVM_HIGH
    )

    // Case A: cold partial STORE followed by an architectural full-line readback.
    store_word(
      STORE_A_ADDR,
      64'hA7B6_C5D4_E3F2_9180,
      8'h5A
    );

    for (int i = 0; i < NUM_BEATS; i++) begin
      load_addr = STORE_A_LINE + i * (WORDLEN / 8);
      load_word(load_addr);
    end

    // Case B: a different-set cold zero-mask STORE must still allocate and dirty.
    store_word(
      STORE_B_ADDR,
      64'h0123_4567_89AB_CDEF,
      8'h00
    );
    load_word(STORE_B_ADDR);
  endtask

endclass
