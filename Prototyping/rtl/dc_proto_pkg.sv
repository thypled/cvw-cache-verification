package dc_proto_pkg;
  localparam cvw::cvw_t P = '{
    XLEN: 64, LLEN: 64, AHBW: 64, BURST_EN: 1'b1, CACHE_SRAMLEN: 128,
    BPRED_TYPE: cvw::BP_TWOBIT, USE_SRAM: 1'b0, ZICCLSM_SUPPORTED: 1'b0, default: '0
  };

  typedef logic [55:0] addr_t;
  typedef logic [63:0] word_t;
  typedef logic [511:0] line_t;
  typedef enum logic [3:0] {
    OP_END, OP_LOAD, OP_STORE, OP_CLEAN, OP_FLUSH_LINE, OP_INVAL, OP_FLUSH_ALL, OP_PEEK, OP_POKE
  } op_t;

  typedef struct packed {
    op_t op;
    addr_t address;
    word_t data;
    logic [7:0] mask;
    word_t expected;
    logic fetch;
    logic [1:0] wb_count;
    addr_t wb_addr0, wb_addr1;
    line_t wb_line0, wb_line1;
  } step_t;

  typedef enum logic [5:0] {
    ERR_NONE, ERR_CONFIG, ERR_ADDRESS, ERR_BUS, ERR_READ, ERR_WB_DATA,
    ERR_MISSING_BUS, ERR_TIMEOUT, ERR_MEMORY
  } error_t;

  typedef enum logic [1:0] {NO_RESULT, PASS, EXPECTED_REPRODUCED, FAIL} verdict_t;

  function automatic word_t initial_word(input logic [15:0] address);
    return {8'ha5, 24'b0, address, address ^ 16'h5aaa};
  endfunction
endpackage
