`timescale 1ps/1ps
// Standalone interface-timing evidence. Does not instantiate the UVM driver,
// monitor/model/scoreboard and does not claim S4 acceptance.
module cmo_timing_tb;
  import cvw::*;
  import dc_cfg_pkg::*;
  logic clk = 0;
  always #5 clk = ~clk;
  cmo_timing_if vif(clk);
  cmo_timing_sva sva(vif);
  cmo_timing_responder responder(vif);
  cache #(.P(DC_P), .PA_BITS(PA_BITS), .LINELEN(LINELEN),
    .NUMSETS(NUMSETS), .OFFSETLEN(OFFSET_BITS), .SETLEN(SET_BITS),
    .NUMWAYS(NUMWAYS), .LOGBWPL(LOGBWPL),
    .WORDLEN(WORDLEN), .MUXINTERVAL(MUXINTERVAL), .READ_ONLY_CACHE(0)) dut (
    .clk, .reset(vif.reset), .Stall(vif.Stall), .FlushStage(vif.FlushStage),
    .InvalidateFlushStage(vif.InvalidateFlushStage), .CacheRW(vif.CacheRW),
    .FlushCache(vif.FlushCache), .InvalidateCache(vif.InvalidateCache),
    .CMOpM(vif.CMOpM), .NextSet(vif.NextSet), .PAdr(vif.PAdr),
    .ByteMask(vif.ByteMask), .WriteData(vif.WriteData),
    .CacheCommitted(vif.CacheCommitted), .CacheStall(vif.CacheStall),
    .ReadDataWord(vif.ReadDataWord), .CacheMiss(vif.CacheMiss),
    .CacheAccess(vif.CacheAccess), .SelHPTW(vif.SelHPTW),
    .CacheBusAck(vif.CacheBusAck), .SelBusBeat(vif.SelBusBeat),
    .BeatCount(vif.BeatCount), .FetchBuffer(vif.FetchBuffer),
    .CacheBusRW(vif.CacheBusRW), .CacheBusAdr(vif.CacheBusAdr));
  assign vif.tb_cache_en = dut.CacheEn;
  assign vif.tb_tag_read_set = dut.CacheSetTag;
  assign vif.tb_data_read_set = dut.CacheSetData;

  int case_id=0, phase_id=0, target_set=0, cycles=0;
  int cpu_req=0, cpu_done=0, compares=0, fetches=0, wbs=0, beats=0, acks=0;
  int cases_done=0, csv, cmo_cycles;
  string case_name;
  dc_addr_t expected_wb_addr, follower_addr;
  dc_line_t expected_wb_line;
  bit check_wb=0;
  dc_word_t data;
  localparam dc_addr_t B = 56'h203f00;
  localparam dc_word_t B_DATA = 64'hBEEF_6000_1234_5678;

  wire [3:0] target_valid = {dut.CacheWays[3].ValidBits[target_set],dut.CacheWays[2].ValidBits[target_set],
                           dut.CacheWays[1].ValidBits[target_set],dut.CacheWays[0].ValidBits[target_set]};
  wire [3:0] target_dirty = {dut.CacheWays[3].DirtyBits[target_set],dut.CacheWays[2].DirtyBits[target_set],
                           dut.CacheWays[1].DirtyBits[target_set],dut.CacheWays[0].DirtyBits[target_set]};
  wire [3:0] write_en = {dut.CacheWays[3].SelectedWriteWordEn,dut.CacheWays[2].SelectedWriteWordEn,
                        dut.CacheWays[1].SelectedWriteWordEn,dut.CacheWays[0].SelectedWriteWordEn};
  wire [3:0] selected_way = {dut.CacheWays[3].SelectedWay,dut.CacheWays[2].SelectedWay,
                            dut.CacheWays[1].SelectedWay,dut.CacheWays[0].SelectedWay};

  function automatic dc_addr_t address(input int s, input int tag);
    return dc_addr_t'((tag << 12) | (s << 6));
  endfunction
  function automatic dc_word_t initial_word(input dc_addr_t a);
    dc_word_t w;
    for (int b=0;b<8;b++) w[8*b+:8]=initial_byte(a+b);
    return w;
  endfunction
  function automatic dc_word_t pattern(input int s);
    return 64'hDA7A_1000_0203_0400 | dc_word_t'(s);
  endfunction
  function automatic dc_line_t modified_line(input dc_addr_t a);
    dc_line_t line;
    for (int w=0;w<8;w++) line[64*w+:64]=w==0 ? pattern(set_index(a)) : initial_word(a+8*w);
    return line;
  endfunction
  task automatic checked_load(input dc_addr_t a, input dc_word_t expected);
    cpu_req++;
    vif.cpu_load(a,data);
    cpu_done++; compares++;
    if(data !== expected) $fatal(1,"TIMING_LOAD case=%s addr=%h got=%h expected=%h",case_name,a,data,expected);
  endtask
  task automatic dirty_word(input dc_addr_t a);
    cpu_req++;
    vif.cpu_store(a,pattern(set_index(a)),'1);
    cpu_done++;
  endtask
  task automatic start_case(input int id, input string name, input int s);
    while(!responder.is_idle()) @(negedge clk);
    case_id=id; case_name=name; target_set=s; phase_id=0;
    responder.first_delay=0; responder.beat_gap=0; responder.last_delay=0;
    check_wb=0;
  endtask

  // CPU BFM uses ONLY external ready/stall plus read-qualification taps.
  // CurrState and hit/victim information are used by the observer, not to
  // choose a completion time or predict an operation's functional result.
  task automatic cbo_then_follower(input dc_op_e op, input dc_addr_t a,
      input dc_addr_t b, input dc_word_t b_expected, input int hold_cycles);
    logic [3:0] cmo;
    bit holding;
    int holds_left, before_fetch, before_wb, before_beats, before_ack;
    case(op)
      DC_OP_CBO_INVAL: cmo=4'b0001;
      DC_OP_CBO_CLEAN: cmo=4'b0010;
      DC_OP_CBO_FLUSH: cmo=4'b0100;
      DC_OP_CBO_ZERO:  cmo=4'b1000;
      default: $fatal(1,"TIMING_BAD_OP");
    endcase
    before_fetch=fetches; before_wb=wbs; before_beats=beats; before_ack=acks;
    follower_addr=b;
    @(negedge clk);
    phase_id=1;
    vif.CacheRW=0; vif.CMOpM=0; vif.PAdr=a; vif.NextSet=a[11:0];
    vif.Stall=0; vif.FlushStage=0; vif.InvalidateFlushStage=0;
    vif.FlushCache=0; vif.InvalidateCache=0; vif.SelHPTW=0;
    vif.ByteMask=0; vif.WriteData=0;
    @(vif.mon_cb);
    if(vif.mon_cb.tb_cache_en!==1 || vif.mon_cb.tb_tag_read_set!==set_index(a) ||
       vif.mon_cb.tb_data_read_set!==set_index(a)) $fatal(1,"TIMING_E_READ");
    @(negedge clk);
    phase_id=2; cpu_req++;
    vif.PAdr=a; vif.NextSet=b[11:0]; vif.CMOpM=cmo;
    vif.ByteMask=op==DC_OP_CBO_ZERO ? '1 : '0;
    vif.tb_op=op; vif.tb_op_begin_toggle=~vif.tb_op_begin_toggle;
    $display("CMO_BEGIN id=%0d name=%s t=%0t op=%b addr=%h follower=%h",case_id,case_name,$time,cmo,a,b);
    cmo_cycles=0; holds_left=hold_cycles; holding=0;
    forever begin
      @(vif.mon_cb);
      cmo_cycles++;
      if(cmo_cycles>64) $fatal(1,"TIMING_CMO_TIMEOUT");
      if(holding) begin
        if(dut.cachefsm.CurrState!==4) $fatal(1,"TIMING_HOLD_NOT_ADDRESS_SETUP");
        holds_left--;
      end
      if(vif.mon_cb.CacheStall===0 && vif.mon_cb.Stall===0) begin
        if(vif.mon_cb.tb_cache_en!==1 || vif.mon_cb.tb_tag_read_set!==set_index(b) ||
           vif.mon_cb.tb_data_read_set!==set_index(b)) $fatal(1,"TIMING_FOLLOWER_READ");
        $display("CMO_READY id=%0d t=%0t sampled_posedges=%0d state=%0d committed=%b tagset=%0d dataset=%0d",case_id,$time,cmo_cycles,dut.cachefsm.CurrState,vif.mon_cb.CacheCommitted,vif.mon_cb.tb_tag_read_set,vif.mon_cb.tb_data_read_set);
        break;
      end
      @(negedge clk);
      if(holding && holds_left==0) begin vif.Stall=0; holding=0; phase_id=2; end
      else if(!holding && holds_left>0 && vif.CacheStall===0) begin vif.Stall=1; holding=1; phase_id=3; end
    end
    @(negedge clk);
    cpu_done++; vif.tb_op_done_data=0; vif.tb_op_done_toggle=~vif.tb_op_done_toggle;
    vif.CMOpM=0; vif.ByteMask=0; vif.WriteData=0;
    // The actual follower starts in this SAME negedge. No E-setup bubble.
    phase_id=4; cpu_req++;
    vif.PAdr=b; vif.CacheRW=2'b10; vif.NextSet=b[11:0];
    vif.tb_op=DC_OP_LOAD; vif.tb_op_begin_toggle=~vif.tb_op_begin_toggle;
    @(vif.mon_cb);
    if(vif.mon_cb.CacheStall!==0 || vif.mon_cb.Stall!==0 || vif.mon_cb.ReadDataWord!==b_expected)
      $fatal(1,"TIMING_ADJACENT_LOAD case=%s ready=%b data=%h expected=%h",case_name,vif.mon_cb.CacheStall,vif.mon_cb.ReadDataWord,b_expected);
    data=vif.mon_cb.ReadDataWord; compares++;
    @(negedge clk);
    cpu_done++; vif.tb_op_done_data=data; vif.tb_op_done_toggle=~vif.tb_op_done_toggle;
    vif.CacheRW=0; vif.PAdr=0; vif.NextSet=0; phase_id=5;
    $display("CMO_RESULT id=%0d name=%s cycles=%0d fetch=%0d wb=%0d beats=%0d ack=%0d follower_bubble=0",case_id,case_name,cmo_cycles,fetches-before_fetch,wbs-before_wb,beats-before_beats,acks-before_ack);
    if(fetches!=before_fetch || wbs-before_wb!=(check_wb ? 1 : 0) ||
       beats-before_beats!=(check_wb ? 8 : 0) || acks-before_ack!=(check_wb ? 1 : 0)) $fatal(1,"TIMING_CBO_BUS_COUNTS");
    check_wb=0; cases_done++;
  endtask

  task automatic basic(input int id,input string name,input int s,input dc_op_e op,
      input int mode,input int offset,input int holds,input bit delayed);
    dc_addr_t a;
    int before_fetch;
    a=address(s,1); start_case(id,name,s);
    if(mode!=0) checked_load(a,initial_word(a));
    if(mode==2) dirty_word(a);
    if(delayed) begin responder.first_delay=2; responder.beat_gap=1; responder.last_delay=2; end
    check_wb=(op==DC_OP_CBO_CLEAN || op==DC_OP_CBO_FLUSH) && mode==2;
    expected_wb_addr=a; expected_wb_line=modified_line(a);
    cbo_then_follower(op,a+offset,B,B_DATA,holds);
    before_fetch=fetches;
    if(op==DC_OP_CBO_ZERO) begin
      for(int w=0;w<8;w++) checked_load(a+8*w,0);
      if(fetches!=before_fetch) $fatal(1,"TIMING_ZERO_FETCH");
    end else begin
      checked_load(a,(op!=DC_OP_CBO_INVAL && mode==2) ? pattern(s) : initial_word(a));
      if(fetches-before_fetch!=((op==DC_OP_CBO_CLEAN && mode!=0) ? 0 : 1)) $fatal(1,"TIMING_POST_FETCH");
    end
  endtask

  task automatic full_zero(input int id,input string name,input int s,input bit victim_dirty,input bit target_hit,input bit delayed);
    dc_addr_t a,follow;
    dc_word_t expected;
    start_case(id,name,s);
    for(int tag=1;tag<=4;tag++) checked_load(address(s,tag),initial_word(address(s,tag)));
    if(victim_dirty) dirty_word(address(s,1));
    // Independent known 4-way PLRU history 0,1,2,3 leaves way0 as victim.
    for(int tag=1;tag<=4;tag++) checked_load(address(s,tag),tag==1 && victim_dirty ? pattern(s) : initial_word(address(s,tag)));
    a=address(s,target_hit ? 4 : 5);
    follow=target_hit ? address(s,1) : B;
    expected=target_hit ? (victim_dirty ? pattern(s) : initial_word(follow)) : B_DATA;
    if(delayed) begin responder.first_delay=2; responder.beat_gap=1; responder.last_delay=2; end
    check_wb=victim_dirty && !target_hit;
    expected_wb_addr=address(s,1); expected_wb_line=modified_line(expected_wb_addr);
    cbo_then_follower(DC_OP_CBO_ZERO,a+63,follow,expected,0);
    for(int w=0;w<8;w++) checked_load(a+8*w,0);
    if(target_hit) checked_load(address(s,1),pattern(s));
  endtask

  task automatic other_dirty(input int id,input string name,input int s,input dc_op_e op,input bit target_hit);
    dc_addr_t a,other;
    int before_fetch;
    a=address(s,1); other=address(s,2);
    start_case(id,name,s);
    if(target_hit) checked_load(a,initial_word(a));
    checked_load(other,initial_word(other)); dirty_word(other);
    // Observe the exact current RTL's aggregate HitLineDirty path. This is
    // NOT a universal ISA requirement or an S4 acceptance count allowance.
    check_wb=target_hit && (op==DC_OP_CBO_CLEAN || op==DC_OP_CBO_FLUSH);
    expected_wb_addr=a;
    for(int w=0;w<8;w++) expected_wb_line[64*w+:64]=initial_word(a+8*w);
    cbo_then_follower(op,a+27,B,B_DATA,0);
    checked_load(other,pattern(s));
    before_fetch=fetches; checked_load(a,initial_word(a));
    if(fetches-before_fetch!=((target_hit && op==DC_OP_CBO_CLEAN) ? 0 : 1)) $fatal(1,"TIMING_OTHER_DIRTY_POST");
  endtask

  // Read-only evidence: PRE observes the controls sampled by this edge;
  // POST observes state/array changes after NBA, at t+1 ps.
  always @(posedge clk) begin
    cycles++;
    if(!vif.reset && phase_id!=0) begin
      $fdisplay(csv,"%0t,PRE,%0d,%0d,%0d,%0d,%h,%h,%h,%b,%b,%b,%b,%b,%b,%h,%0d,%b,%b,%b,%b,%b,%b,%b,%b,%b,%b,%0d,%0d,%b,%b",
        $time,cycles,case_id,phase_id,dut.cachefsm.CurrState,vif.CMOpM,vif.PAdr,vif.NextSet,
        vif.CacheStall,vif.Stall,vif.CacheCommitted,dut.Hit,dut.HitLineDirty,dut.LineDirty,
        vif.CacheBusAdr,vif.BeatCount,vif.CacheBusRW,vif.CacheBusAck,vif.tb_bus_beat_valid,
        dut.ClearValid,dut.ClearDirty,dut.SetValid,dut.SetDirty,dut.CacheEn,selected_way,write_en,
        dut.CacheSetTag,dut.CacheSetData,target_valid,target_dirty);
      #1;
      $fdisplay(csv,"%0t,POST,%0d,%0d,%0d,%0d,%h,%h,%h,%b,%b,%b,%b,%b,%b,%h,%0d,%b,%b,%b,%b,%b,%b,%b,%b,%b,%b,%0d,%0d,%b,%b",
        $time,cycles,case_id,phase_id,dut.cachefsm.CurrState,vif.CMOpM,vif.PAdr,vif.NextSet,
        vif.CacheStall,vif.Stall,vif.CacheCommitted,dut.Hit,dut.HitLineDirty,dut.LineDirty,
        vif.CacheBusAdr,vif.BeatCount,vif.CacheBusRW,vif.CacheBusAck,vif.tb_bus_beat_valid,
        dut.ClearValid,dut.ClearDirty,dut.SetValid,dut.SetDirty,dut.CacheEn,selected_way,write_en,
        dut.CacheSetTag,dut.CacheSetData,target_valid,target_dirty);
    end
  end
  always @(negedge clk) begin
    #1;
    if(!vif.reset) begin
      if(responder.state==responder.BUS_SERVICE_BEAT && responder.responder_beat==0) begin
        if(responder.is_writeback) begin
          wbs++;
          if(check_wb && responder.latched_bus_addr!==expected_wb_addr) $fatal(1,"TIMING_WB_ADDR");
        end else fetches++;
      end
      if(vif.tb_bus_beat_valid) begin
        beats++;
        if(check_wb && vif.tb_bus_beat_data!==expected_wb_line[64*vif.tb_bus_beat_index+:64]) $fatal(1,"TIMING_WB_DATA beat=%0d",vif.tb_bus_beat_index);
      end
      if(vif.CacheBusAck) acks++;
    end
  end
  initial begin
    csv=$fopen("cycles.csv","w");
    $fdisplay(csv,"time_ps,sample,cycle,case_id,phase_id,state,cmo,padr,nextset,cache_stall,stall,committed,hit,hit_line_dirty,line_dirty,bus_addr,beat,bus_rw,ack,beat_valid,clear_valid,clear_dirty,set_valid,set_dirty,cache_en,selected_way,write_en,tag_set,data_set,target_valid,target_dirty");
    $dumpfile("cmo_timing.vcd"); $dumpvars(0,cmo_timing_tb);
    vif.init_signals(); vif.reset_the_dut();
    checked_load(B,initial_word(B));
    cpu_req++; vif.cpu_store(B,B_DATA,'1); cpu_done++;
    basic(1,"INVAL_MISS",1,DC_OP_CBO_INVAL,0,0,0,0);
    basic(2,"INVAL_CLEAN",2,DC_OP_CBO_INVAL,1,27,0,0);
    basic(3,"INVAL_DIRTY",3,DC_OP_CBO_INVAL,2,63,0,0);
    basic(4,"CLEAN_MISS",4,DC_OP_CBO_CLEAN,0,27,0,0);
    basic(5,"CLEAN_CLEAN",5,DC_OP_CBO_CLEAN,1,0,0,0);
    basic(6,"CLEAN_DIRTY",6,DC_OP_CBO_CLEAN,2,27,0,0);
    basic(7,"FLUSH_MISS",7,DC_OP_CBO_FLUSH,0,63,0,0);
    basic(8,"FLUSH_CLEAN",8,DC_OP_CBO_FLUSH,1,27,0,0);
    basic(9,"FLUSH_DIRTY",9,DC_OP_CBO_FLUSH,2,63,0,0);
    basic(10,"ZERO_MISS_INVALID",10,DC_OP_CBO_ZERO,0,27,0,0);
    basic(11,"ZERO_HIT_CLEAN",11,DC_OP_CBO_ZERO,1,63,0,0);
    basic(12,"ZERO_HIT_DIRTY",12,DC_OP_CBO_ZERO,2,0,0,0);
    full_zero(13,"ZERO_MISS_CLEAN_FULL",13,0,0,0);
    full_zero(14,"ZERO_MISS_DIRTY_FULL",14,1,0,0);
    full_zero(15,"ZERO_HIT_OTHER_DIRTY_SAME_SET_FOLLOWER",15,1,1,0);
    basic(16,"CLEAN_DIRTY_DELAY_212",16,DC_OP_CBO_CLEAN,2,63,0,1);
    basic(17,"FLUSH_DIRTY_DELAY_212",17,DC_OP_CBO_FLUSH,2,27,0,1);
    full_zero(18,"ZERO_MISS_DIRTY_DELAY_212",18,1,0,1);
    basic(19,"INVAL_HOLD_1",19,DC_OP_CBO_INVAL,1,27,1,0);
    basic(20,"ZERO_HOLD_3",20,DC_OP_CBO_ZERO,1,63,3,0);
    basic(21,"CLEAN_DIRTY_DELAY_HOLD_3",21,DC_OP_CBO_CLEAN,2,0,3,1);
    other_dirty(22,"INVAL_MISS_OTHER_DIRTY",22,DC_OP_CBO_INVAL,0);
    other_dirty(23,"CLEAN_MISS_OTHER_DIRTY",23,DC_OP_CBO_CLEAN,0);
    other_dirty(24,"FLUSH_MISS_OTHER_DIRTY",24,DC_OP_CBO_FLUSH,0);
    other_dirty(25,"CLEAN_CLEAN_TARGET_OTHER_DIRTY",25,DC_OP_CBO_CLEAN,1);
    other_dirty(26,"FLUSH_CLEAN_TARGET_OTHER_DIRTY",26,DC_OP_CBO_FLUSH,1);
    phase_id=0;
    repeat(4) @(negedge clk);
    if(cases_done!=26 || cpu_req!=cpu_done || !responder.is_idle()) $fatal(1,"TIMING_DRAIN");
    $display("DC_SUMMARY cpu_req=%0d cpu_done=%0d compares=%0d fetch=%0d wb=%0d beats=%0d ack=%0d pending=0 cmo_cases=%0d",cpu_req,cpu_done,compares,fetches,wbs,beats,acks,cases_done);
    $display("CMO_TIMING_COMPLETE UVM=N/A S4_ACCEPTANCE=0");
    $fclose(csv); $finish;
  end
  initial begin #100000; $fatal(1,"TIMING_GLOBAL_TIMEOUT"); end
endmodule
