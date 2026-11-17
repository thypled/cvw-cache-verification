module bx71_dc_proto #(
  parameter logic [31:0] BUILD_ID = 32'h0,
  parameter bit HISTORICAL = 0
) (
  input logic clk, rst_n,
  output logic led
);
  import dc_proto_pkg::*;
  (* ASYNC_REG = "TRUE" *) logic [3:0] reset_pipe = '1;
  logic [8:0] command;
  logic [63:0] status;
  logic [95:0] counts;
  logic [31:0] cycles, trace_control;
  addr_t error_address, trace_address;
  word_t error_expected, error_actual, trace_data;
  logic [19:0] error_bus;
  logic [23:0] blink_counter;
  logic blink;

  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) reset_pipe <= '1;
    else reset_pipe <= {reset_pipe[2:0], 1'b0};

  dc_proto_core #(.BUILD_ID(BUILD_ID), .HISTORICAL(HISTORICAL)) core (
    .clk, .reset(reset_pipe[3]), .command, .status, .counts, .cycles, .error_address,
    .error_expected, .error_actual, .error_bus, .trace_control, .trace_address, .trace_data
  );
  dc_proto_vio vio (
    .clk, .probe_out0(command), .probe_in0(status), .probe_in1(counts), .probe_in2(cycles),
    .probe_in3(error_address), .probe_in4(error_expected), .probe_in5(error_actual), .probe_in6(error_bus)
  );
  dc_proto_ila ila (
    .clk, .probe0(status[31:0]), .probe1(trace_control), .probe2(trace_address), .probe3(trace_data)
  );

  always_ff @(posedge clk)
    if (!status[2]) begin
      blink_counter <= '0;
      blink <= 1'b0;
    end else if (blink_counter == 24'd12_499_999) begin
      blink_counter <= '0;
      blink <= ~blink;
    end else blink_counter <= blink_counter + 1'b1;
  assign led = status[2] && ((status[1:0] == PASS) ||
                              ((status[1:0] == EXPECTED_REPRODUCED) && blink));
endmodule
