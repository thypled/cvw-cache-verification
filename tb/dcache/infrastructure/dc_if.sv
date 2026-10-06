interface dc_if(input logic clk);
  import dc_cfg_pkg::*;

  // CPU-side inputs to the cache.
  logic                         reset;
  logic                         Stall;
  logic                         FlushStage;
  logic                         InvalidateFlushStage;
  logic [1:0]                   CacheRW;
  logic                         FlushCache;
  logic                         InvalidateCache;
  logic [3:0]                   CMOpM;
  logic [11:0]                  NextSet;
  logic [PA_BITS-1:0]           PAdr;
  logic [WORDLEN/8-1:0]         ByteMask;
  logic [WORDLEN-1:0]           WriteData;
  logic                         SelHPTW;

  // Cache outputs to the CPU / performance counters.
  logic                         CacheCommitted;
  logic                         CacheStall;
  logic [WORDLEN-1:0]           ReadDataWord;
  logic                         CacheMiss;
  logic                         CacheAccess;

  // Line-level bus interface.
  logic                         CacheBusAck;
  logic                         SelBusBeat;
  logic [LOGBWPL-1:0]           BeatCount;
  logic [LINELEN-1:0]           FetchBuffer;
  logic [1:0]                   CacheBusRW;
  logic [PA_BITS-1:0]           CacheBusAdr;

  logic   tb_op_begin_toggle;
  logic   tb_op_done_toggle;
  dc_op_e tb_op;
  dc_word_t tb_op_done_data;
  // Read-only array controls: distinguish a presented E address from a read.
  logic tb_cache_en;
  logic [SET_BITS-1:0] tb_tag_read_set, tb_data_read_set;
  logic      tb_bus_beat_valid;
  logic [LOGBWPL-1:0] tb_bus_beat_index;
  dc_word_t  tb_bus_beat_data;

  clocking cpu_cb @(negedge clk);
    default input #1step output #0;
    output Stall, FlushStage, InvalidateFlushStage;
    output CacheRW, FlushCache, InvalidateCache, CMOpM;
    output NextSet, PAdr, ByteMask, WriteData, SelHPTW;
    input CacheCommitted, CacheStall, ReadDataWord, CacheMiss, CacheAccess;
  endclocking

  clocking mon_cb @(posedge clk);
    default input #1step;
    input reset, Stall, FlushStage, InvalidateFlushStage;
    input CacheRW, FlushCache, InvalidateCache, CMOpM;
    input NextSet, PAdr, ByteMask, WriteData, SelHPTW;
    input CacheCommitted, CacheStall, ReadDataWord, CacheMiss, CacheAccess;
    input CacheBusAck, SelBusBeat, BeatCount, FetchBuffer;
    input CacheBusRW, CacheBusAdr;
    input tb_op_begin_toggle, tb_op_done_toggle, tb_op, tb_op_done_data;
    input tb_cache_en, tb_tag_read_set, tb_data_read_set;
    input tb_bus_beat_valid, tb_bus_beat_index, tb_bus_beat_data;
  endclocking

  clocking bus_cb @(negedge clk);
    default input #1step output #0;
    input CacheBusRW, CacheBusAdr;
    output CacheBusAck, SelBusBeat, BeatCount, FetchBuffer;
  endclocking

  task automatic init_signals();
    reset                = 1'b1;
    Stall                = 1'b0;
    FlushStage           = 1'b0;
    InvalidateFlushStage = 1'b0;
    CacheRW              = 2'b00;
    FlushCache           = 1'b0;
    InvalidateCache      = 1'b0;
    CMOpM                = 4'b0000;
    NextSet              = '0;
    PAdr                 = '0;
    ByteMask             = '0;
    WriteData            = '0;
    SelHPTW              = 1'b0;
    tb_op_begin_toggle   = 1'b0;
    tb_op_done_toggle    = 1'b0;
    tb_op                = DC_OP_LOAD;
    tb_op_done_data      = '0;
    tb_bus_beat_valid    = 1'b0;
    tb_bus_beat_index    = '0;
    tb_bus_beat_data     = '0;
  endtask

  // Moved from the standalone SV01 reset BFM without changing its protocol.
  // reset is active-high and is released on a negedge after three posedges.
  task automatic reset_the_dut();
    reset                = 1'b1;
    Stall                = 1'b0;
    FlushStage           = 1'b0;
    InvalidateFlushStage = 1'b0;
    CacheRW              = 2'b00;
    FlushCache           = 1'b0;
    InvalidateCache      = 1'b0;
    CMOpM                = 4'b0000;
    NextSet              = '0;
    PAdr                 = '0;
    ByteMask             = '0;
    WriteData            = '0;
    SelHPTW              = 1'b0;
    tb_op_begin_toggle   = 1'b0;
    tb_op_done_toggle    = 1'b0;
    tb_op                = DC_OP_LOAD;
    tb_op_done_data      = '0;
    tb_bus_beat_valid    = 1'b0;
    tb_bus_beat_index    = '0;
    tb_bus_beat_data     = '0;
    repeat (3) @(posedge clk);
    @(negedge clk);
    reset = 1'b0;
  endtask

  // Runtime reset: let the current #1step snapshot (including an old ACK)
  // finish before asserting, then stop service before the next negedge.
  // Do not initialize backing memory or alter responder-owned bus markers.
  task automatic runtime_reset();
    @(mon_cb);
    #1ps;
    reset = 1'b1;
    Stall = 1'b0;
    FlushStage = 1'b0;
    InvalidateFlushStage = 1'b0;
    CacheRW = 2'b00;
    FlushCache = 1'b0;
    InvalidateCache = 1'b0;
    CMOpM = 4'b0000;
    PAdr = '0;
    NextSet = '0;
    ByteMask = '0;
    WriteData = '0;
    SelHPTW = 1'b0;
    repeat (3) @(mon_cb);
    @(negedge clk);
    reset = 1'b0;
  endtask

  // Moved from the standalone SV01 CPU BFM without changing its protocol.
  task automatic cpu_load(
      input  dc_addr_t addr,
      output dc_word_t data
  );
    int unsigned wait_cycles;

    @(negedge clk);
    CacheRW = 2'b00;
    NextSet = addr[11:0];

    @(negedge clk);
    PAdr    = addr;
    CacheRW = 2'b10;

    tb_op       = DC_OP_LOAD;
    tb_op_begin_toggle = ~tb_op_begin_toggle;

    wait_cycles = 0;

    do begin
      @(negedge clk);
      wait_cycles++;
      if (wait_cycles > LOAD_TIMEOUT_CYCLES)
        $fatal(1, "CPU load timeout at address %h", addr);
    end while (CacheStall || Stall);

    data = ReadDataWord;
    tb_op_done_data = data;
    tb_op_done_toggle = ~tb_op_done_toggle;

    CacheRW   = 2'b00;
    PAdr      = '0;
    NextSet   = '0;
    ByteMask  = '0;
    WriteData = '0;
  endtask

  task automatic cpu_store(
      input dc_addr_t addr,
      input dc_word_t data,
      input dc_mask_t mask
  );
    int unsigned wait_cycles;

    @(negedge clk);
    CacheRW  = 2'b00;
    NextSet  = addr[11:0];

    @(negedge clk);
    PAdr      = addr;
    CacheRW   = 2'b01;
    WriteData = data;
    ByteMask  = mask;

    tb_op                = DC_OP_STORE;
    tb_op_begin_toggle   = ~tb_op_begin_toggle;

    wait_cycles = 0;

    do begin
      @(negedge clk);
      wait_cycles++;
      if (wait_cycles > STORE_TIMEOUT_CYCLES)
        $fatal(1, "CPU store timeout at address %h", addr);
    end while (CacheStall || Stall);

    tb_op_done_data   = '0;
    tb_op_done_toggle = ~tb_op_done_toggle;

    CacheRW   = 2'b00;
    PAdr      = '0;
    NextSet   = '0;
    ByteMask  = '0;
    WriteData = '0;
  endtask

  task automatic cpu_flush_all();
    int unsigned wait_cycles;

    @(negedge clk);
    CacheRW    = 2'b00;
    FlushCache = 1'b0;
    PAdr       = '0;
    NextSet    = '0;
    ByteMask   = '0;
    WriteData  = '0;

    @(negedge clk);
    FlushCache = 1'b1;

    tb_op = DC_OP_FLUSH_ALL;
    tb_op_begin_toggle = ~tb_op_begin_toggle;
    wait_cycles = 0;

    do begin
      @(negedge clk);
      wait_cycles++;
      if (wait_cycles > FLUSH_TIMEOUT_CYCLES)
        $fatal(1, "CPU flush timeout");
    end while (CacheStall || Stall);

    tb_op_done_data = '0;
    tb_op_done_toggle = ~tb_op_done_toggle;

    FlushCache = 1'b0;
  endtask

  task automatic cpu_cbo(
    input dc_op_e op,
    input dc_addr_t addr
  );
    logic [3:0] cmo;
    int unsigned wait_cycles;

    case (op)
      DC_OP_CBO_INVAL: cmo = 4'b0001;
      DC_OP_CBO_CLEAN: cmo = 4'b0010;
      DC_OP_CBO_FLUSH: cmo = 4'b0100;
      DC_OP_CBO_ZERO:  cmo = 4'b1000;
      default: $fatal(1, "Undefined CBO operation op=%0d", op);
    endcase

    // Prepare a real enabled target-set read before presenting the CMO.
    @(negedge clk);
    CacheRW  = 2'b00;
    CMOpM    = 4'b0000;
    PAdr     = addr;
    NextSet  = addr[11:0];
    Stall = 1'b0;
    FlushStage = 1'b0;
    InvalidateFlushStage = 1'b0;
    FlushCache = 1'b0;
    InvalidateCache = 1'b0;
    SelHPTW = 1'b0;
    ByteMask = '0;
    WriteData = '0;

    @(mon_cb);
    if (mon_cb.reset !== 1'b0 ||
        mon_cb.tb_cache_en !== 1'b1 ||
        mon_cb.tb_tag_read_set !== set_index(addr) ||
        mon_cb.tb_data_read_set !== set_index(addr))
      $fatal(1, "CBO target-set read not ready at address %h", addr);

    @(negedge clk);
    CMOpM = cmo;
    ByteMask = (op == DC_OP_CBO_ZERO) ? '1 : '0;

    tb_op = op;
    tb_op_begin_toggle = ~tb_op_begin_toggle;

    // Qualify the actual ADDRESS_SETUP edge, not the preceding negedge.
    // CacheCommitted is still high on a valid CBO completion edge.
    wait_cycles = 0;
    forever begin
      @(mon_cb);
      wait_cycles++;
      if (mon_cb.reset !== 1'b0 || mon_cb.FlushStage !== 1'b0)
        $fatal(1, "Unexpected CBO cancel/reset at address %h", addr);
      if (wait_cycles > LOAD_TIMEOUT_CYCLES)
        $fatal(1, "CBO operation timeout op=%0d at address %h", op, addr);
      if (mon_cb.CacheStall === 1'b0 && mon_cb.Stall === 1'b0)
        break;
    end

    @(negedge clk);
    tb_op_done_data = '0;
    tb_op_done_toggle = ~tb_op_done_toggle;

    CMOpM = 4'b0000;
    CacheRW   = 2'b00;
    PAdr      = '0;
    NextSet   = '0;
    ByteMask  = '0;
    WriteData = '0;
  endtask

endinterface
