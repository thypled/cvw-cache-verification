`include "uvm_macros.svh"

import uvm_pkg::*;
import dc_uvm_pkg::*;

class dc_test extends uvm_test;
  `uvm_component_utils(dc_test)

  dc_env env;
  virtual dc_if vif;

  function new(string name = "dc_test",
               uvm_component parent = null);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);

    env = dc_env::type_id::create("env", this);

    if (!uvm_config_db #(virtual dc_if)::get(this, "", "vif", vif)) begin
      `uvm_fatal("DC_TEST", "Failed to get virtual dc_if")
    end
  endfunction

  task run_phase(uvm_phase phase);
    dc_sv01_sequence seq;

    phase.raise_objection(this);

    vif.reset_the_dut();

    seq = dc_sv01_sequence::type_id::create("seq");
    seq.start(env.cpu_agent.sequencer);
    wait (env.scb.scenario_done);

    phase.drop_objection(this);
  endtask

endclass
