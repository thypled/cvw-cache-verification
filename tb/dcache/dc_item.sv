class dc_item extends uvm_sequence_item;

  rand dc_op_e   op;
  rand dc_addr_t addr;

  `uvm_object_utils_begin(dc_item)
    `uvm_field_enum(dc_op_e, op, UVM_DEFAULT)
    `uvm_field_int(addr, UVM_HEX)
  `uvm_object_utils_end

  function new(string name = "dc_item");
    super.new(name);
  endfunction

endclass