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
