package dc_uvm_pkg;
  import uvm_pkg::*;
  `include "uvm_macros.svh"

  import dc_cfg_pkg::*;

  // Shared transaction and sequence base; SV01 baseline.
  `include "dc_item.sv"
  `include "common/dc_base_sequence.sv"
  `include "sv01/dc_sv01_sequence.sv"

  // S1B: load/store, eviction/refetch and FLUSH_ALL.
  `include "s1b/dc_s1b_sequence.sv"
  `include "s1b/dc_s1b02_sequence.sv"
  `include "s1b/dc_s1b03_sequence.sv"
  `include "s1b/dc_s1b04a_sequence.sv"
  `include "s1b/dc_s1b04b_sequence.sv"
  `include "s1b/dc_s1b04c_sequence.sv"
  `include "s1b/dc_s1b05_sequence.sv"

  // S3: pipeline scheduling and H1/H2 history.
  `include "s3/dc_pipeline_sanity_sequence.sv"
  `include "s3/dc_s3_h1_sequence.sv"
  `include "s3/dc_s3_h2_sequence.sv"

  // Agents, reference model, checking, coverage, and responder.
  `include "dc_driver.sv"
  `include "dc_event.sv"
  `include "dc_model.sv"

  // S4: planning depends on Model; dispatch base precedes both sequences.
  `include "dc_cmo_stream.sv"
  `include "s4/dc_cmo_range_sequence.sv"
  `include "s4/dc_init_set_sequence.sv"
  `include "s4/dc_set_random_sequence.sv"

  `include "dc_monitor.sv"
  `include "dc_scb.sv"
  `include "dc_cmo_random_scb.sv"
  `include "dc_cov.sv"
  `include "dc_cpu_agent.sv"
  `include "dc_mem_responder.sv"

endpackage
