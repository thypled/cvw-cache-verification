// Check the stored history independently of CurrLRU/NextLRU and address muxes.
// The four-way hit rule is deliberately expressed as a small tree operation.
module dc_lru_sva #(
  parameter int NUMWAYS = 4,
  parameter int SETLEN = 6,
  parameter int NUMSETS = 64
) (
  input logic clk, reset,
  input logic CacheEn, LRUWriteEn, SetValid,
  input logic InvalidateCache, InvalidateFlushStage,
  input logic [SETLEN-1:0] PAdr,
  input logic [NUMWAYS-1:0] HitWay,
  input logic [NUMWAYS-2:0] LRUMemory [NUMSETS-1:0]
);
  function automatic logic [2:0] touch4(
    input logic [2:0] old_tree,
    input logic [3:0] hit
  );
    logic [2:0] result;
    result = old_tree; // (root,left,right); keep the unvisited subtree.
    case (hit)
      4'b0001: begin result[2]=1; result[1]=1; end
      4'b0010: begin result[2]=1; result[1]=0; end
      4'b0100: begin result[2]=0; result[0]=1; end
      4'b1000: begin result[2]=0; result[0]=0; end
      default: result = 'x;
    endcase
    return result;
  endfunction

  for (genvar s=0; s<NUMSETS; s++) begin : sets
    // At N+1 we see the NBA write performed at N. The set index is constant,
    // so a pipeline address handoff cannot redirect this check to another set.
    assert_unwritten_set_holds:
      assert property (@(posedge clk)
        disable iff (reset || (InvalidateCache && !InvalidateFlushStage))
        !(CacheEn && LRUWriteEn && PAdr == s)
        |=> $stable(LRUMemory[s])
      ) else $fatal(1,"S3_H2_LRU_HOLD: unauthorized history write set=%0d",s);

    if (NUMWAYS == 4) begin : four_way
      // SetValid marks allocation: its update uses the selected victim rather
      // than HitWay. This invariant is scoped to ordinary hit-history writes.
      assert_hit_history_write:
        assert property (@(posedge clk)
          disable iff (reset || (InvalidateCache && !InvalidateFlushStage))
          (CacheEn && LRUWriteEn && !SetValid && PAdr == s && $onehot(HitWay))
          |=> (LRUMemory[s] == touch4($past(LRUMemory[s]),$past(HitWay)))
        ) else $fatal(1,"S3_H2_LRU_WRITE: set=%0d stored history differs from independent hit update",s);

      cover_hit_history_write:
        cover property (@(posedge clk)
          disable iff (reset || (InvalidateCache && !InvalidateFlushStage))
          CacheEn && LRUWriteEn && !SetValid && PAdr == s && $onehot(HitWay));
    end
  end
endmodule

bind cacheLRU dc_lru_sva #(.NUMWAYS(NUMWAYS),.SETLEN(SETLEN),.NUMSETS(NUMSETS)) lru_sva (
  .clk(clk),.reset(reset),.CacheEn(CacheEn),.LRUWriteEn(LRUWriteEn),.SetValid(SetValid),
  .InvalidateCache(InvalidateCache),.InvalidateFlushStage(InvalidateFlushStage),
  .PAdr(PAdr),.HitWay(HitWay),.LRUMemory(LRUMemory)
);
