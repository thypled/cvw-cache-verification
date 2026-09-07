class dc_cov extends uvm_subscriber #(dc_event);
  `uvm_component_utils(dc_cov)

  function new(string name = "dc_cov",
               uvm_component parent = null);
    super.new(name, parent);
  endfunction

  function void write(dc_event ev);
    // Placeholder: add event-driven covergroups with S1B operations.
  endfunction

endclass
