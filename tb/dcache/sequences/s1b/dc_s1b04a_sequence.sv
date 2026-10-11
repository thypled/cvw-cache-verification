class dc_s1b04a_sequence extends dc_base_sequence;
  `uvm_object_utils(dc_s1b04a_sequence)

  localparam dc_addr_t A0 = 56'h0000_0000_0000_0180;
  localparam dc_addr_t A1 = 56'h0000_0000_0000_1180;
  localparam dc_addr_t A2 = 56'h0000_0000_0000_2180;
  localparam dc_addr_t A3 = 56'h0000_0000_0000_3180;
  localparam dc_addr_t A4 = 56'h0000_0000_0000_4180;

  function new(string name = "dc_s1b04a_sequence");
    super.new(name);
  endfunction

  task automatic load_word(input dc_addr_t a);
    `uvm_do_with(req, {
      op         == DC_OP_LOAD;
      addr       == local::a;
      gap_cycles == 0;
    })
  endtask

  task body();
    `uvm_info(
      get_type_name(),
      "Starting 1B-04A: clean full-set replacement with tree PLRU",
      UVM_HIGH
    )

    // Fill all four ways using the existing lowest-invalid-way policy.
    load_word(A0);
    load_word(A1);
    load_word(A2);
    load_word(A3);

    // Shape the PLRU history so A4 must replace A1 in way 1.
    load_word(A0);
    load_word(A2);

    // Full-set clean replacement.
    load_word(A4);

    // Survivor checks: these must all hit without a FETCH.
    load_word(A0);
    load_word(A2);
    load_word(A3);

    // A1 was the selected clean victim and must be refetched.
    load_word(A1);
  endtask

endclass
