module dc_proto_memory (
  input logic clk, reset, initialize, enable,
  input logic [1:0] profile, fault,
  input logic [1:0] bus_rw,
  input dc_proto_pkg::addr_t bus_address,
  input dc_proto_pkg::word_t writeback_data,
  input logic peek, poke,
  input dc_proto_pkg::addr_t external_address,
  input dc_proto_pkg::word_t external_data,
  output logic initialized, idle, address_error, accepted,
  output logic ack, select_beat, fetch_fire, wb_fire, fault_fired,
  output logic [2:0] beat,
  output logic [1:0] latched_rw,
  output dc_proto_pkg::addr_t latched_address,
  output dc_proto_pkg::line_t fetch_buffer,
  output dc_proto_pkg::word_t memory_read
);
  import dc_proto_pkg::*;

  typedef enum logic [2:0] {IDLE, FETCH_READ, FETCH_TAKE, WRITE_BEAT, WAIT_ACK, ACK_EDGE, DROP_ACK}
    bus_state_t;
  bus_state_t state;
  logic [12:0] init_index, memory_index;
  logic [1:0] delay_left, first_delay, gap_delay, last_delay;
  logic write_enable, read_enable, corrupt_now;
  word_t memory_write;
  (* ram_style = "block" *) word_t memory [0:8191];

  assign idle = state == IDLE;
  assign accepted = enable && idle && bus_rw != 0 && !address_error;
  assign address_error = enable && idle && bus_rw != 0 &&
                         (bus_address[55:16] != 0 || bus_address[5:0] != 0);
  assign ack = state == ACK_EDGE;
  assign select_beat = state == WRITE_BEAT;
  assign fetch_fire = state == FETCH_TAKE;
  assign wb_fire = enable && select_beat && delay_left == 0;
  assign corrupt_now = fetch_fire && fault == 1 && !fault_fired;
  assign first_delay = profile == 1 ? 2'd2 : 2'd0;
  assign gap_delay = profile != 0 ? 2'd1 : 2'd0;
  assign last_delay = profile == 1 ? 2'd2 : 2'd0;

  always_comb begin
    write_enable = (initialize && !initialized) || wb_fire || poke;
    read_enable = (state == FETCH_READ && delay_left == 0) || peek;
    memory_index = {latched_address[15:6], beat};
    memory_write = writeback_data;
    if (initialize) begin
      memory_index = init_index;
      memory_write = initial_word({init_index, 3'b0});
    end else if (peek || poke) begin
      memory_index = external_address[15:3];
      memory_write = external_data;
    end
  end

  always_ff @(posedge clk) begin
    if (write_enable)
      memory[memory_index] <= memory_write;
    else if (read_enable)
      memory_read <= memory[memory_index];
  end

  always_ff @(posedge clk) begin
    if (reset) begin
      state <= IDLE;
      init_index <= '0;
      initialized <= 1'b0;
      beat <= '0;
      latched_rw <= '0;
      latched_address <= '0;
      fetch_buffer <= '0;
      delay_left <= '0;
      fault_fired <= 1'b0;
    end else begin
      if (initialize && !initialized) begin
        if (&init_index) initialized <= 1'b1;
        else init_index <= init_index + 1'b1;
      end
      if (!enable) state <= IDLE;
      else case (state)
        IDLE: if (accepted && (bus_rw == 2'b01 || bus_rw == 2'b10)) begin
          latched_rw <= bus_rw;
          latched_address <= bus_address;
          beat <= '0;
          delay_left <= first_delay;
          state <= bus_rw[1] ? FETCH_READ : WRITE_BEAT;
        end
        FETCH_READ: if (delay_left == 0) state <= FETCH_TAKE;
                    else delay_left <= delay_left - 1'b1;
        FETCH_TAKE: begin
          fetch_buffer[beat * 64 +: 64] <= memory_read ^ {63'b0, corrupt_now};
          if (corrupt_now) fault_fired <= 1'b1;
          if (beat == 3'd7) begin
            delay_left <= last_delay;
            state <= WAIT_ACK;
          end else begin
            beat <= beat + 1'b1;
            delay_left <= gap_delay;
            state <= FETCH_READ;
          end
        end
        WRITE_BEAT: if (!wb_fire) delay_left <= delay_left - 1'b1;
                    else if (beat == 3'd7) begin
                      delay_left <= last_delay;
                      state <= WAIT_ACK;
                    end else begin
                      beat <= beat + 1'b1;
                      delay_left <= gap_delay;
                    end
        WAIT_ACK: if (delay_left != 0) delay_left <= delay_left - 1'b1;
                  else if (fault == 2 && !fault_fired) begin
                    fault_fired <= 1'b1;
                    state <= DROP_ACK;
                  end else state <= ACK_EDGE;
        ACK_EDGE: state <= IDLE;
        DROP_ACK: state <= DROP_ACK;
        default: state <= IDLE;
      endcase
    end
  end
endmodule
