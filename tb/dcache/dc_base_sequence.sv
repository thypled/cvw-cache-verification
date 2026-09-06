class dc_base_sequence extends uvm_sequence #(dc_item);
    `uvm_object_utils(dc_base_sequence)

    function new(string name = "dc_base_sequence");
        super.new(name);
    endfunction

endclass