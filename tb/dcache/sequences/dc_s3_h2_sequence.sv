class dc_s3_h2_sequence extends dc_base_sequence;
  `uvm_object_utils(dc_s3_h2_sequence)
  string case_id;
  int s=1, t=2, holds=3;
  bit same_set=0, distinguish=0;
  function new(string name="dc_s3_h2_sequence"); super.new(name); endfunction
  function dc_addr_t a(int set_idx, int way);
    return dc_addr_t'(((way+1)<<12) | (set_idx<<6));
  endfunction
  task send_op(dc_op_e op,dc_addr_t adr,bit pipe_mode=0,bit preview=0,
               dc_addr_t next_addr='0,int stall_cycles=0,dc_word_t data='0);
    req=dc_item::type_id::create("req");
    start_item(req);
    req.op=op; req.addr=adr; req.wdata=data; req.mask='1; req.gap_cycles=0;
    req.pipelined=pipe_mode; req.e_preview_valid=preview;
    req.e_preview_addr=next_addr; req.stall_cycles=stall_cycles;
    finish_item(req);
  endtask
  task load_way(int set_idx,int way); send_op(DC_OP_LOAD,a(set_idx,way)); endtask
  task body();
    if (!$value$plusargs("DC_S3_CASE=%s",case_id)) case_id="H2_DIFF_3";
    case (case_id)
      "H2_CONTROL": holds=0;
      "H2_SAME": same_set=1;
      "H2_DIFF_1": holds=1;
      "H2_DIFF_3": holds=3;
      "H2_SWAP": begin s=2; t=1; end
      "PLRU_DISTINGUISH": distinguish=1;
      default: `uvm_fatal("DC_S3_CASE","Unknown H2/PLRU case")
    endcase
    `uvm_info("DC_S3_CASE",case_id,UVM_LOW)
    if (distinguish) begin
      // With all ways dirty, the 0,1,2,3,0 history makes tree-PLRU evict
      // way2 (true LRU would evict way1). The SCB predicts independently.
      for (int w=0;w<4;w++) load_way(s,w);
      for (int w=0;w<4;w++) send_op(DC_OP_STORE,a(s,w),0,0,'0,0,64'hB000+w);
      for (int w=0;w<4;w++) load_way(s,w);
      load_way(s,0);
      send_op(DC_OP_LOAD,a(s,4));
      load_way(s,2); // refetch dirty victim and compare its written data.
    end else begin
      for (int set_idx=1;set_idx<=2;set_idx++)
        for (int w=0;w<4;w++) load_way(set_idx,w);
      for (int set_idx=1;set_idx<=2;set_idx++)
        for (int w=0;w<4;w++)
          send_op(DC_OP_STORE,a(set_idx,w),0,0,'0,0,64'hA000+(set_idx<<8)+w);
      for (int w=0;w<4;w++) load_way(s,w);
      load_way(s,0); // S=110
      for (int w=0;w<4;w++) load_way(t,w);
      load_way(t,1); // T=100
      // Actual preview follower is always executed, including same-set control.
      send_op(DC_OP_LOAD,a(s,3),1,1,a(same_set?s:t,2),holds);
      send_op(DC_OP_LOAD,a(same_set?s:t,2),1);
      send_op(DC_OP_LOAD,a(s,4)); // S victim way1; read line checks follow.
      send_op(DC_OP_LOAD,a(t,4)); // T victim accounts for its real follower.
      load_way(s,1);
      load_way(t,same_set?2:0);
    end
  endtask
endclass
