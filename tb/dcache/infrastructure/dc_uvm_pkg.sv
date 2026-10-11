package dc_uvm_pkg;
  import uvm_pkg::*;
  `include "uvm_macros.svh"

  import dc_cfg_pkg::*;

  // Common transaction and sequence base.
  `include "dc_item.sv"
  `include "common/dc_base_sequence.sv"

  // Directed scenarios: SV01, S1B and S3.
  `include "directed/dc_sv01_sequence.sv"
  `include "directed/dc_s1b_sequence.sv"
  `include "directed/dc_s1b02_sequence.sv"
  `include "directed/dc_s1b03_sequence.sv"
  `include "directed/dc_s1b04a_sequence.sv"
  `include "directed/dc_s1b04b_sequence.sv"
  `include "directed/dc_s1b04c_sequence.sv"
  `include "directed/dc_s1b05_sequence.sv"
  `include "directed/dc_pipeline_sanity_sequence.sv"
  `include "directed/dc_s3_h1_sequence.sv"
  `include "directed/dc_s3_h2_sequence.sv"

  // Agents, reference model, checking, coverage, and responder.
  `include "dc_driver.sv"
  `include "dc_event.sv"
  `include "dc_model.sv"

  // Common planning/initialization helpers depend on Model.
  `include "dc_cmo_stream.sv"
  `include "common/dc_cmo_range_sequence.sv"
  `include "common/dc_init_set_sequence.sv"

  // Random scenarios.
  `include "random/dc_set_random_sequence.sv"

  `include "dc_monitor.sv"
  `include "dc_scb.sv"
  `include "dc_cmo_random_scb.sv"
  `include "dc_cov.sv"
  `include "dc_cpu_agent.sv"
  `include "dc_mem_responder.sv"

endpackage
