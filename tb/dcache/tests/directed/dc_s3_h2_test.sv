`include "uvm_macros.svh"
import uvm_pkg::*;
import dc_uvm_pkg::*;
class dc_s3_h2_test extends dc_test;
  `uvm_component_utils(dc_s3_h2_test)
  string case_id;
  function new(string name="dc_s3_h2_test",uvm_component parent=null); super.new(name,parent); endfunction
  function void end_of_elaboration_phase(uvm_phase phase);
    super.end_of_elaboration_phase(phase);
    if (!$value$plusargs("DC_S3_CASE=%s",case_id)) case_id="H2_DIFF_3";
    if (case_id=="PLRU_DISTINGUISH") begin
      env.scb.expected_cpu_req_count=15; env.scb.expected_cpu_done_count=15;
      env.scb.expected_store_count=4; env.scb.expected_fetch_count=6;
      env.scb.expected_writeback_count=2; env.scb.expected_wb_beat_count=16;
      env.scb.expected_ack_count=8;
    end else begin
      env.scb.expected_cpu_req_count=32; env.scb.expected_cpu_done_count=32;
      env.scb.expected_store_count=8; env.scb.expected_fetch_count=12;
      env.scb.expected_writeback_count=4; env.scb.expected_wb_beat_count=32;
      env.scb.expected_ack_count=16;
    end
    env.scb.expected_flush_count=0;
  endfunction
  task run_phase(uvm_phase phase);
    dc_s3_h2_sequence seq;
    phase.raise_objection(this); vif.reset_the_dut();
    seq=dc_s3_h2_sequence::type_id::create("seq"); seq.start(env.cpu_agent.sequencer);
    wait_for_drain(); phase.drop_objection(this);
  endtask
  function void check_phase(uvm_phase phase);
    int holds;
    super.check_phase(phase);
    if (case_id!="PLRU_DISTINGUISH") begin
      holds=(case_id=="H2_CONTROL")?0:(case_id=="H2_DIFF_1")?1:3;
      if (env.cpu_agent.driver.pipe_requests!=2 || env.cpu_agent.driver.adjacent_handoffs!=1 ||
          env.cpu_agent.driver.setup_bubbles!=1 || env.cpu_agent.driver.held_cycles!=holds)
        `uvm_error("DC_S3_PIPE","H2 scheduling counts differ from 2/1/1/holds")
    end
  endfunction
endclass
