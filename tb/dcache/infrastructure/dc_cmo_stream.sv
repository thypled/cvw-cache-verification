// Planning metadata is private to the test, never added to monitor dc_event.
typedef enum int {DC_CMO_INIT, DC_CMO_RANDOM, DC_CMO_PROBE} dc_cmo_phase_e;

class dc_cmo_stream extends uvm_object;
  `uvm_object_utils(dc_cmo_stream)

  dc_model planner;
  dc_item items[$];
  dc_cmo_phase_e phases[$];
  int unsigned stores, cbos, loads, fetches, writebacks;

  function new(string name = "dc_cmo_stream");
    super.new(name);
    // A private instance of the existing reference semantics. Advance only
    // this planner while constructing stimulus; never touch the live SCB.
    planner = new();
    stores = 0; cbos = 0; loads = 0; fetches = 0; writebacks = 0;
  endfunction

  function void append(dc_op_e op, dc_addr_t addr, dc_cmo_phase_e phase_id,
                       dc_word_t data = '0, dc_mask_t mask = '0);
    dc_item item;
    dc_event planned_request;
    item = dc_item::type_id::create($sformatf("item_%0d", items.size()));
    item.op = op;
    item.addr = addr;
    item.wdata = (op == DC_OP_STORE) ? data : '0;
    item.mask = (op == DC_OP_CBO_ZERO) ? '1 :
                ((op == DC_OP_STORE) ? mask : '0);
    item.gap_cycles = 0;
    if (!(op inside {DC_OP_LOAD, DC_OP_STORE, DC_OP_CBO_CLEAN,
                     DC_OP_CBO_FLUSH, DC_OP_CBO_INVAL, DC_OP_CBO_ZERO}))
      `uvm_fatal("DC_RANDOM_PLAN", "Unsupported planned operation")

    // These synthetic requests stay inside the planner. Their ordinal is
    // NOT a monitor op_id and is never published on an analysis port.
    planned_request = new("planned_request");
    planned_request.kind = DC_EV_CPU_REQUEST;
    planned_request.op_id = items.size() + 1;
    planned_request.op = op;
    planned_request.addr = addr;
    planned_request.wdata = item.wdata;
    planned_request.mask = item.mask;
    if (!planner.begin_op(planned_request))
      `uvm_fatal("DC_RANDOM_PLAN", "Reference planner rejected request")
    while (planner.bus_plan.size() != 0) begin
      case (planner.bus_plan[0].kind)
        DC_EV_BUS_FETCH: fetches++;
        DC_EV_BUS_WRITEBACK: writebacks++;
        default: `uvm_fatal("DC_RANDOM_PLAN", "Unexpected planned bus kind")
      endcase
      if (!planner.complete_bus())
        `uvm_fatal("DC_RANDOM_PLAN", "Reference planner rejected bus completion")
    end
    if (!planner.finish_op(planned_request.op_id))
      `uvm_fatal("DC_RANDOM_PLAN", "Reference planner rejected completion")
    if (op == DC_OP_STORE) stores++;
    if (op == DC_OP_LOAD) loads++;
    if (is_cbo(op)) cbos++;
    items.push_back(item);
    phases.push_back(phase_id);
  endfunction

  // Called once per sequence range. Never promise an item in another range.
  function void link_range(int first, int count, bit pipe_mode);
    for (int i = first; i < first + count; i++) begin
      items[i].pipelined = pipe_mode;
      items[i].e_preview_valid = pipe_mode && (i + 1 < first + count);
      if (items[i].e_preview_valid) items[i].e_preview_addr = items[i+1].addr;
      // CBO ADDRESS_SETUP must really read its successor; do not hide a
      // broken CBO handoff behind the driver's optional repair bubble.
      items[i].require_e_reuse = 0;
      if (pipe_mode && i > first)
        items[i].require_e_reuse = is_cbo(items[i-1].op);
    end
  endfunction

  function void report_plan();
    `uvm_info("DC_RANDOM_PLAN", $sformatf(
      "cpu_req=%0d stores=%0d flushes=0 fetch=%0d wb=%0d beats=%0d ack=%0d cpu_compares=%0d wb_line_compares=%0d cbos=%0d",
      items.size(), stores, fetches, writebacks, writebacks*NUM_BEATS,
      fetches+writebacks, loads, writebacks, cbos), UVM_LOW)
    // Log the complete planned stream before dispatch, including all setup
    // and probe requests. Seed + source manifest + this list aid replay.
    foreach (items[i])
      `uvm_info("DC_RANDOM_ITEM", $sformatf(
        "index=%0d phase=%0d op=%0d addr=%h data=%h mask=%h pipe=%0b preview=%0b next=%h reuse=%0b cbo_hold=%0d",
        i, phases[i], items[i].op, items[i].addr, items[i].wdata, items[i].mask,
        items[i].pipelined, items[i].e_preview_valid, items[i].e_preview_addr,
        items[i].require_e_reuse, items[i].cbo_stall_cycles), UVM_LOW)
  endfunction
endclass

// Construction and dispatch are separate so all predictions/counts and E
// promises are fixed before the DUT sees the first request.
class dc_cmo_range_sequence extends dc_base_sequence;
  dc_cmo_stream stream;
  int first, count;

  function new(string name = "dc_cmo_range_sequence");
    super.new(name);
  endfunction

  task body();
    if (stream == null || first < 0 || count < 0)
      `uvm_fatal("DC_RANDOM_CFG", "Invalid stream range")
    if (first + count > stream.items.size())
      `uvm_fatal("DC_RANDOM_CFG", "Stream range exceeds plan")
    for (int i = first; i < first + count; i++) begin
      req = stream.items[i];
      start_item(req);
      finish_item(req);
    end
  endtask
endclass
