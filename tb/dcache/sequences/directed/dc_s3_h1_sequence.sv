// S3 H1: clean-to-dirty forwarding with a real E/M preview window.
//
// One run selects one of H1_EQ_w0..w3 or H1_NEQ_w0..w3 through
// +DC_S3_CASE.  The sequence deliberately uses only stimulus fields for its
// expected behavior; victim choice and writeback data remain in dc_model/SCB.
class dc_s3_h1_sequence extends dc_base_sequence;
  `uvm_object_utils(dc_s3_h1_sequence)

  // S is set 1: 0x1040, 0x2040, 0x3040, 0x4040 map to ways 0..3.
  // T is set 2: 0x1080..0x4080 fill ways 0..3 as clean known lines for the
  // different-set window.  Filling all four also makes every T DirtyBits
  // source known when the target way is selected.
  localparam dc_addr_t S0       = 56'h0000_0000_0000_1040;
  localparam dc_addr_t S1       = 56'h0000_0000_0000_2040;
  localparam dc_addr_t S2       = 56'h0000_0000_0000_3040;
  localparam dc_addr_t S3       = 56'h0000_0000_0000_4040;
  localparam dc_addr_t T0       = 56'h0000_0000_0000_1080;
  localparam dc_addr_t T1       = 56'h0000_0000_0000_2080;
  localparam dc_addr_t T2       = 56'h0000_0000_0000_3080;
  localparam dc_addr_t T3       = 56'h0000_0000_0000_4080;
  localparam dc_addr_t S_NEW    = 56'h0000_0000_0000_5040;
  localparam dc_addr_t S_LINES[4] = '{S0, S1, S2, S3};
  localparam dc_addr_t T_LINES[4] = '{T0, T1, T2, T3};

  string case_name;
  bit same_set;
  int unsigned target_way;

  function new(string name = "dc_s3_h1_sequence");
    super.new(name);
  endfunction

  task automatic load_word(input dc_addr_t a);
    req = dc_item::type_id::create("req");
    start_item(req);
    req.op = DC_OP_LOAD;
    req.addr = a;
    req.wdata = '0;
    req.mask = '0;
    req.gap_cycles = 0;
    req.pipelined = 1'b0;
    req.e_preview_valid = 1'b0;
    req.e_preview_addr = '0;
    req.stall_cycles = 0;
    finish_item(req);
  endtask

  task automatic send_pipeline(
      input dc_op_e op_i,
      input dc_addr_t a,
      input bit preview_valid_i,
      input dc_addr_t preview_addr_i,
      input dc_word_t data_i = '0,
      input dc_mask_t mask_i = '0
  );
    req = dc_item::type_id::create("req");
    start_item(req);
    req.op = op_i;
    req.addr = a;
    req.wdata = data_i;
    req.mask = mask_i;
    req.gap_cycles = 0;
    req.pipelined = 1'b1;
    req.e_preview_valid = preview_valid_i;
    req.e_preview_addr = preview_addr_i;
    req.stall_cycles = 0;
    finish_item(req);
  endtask

  task automatic parse_case();
    int parsed_way;

    case_name = "H1_EQ_w0";
    void'($value$plusargs("DC_S3_CASE=%s", case_name));
    same_set = 1'b0;
    parsed_way = -1;

    if (case_name == "H1_EQ_w0") begin same_set = 1'b1; parsed_way = 0; end
    else if (case_name == "H1_EQ_w1") begin same_set = 1'b1; parsed_way = 1; end
    else if (case_name == "H1_EQ_w2") begin same_set = 1'b1; parsed_way = 2; end
    else if (case_name == "H1_EQ_w3") begin same_set = 1'b1; parsed_way = 3; end
    else if (case_name == "H1_NEQ_w0") begin parsed_way = 0; end
    else if (case_name == "H1_NEQ_w1") begin parsed_way = 1; end
    else if (case_name == "H1_NEQ_w2") begin parsed_way = 2; end
    else if (case_name == "H1_NEQ_w3") begin parsed_way = 3; end
    else begin
      `uvm_fatal("DC_S3_CASE", $sformatf(
        "Unknown DC_S3_CASE=%s; use H1_EQ_w0..w3 or H1_NEQ_w0..w3",
        case_name))
    end
    target_way = parsed_way;
  endtask

  task body();
    dc_addr_t target_addr;
    dc_addr_t follower_addr;
    dc_addr_t sibling_addr;
    dc_addr_t other_half_addr;
    dc_word_t store_data;
    dc_mask_t store_mask;

    parse_case();
    target_addr = S_LINES[target_way];
    sibling_addr = S_LINES[target_way ^ 1];
    other_half_addr = S_LINES[(target_way < 2) ? 2 : 0];

    // The STORE writes word 3, using a nontrivial mask.  Each way gets a
    // distinct payload so the final WB line and refetch compare are useful.
    store_data = 64'hA100_0000_0000_00A0 + target_way;
    store_mask = 8'h5A ^ (8'h03 << target_way);
    if (same_set)
      follower_addr = target_addr + 56'h18;
    else
      follower_addr = T_LINES[target_way] + 56'h08;

    `uvm_info("DC_S3_CASE", $sformatf(
      {"%s target_way=%0d target=%h follower=%h sibling=%h other=%h ",
       "store_mask=%02h pipe_plan=2 adjacent=0 setup=2 held=0"},
      case_name, target_way, target_addr, follower_addr, sibling_addr,
      other_half_addr, store_mask), UVM_LOW)

    // Fill S and T ways in invalid-first order.  These eight LOADs are
    // intentionally ordinary requests: they establish
    // the mapping and independent model state without an E preview.
    load_word(S0);
    load_word(S1);
    load_word(S2);
    load_word(S3);
    load_word(T0);
    load_word(T1);
    load_word(T2);
    load_word(T3);

    // H1 trigger: STORE hit on the selected S way.  The E preview is a real
    // next request: same-set for EQ, T-set for NEQ.  The driver inserts the
    // required STORE->LOAD setup bubble when that follower is consumed.
    send_pipeline(DC_OP_STORE, target_addr + 56'h18,
                  1'b1, follower_addr, store_data, store_mask);
    send_pipeline(DC_OP_LOAD, follower_addr, 1'b0, '0);

    // With fill history, touch(target), sibling=target^1, and the other half
    // of the tree make target the independent PLRU victim.  The actual victim
    // is checked by the model/SCB, never read from the DUT by this sequence.
    load_word(sibling_addr);
    load_word(other_half_addr);

    // Full S miss must write back the dirty target, then install S_NEW.  The
    // refetch below proves the masked STORE survived the eviction.
    load_word(S_NEW);
    load_word(target_addr + 56'h18);
  endtask

endclass
