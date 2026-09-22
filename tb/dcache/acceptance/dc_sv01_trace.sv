`timescale 1ps/1ps
// Read-only probe, compiled ONLY for SV01 equivalence, never for normal coverage.
// Sample one ps after posedge: combinational outputs and RAM NBA writes have
// settled, and neither original BFM withdraws its request until the negedge.
module dc_sv01_trace (
  input logic clk, reset, Stall, CacheStall,
  input logic [1:0] CacheRW, CacheBusRW,
  input logic [55:0] PAdr, CacheBusAdr,
  input logic [63:0] ReadDataWord,
  input logic CacheBusAck,
  input logic [2:0] BeatCount,
  input logic [511:0] FetchBuffer
);
  integer cycle = 0;
  integer origin = -1;
  bit cpu_active = 0;
  bit cpu_done = 0;
  bit bus_active = 0;
  logic [55:0] bus_addr;
  always @(posedge clk) begin
    #1;
    cycle++;
    if (!reset) begin
      if (CacheRW == 2'b10 && !cpu_active) begin
        if (origin < 0) origin = cycle;
        cpu_active = 1;
        cpu_done = 0;
        $display("DC_TRACE cycle=%0d CPU_REQ addr=%h", cycle-origin, PAdr);
      end
      if (CacheBusRW == 2'b10 && !bus_active) begin
        bus_active = 1;
        bus_addr = CacheBusAdr;
        $display("DC_TRACE cycle=%0d FETCH addr=%h", cycle-origin, bus_addr);
      end
      if (bus_active && CacheBusAck) begin
        $display("DC_TRACE cycle=%0d ACK addr=%h beat=%0d line=%h",
                 cycle-origin, bus_addr, BeatCount, FetchBuffer);
        bus_active = 0;
      end
      if (cpu_active && !cpu_done && !CacheStall && !Stall) begin
        $display("DC_TRACE cycle=%0d CPU_DONE addr=%h data=%h",
                 cycle-origin, PAdr, ReadDataWord);
        cpu_done = 1;
      end
      if (CacheRW == 0) cpu_active = 0;
    end
  end
endmodule

bind cache dc_sv01_trace sv01_trace (
  .clk(clk), .reset(reset), .Stall(Stall), .CacheStall(CacheStall),
  .CacheRW(CacheRW), .CacheBusRW(CacheBusRW), .PAdr(PAdr),
  .CacheBusAdr(CacheBusAdr), .ReadDataWord(ReadDataWord),
  .CacheBusAck(CacheBusAck), .BeatCount(BeatCount), .FetchBuffer(FetchBuffer)
);
