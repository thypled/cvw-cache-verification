class dc_cov extends uvm_subscriber #(dc_event);
  `uvm_component_utils(dc_cov)

  dc_mask_t sample_mask;
  dc_beat_t sample_word;

  typedef enum {
    DC_PATH_CACHE_ONLY,
    DC_PATH_FETCH_ONLY,
    DC_PATH_WB_FETCH,
    DC_PATH_OTHER
  } dc_path_e;

  bit active_valid;
  longint unsigned active_op_id;
  dc_op_e active_op;
  bit active_saw_fetch;
  bit active_saw_wb;
  dc_op_e sample_op;
  dc_path_e sample_path;

  typedef enum {
    DC_WB_EVICTION,
    DC_WB_FLUSH
  } dc_wb_source_e;

  bit active_wb_valid;
  longint unsigned active_wb_bus_id;
  dc_wb_source_e active_wb_source;
  dc_wb_source_e sample_wb_source;
  dc_beat_t sample_beat;

  int unsigned active_flush_wb_count;
  int unsigned sample_flush_wb_count;
  dc_set_t sample_set;

  typedef enum {
    DC_DELAY_NONE,
    DC_DELAY_FIRST_ONLY,
    DC_DELAY_GAP_ONLY,
    DC_DELAY_LAST_ONLY,
    DC_DELAY_COMBINED,
    DC_DELAY_OTHER
  } dc_delay_profile_e;

  dc_delay_profile_e sample_delay_profile;

  bit [7:0] single_lane_seen;
  bit       zero_seen;
  bit       full_seen;
  bit       alt55_seen;
  bit       altAA_seen;
  bit       word0_seen;
  bit       word3_seen;
  bit       word7_seen;
  bit       require_s1b02_bins;

  covergroup store_cg;
    option.per_instance = 1;

    cp_mask : coverpoint sample_mask {
      bins zero       = {8'h00};
      bins single[]   = {
        8'h01, 8'h02, 8'h04, 8'h08,
        8'h10, 8'h20, 8'h40, 8'h80
      };
      bins full       = {8'hFF};
      bins alt_55     = {8'h55};
      bins alt_AA     = {8'hAA};
      bins other      = default;
    }

    cp_word : coverpoint sample_word {
      bins first  = {0};
      bins middle = {3};
      bins last   = {7};
      bins other  = default;
    }
  endgroup

  covergroup path_cg;
    option.per_instance = 1;

    cp_op : coverpoint sample_op {
      bins load  = {DC_OP_LOAD};
      bins store = {DC_OP_STORE};
    }
    cp_path : coverpoint sample_path {
      bins cache_only = {DC_PATH_CACHE_ONLY};
      bins fetch_only = {DC_PATH_FETCH_ONLY};
      bins wb_fetch   = {DC_PATH_WB_FETCH};
      bins other      = {DC_PATH_OTHER};
    }
    op_x_path : cross cp_op, cp_path;
  endgroup

  covergroup wb_cg;
    option.per_instance = 1;

    cp_wb_source : coverpoint sample_wb_source {
      bins eviction = {DC_WB_EVICTION};
      bins flush    = {DC_WB_FLUSH};
    }
  endgroup

  covergroup wb_beat_cg;
    option.per_instance = 1;

    cp_wb_source : coverpoint sample_wb_source {
      bins eviction = {DC_WB_EVICTION};
      bins flush    = {DC_WB_FLUSH};
    }
    cp_beat : coverpoint sample_beat {
      bins beat[] = {[0:NUM_BEATS-1]};
    }
    source_x_beat : cross cp_wb_source, cp_beat;
  endgroup

  covergroup flush_cg;
    option.per_instance = 1;

    cp_flush_wb_count : coverpoint sample_flush_wb_count {
      bins zero  = {0};
      bins one   = {1};
      bins multi = {[2:$]};
    }
  endgroup

  covergroup set_cg;
    option.per_instance = 1;

    cp_set : coverpoint sample_set {
      bins first  = {0};
      bins middle = {NUMSETS/2};
      bins last   = {NUMSETS-1};
      bins other  = default;
    }
  endgroup

  covergroup delay_cg;
    option.per_instance = 1;

    cp_delay_profile : coverpoint sample_delay_profile {
      bins none       = {DC_DELAY_NONE};
      bins first_only = {DC_DELAY_FIRST_ONLY};
      bins gap_only   = {DC_DELAY_GAP_ONLY};
      bins last_only  = {DC_DELAY_LAST_ONLY};
      bins combined   = {DC_DELAY_COMBINED};
      bins other      = {DC_DELAY_OTHER};
    }
  endgroup

  function new(string name = "dc_cov",
               uvm_component parent = null);
    super.new(name, parent);
    store_cg = new();
    path_cg = new();
    wb_cg = new();
    wb_beat_cg = new();
    flush_cg = new();
    set_cg = new();
    delay_cg = new();
    active_flush_wb_count = 0;
    active_wb_valid  = 1'b0;
    active_wb_bus_id = 0;
    active_wb_source = DC_WB_EVICTION;
    active_valid     = 1'b0;
    active_op_id     = 0;
    active_op        = DC_OP_LOAD;
    active_saw_fetch = 1'b0;
    active_saw_wb    = 1'b0;
    single_lane_seen = '0;
    zero_seen        = 1'b0;
    full_seen        = 1'b0;
    alt55_seen       = 1'b0;
    altAA_seen       = 1'b0;
    word0_seen       = 1'b0;
    word3_seen       = 1'b0;
    word7_seen       = 1'b0;
    require_s1b02_bins = 1'b0;
  endfunction

  // Called once per run with final responder fields, not independently read plusargs.
  function void sample_delay_config(
      input int unsigned first_delay,
      input int unsigned beat_gap,
      input int unsigned last_delay
  );
    case ({(first_delay > 0), (beat_gap > 0), (last_delay > 0)})
      3'b000: sample_delay_profile = DC_DELAY_NONE;
      3'b100: sample_delay_profile = DC_DELAY_FIRST_ONLY;
      3'b010: sample_delay_profile = DC_DELAY_GAP_ONLY;
      3'b001: sample_delay_profile = DC_DELAY_LAST_ONLY;
      3'b111: sample_delay_profile = DC_DELAY_COMBINED;
      default: sample_delay_profile = DC_DELAY_OTHER;
    endcase
    // Configuration coverage makes no claim about observed service timing.
    delay_cg.sample();
  endfunction

  function void write(dc_event ev);
    if ((ev.kind == DC_EV_CPU_REQUEST) &&
        (ev.op   == DC_OP_STORE)) begin
      sample_mask = ev.mask;
      sample_word = ev.addr[OFFSET_BITS-1:WORD_OFFSET_BITS];
      store_cg.sample();

      case (ev.mask)
        8'h00: zero_seen  = 1'b1;
        8'hFF: full_seen  = 1'b1;
        8'h55: alt55_seen = 1'b1;
        8'hAA: altAA_seen = 1'b1;
        8'h01: single_lane_seen[0] = 1'b1;
        8'h02: single_lane_seen[1] = 1'b1;
        8'h04: single_lane_seen[2] = 1'b1;
        8'h08: single_lane_seen[3] = 1'b1;
        8'h10: single_lane_seen[4] = 1'b1;
        8'h20: single_lane_seen[5] = 1'b1;
        8'h40: single_lane_seen[6] = 1'b1;
        8'h80: single_lane_seen[7] = 1'b1;
        default: begin
        end
      endcase

      case (sample_word)
        0: word0_seen = 1'b1;
        3: word3_seen = 1'b1;
        7: word7_seen = 1'b1;
        default: begin
        end
      endcase
    end

    // Observe operation history only; transaction correctness belongs to SCB.
    case (ev.kind)
      DC_EV_CPU_REQUEST: begin
        active_valid     = (ev.op_id != 0);
        active_op_id     = ev.op_id;
        active_op        = ev.op;
        active_flush_wb_count = 0;
        active_saw_fetch = 1'b0;
        active_saw_wb    = 1'b0;
        active_wb_valid  = 1'b0;
        // FLUSH_ALL carries a dummy address; it must not count toward set 0.
        if ((ev.op == DC_OP_LOAD) || (ev.op == DC_OP_STORE)) begin
          sample_set = set_index(ev.addr);
          set_cg.sample();
        end
      end

      DC_EV_BUS_FETCH: begin
        if (active_valid && (ev.op_id == active_op_id))
          active_saw_fetch = 1'b1;
      end

      DC_EV_BUS_WRITEBACK: begin
        if (active_valid && (ev.op_id == active_op_id)) begin
          active_saw_wb = 1'b1;
          active_wb_valid = 1'b0;
          case (active_op)
            DC_OP_LOAD, DC_OP_STORE: begin
              active_wb_source = DC_WB_EVICTION;
              active_wb_valid = (ev.bus_id != 0);
            end
            DC_OP_FLUSH_ALL: begin
              active_flush_wb_count++;
              active_wb_source = DC_WB_FLUSH;
              active_wb_valid = (ev.bus_id != 0);
            end
            default: begin
            end
          endcase
          if (active_wb_valid) begin
            active_wb_bus_id = ev.bus_id;
            sample_wb_source = active_wb_source;
            wb_cg.sample();
          end
        end
      end

      DC_EV_BUS_BEAT: begin
        // Associate raw beat pulses with their observed WB, not a prediction.
        if (active_valid && active_wb_valid &&
            (ev.op_id == active_op_id) && (ev.bus_id == active_wb_bus_id)) begin
          sample_wb_source = active_wb_source;
          sample_beat = ev.beat_index;
          wb_beat_cg.sample();
        end
      end

      DC_EV_BUS_ACK: begin
        if (active_wb_valid && (ev.op_id == active_op_id) &&
            (ev.bus_id == active_wb_bus_id))
          active_wb_valid = 1'b0;
      end

      DC_EV_CPU_COMPLETE: begin
        if (active_valid && (ev.op_id == active_op_id)) begin
          if ((ev.op == active_op) &&
              ((active_op == DC_OP_LOAD) || (active_op == DC_OP_STORE))) begin
            sample_op = active_op;
            case ({active_saw_wb, active_saw_fetch})
              2'b00: sample_path = DC_PATH_CACHE_ONLY;
              2'b01: sample_path = DC_PATH_FETCH_ONLY;
              2'b11: sample_path = DC_PATH_WB_FETCH;
              default: sample_path = DC_PATH_OTHER;
            endcase
            // WB_FETCH records both kinds; it does not validate their order.
            path_cg.sample();
          end
          else if ((ev.op == active_op) && (active_op == DC_OP_FLUSH_ALL)) begin
            sample_flush_wb_count = active_flush_wb_count;
            flush_cg.sample();
          end
          active_valid = 1'b0;
          active_wb_valid = 1'b0;
        end
      end

      DC_EV_RESET: begin
        active_flush_wb_count = 0;
        active_valid     = 1'b0;
        active_op_id     = 0;
        active_saw_fetch = 1'b0;
        active_saw_wb    = 1'b0;
        active_wb_valid  = 1'b0;
        active_wb_bus_id = 0;
      end

      default: begin
      end
    endcase
  endfunction

  function void check_phase(uvm_phase phase);
    super.check_phase(phase);

    if (require_s1b02_bins) begin
      if (single_lane_seen != 8'hFF)
        `uvm_error("DC_COV", "1B-02 coverage missing one or more single-lane masks")
      if (!zero_seen)
        `uvm_error("DC_COV", "1B-02 coverage missing zero mask")
      if (!full_seen)
        `uvm_error("DC_COV", "1B-02 coverage missing full mask")
      if (!alt55_seen || !altAA_seen)
        `uvm_error("DC_COV", "1B-02 coverage missing alternating mask 55/AA")
      if (!word0_seen || !word3_seen || !word7_seen)
        `uvm_error("DC_COV", "1B-02 coverage missing word position 0/3/7")
    end
  endfunction

endclass
