class dc_event extends uvm_sequence_item;
  `uvm_object_utils(dc_event)

  dc_event_kind_e kind;

  dc_op_e   op;
  dc_addr_t addr;

  dc_word_t data;
  dc_word_t wdata;
  dc_mask_t mask;

  longint unsigned op_id;
  longint unsigned bus_id;
  longint unsigned epoch;

  dc_beat_t beat_index;
  dc_line_t line;

  longint unsigned cycle;

  function new(string name = "dc_event");
    super.new(name);
    epoch = 0;
  endfunction
endclass
