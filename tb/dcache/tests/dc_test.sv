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

  function void end_of_elaboration_phase(uvm_phase phase);
    string checker_fault;

    super.end_of_elaboration_phase(phase);

    // Reuse existing scenarios with fixed wait scripts; no config object needed.
    void'($value$plusargs("DC_FIRST_DELAY=%d", env.mem_responder.first_delay));
    void'($value$plusargs("DC_BEAT_GAP=%d", env.mem_responder.beat_gap));
    void'($value$plusargs("DC_LAST_DELAY=%d", env.mem_responder.last_delay));

    // Separate expected-fail runs; absent plusarg leaves both faults disabled.
    if ($value$plusargs("DC_CHECKER_FAULT=%s", checker_fault)) begin
      case (checker_fault)
        "expected_byte": env.scb.inject_expected_byte = 1'b1;
        "drop_wb_beat":  env.scb.inject_drop_wb_beat = 1'b1;
        default:
          `uvm_fatal("DC_INJECT", $sformatf("Unknown checker fault: %s", checker_fault))
      endcase
    end
  endfunction

  function void start_of_simulation_phase(uvm_phase phase);
    super.start_of_simulation_phase(phase);

    if (env.scb.inject_expected_byte && env.scb.inject_drop_wb_beat)
      `uvm_fatal("DC_INJECT", "Select only one checker fault per expected-fail run")

    // Derived tests may override fields after super.end_of_elaboration_phase().
    // Sample once, after all end-of-elaboration configuration has finished.
    env.cov.sample_delay_config(
      env.mem_responder.first_delay,
      env.mem_responder.beat_gap,
      env.mem_responder.last_delay
    );

    `uvm_info(
      "DC_TEST",
      $sformatf("Memory extra waits: first=%0d gap=%0d last=%0d",
                env.mem_responder.first_delay,
                env.mem_responder.beat_gap,
                env.mem_responder.last_delay),
      UVM_LOW
    )
  endfunction

  task wait_for_drain();
    // CPU operations already have watchdogs. Bound the remaining monitor/SCB
    // completion and responder cleanup after the sequence returns as well.
    for (int unsigned cycles = 0;
         cycles < dc_cfg_pkg::DRAIN_TIMEOUT_CYCLES; cycles++) begin
      // Responder state is settled here, after its negedge update.
      @(posedge vif.clk);
      if (env.scb.scenario_done && env.mem_responder.is_idle())
        return;
    end

    `uvm_fatal(
      "DC_DRAIN",
      $sformatf("Drain timeout: scenario_done=%0b responder_state=%0d pending_bus=%0b",
                env.scb.scenario_done,
                env.mem_responder.state,
                env.mem_responder.pending_bus)
    )
  endtask

  task run_phase(uvm_phase phase);
    dc_sv01_sequence seq;

    phase.raise_objection(this);

    vif.reset_the_dut();

    seq = dc_sv01_sequence::type_id::create("seq");
    seq.start(env.cpu_agent.sequencer);
    wait_for_drain();

    phase.drop_objection(this);
  endtask

endclass
