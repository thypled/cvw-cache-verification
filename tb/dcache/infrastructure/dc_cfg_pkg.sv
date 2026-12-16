package dc_cfg_pkg;
  import cvw::*;

  // S1A freezes the final D$ geometry.  Later stages may add operations,
  // but they must not change this configuration.
  localparam cvw_t DC_P = '{
    XLEN:               64,
    LLEN:               64,
    AHBW:               64,
    BURST_EN:           1'b1,
    BPRED_TYPE:         cvw::BP_TWOBIT,
    CACHE_SRAMLEN:      128,
    USE_SRAM:           1'b0,
    ZICCLSM_SUPPORTED:  1'b0,
    default:            '0
  };

  localparam int PA_BITS         = 56;
  localparam int LINELEN         = 512;
  localparam int NUMSETS         = 64;
  localparam int NUMWAYS         = 4;
  localparam int LOGBWPL         = 3;
  localparam int WORDLEN         = 64;
  localparam int MUXINTERVAL     = 64;
  localparam int READ_ONLY_CACHE = 0;

  localparam int NUM_BEATS        = LINELEN / WORDLEN;
  localparam int OFFSET_BITS      = $clog2(LINELEN / 8);
  localparam int WORD_OFFSET_BITS = $clog2(MUXINTERVAL / 8);
  localparam logic [LOGBWPL-1:0] LAST_BEAT = NUM_BEATS - 1;

  localparam logic [PA_BITS-1:0] TEST_LINE_ADDR = 56'h0000_0000_0000_0040;
  localparam logic [PA_BITS-1:0] TEST_LOAD_ADDR = 56'h0000_0000_0000_0048;
  localparam logic [PA_BITS-1:0] SECOND_LOAD_ADDR = 56'h0000_0000_0000_10C8;
  // Combined waits (2,1,2): 8 + 2 + 7*1 + 2 = 19 cycles per bus line.
  // Two lines plus CPU/RTL turnaround fit the existing 64-cycle access budget.
  localparam int unsigned LOAD_TIMEOUT_CYCLES = 64;
  localparam int unsigned STORE_TIMEOUT_CYCLES = 64;
  // Also allow all 256 entries to be dirty under the combined wait profile.
  localparam int unsigned FLUSH_TIMEOUT_CYCLES = 8192;
  localparam int unsigned DRAIN_TIMEOUT_CYCLES = 64;

  localparam int SET_BITS = $clog2(NUMSETS);
  localparam int TAG_BITS = PA_BITS - SET_BITS - OFFSET_BITS;

  typedef logic [PA_BITS-1:0]  dc_addr_t;
  typedef logic [WORDLEN-1:0]  dc_word_t;
  typedef logic [LINELEN-1:0]  dc_line_t;
  typedef logic [WORDLEN/8-1:0] dc_mask_t;
  typedef logic [SET_BITS-1:0]  dc_set_t;
  typedef logic [TAG_BITS-1:0]  dc_tag_t;
  typedef logic [LOGBWPL-1:0]   dc_beat_t;

  typedef enum logic [2:0] {
    DC_OP_LOAD      = 3'd0,
    DC_OP_STORE     = 3'd1,
    DC_OP_FLUSH_ALL = 3'd2,
    DC_OP_CBO_INVAL = 3'd3,
    DC_OP_CBO_CLEAN = 3'd4,
    DC_OP_CBO_FLUSH = 3'd5,
    DC_OP_CBO_ZERO  = 3'd6
  } dc_op_e;

  typedef enum logic [2:0] {
    DC_EV_CPU_REQUEST   = 3'd0,
    DC_EV_CPU_COMPLETE  = 3'd1,
    DC_EV_BUS_FETCH     = 3'd2,
    DC_EV_BUS_WRITEBACK = 3'd3,
    DC_EV_BUS_BEAT      = 3'd4,
    DC_EV_BUS_ACK       = 3'd5,
    DC_EV_RESET         = 3'd6,
    DC_EV_CPU_KILL      = 3'd7
  } dc_event_kind_e;

  function automatic bit is_cbo(input dc_op_e op);
    return op inside {DC_OP_CBO_INVAL, DC_OP_CBO_CLEAN,
                      DC_OP_CBO_FLUSH, DC_OP_CBO_ZERO};
  endfunction

  function automatic logic [3:0] cbo_encoding(input dc_op_e op);
    case (op)
      DC_OP_CBO_INVAL: return 4'b0001;
      DC_OP_CBO_CLEAN: return 4'b0010;
      DC_OP_CBO_FLUSH: return 4'b0100;
      DC_OP_CBO_ZERO:  return 4'b1000;
      default:        return 4'b0000;
    endcase
  endfunction

  function automatic dc_addr_t line_addr(input dc_addr_t addr);
    line_addr = {addr[PA_BITS-1:OFFSET_BITS], {OFFSET_BITS{1'b0}}};
  endfunction

  function automatic dc_set_t set_index(input dc_addr_t addr);
    set_index = addr[OFFSET_BITS + SET_BITS - 1 : OFFSET_BITS];
  endfunction

  function automatic dc_tag_t tag_of(input dc_addr_t addr);
    tag_of = addr[PA_BITS-1 : OFFSET_BITS + SET_BITS];
  endfunction

  function automatic dc_word_t reference_word(input int unsigned index);
    case (index)
      0: reference_word = 64'h1111_0000_0000_0000;
      1: reference_word = 64'h2222_0000_0000_0001;
      2: reference_word = 64'h3333_0000_0000_0002;
      3: reference_word = 64'h4444_0000_0000_0003;
      4: reference_word = 64'h5555_0000_0000_0004;
      5: reference_word = 64'h6666_0000_0000_0005;
      6: reference_word = 64'h7777_0000_0000_0006;
      7: reference_word = 64'h8888_0000_0000_0007;
      default: reference_word = 'x;
    endcase
  endfunction

  function automatic byte unsigned initial_byte(input dc_addr_t addr);
    dc_word_t ref_word;

    if (line_addr(addr) == TEST_LINE_ADDR) begin
      ref_word = reference_word(addr[5:3]);
      initial_byte = ref_word[8*addr[2:0] +: 8];
    end
    else begin
      initial_byte =
          addr[7:0]   ^
          addr[15:8]  ^
          addr[23:16] ^
          addr[31:24] ^
          addr[39:32] ^
          addr[47:40] ^
          addr[55:48] ^
          8'hA5;
    end
  endfunction

  function automatic dc_word_t expected_word(
      input dc_addr_t addr,
      input dc_line_t line
  );
    logic [LOGBWPL-1:0] word_index;
    word_index = addr[OFFSET_BITS-1:WORD_OFFSET_BITS];
    expected_word = line[word_index*WORDLEN +: WORDLEN];
  endfunction

endpackage
