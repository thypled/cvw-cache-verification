`include "uvm_macros.svh"
import uvm_pkg::*;
import dc_uvm_pkg::*;

class dc_pipeline_sanity_test extends dc_test;
  `uvm_component_utils(dc_pipeline_sanity_test)

  function new(string name = "dc_pipeline_sanity_test", uvm_component parent = null);
    super.new(name, parent);
  endfunction

  function void end_of_elaboration_phase(uvm_phase phase);
    super.end_of_elaboration_phase(phase);
    env.scb.expected_cpu_req_count = 20;
    env.scb.expected_cpu_done_count = 20;
    env.scb.expected_store_count = 5;
    env.scb.expected_flush_count = 0;
    env.scb.expected_fetch_count = 3;
    env.scb.expected_writeback_count = 0;
    env.scb.expected_wb_beat_count = 0;
    env.scb.expected_ack_count = 3;
  endfunction

  task run_phase(uvm_phase phase);
    dc_pipeline_sanity_sequence seq;
    phase.raise_objection(this);
    vif.reset_the_dut();
    seq = dc_pipeline_sanity_sequence::type_id::create("seq");
    seq.start(env.cpu_agent.sequencer);
    wait_for_drain();
    phase.drop_objection(this);
  endtask

  function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    if (env.cpu_agent.driver.pipe_requests != 16 ||
        env.cpu_agent.driver.adjacent_handoffs != 8 ||
        env.cpu_agent.driver.setup_bubbles != 8 ||
        env.cpu_agent.driver.held_cycles != 4)
      `uvm_error("DC_PIPE_SANITY", "Expected 16 pipeline requests, 8 adjacent handoffs, 8 setups and 4 held cycles")
  endfunction
endclass
