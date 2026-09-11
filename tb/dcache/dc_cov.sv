class dc_cov extends uvm_subscriber #(dc_event);
  `uvm_component_utils(dc_cov)

  dc_mask_t sample_mask;
  dc_beat_t sample_word;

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

  function new(string name = "dc_cov",
               uvm_component parent = null);
    super.new(name, parent);
    store_cg = new();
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
