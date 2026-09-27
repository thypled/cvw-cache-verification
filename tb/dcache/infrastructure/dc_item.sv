class dc_item extends uvm_sequence_item;

  rand dc_op_e   op;
  rand dc_addr_t addr;
  rand dc_word_t wdata;
  rand dc_mask_t mask;
  rand int unsigned gap_cycles;
  // Explicit opt-in: one current M item plus one promised E address.
  bit pipelined;
  bit e_preview_valid;
  dc_addr_t e_preview_addr;
  int stall_cycles;

  // Existing sequences retain zero extra idle cycles unless explicitly overridden.
  constraint default_gap_c { soft gap_cycles == 0; }

  `uvm_object_utils_begin(dc_item)
    `uvm_field_enum(dc_op_e, op, UVM_DEFAULT)
    `uvm_field_int(addr,       UVM_HEX)
    `uvm_field_int(wdata,      UVM_HEX)
    `uvm_field_int(mask,       UVM_BIN)
    `uvm_field_int(gap_cycles, UVM_DEC)
    `uvm_field_int(pipelined, UVM_BIN)
    `uvm_field_int(e_preview_valid, UVM_BIN)
    `uvm_field_int(e_preview_addr, UVM_HEX)
    `uvm_field_int(stall_cycles, UVM_DEC)
  `uvm_object_utils_end

  function new(string name = "dc_item");
    super.new(name);
    pipelined = 0;
    e_preview_valid = 0;
    e_preview_addr = '0;
    stall_cycles = 0;
  endfunction

endclass
