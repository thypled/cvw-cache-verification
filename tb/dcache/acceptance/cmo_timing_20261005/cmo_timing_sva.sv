`timescale 1ps/1ps
module cmo_timing_sva (cmo_timing_if vif);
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

  assert_bus_request_stable_until_ack:
    assert property (@(posedge vif.clk) disable iff (vif.reset)
      ((|vif.CacheBusRW) && (!vif.CacheBusAck))
      |=>
      (vif.CacheBusAck ||
      ($stable(vif.CacheBusAdr) && $stable(vif.CacheBusRW)))
    )
    else $fatal(1, "Bus request changed before ACK");

  // BFM contract: completion permits request withdrawal on the preceding negedge.
  assert_cpu_fields_held_while_stalled:
    assert property (@(posedge vif.clk) disable iff (vif.reset)
      ((|vif.CacheRW) && (vif.CacheStall || vif.Stall))
      |=>
      ((vif.tb_op_done_toggle != $past(vif.tb_op_done_toggle)) ||
       $stable({vif.CacheRW, vif.PAdr, vif.ByteMask, vif.WriteData}))
    ) else $fatal(1, "CPU request fields changed before completion");

  // Responder contract: bound applies to the documented finite delay profiles.
  assert_bus_eventually_ack:
    assert property (@(posedge vif.clk) disable iff (vif.reset)
      ((|vif.CacheBusRW) && !vif.CacheBusAck)
      |-> ##[1:LOAD_TIMEOUT_CYCLES] vif.CacheBusAck
    ) else $fatal(1, "Bus transaction exceeded finite service budget");

  assert_wb_beat_known:
  assert property (@(posedge vif.clk) disable iff (vif.reset)
    vif.tb_bus_beat_valid
    |->
    // In this fixed 8-beat configuration, every known 3-bit index is in range.
    (!$isunknown(vif.tb_bus_beat_index) &&
     !$isunknown(vif.tb_bus_beat_data))
  )
  else $fatal(
    1,
    "Writeback beat contains X/Z"
  );

  // Responder checks: ACK/beat alignment and pulse width, not DUT-generated ACKs.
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

  // Includes request address alignment; no second request-only assertion needed.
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

// Local cacheway invariant.  Keep this beside the interface assertions, but
// bind it into each way so it observes the dirty-array read/write edge.
module dc_dirty_sva #(
  parameter int NUMSETS = 512,
  parameter bit READ_ONLY_CACHE = 0
) (
  input logic clk,
  input logic reset,
  input logic CacheEn,
  input logic FlushStage,
  input logic [$clog2(NUMSETS)-1:0] CacheSetData,
  input logic [$clog2(NUMSETS)-1:0] CacheSetTag,
  input logic SetDirtyWay,
  input logic ClearDirtyWay,
  input logic [NUMSETS-1:0] DirtyBits,
  input logic Dirty
);
  bit trace_enabled;
  initial trace_enabled=$test$plusargs("DC_HISTORY_TRACE");
  always @(posedge clk) begin
    if (trace_enabled && !reset && CacheEn && SetDirtyWay && !FlushStage &&
        !DirtyBits[CacheSetData]) begin
      $display("DC_H1_TRIGGER t=%0t scope=%m write_set=%0d read_set=%0d old_dirty=%b new_dirty=%b read_dirty=%b",
        $time,CacheSetData,CacheSetTag,DirtyBits[CacheSetData],SetDirtyWay,Dirty);
      #1;
      $display("DC_H1_POST t=%0t scope=%m Dirty=%b",$time,Dirty);
    end
  end
  if (!READ_ONLY_CACHE) begin : writable
    // The consequent is sampled at N+1, after the NBA update at edge N.
    assert_dirty_same_set_forward:
      assert property (@(posedge clk) disable iff (reset)
        (CacheEn && (SetDirtyWay || ClearDirtyWay) && !FlushStage &&
         (CacheSetData == CacheSetTag))
        |=> (Dirty == $past(SetDirtyWay))
      ) else $fatal(1, "S3_H1_DIRTY_FORWARD: same-set dirty update was not forwarded");

    // This is the distinguishing H1 window; assertion success without this
    // cover does not prove that a clean-to-dirty collision was exercised.
    cover_h1_clean_to_dirty_same_set:
      cover property (@(posedge clk) disable iff (reset)
        CacheEn && SetDirtyWay && !FlushStage &&
        (CacheSetData == CacheSetTag) && !DirtyBits[CacheSetTag]);

    assert_dirty_different_set_read:
      assert property (@(posedge clk) disable iff (reset)
        (CacheEn && (SetDirtyWay || ClearDirtyWay) && !FlushStage &&
         (CacheSetData != CacheSetTag) && !$isunknown(DirtyBits[CacheSetTag]))
        |=> (Dirty == $past(DirtyBits[CacheSetTag]))
      ) else $fatal(1, "S3_H1_DIRTY_READ: different-set read was contaminated by a write");

    cover_h1_dirty_to_clean_same_set:
      cover property (@(posedge clk) disable iff (reset)
        CacheEn && ClearDirtyWay && !FlushStage &&
        (CacheSetData == CacheSetTag) && DirtyBits[CacheSetTag]);

    cover_h1_different_set_update:
      cover property (@(posedge clk) disable iff (reset)
        CacheEn && SetDirtyWay && !FlushStage &&
        (CacheSetData != CacheSetTag) && !DirtyBits[CacheSetTag]);
  end
endmodule

bind cacheway dc_dirty_sva #(
  .NUMSETS(NUMSETS),
  .READ_ONLY_CACHE(READ_ONLY_CACHE)
) dirty_sva (
  .clk(clk),
  .reset(reset),
  .CacheEn(CacheEn),
  .FlushStage(FlushStage),
  .CacheSetData(CacheSetData),
  .CacheSetTag(CacheSetTag),
  .SetDirtyWay(SetDirtyWay),
  .ClearDirtyWay(ClearDirtyWay),
  .DirtyBits(DirtyBits),
  .Dirty(Dirty)
);
