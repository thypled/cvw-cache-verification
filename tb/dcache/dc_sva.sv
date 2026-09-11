module dc_sva (dc_if vif);
  import dc_cfg_pkg::*;

  assert_cache_bus_rw_no_x:
    assert property (@(posedge vif.clk) disable iff (vif.reset)
      !$isunknown(vif.CacheBusRW)
    ) else $fatal(1, "CacheBusRW contains X/Z: %b", vif.CacheBusRW);

  assert_cache_bus_rw_onehot0:
    assert property (@(posedge vif.clk) disable iff (vif.reset)
      $onehot0(vif.CacheBusRW)
    ) else $fatal(1, "CacheBusRW is not onehot0: %b", vif.CacheBusRW);

  // SV01/1B-02 Step 1 restriction: bus writes are not supported yet.
  assert_s1a_no_bus_write:
    assert property (@(posedge vif.clk) disable iff (vif.reset)
      !vif.CacheBusRW[0]
    ) else $fatal(1, "Unexpected bus write during SV01/1B-02 Step 1: %b", vif.CacheBusRW);

  assert_bus_address_64b_aligned:
    assert property (@(posedge vif.clk) disable iff (vif.reset)
      (|vif.CacheBusRW) |->
        (vif.CacheBusAdr[OFFSET_BITS-1:0] == '0)
    ) else $fatal(1, "Unaligned bus address: %h", vif.CacheBusAdr);

endmodule
