`timescale 1ps/1ps

module dc_top;
  import cvw::*;
  import dc_cfg_pkg::*;
  import uvm_pkg::*;

  logic clk;
  dc_if vif(clk);
  dc_sva sva(vif);

  cache #(
    .P(DC_P),
    .PA_BITS(PA_BITS),
    .LINELEN(LINELEN),
    .NUMSETS(NUMSETS),
    .OFFSETLEN(OFFSET_BITS),
    .SETLEN(SET_BITS),
    .NUMWAYS(NUMWAYS),
    .LOGBWPL(LOGBWPL),
    .WORDLEN(WORDLEN),
    .MUXINTERVAL(MUXINTERVAL),
    .READ_ONLY_CACHE(READ_ONLY_CACHE)
  ) dut (
    .clk(clk),
    .reset(vif.reset),
    .Stall(vif.Stall),
    .FlushStage(vif.FlushStage),
    .InvalidateFlushStage(vif.InvalidateFlushStage),
    .CacheRW(vif.CacheRW),
    .FlushCache(vif.FlushCache),
    .InvalidateCache(vif.InvalidateCache),
    .CMOpM(vif.CMOpM),
    .NextSet(vif.NextSet),
    .PAdr(vif.PAdr),
    .ByteMask(vif.ByteMask),
    .WriteData(vif.WriteData),
    .CacheCommitted(vif.CacheCommitted),
    .CacheStall(vif.CacheStall),
    .ReadDataWord(vif.ReadDataWord),
    .CacheMiss(vif.CacheMiss),
    .CacheAccess(vif.CacheAccess),
    .SelHPTW(vif.SelHPTW),
    .CacheBusAck(vif.CacheBusAck),
    .SelBusBeat(vif.SelBusBeat),
    .BeatCount(vif.BeatCount),
    .FetchBuffer(vif.FetchBuffer),
    .CacheBusRW(vif.CacheBusRW),
    .CacheBusAdr(vif.CacheBusAdr)
  );

  assign vif.tb_cache_en = dut.CacheEn;
  assign vif.tb_tag_read_set = dut.CacheSetTag;
  assign vif.tb_data_read_set = dut.CacheSetData;

  // Optional evidence taps; these are observations, never DUT drives.
  wire [2:0] history_s = dut.vict.cacheLRU.LRUMemory[1];
  wire [2:0] history_t = dut.vict.cacheLRU.LRUMemory[2];
  wire [2:0] history_curr = dut.vict.cacheLRU.CurrLRU;
  wire [2:0] history_next = dut.vict.cacheLRU.NextLRU;
  wire [3:0] dirty_read = {dut.CacheWays[3].Dirty,dut.CacheWays[2].Dirty,
                         dut.CacheWays[1].Dirty,dut.CacheWays[0].Dirty};
  wire [3:0] dirty_s = {dut.CacheWays[3].DirtyBits[1],dut.CacheWays[2].DirtyBits[1],
                      dut.CacheWays[1].DirtyBits[1],dut.CacheWays[0].DirtyBits[1]};
  bit history_trace, previous_stall;
  initial begin
    history_trace=$test$plusargs("DC_HISTORY_TRACE");
    previous_stall=0;
    if ($test$plusargs("DC_WAVE")) begin
      $dumpfile("dc_history.vcd");
      $dumpvars(0,dc_top);
    end
  end
  always @(posedge clk) begin
    if (history_trace && !vif.reset) begin
      if (vif.Stall && vif.CacheRW==2'b10 && dut.Hit)
        $display("DC_H2_HOLD t=%0t Mset=%0d Eset=%0d curr=%b stored=%b hit=%b",
          $time,vif.PAdr[11:6],vif.NextSet[11:6],history_curr,
          dut.vict.cacheLRU.LRUMemory[vif.PAdr[11:6]],dut.HitWay);
      if (previous_stall && !vif.Stall && dut.CacheEn && dut.LRUWriteEn) begin
        $display("DC_H2_RELEASE t=%0t set=%0d hit=%b old=%b curr=%b next=%b",
          $time,vif.PAdr[11:6],dut.HitWay,
          dut.vict.cacheLRU.LRUMemory[vif.PAdr[11:6]],history_curr,history_next);
        #1;
        $display("DC_H2_POST t=%0t S=%b T=%b",$time,history_s,history_t);
      end
    end
    previous_stall=vif.Stall;
  end

  initial begin
    clk = 1'b0;
    forever #5 clk = ~clk;
  end

  initial begin
    string test_name;

    uvm_config_db #(virtual dc_if)::set(null, "*", "vif", vif);

    if (!$value$plusargs("UVM_TESTNAME=%s", test_name))
      test_name = "dc_test";

    run_test(test_name);
  end

endmodule
