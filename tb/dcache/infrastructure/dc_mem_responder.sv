class dc_mem_responder extends uvm_component;
  `uvm_component_utils(dc_mem_responder)

  virtual dc_if vif;

  typedef enum logic [1:0] {
    BUS_IDLE,
    BUS_FILL,
    BUS_ACK,
    BUS_WB
  } bus_state_t;

  bus_state_t state;

  byte unsigned backing_mem[dc_addr_t];

  logic                  pending_bus;
  dc_addr_t              latched_bus_addr;
  logic [LOGBWPL-1:0]    responder_beat;
  dc_line_t              writeback_line;

  function new(string name = "dc_mem_responder",
               uvm_component parent = null);
    super.new(name, parent);
  endfunction

  function automatic byte unsigned read_backing_byte(
      input dc_addr_t addr
  );
    if (!backing_mem.exists(addr))
      backing_mem[addr] = initial_byte(addr);

    return backing_mem[addr];
  endfunction

  function automatic dc_word_t read_backing_word(
      input dc_addr_t addr
  );
    dc_word_t result;

    result = '0;

    for (int b = 0; b < WORDLEN/8; b++)
      result[8*b +: 8] = read_backing_byte(addr + b);

    return result;
  endfunction

  function automatic void write_backing_line(
      input dc_addr_t addr,
      input dc_line_t line
  );
    dc_addr_t base;

    base = line_addr(addr);

    for (int b = 0; b < LINELEN/8; b++) begin
      backing_mem[base + b] = line[8*b +: 8];
    end
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);

    if (!uvm_config_db #(virtual dc_if)::get(
            this, "", "vif", vif)) begin
      `uvm_fatal("DC_MEM", "Failed to get virtual dc_if")
    end
  endfunction

  function void init_memory();
    backing_mem.delete();
  endfunction

  task reset_responder();
    state            = BUS_IDLE;
    pending_bus      = 1'b0;
    latched_bus_addr = '0;
    responder_beat   = '0;
    writeback_line   = '0;

    vif.CacheBusAck = 1'b0;
    vif.SelBusBeat  = 1'b0;
    vif.BeatCount   = '0;
    vif.FetchBuffer = '0;
    vif.tb_bus_beat_valid = 1'b0;
    vif.tb_bus_beat_index = '0;
    vif.tb_bus_beat_data  = '0;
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
        vif.tb_bus_beat_valid = 1'b0;

        case (state)

          BUS_IDLE: begin
            vif.SelBusBeat = 1'b0;
            vif.BeatCount  = '0;

            if (vif.CacheBusRW == 2'b10) begin
              if (vif.CacheBusAdr[OFFSET_BITS-1:0] != '0) begin
                `uvm_fatal(
                  "DC_MEM",
                  $sformatf(
                    "Unaligned CacheBusAdr: %h",
                    vif.CacheBusAdr
                  )
                )
              end

              pending_bus      = 1'b1;
              latched_bus_addr = line_addr(vif.CacheBusAdr);
              responder_beat   = '0;

              state = BUS_FILL;
            end

            if (vif.CacheBusRW == 2'b01) begin

              pending_bus = 1'b1;
              latched_bus_addr = line_addr(vif.CacheBusAdr);
              responder_beat = '0;
              writeback_line = '0;
              vif.SelBusBeat = 1;
              vif.BeatCount = '0;

              state = BUS_WB;
            end
          end

          BUS_FILL: begin
            vif.SelBusBeat = 1'b0;
            vif.BeatCount  = responder_beat;

            vif.FetchBuffer[
              responder_beat*WORDLEN +: WORDLEN
            ] = read_backing_word(
                  latched_bus_addr + responder_beat * (WORDLEN / 8)
                );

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

          BUS_WB: begin

            writeback_line[
              responder_beat*WORDLEN +: WORDLEN
            ] = vif.ReadDataWord;
            vif.tb_bus_beat_valid = 1'b1;
            vif.tb_bus_beat_index = responder_beat;
            vif.tb_bus_beat_data  = vif.ReadDataWord;

            if (responder_beat == LAST_BEAT) begin

              write_backing_line(
                latched_bus_addr,
                writeback_line
              );

              vif.CacheBusAck = 1'b1;
              vif.SelBusBeat  = 1'b0;

              state = BUS_ACK;
            end
            else begin
              responder_beat++;
              vif.BeatCount = responder_beat;
            end

          end
        endcase
      end
    end
  endtask

endclass
