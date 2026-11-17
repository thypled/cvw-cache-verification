`timescale 1ns/1ps
module tb_dc_proto #(
  parameter bit HISTORICAL = 0
);
  import dc_proto_pkg::*;
  logic clk = 0;
  logic reset = 1;
  logic [8:0] command = 0;
  wire [63:0] status;
  wire [95:0] counts;
  wire [31:0] cycles;
  addr_t error_address;
  word_t error_expected, error_actual;
  wire [19:0] error_bus;

  always #10 clk = ~clk;
  dc_proto_core #(.HISTORICAL(HISTORICAL)) core (
    .clk, .reset, .command, .status, .counts, .cycles, .error_address,
    .error_expected, .error_actual, .error_bus, .trace_control(), .trace_address(), .trace_data()
  );

  task automatic run_case(input int case_id, profile, fault, kind, error);
    logic [7:0] previous_run;
    previous_run = status[31:24];
    @(negedge clk);
    command = {!command[8], fault[1:0], profile[1:0], case_id[3:0]};
    wait (status[31:24] != previous_run);
    wait (status[2]);
    @(negedge clk);
    $display("PROTO case=%0d profile=%0d fault=%0d run=%0d verdict=%0d error=%0d step=%0d cpu=%0d fetch=%0d wb=%0d beats=%0d ack=%0d checks=%0d cycles=%0d addr=%h exp=%h act=%h fault_fired=%b bus_id=%0d beat=%0d",
      case_id, profile, fault, status[31:24], status[1:0], status[9:4], status[15:10],
      counts[95:80], counts[79:64], counts[63:48], counts[47:32], counts[31:16], counts[15:0],
      cycles, error_address, error_expected, error_actual, error_bus[19], error_bus[15:0], error_bus[18:16]);
    if (status[1:0] !== kind[1:0] || status[9:4] !== error[5:0])
      $fatal(1, "unexpected status for case=%0d profile=%0d fault=%0d", case_id, profile, fault);
    if (fault != 0 && !error_bus[19])
      $fatal(1, "expected injected fault was not observed");
    if (fault == 0 && (counts[31:16] != counts[79:64] + counts[63:48] ||
                       counts[47:32] != 8 * counts[63:48]))
      $fatal(1, "inconsistent counts for case=%0d", case_id);
  endtask

  initial begin
    if ($test$plusargs("TRACE")) begin
      $dumpfile("dc_proto.vcd");
      $dumpvars(1, tb_dc_proto, core);
    end
    repeat (4) @(negedge clk);
    reset = 0;
    if (HISTORICAL) begin
      for (int profile = 0; profile < 3; profile++)
        run_case(6, profile, 0, int'(EXPECTED_REPRODUCED), int'(ERR_NONE));
    end else if ($test$plusargs("VISIBILITY")) begin
      for (int profile = 0; profile < 2; profile++)
        for (int case_id = 10; case_id <= 12; case_id++)
          run_case(case_id, profile, 0, int'(PASS), int'(ERR_NONE));
    end else begin
      for (int case_id = 1; case_id <= 9; case_id++)
        run_case(case_id, 0, 0, int'(PASS), int'(ERR_NONE));
      for (int profile = 1; profile < 3; profile++) begin
        run_case(2, profile, 0, int'(PASS), int'(ERR_NONE));
        run_case(4, profile, 0, int'(PASS), int'(ERR_NONE));
        run_case(6, profile, 0, int'(PASS), int'(ERR_NONE));
      end
      run_case(1, 0, 1, int'(FAIL), int'(ERR_READ));
      run_case(1, 0, 2, int'(FAIL), int'(ERR_TIMEOUT));
      run_case(6, 0, 0, int'(PASS), int'(ERR_NONE));
    end
    $display("PROTO_SIM_PASS historical=%0d", HISTORICAL);
    $finish;
  end

  initial begin
    #20_000_000;
    $fatal(1, "simulation watchdog expired");
  end
endmodule
