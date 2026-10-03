`include "uvm_macros.svh"

import uvm_pkg::*;
import dc_uvm_pkg::*;

class dc_s3_h1_test extends dc_test;
  `uvm_component_utils(dc_s3_h1_test)

  function new(string name = "dc_s3_h1_test",
               uvm_component parent = null);
    super.new(name, parent);
  endfunction

  function void end_of_elaboration_phase(uvm_phase phase);
    super.end_of_elaboration_phase(phase);

    // Per selected H1_EQ/NEQ_w0..w3 case:
    // 8 warm LOADs + STORE + follower LOAD + 2 shaping LOADs +
    // full-set miss LOAD + target refetch LOAD = 14 CPU requests/dones.
    // FETCH: 8 warm lines + S_NEW miss + target refetch = 10.
    // The dirty target is the sole WB victim: 8 beats and one WB compare.
    env.scb.expected_cpu_req_count   = 14;
    env.scb.expected_cpu_done_count  = 14;
    env.scb.expected_store_count     = 1;
    env.scb.expected_flush_count     = 0;
    env.scb.expected_fetch_count     = 10;
    env.scb.expected_writeback_count = 1;
    env.scb.expected_wb_beat_count   = 8;
    env.scb.expected_ack_count       = 11;
  endfunction

  task run_phase(uvm_phase phase);
    dc_s3_h1_sequence seq;

    phase.raise_objection(this);
    vif.reset_the_dut();

    seq = dc_s3_h1_sequence::type_id::create("seq");
    seq.start(env.cpu_agent.sequencer);
    wait_for_drain();

    phase.drop_objection(this);
  endtask

  function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    if (env.cpu_agent.driver.pipe_requests != 2 ||
        env.cpu_agent.driver.adjacent_handoffs != 0 ||
        env.cpu_agent.driver.setup_bubbles != 2 ||
        env.cpu_agent.driver.held_cycles != 0)
      `uvm_error("DC_S3_H1", $sformatf(
        {"H1 pipeline accounting mismatch: requests=%0d adjacent=%0d setup=%0d held=%0d ",
         "(expected 2/0/2/0)"},
        env.cpu_agent.driver.pipe_requests,
        env.cpu_agent.driver.adjacent_handoffs,
        env.cpu_agent.driver.setup_bubbles,
        env.cpu_agent.driver.held_cycles))
  endfunction

endclass
