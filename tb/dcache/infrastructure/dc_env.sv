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

  function void check_phase(uvm_phase phase);
    super.check_phase(phase);

    if (!mem_responder.is_idle())
      `uvm_error("DC_DRAIN", "Responder is not idle at end of test")
    if (!cpu_agent.monitor.is_idle())
      `uvm_error("DC_DRAIN", "Monitor still owns a CPU/bus transaction or reset")
    if (!cpu_agent.driver.is_idle())
      `uvm_error("DC_DRAIN", "Driver still owns an item, E promise or reset")

    // Compare external memory only. Dirty resident lines need not be written back.
    // Each side retains its own storage; absent bytes have the shared initial value.
    foreach (scb.model.expected_mem[addr]) begin
      if (mem_responder.read_backing_byte(addr) !== scb.model.expected_mem[addr])
        `uvm_error("DC_MEMORY", $sformatf(
          "External byte mismatch at %h: actual=%h expected=%h",
          addr, mem_responder.backing_mem[addr], scb.model.expected_mem[addr]))
    end
    foreach (mem_responder.backing_mem[addr]) begin
      if (!scb.model.expected_mem.exists(addr) &&
          (mem_responder.backing_mem[addr] !== dc_cfg_pkg::initial_byte(addr)))
        `uvm_error("DC_MEMORY", $sformatf(
          "Unexpected external byte change at %h: actual=%h initial=%h",
          addr, mem_responder.backing_mem[addr], dc_cfg_pkg::initial_byte(addr)))
    end
  endfunction

endclass
