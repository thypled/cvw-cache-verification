// Instantiated only by dc_cmo_random_test. Base checking remains authoritative.
class dc_cmo_random_scb extends dc_scb;
  `uvm_component_utils(dc_cmo_random_scb)

  dc_cmo_stream stream;
  int request_index = 0;
  bit active, trustworthy = 1;
  longint unsigned active_id;
  dc_cmo_phase_e active_phase;
  dc_op_e active_op, previous_op;
  dc_addr_t active_addr, previous_addr;
  bit saw_fetch, saw_wb, previous_valid;
  int active_semantic, valid_lines, dirty_lines, chosen_way;
  bit other_dirty;
  int plru_before;
  int unsigned completed[3], semantics[3][15], paths[4];
  int unsigned pairs[7][7];
  int unsigned same_line_pairs = 0, different_line_pairs = 0;

  // Semantic coverage is MAIN ONLY. Setup and probes have separate counters.
  covergroup semantic_cg;
    option.per_instance = 1;
    cp_semantic: coverpoint active_semantic {
      bins clean_miss = {0}; bins clean_hit_clean = {1}; bins clean_hit_dirty = {2};
      bins flush_miss = {3}; bins flush_hit_clean = {4}; bins flush_hit_dirty = {5};
      bins inval_miss = {6}; bins inval_hit_clean = {7}; bins inval_hit_dirty = {8};
      bins zero_hit_clean = {9}; bins zero_hit_dirty = {10};
      bins zero_miss_all_invalid = {11}; bins zero_miss_partial_invalid = {12};
      bins zero_miss_clean_victim = {13}; bins zero_miss_dirty_victim = {14};
    }
    cp_occupancy: coverpoint valid_lines { bins count[] = {[0:NUMWAYS]}; }
    cp_dirty_count: coverpoint dirty_lines { bins count[] = {[0:NUMWAYS]}; }
    cp_other_dirty: coverpoint other_dirty;
    cp_way: coverpoint chosen_way iff (chosen_way >= 0) { bins way[] = {[0:NUMWAYS-1]}; }
    cp_plru: coverpoint plru_before { bins history[] = {[0:7]}; }
  endgroup

  function new(string name = "dc_cmo_random_scb", uvm_component parent = null);
    super.new(name, parent);
    semantic_cg = new();
    foreach (completed[i]) completed[i] = 0;
    foreach (semantics[i,j]) semantics[i][j] = 0;
    foreach (paths[i]) paths[i] = 0;
    foreach (pairs[i,j]) pairs[i][j] = 0;
  endfunction

  function void configure(dc_cmo_stream plan);
    stream = plan;
    expected_cpu_req_count = plan.items.size();
    expected_cpu_done_count = plan.items.size();
    expected_store_count = plan.stores;
    expected_flush_count = 0;
    expected_cbo_count = plan.cbos;
    expected_fetch_count = plan.fetches;
    expected_writeback_count = plan.writebacks;
    expected_wb_beat_count = plan.writebacks * NUM_BEATS;
    expected_ack_count = plan.fetches + plan.writebacks;
  endfunction

  // Called before base write() mutates the live reference model. No DUT hit,
  // victim or dirty signal is used to determine the semantic classification.
  function void snapshot(dc_event ev);
    int hit, base;
    dc_set_t s;
    s = set_index(ev.addr);
    hit = model.find_hit_way(ev.addr);
    valid_lines = 0; dirty_lines = 0; other_dirty = 0;
    for (int w = 0; w < NUMWAYS; w++) begin
      if (model.shadow[s][w].valid) begin
        valid_lines++;
        if (model.shadow[s][w].dirty) begin
          dirty_lines++;
          if (w != hit) other_dirty = 1;
        end
      end
    end
    chosen_way = hit;
    plru_before = int'(model.plru[s]);
    active_semantic = -1;
    if (!is_cbo(ev.op)) return;
    if (ev.op == DC_OP_CBO_ZERO) begin
      if (hit >= 0) active_semantic = model.shadow[s][hit].dirty ? 10 : 9;
      else if (valid_lines < NUMWAYS) begin
        chosen_way = model.find_invalid_way(s);
        active_semantic = (valid_lines == 0) ? 11 : 12;
      end
      else begin
        chosen_way = model.plru_victim(s);
        active_semantic = model.shadow[s][chosen_way].dirty ? 14 : 13;
      end
    end
    else begin
      base = (ev.op == DC_OP_CBO_CLEAN) ? 0 : ((ev.op == DC_OP_CBO_FLUSH) ? 3 : 6);
      active_semantic = base;
      if (hit >= 0) active_semantic += model.shadow[s][hit].dirty ? 2 : 1;
    end
  endfunction

  virtual function void write(dc_event ev);
    uvm_report_server server;
    dc_item planned;
    server = uvm_report_server::get_server();
    if (server.get_severity_count(UVM_ERROR) != 0 || server.get_severity_count(UVM_FATAL) != 0)
      trustworthy = 0;
    if (ev.kind == DC_EV_CPU_REQUEST) begin
      if (stream == null)
        `uvm_fatal("DC_RANDOM_STREAM", "No frozen stimulus plan")
      if (active || request_index >= stream.items.size())
        `uvm_fatal("DC_RANDOM_STREAM", "Extra/overlapping CPU request")
      planned = stream.items[request_index];
      if (ev.op !== planned.op || ev.addr !== planned.addr ||
          (ev.op == DC_OP_STORE && (ev.wdata !== planned.wdata || ev.mask !== planned.mask)))
        `uvm_fatal("DC_RANDOM_STREAM", $sformatf("Observed request differs from planned index=%0d", request_index))
      active = 1;
      active_id = ev.op_id;
      active_op = ev.op;
      active_addr = ev.addr;
      active_phase = stream.phases[request_index];
      request_index++;
      saw_fetch = 0; saw_wb = 0;
      snapshot(ev);
    end
    if (ev.kind == DC_EV_CPU_KILL || (ev.kind == DC_EV_RESET && saw_reset))
      `uvm_fatal("DC_RANDOM_STREAM", "Random v1 excludes kill and runtime reset")
    super.write(ev);
    if (server.get_severity_count(UVM_ERROR) != 0 || server.get_severity_count(UVM_FATAL) != 0)
      trustworthy = 0;
    if (ev.kind == DC_EV_BUS_FETCH) saw_fetch = 1;
    if (ev.kind == DC_EV_BUS_WRITEBACK) saw_wb = 1;
    if (ev.kind == DC_EV_CPU_COMPLETE) begin
      if (!active || ev.op_id != active_id)
        `uvm_fatal("DC_RANDOM_STREAM", "Completion has no matching request snapshot")
      if (trustworthy) begin
        completed[active_phase]++;
        if (active_semantic >= 0) semantics[active_phase][active_semantic]++;
        if (active_phase == DC_CMO_RANDOM) begin
          paths[int'({saw_wb, saw_fetch})]++;
          if (active_semantic >= 0) semantic_cg.sample();
          if (previous_valid) begin
            pairs[previous_op][active_op]++;
            if (line_addr(previous_addr) == line_addr(active_addr)) same_line_pairs++;
            else different_line_pairs++;
          end
          previous_op = active_op;
          previous_addr = active_addr;
          previous_valid = 1;
        end
        else previous_valid = 0;
      end
      active = 0;
    end
  endfunction

  function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    if (stream == null)
      `uvm_error("DC_RANDOM_STREAM", "Missing plan at end of test")
    else if (request_index != stream.items.size() || active)
      `uvm_error("DC_RANDOM_STREAM", "Not every planned request terminated")
  endfunction

  function void report_phase(uvm_phase phase);
    int hit_bins;
    uvm_report_server server;
    super.report_phase(phase);
    server = uvm_report_server::get_server();
    if (server.get_severity_count(UVM_ERROR) != 0 || server.get_severity_count(UVM_FATAL) != 0)
      trustworthy = 0;
    hit_bins = 0;
    for (int b = 0; b < 15; b++) begin
      if (semantics[DC_CMO_RANDOM][b] != 0) hit_bins++;
      `uvm_info("DC_CMO_BIN", $sformatf("bin=%0d init=%0d random=%0d probe=%0d",
        b, semantics[DC_CMO_INIT][b], semantics[DC_CMO_RANDOM][b], semantics[DC_CMO_PROBE][b]), UVM_LOW)
    end
    `uvm_info("DC_RANDOM_SUMMARY", $sformatf(
      "trusted=%0b init=%0d random=%0d probe=%0d semantic_bins=%0d semantic_total=15 cache_only=%0d fetch_only=%0d wb_only=%0d wb_fetch=%0d same_line_pairs=%0d different_line_pairs=%0d",
      trustworthy, completed[0], completed[1], completed[2], hit_bins,
      paths[0], paths[1], paths[2], paths[3], same_line_pairs, different_line_pairs), UVM_LOW)
    foreach (pairs[i,j])
      if (pairs[i][j] != 0)
        `uvm_info("DC_RANDOM_PAIR", $sformatf("prev=%0d next=%0d count=%0d", i,j,pairs[i][j]), UVM_LOW)
  endfunction
endclass
