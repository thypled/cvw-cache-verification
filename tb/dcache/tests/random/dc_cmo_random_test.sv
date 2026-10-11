`include "uvm_macros.svh"
import uvm_pkg::*;
import dc_uvm_pkg::*;

class dc_cmo_random_test extends dc_test;
  `uvm_component_utils(dc_cmo_random_test)

  int rounds = 4, operations = 256, pool_size = 8, selected_set = -1;
  int initial_valid = -1, initial_dirty = -1, pipeline = 1;

  function new(string name = "dc_cmo_random_test", uvm_component parent = null);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    dc_scb::type_id::set_type_override(dc_cmo_random_scb::get_type());
    super.build_phase(phase);
  endfunction

  function void end_of_elaboration_phase(uvm_phase phase);
    uvm_report_server server;
    super.end_of_elaboration_phase(phase);
    void'($value$plusargs("DC_RANDOM_ROUNDS=%d", rounds));
    void'($value$plusargs("DC_RANDOM_OPS=%d", operations));
    void'($value$plusargs("DC_RANDOM_POOL=%d", pool_size));
    void'($value$plusargs("DC_RANDOM_SET=%d", selected_set));
    void'($value$plusargs("DC_RANDOM_VALID=%d", initial_valid));
    void'($value$plusargs("DC_RANDOM_DIRTY=%d", initial_dirty));
    void'($value$plusargs("DC_RANDOM_PIPE=%d", pipeline));
    if (rounds < 1 || rounds > 64 || operations < 1 || operations > 4096 ||
        pool_size < dc_cfg_pkg::NUMWAYS+1 || pool_size > 32 ||
        selected_set < -1 || selected_set >= dc_cfg_pkg::NUMSETS ||
        initial_valid < -1 || initial_valid > dc_cfg_pkg::NUMWAYS ||
        initial_dirty < -1 || initial_dirty > dc_cfg_pkg::NUMWAYS ||
        (initial_dirty >= 0 && (initial_valid < 0 || initial_dirty > initial_valid)) ||
        !(pipeline inside {0,1}))
      `uvm_fatal("DC_RANDOM_CFG", "Invalid random configuration; fixed dirty requires fixed valid")
    if (env.scb.inject_expected_byte || env.scb.inject_drop_wb_beat)
      `uvm_fatal("DC_RANDOM_CFG", "Random v1 excludes checker fault injection")
    // The first mismatch can desynchronize reference replacement history.
    // Stop there; do not count subsequent speculative coverage as a pass.
    server = uvm_report_server::get_server();
    server.set_max_quit_count(1);
  endfunction

  task run_phase(uvm_phase phase);
    dc_cmo_stream stream;
    dc_cmo_random_scb scb;
    dc_init_set_sequence initializers[$];
    dc_set_random_sequence randomizers[$];
    dc_init_set_sequence init_seq;
    dc_set_random_sequence random_seq;
    dc_cfg_pkg::dc_set_t s;
    phase.raise_objection(this);
    stream = dc_cmo_stream::type_id::create("stream");
    if (!$cast(scb, env.scb))
      `uvm_fatal("DC_RANDOM_CFG", "Random scoreboard override was not applied")
    `uvm_info("DC_RANDOM_CONFIG", $sformatf(
      "rounds=%0d ops=%0d pool=%0d set=%0d valid=%0d dirty=%0d pipe=%0d",
      rounds, operations, pool_size, selected_set, initial_valid, initial_dirty, pipeline), UVM_LOW)
    // All construction is zero-time and reference-only. The live scoreboard
    // starts empty after the one startup reset, independently of the planner.
    for (int r = 0; r < rounds; r++) begin
      s = dc_cfg_pkg::dc_set_t'((selected_set < 0) ? $urandom_range(0, dc_cfg_pkg::NUMSETS-1) : selected_set);
      init_seq = dc_init_set_sequence::type_id::create($sformatf("init_%0d", r));
      init_seq.build_stream(stream, s, pool_size, initial_valid, initial_dirty);
      random_seq = dc_set_random_sequence::type_id::create($sformatf("random_%0d", r));
      random_seq.build_stream(stream, s, init_seq.pool, operations, pipeline != 0);
      initializers.push_back(init_seq);
      randomizers.push_back(random_seq);
    end
    scb.configure(stream);
    stream.report_plan();
    vif.reset_the_dut();
    for (int r = 0; r < rounds; r++) begin
      initializers[r].start(env.cpu_agent.sequencer);
      randomizers[r].start(env.cpu_agent.sequencer);
    end
    wait_for_drain();
    phase.drop_objection(this);
  endtask
endclass
