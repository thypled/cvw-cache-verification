class dc_mem_responder extends uvm_component;
  `uvm_component_utils(dc_mem_responder)

  virtual dc_if vif;

  typedef enum logic [1:0] {
    BUS_IDLE,
    BUS_FILL,
    BUS_ACK
  } bus_state_t;

  bus_state_t state;

  dc_word_t backing_mem [0:NUM_BEATS-1];

  logic                  pending_bus;
  dc_addr_t              latched_bus_addr;
  logic [LOGBWPL-1:0]    responder_beat;

  function new(string name = "dc_mem_responder",
               uvm_component parent = null);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);

    if (!uvm_config_db #(virtual dc_if)::get(
            this, "", "vif", vif)) begin
      `uvm_fatal("DC_MEM", "Failed to get virtual dc_if")
    end
  endfunction

  function void init_memory();
    for (int i = 0; i < NUM_BEATS; i++) begin
      backing_mem[i] = reference_word(i);
    end
  endfunction

  task reset_responder();
    state            = BUS_IDLE;
    pending_bus      = 1'b0;
    latched_bus_addr = '0;
    responder_beat   = '0;

    vif.CacheBusAck = 1'b0;
    vif.SelBusBeat  = 1'b0;
    vif.BeatCount   = '0;
    vif.FetchBuffer = '0;
  endtask

  task run_phase(uvm_phase phase);
    init_memory();
    reset_responder();

    forever begin
      @(negedge vif.clk);

      if (vif.reset) begin
        reset_responder();
      end
      else begin
        // ACK is a pulse.
        vif.CacheBusAck = 1'b0;

        // S1A only supports clean load/refill.
        if (vif.CacheBusRW[0]) begin
          `uvm_fatal(
            "DC_MEM",
            "Unexpected bus write during S1A"
          )
        end

        case (state)

          BUS_IDLE: begin
            vif.SelBusBeat = 1'b0;
            vif.BeatCount  = '0;

            if (vif.CacheBusRW == 2'b10) begin
              pending_bus      = 1'b1;
              latched_bus_addr = vif.CacheBusAdr;
              responder_beat   = '0;

              if (vif.CacheBusAdr[OFFSET_BITS-1:0] != '0) begin
                `uvm_fatal(
                  "DC_MEM",
                  $sformatf(
                    "Unaligned CacheBusAdr: %h",
                    vif.CacheBusAdr
                  )
                )
              end

              state = BUS_FILL;
            end
          end

          BUS_FILL: begin
            vif.SelBusBeat = 1'b0;
            vif.BeatCount  = responder_beat;

            vif.FetchBuffer[
              responder_beat*WORDLEN +: WORDLEN
            ] = backing_mem[responder_beat];

            if (responder_beat == LAST_BEAT) begin
              vif.CacheBusAck = 1'b1;
              state = BUS_ACK;
            end
            else begin
              responder_beat++;
            end
          end

          BUS_ACK: begin
            vif.CacheBusAck = 1'b0;
            vif.SelBusBeat  = 1'b0;
            vif.BeatCount   = '0;

            pending_bus = 1'b0;
            state       = BUS_IDLE;
          end

        endcase
      end
    end
  endtask

endclass
