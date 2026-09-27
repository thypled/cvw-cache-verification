// Scheduling-only sanity; no H1/H2 recipe, bind checker or RTL mutation.
class dc_pipeline_sanity_sequence extends dc_base_sequence;
  `uvm_object_utils(dc_pipeline_sanity_sequence)
  localparam dc_addr_t A = 56'h10C0; // set 3
  localparam dc_addr_t B = 56'h21C0; // set 7
  localparam dc_addr_t C = 56'h3280; // cold set 10

  function new(string name = "dc_pipeline_sanity_sequence");
    super.new(name);
  endfunction

  task send_op(dc_op_e op, dc_addr_t addr, bit pipe_mode = 0,
               bit preview = 0, dc_addr_t next_addr = '0,
               int holds = 0, dc_word_t data = '0, dc_mask_t mask = '1,
               int unsigned gap = 0);
    req = dc_item::type_id::create("req");
    start_item(req);
    req.op = op;
    req.addr = addr;
    req.wdata = data;
    req.mask = mask;
    req.gap_cycles = gap;
    req.pipelined = pipe_mode;
    req.e_preview_valid = preview;
    req.e_preview_addr = next_addr;
    req.stall_cycles = holds;
    finish_item(req);
  endtask

  task body();
    virtual dc_if vif;
    if (!uvm_config_db #(virtual dc_if)::get(m_sequencer, "", "vif", vif))
      `uvm_fatal("DC_PIPE_SANITY", "Missing interface for delayed follower")
    // Prepare known hits and distinguishable data using the unchanged BFM.
    send_op(DC_OP_LOAD, A);
    send_op(DC_OP_LOAD, B);
    send_op(DC_OP_STORE, A, 0, 0, '0, 0, 64'h123456789ABCDEF0);
    send_op(DC_OP_STORE, B, 0, 0, '0, 0, 64'hFEDCBA9876543210);

    // Three LOADs on alternating sets: old data must survive the next read.
    send_op(DC_OP_LOAD, A, 1, 1, B);
    send_op(DC_OP_LOAD, B, 1, 1, A);
    send_op(DC_OP_LOAD, A, 1);

    // Same-set then different-set STORE handoffs, with independent masks.
    send_op(DC_OP_STORE, A+8, 1, 1, A+16, 0, 64'h1122334455667788, 8'h0F);
    send_op(DC_OP_STORE, A+16, 1, 1, B+24, 0, 64'h8877665544332211, 8'hF0);
    send_op(DC_OP_STORE, B+24, 1, 1, A+8, 0, 64'hA1B2C3D4E5F60718, 8'hFF);
    // STORE -> LOAD must insert the structural bubble even with a preview.
    send_op(DC_OP_LOAD, A+8, 1, 1, B+24);
    send_op(DC_OP_LOAD, B+24, 1);

    // Finite holds release before retirement; no duplicate request/done.
    send_op(DC_OP_LOAD, A, 1, 1, B, 1);
    send_op(DC_OP_LOAD, B, 1, 1, A, 3);
    send_op(DC_OP_LOAD, A, 1);

    // Cold miss may retain E through refill, but only a real final array read
    // authorizes promotion. The existing responder owns every bus delay.
    send_op(DC_OP_LOAD, C, 1, 1, A);
    send_op(DC_OP_LOAD, A, 1);

    // The sequencer can arrive late; M must already be withdrawn and the
    // promised address is checked, then prepared again before promotion.
    send_op(DC_OP_LOAD, A, 1, 1, B);
    repeat (2) @(negedge vif.clk);
    send_op(DC_OP_LOAD, B, 1);
    send_op(DC_OP_LOAD, A, 1, 0, '0, 0, '0, '1, 2);
  endtask
endclass
