`include "uvm_macros.svh"

import uvm_pkg::*;
import dc_uvm_pkg::*;

class dc_s1b02_test extends dc_test;
  `uvm_component_utils(dc_s1b02_test)

  function new(string name = "dc_s1b02_test",
               uvm_component parent = null);
    super.new(name, parent);
  endfunction

  function void end_of_elaboration_phase(uvm_phase phase);
    super.end_of_elaboration_phase(phase);

    env.scb.expected_cpu_req_count  = 25;
    env.scb.expected_cpu_done_count = 25;
    env.scb.expected_fetch_count    = 1;
    env.scb.expected_ack_count      = 1;
    env.scb.expected_store_count    = 12;

    env.cov.require_s1b02_bins      = 1'b1;
  endfunction

  task run_phase(uvm_phase phase);
    dc_s1b02_sequence seq;

    phase.raise_objection(this);

    vif.reset_the_dut();

    seq = dc_s1b02_sequence::type_id::create("seq");
    seq.start(env.cpu_agent.sequencer);
    wait (env.scb.scenario_done);

    phase.drop_objection(this);
  endtask

endclass
