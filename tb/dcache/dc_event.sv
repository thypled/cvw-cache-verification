class dc_event extends uvm_sequence_item;
    `uvm_object_utils(dc_event)

    dc_event_kind_e kind;
    dc_op_e         op;
    dc_addr_t       addr;
    dc_word_t       data;
    longint unsigned cycle;

    function new(string name = "dc_event");
        super.new(name);
    endfunction
endclass