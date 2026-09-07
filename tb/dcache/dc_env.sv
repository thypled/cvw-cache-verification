`include "uvm_macros.svh"

import uvm_pkg::*;
import dc_uvm_pkg::*;

class dc_env extends uvm_env;
  `uvm_component_utils(dc_env)

  dc_cpu_agent cpu_agent;
  dc_mem_responder mem_responder;
  dc_scb scb;
  dc_cov cov;

  function new(string name = "dc_env",
               uvm_component parent = null);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    cpu_agent = dc_cpu_agent::type_id::create("cpu_agent", this);
    mem_responder = dc_mem_responder::type_id::create(
      "mem_responder", this
    );
    scb = dc_scb::type_id::create("scb", this);
    cov = dc_cov::type_id::create("cov", this);
  endfunction

  function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    cpu_agent.monitor.ap.connect(scb.analysis_export);
    cpu_agent.monitor.ap.connect(cov.analysis_export);
  endfunction

endclass
