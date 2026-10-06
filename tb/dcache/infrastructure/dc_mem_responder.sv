class dc_mem_responder extends uvm_component;
  `uvm_component_utils(dc_mem_responder)

  virtual dc_if vif;

  // Extra wait cycles; configure before run_phase. Zero preserves SV01 timing.
  int unsigned first_delay;
  int unsigned beat_gap;
  int unsigned last_delay;

  typedef enum logic [2:0] {
    BUS_IDLE,
    BUS_FIRST_WAIT,
    BUS_SERVICE_BEAT,
    BUS_GAP_WAIT,
    BUS_LAST_WAIT,
    BUS_ACK
  } bus_state_t;

  bus_state_t state;

  byte unsigned backing_mem[dc_addr_t];

  logic                  pending_bus;
  dc_addr_t              latched_bus_addr;
  logic [LOGBWPL-1:0]    responder_beat;
  dc_line_t              writeback_line;
  bit                    is_writeback;
  int unsigned           wait_remaining;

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

    first_delay = 0;
    beat_gap    = 0;
    last_delay  = 0;

    if (!uvm_config_db #(virtual dc_if)::get(
            this, "", "vif", vif)) begin
      `uvm_fatal("DC_MEM", "Failed to get virtual dc_if")
    end
  endfunction

  function void init_memory();
    backing_mem.delete();
  endfunction

  function bit is_idle();
    return (state == BUS_IDLE) && !pending_bus;
  endfunction

  task reset_responder();
    state            = BUS_IDLE;
    pending_bus      = 1'b0;
    latched_bus_addr = '0;
    responder_beat   = '0;
    writeback_line   = '0;
    is_writeback     = 1'b0;
    wait_remaining   = 0;

    vif.CacheBusAck = 1'b0;
    vif.SelBusBeat  = 1'b0;
    vif.BeatCount   = '0;
    vif.FetchBuffer = '0;
    vif.tb_bus_beat_valid = 1'b0;
    vif.tb_bus_beat_index = '0;
    vif.tb_bus_beat_data  = '0;
  endtask

  // Called either with the last serviced beat (zero delay), or after LAST_WAIT.
  task acknowledge_bus();
    if (is_writeback)
      write_backing_line(latched_bus_addr, writeback_line);

    vif.CacheBusAck = 1'b1;
    vif.SelBusBeat  = 1'b0;
    state = BUS_ACK;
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

            // A completed M may still be on the pins while the posedge SRAM
            // read has already switched to E. Its post-edge apparent miss is
            // not a new CPU request. Do not accept that transient at the same
            // negedge on which the driver withdraws/replaces M.
            // Busy CBO/WB/FETCH edges remain eligible, preserving service timing.
            if (!(((|vif.mon_cb.CacheRW) || (|vif.mon_cb.CMOpM) || vif.mon_cb.FlushCache) &&
                  vif.mon_cb.CacheStall === 1'b0 && vif.mon_cb.Stall === 1'b0) &&
                ((vif.CacheBusRW == 2'b10) ||
                 (vif.CacheBusRW == 2'b01))) begin
              if ((vif.CacheBusRW == 2'b10) &&
                  (vif.CacheBusAdr[OFFSET_BITS-1:0] != '0)) begin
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
              is_writeback     = (vif.CacheBusRW == 2'b01);

              if (is_writeback) begin
                writeback_line = '0;
                // Select word 0 now so it is stable before the first capture.
                vif.SelBusBeat = 1'b1;
              end

              wait_remaining = first_delay;
              state = (first_delay == 0) ? BUS_SERVICE_BEAT : BUS_FIRST_WAIT;
            end
          end

          BUS_FIRST_WAIT, BUS_GAP_WAIT: begin
            // No service and no beat pulse on these edges.
            if (wait_remaining == 1) begin
              wait_remaining = 0;
              state = BUS_SERVICE_BEAT;
            end
            else
              wait_remaining--;
          end

          BUS_SERVICE_BEAT: begin
            if (is_writeback) begin
              writeback_line[
                responder_beat*WORDLEN +: WORDLEN
              ] = vif.ReadDataWord;
              vif.tb_bus_beat_valid = 1'b1;
              vif.tb_bus_beat_index = responder_beat;
              vif.tb_bus_beat_data  = vif.ReadDataWord;
            end
            else begin
              vif.SelBusBeat = 1'b0;
              vif.BeatCount = responder_beat;
              vif.FetchBuffer[
                responder_beat*WORDLEN +: WORDLEN
              ] = read_backing_word(
                    latched_bus_addr + responder_beat * (WORDLEN / 8)
                  );
            end

            if (responder_beat == LAST_BEAT) begin
              if (last_delay == 0)
                acknowledge_bus();
              else begin
                wait_remaining = last_delay;
                state = BUS_LAST_WAIT;
              end
            end
            else begin
              responder_beat++;
              // WB selects the next word ahead of capture, as in the baseline.
              if (is_writeback)
                vif.BeatCount = responder_beat;

              wait_remaining = beat_gap;
              state = (beat_gap == 0) ? BUS_SERVICE_BEAT : BUS_GAP_WAIT;
            end
          end

          BUS_LAST_WAIT: begin
            // Baseline ACK shares the last beat edge: delay N moves it N edges.
            if (wait_remaining == 1) begin
              wait_remaining = 0;
              acknowledge_bus();
            end
            else
              wait_remaining--;
          end

          BUS_ACK: begin
            vif.CacheBusAck = 1'b0;
            vif.SelBusBeat  = 1'b0;
            vif.BeatCount  = '0;

            pending_bus = 1'b0;
            state       = BUS_IDLE;
          end
        endcase
      end
    end
  endtask

endclass
