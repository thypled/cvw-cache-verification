module dc_proto_core #(
  parameter logic [31:0] BUILD_ID = 32'h0,
  parameter bit HISTORICAL = 0
) (
  input logic clk, reset,
  input logic [8:0] command,
  output logic [63:0] status,
  output logic [95:0] counts,
  output logic [31:0] cycles,
  output dc_proto_pkg::addr_t error_address,
  output dc_proto_pkg::word_t error_expected, error_actual,
  output logic [19:0] error_bus,
  output logic [31:0] trace_control,
  output dc_proto_pkg::addr_t trace_address,
  output dc_proto_pkg::word_t trace_data
);
  import dc_proto_pkg::*;
  import dc_proto_vectors::*;

  typedef enum logic [3:0] {WAIT_START, RESET_RUN, INIT, PREPARE, ISSUE, PEEK_READ,
                            PEEK_CHECK, END_RUN, POKE_WRITE} state_t;
  state_t state;
  step_t step;
  verdict_t verdict;
  logic previous_start, busy, done, fault_fired;
  logic [7:0] run_id;
  logic [3:0] case_id;
  logic [1:0] profile, fault;
  logic [5:0] step_id;
  error_t error, error_now;
  addr_t bad_address, address, bus_address, latched_address, wb_expected_address;
  word_t bad_expected, bad_actual, read_data, memory_read, wb_expected_data;
  line_t fetch_buffer, wb_expected_line;
  logic [15:0] cpu_done, fetches, writebacks, wb_beats, acks, checks, bus_id;
  logic [13:0] age;
  logic [1:0] cache_rw, bus_rw, latched_rw, wb_seen;
  logic [2:0] beat;
  logic [3:0] cmo;
  logic reset_run, initialized, bus_idle, address_error, accepted, external_access_ok;
  logic stall, ack, select_beat, fetch_fire, wb_fire, fetch_seen, cpu_complete;

  assign busy = state != WAIT_START && state != END_RUN;
  assign done = state == END_RUN;
  assign status = {BUILD_ID, run_id, case_id, profile, fault, step_id, error, busy, done, verdict};
  assign counts = {cpu_done, fetches, writebacks, wb_beats, acks, checks};
  assign step = case_step(case_id, step_id, HISTORICAL);
  assign reset_run = reset || state == RESET_RUN;
  assign address = step.address;
  assign cache_rw = state != ISSUE ? 2'b00 :
                    step.op == OP_LOAD ? 2'b10 : step.op == OP_STORE ? 2'b01 : 2'b00;
  assign cmo = state != ISSUE ? 4'b0000 : step.op == OP_CLEAN ? 4'b0010 :
               step.op == OP_FLUSH_LINE ? 4'b0100 : step.op == OP_INVAL ? 4'b0001 : 4'b0000;
  assign wb_expected_address = wb_seen == 0 ? step.wb_addr0 : step.wb_addr1;
  assign wb_expected_line = wb_seen == 0 ? step.wb_line0 : step.wb_line1;
  assign wb_expected_data = wb_expected_line[beat * 64 +: 64];
  assign cpu_complete = state == ISSUE && !stall && bus_idle;
  assign trace_control = {4'b0, step_id, state, cache_rw, cmo, bus_rw, beat,
                          stall, accepted, fetch_fire, wb_fire, ack, fault_fired, |error};
  assign trace_address = accepted ? bus_address :
                         (!bus_idle ? latched_address : address);
  assign external_access_ok = bus_idle && address[55:16] == 0 && address[2:0] == 0;
  assign trace_data = (fetch_fire || state == PEEK_CHECK) ? memory_read :
                      state == POKE_WRITE ? step.data : read_data;

  cache #(.P(P), .PA_BITS(56), .LINELEN(512), .NUMSETS(64), .NUMWAYS(4),
          .OFFSETLEN(6), .SETLEN(6), .LOGBWPL(3), .WORDLEN(64), .MUXINTERVAL(64), .READ_ONLY_CACHE(0)) dut (
    .clk, .reset(reset_run), .Stall(1'b0), .FlushStage(1'b0), .InvalidateFlushStage(1'b0),
    .CacheRW(cache_rw), .FlushCache(state == ISSUE && step.op == OP_FLUSH_ALL),
    .InvalidateCache(1'b0), .CMOpM(cmo), .NextSet(address[11:0]), .PAdr(address),
    .ByteMask(step.mask), .WriteData(step.data), .CacheCommitted(), .CacheStall(stall),
    .ReadDataWord(read_data), .CacheMiss(), .CacheAccess(), .SelHPTW(1'b0),
    .CacheBusAck(ack), .SelBusBeat(select_beat), .BeatCount(beat), .FetchBuffer(fetch_buffer),
    .CacheBusRW(bus_rw), .CacheBusAdr(bus_address)
  );

  dc_proto_memory backend (
    .clk, .reset(reset_run), .initialize(state == INIT), .enable(state == ISSUE),
    .profile, .fault, .bus_rw, .bus_address, .writeback_data(read_data),
    .peek(state == PEEK_READ && external_access_ok), .poke(state == POKE_WRITE && external_access_ok),
    .external_address(address), .external_data(step.data), .initialized, .idle(bus_idle),
    .address_error, .accepted, .ack, .select_beat, .fetch_fire, .wb_fire, .fault_fired,
    .beat, .latched_rw, .latched_address, .fetch_buffer, .memory_read
  );

  always_comb begin
    error_now = ERR_NONE;
    bad_address = address;
    bad_expected = step.expected;
    bad_actual = read_data;
    if (state == ISSUE) begin
      if (address_error) begin
        error_now = ERR_ADDRESS;
        bad_address = bus_address;
      end else if (accepted) begin
        bad_address = bus_address;
        bad_expected = {8'b0, wb_expected_address};
        bad_actual = {8'b0, bus_address};
        case (bus_rw)
          2'b01: if (wb_seen >= step.wb_count || bus_address != wb_expected_address ||
                     fetch_seen) error_now = ERR_BUS;
          2'b10: if (!step.fetch || fetch_seen || wb_seen != step.wb_count ||
                     bus_address != {address[55:6], 6'b0}) error_now = ERR_BUS;
          default: error_now = ERR_BUS;
        endcase
      end else if (wb_fire && read_data != wb_expected_data) begin
        error_now = ERR_WB_DATA;
        bad_address = latched_address;
        bad_expected = wb_expected_data;
      end else if (cpu_complete) begin
        if (fetch_seen != step.fetch || wb_seen != step.wb_count) begin
          error_now = ERR_MISSING_BUS;
          bad_expected = {61'b0, step.fetch, step.wb_count};
          bad_actual = {61'b0, fetch_seen, wb_seen};
        end else if (step.op == OP_LOAD && read_data != step.expected) begin
          error_now = ERR_READ;
        end
      end else if ((step.op == OP_FLUSH_ALL && age == 14'd12000) ||
                   (step.op != OP_FLUSH_ALL && age == 14'd256)) begin
        error_now = ERR_TIMEOUT;
        bad_address = bus_idle ? address : latched_address;
        bad_expected = '0;
        bad_actual = {50'b0, age};
      end
    end else if ((state == PEEK_READ || state == POKE_WRITE) && !external_access_ok) begin
      error_now = bus_idle ? ERR_ADDRESS : ERR_BUS;
    end else if (state == PEEK_CHECK && memory_read != step.expected) begin
      error_now = ERR_MEMORY;
      bad_actual = memory_read;
    end
  end

  always_ff @(posedge clk) begin
    if (reset) begin
      state <= WAIT_START;
      previous_start <= 1'b0;
      run_id <= '0;
      case_id <= '0;
      profile <= '0;
      fault <= '0;
      step_id <= '0;
      verdict <= NO_RESULT;
      error <= ERR_NONE;
      error_address <= '0;
      error_expected <= '0;
      error_actual <= '0;
      error_bus <= '0;
      cpu_done <= '0;
      fetches <= '0;
      writebacks <= '0;
      wb_beats <= '0;
      acks <= '0;
      checks <= '0;
      cycles <= '0;
      age <= '0;
      bus_id <= '0;
      fetch_seen <= 1'b0;
      wb_seen <= '0;
    end else begin
      if (state == PREPARE || state == ISSUE || state == PEEK_READ ||
          state == PEEK_CHECK || state == POKE_WRITE)
        cycles <= cycles + 1'b1;
      if (accepted) bus_id <= bus_id + 1'b1;
      if (wb_fire) begin
        wb_beats <= wb_beats + 1'b1;
        checks <= checks + 1'b1;
      end
      if (ack && state == ISSUE) begin
        acks <= acks + 1'b1;
        if (latched_rw[1]) begin
          fetches <= fetches + 1'b1;
          fetch_seen <= 1'b1;
        end else begin
          writebacks <= writebacks + 1'b1;
          wb_seen <= wb_seen + 1'b1;
        end
      end

      if (error_now != ERR_NONE) begin
        error <= error_now;
        error_address <= bad_address;
        error_expected <= bad_expected;
        error_actual <= bad_actual;
        error_bus <= {fault_fired, beat, bus_id};
        verdict <= FAIL;
        state <= END_RUN;
      end else case (state)
        WAIT_START, END_RUN: if (command[8] != previous_start) begin
          previous_start <= command[8];
          run_id <= run_id + 1'b1;
          case_id <= command[3:0];
          profile <= command[5:4];
          fault <= command[7:6];
          step_id <= '0;
          error <= ERR_NONE;
          error_address <= '0;
          error_expected <= '0;
          error_actual <= '0;
          error_bus <= '0;
          cpu_done <= '0;
          fetches <= '0;
          writebacks <= '0;
          wb_beats <= '0;
          acks <= '0;
          checks <= '0;
          cycles <= '0;
          bus_id <= '0;
          verdict <= NO_RESULT;
          if (command[3:0] == 0 || command[3:0] > 12 || command[5:4] == 3 ||
              command[7:6] == 3 || (HISTORICAL && command[3:0] != 6)) begin
            error <= ERR_CONFIG;
            verdict <= FAIL;
            state <= END_RUN;
          end else state <= RESET_RUN;
        end
        RESET_RUN: state <= INIT;
        INIT: if (initialized) state <= PREPARE;
        PREPARE: begin
          age <= '0;
          fetch_seen <= 1'b0;
          wb_seen <= '0;
          case (step.op)
            OP_END: begin
              state <= END_RUN;
              verdict <= HISTORICAL ? EXPECTED_REPRODUCED : PASS;
            end
            OP_PEEK: state <= PEEK_READ;
            OP_POKE: state <= POKE_WRITE;
            default: state <= ISSUE;
          endcase
        end
        ISSUE: if (cpu_complete) begin
          cpu_done <= cpu_done + 1'b1;
          if (step.op == OP_LOAD) checks <= checks + 1'b1;
          step_id <= step_id + 1'b1;
          state <= PREPARE;
        end else age <= age + 1'b1;
        PEEK_READ: state <= PEEK_CHECK;
        PEEK_CHECK: begin
          checks <= checks + 1'b1;
          step_id <= step_id + 1'b1;
          state <= PREPARE;
        end
        POKE_WRITE: begin
          step_id <= step_id + 1'b1;
          state <= PREPARE;
        end
        default: state <= WAIT_START;
      endcase
    end
  end
endmodule
