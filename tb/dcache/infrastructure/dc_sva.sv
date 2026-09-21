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

  // 04B permits 2'b01 for dirty-line writeback; onehot0 rejects other encodings.

  assert_bus_address_64b_aligned:
    assert property (@(posedge vif.clk) disable iff (vif.reset)
      (|vif.CacheBusRW) |->
        (vif.CacheBusAdr[OFFSET_BITS-1:0] == '0)
    ) else $fatal(1, "Unaligned bus address: %h", vif.CacheBusAdr);

  assert_bus_request_stable_until_ack:
    assert property (@(posedge vif.clk) disable iff (vif.reset)
      ((|vif.CacheBusRW) && (!vif.CacheBusAck))
      |=>
      (vif.CacheBusAck ||
      ($stable(vif.CacheBusAdr) && $stable(vif.CacheBusRW)))
    )
    else $fatal(1, "Bus request changed before ACK");

  // CPU completion permits the BFM to withdraw the request on the preceding negedge.
  assert_cpu_fields_held_while_stalled:
    assert property (@(posedge vif.clk) disable iff (vif.reset)
      ((|vif.CacheRW) && vif.CacheStall)
      |=>
      ((vif.tb_op_done_toggle != $past(vif.tb_op_done_toggle)) ||
       $stable({vif.CacheRW, vif.PAdr, vif.ByteMask, vif.WriteData}))
    ) else $fatal(1, "CPU request fields changed before completion");

  // Bound applies to the documented finite delay profiles, per bus transaction.
  assert_bus_eventually_ack:
    assert property (@(posedge vif.clk) disable iff (vif.reset)
      ((|vif.CacheBusRW) && !vif.CacheBusAck)
      |-> ##[1:LOAD_TIMEOUT_CYCLES] vif.CacheBusAck
    ) else $fatal(1, "Bus transaction exceeded finite service budget");

  assert_wb_beat_known:
  assert property (@(posedge vif.clk) disable iff (vif.reset)
    vif.tb_bus_beat_valid
    |->
    (!$isunknown(vif.tb_bus_beat_index) &&
     !$isunknown(vif.tb_bus_beat_data) &&
     (vif.tb_bus_beat_index <= LAST_BEAT))
  )
  else $fatal(
    1,
    "Writeback beat contains X/Z or invalid index"
  );

  assert_ack_with_beat_only_on_last:
  assert property (@(posedge vif.clk) disable iff (vif.reset)
    (vif.tb_bus_beat_valid && vif.CacheBusAck)
    |->
    (vif.tb_bus_beat_index == LAST_BEAT)
  )
  else $fatal(
    1,
    "ACK coincided with a non-final writeback beat"
  );

  assert_ack_is_one_cycle:
  assert property (@(posedge vif.clk) disable iff (vif.reset)
    vif.CacheBusAck
    |=>
    !vif.CacheBusAck
  )
  else $fatal(
    1,
    "CacheBusAck remained asserted for multiple cycles"
  );

  assert_bus_address_known_and_aligned:
  assert property (@(posedge vif.clk) disable iff (vif.reset)
    ((|vif.CacheBusRW) ||
     vif.CacheBusAck ||
     vif.tb_bus_beat_valid)
    |->
    (!$isunknown(vif.CacheBusAdr) &&
     (vif.CacheBusAdr[OFFSET_BITS-1:0] == '0))
  )
  else $fatal(
    1,
    "Bus address is X/Z or unaligned during active bus activity"
  );

  // Antecedent coverage records exercised checks without adding SCB semantics.
  cover_bus_request:
    cover property (@(posedge vif.clk) disable iff (vif.reset)
      (|vif.CacheBusRW) && !vif.CacheBusAck);
  cover_cpu_stall:
    cover property (@(posedge vif.clk) disable iff (vif.reset)
      (|vif.CacheRW) && vif.CacheStall);
  cover_wb_service:
    cover property (@(posedge vif.clk) disable iff (vif.reset)
      vif.tb_bus_beat_valid);
  cover_ack_with_wb_beat:
    cover property (@(posedge vif.clk) disable iff (vif.reset)
      vif.tb_bus_beat_valid && vif.CacheBusAck);
  cover_bus_ack:
    cover property (@(posedge vif.clk) disable iff (vif.reset)
      vif.CacheBusAck);

endmodule
