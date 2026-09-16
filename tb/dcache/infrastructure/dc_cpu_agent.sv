class dc_cpu_agent extends uvm_agent;
    `uvm_component_utils(dc_cpu_agent)

    function new(string name = "dc_cpu_agent", uvm_component parent = null);
        super.new(name, parent);
    endfunction

    uvm_sequencer #(dc_item) sequencer;
    dc_driver driver;
    dc_monitor monitor;

    function void build_phase(uvm_phase phase);
        super.build_phase(phase);
        sequencer = uvm_sequencer #(dc_item)::type_id::create(
            "sequencer", this
        );
        driver = dc_driver::type_id::create(
            "driver", this
        );
        monitor = dc_monitor::type_id::create(
            "monitor", this
        );
    endfunction

    function void connect_phase(uvm_phase phase);
        super.connect_phase(phase);
        driver.seq_item_port.connect(
            sequencer.seq_item_export
        );
    endfunction

endclass
