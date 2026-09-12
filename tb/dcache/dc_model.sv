class dc_model;

  typedef struct {
    bit       valid;
    bit       dirty;
    dc_tag_t  tag;
    dc_line_t data;
  } shadow_line_t;

  typedef struct packed {
    logic root;
    logic left;
    logic right;
  } plru_t;

  typedef struct {
    dc_event_kind_e kind;
    dc_addr_t       addr;
    dc_line_t       line;
  } bus_expect_t;

  typedef struct {
    bit              valid;
    longint unsigned op_id;
    dc_op_e          op;
    dc_addr_t        addr;
    dc_set_t         set_idx;
    dc_tag_t         tag;
    bit              hit;
    int unsigned     way;
    dc_word_t        expected_data;
    dc_word_t        wdata;
    dc_mask_t        mask;
  } pending_t;

  shadow_line_t shadow[NUMSETS][NUMWAYS];
  plru_t        plru[NUMSETS];

  byte unsigned expected_mem[dc_addr_t];

  pending_t     pending;
  bus_expect_t  bus_plan[$];

  function new();
    reset_state();
  endfunction

  function void reset_state();
    for (int set_idx = 0; set_idx < NUMSETS; set_idx++) begin
      plru[set_idx] = '0;

      for (int way = 0; way < NUMWAYS; way++) begin
        shadow[set_idx][way].valid = 1'b0;
        shadow[set_idx][way].dirty = 1'b0;
        shadow[set_idx][way].tag   = '0;
        shadow[set_idx][way].data  = '0;
      end
    end

    pending.valid         = 1'b0;
    pending.op_id         = '0;
    pending.op            = DC_OP_LOAD;
    pending.addr          = '0;
    pending.set_idx       = '0;
    pending.tag           = '0;
    pending.hit           = 1'b0;
    pending.way           = '0;
    pending.expected_data = '0;
    pending.wdata         = '0;
    pending.mask          = '0;
    bus_plan.delete();
  endfunction

  function bit begin_op(input dc_event ev);

    int          hit_way;
    int          invalid_way;
    dc_set_t     set_idx;
    dc_tag_t     tag;
    dc_line_t    fetch_line;
    bus_expect_t fetch_plan;
    pending_t    next_pending;
    bit          need_fetch;

    begin_op   = 1'b0;
    need_fetch = 1'b0;

    if (ev.kind != DC_EV_CPU_REQUEST)
      return 0;

    if (ev.op_id == 0)
      return 0;

    if (pending.valid)
      return 0;

    if (bus_plan.size() != 0)
      return 0;

    if ((ev.op != DC_OP_LOAD) &&
        (ev.op != DC_OP_STORE))
      return 0;

    set_idx = set_index(ev.addr);
    tag     = tag_of(ev.addr);
    hit_way = find_hit_way(ev.addr);

    next_pending.valid         = 1'b0;
    next_pending.op_id         = '0;
    next_pending.op            = DC_OP_LOAD;
    next_pending.addr          = '0;
    next_pending.set_idx       = '0;
    next_pending.tag           = '0;
    next_pending.hit           = 1'b0;
    next_pending.way           = '0;
    next_pending.expected_data = '0;
    next_pending.wdata         = '0;
    next_pending.mask          = '0;
    next_pending.valid   = 1;
    next_pending.op_id   = ev.op_id;
    next_pending.op      = ev.op;
    next_pending.addr    = ev.addr;
    next_pending.set_idx = set_idx;
    next_pending.tag     = tag;
    next_pending.wdata   = ev.wdata;
    next_pending.mask    = ev.mask;

    if (hit_way >= 0) begin
      next_pending.hit           = 1;
      next_pending.way           = hit_way;
      next_pending.expected_data =
          expected_word(
            ev.addr,
            shadow[set_idx][hit_way].data
          );
    end

    else begin
      // Step 1 supports only a STORE hit.  Store miss allocation is 1B-03.
      if (ev.op == DC_OP_STORE)
        return 0;

      invalid_way = find_invalid_way(set_idx);

      if (invalid_way < 0)
        return 0;

      fetch_line = read_mem_line(ev.addr);

      fetch_plan.kind = DC_EV_BUS_FETCH;
      fetch_plan.addr = line_addr(ev.addr);
      fetch_plan.line = fetch_line;

      next_pending.hit           = 0;
      next_pending.way           = invalid_way;
      next_pending.expected_data =
          expected_word(ev.addr, fetch_line);

      need_fetch = 1;
    end

    pending = next_pending;
    bus_plan.delete();

    if (need_fetch)
      bus_plan.push_back(fetch_plan);

    begin_op = 1'b1;
  endfunction

  // Called after the SCB has matched the actual bus transaction and ACK.
  function bit complete_bus();
    bus_expect_t expected_bus;

    complete_bus = 1'b0;

    // Preconditions for committing the next planned bus side effect.
    if (!pending.valid)
      return 0;

    if (bus_plan.size() == 0)
      return 0;

    if (pending.op != DC_OP_LOAD)
      return 0;

    if (pending.way >= NUMWAYS)
      return 0;

    expected_bus = bus_plan[0];

    if (expected_bus.kind != DC_EV_BUS_FETCH)
      return 0;

    if (expected_bus.addr != line_addr(pending.addr))
      return 0;

    // Commit the completed FETCH into the selected shadow line.
    shadow[pending.set_idx][pending.way].valid = 1'b1;
    shadow[pending.set_idx][pending.way].dirty = 1'b0;
    shadow[pending.set_idx][pending.way].tag   = pending.tag;
    shadow[pending.set_idx][pending.way].data  = expected_bus.line;

    bus_plan.pop_front();
    complete_bus = 1'b1;

    return complete_bus;
  endfunction

  function bit finish_op(input longint unsigned op_id);
    int unsigned word_index;

    finish_op = 1'b0;

    if (!pending.valid)
      return 0;

    if (op_id == 0)
      return 0;

    if (op_id != pending.op_id)
      return 0;

    if (bus_plan.size() != 0)
      return 0;

    case (pending.op)
      DC_OP_LOAD: begin
        // A LOAD does not change the shadow line at completion.
      end

      DC_OP_STORE: begin
        if (!pending.hit || (pending.way >= NUMWAYS))
          return 0;

        word_index = pending.addr[OFFSET_BITS-1:WORD_OFFSET_BITS];
        for (int b = 0; b < WORDLEN/8; b++) begin
          if (pending.mask[b]) begin
            shadow[pending.set_idx][pending.way].data[
              word_index*WORDLEN + 8*b +: 8
            ] = pending.wdata[8*b +: 8];
          end
        end

        shadow[pending.set_idx][pending.way].dirty = 1'b1;
      end

      default:
        return 0;
    endcase

    pending.valid         = 1'b0;
    pending.op_id         = '0;
    pending.op            = DC_OP_LOAD;
    pending.addr          = '0;
    pending.set_idx       = '0;
    pending.tag           = '0;
    pending.hit           = 1'b0;
    pending.way           = '0;
    pending.expected_data = '0;
    pending.wdata         = '0;
    pending.mask          = '0;
    finish_op = 1'b1;
    return finish_op;
  endfunction

  function automatic byte unsigned read_mem_byte(input dc_addr_t addr);
    if (!expected_mem.exists(addr))
      expected_mem[addr] = initial_byte(addr);

    return expected_mem[addr];
  endfunction

  function automatic dc_line_t read_mem_line(input dc_addr_t addr);
    dc_line_t result;
    dc_addr_t base;

    base   = line_addr(addr);
    result = '0;

    for (int b = 0; b < LINELEN/8; b++)
      result[8*b +: 8] = read_mem_byte(base + b);

    return result;
  endfunction

  function automatic dc_word_t read_mem_word(input dc_addr_t addr);
    return expected_word(addr, read_mem_line(addr));
  endfunction

  function automatic int find_hit_way(input dc_addr_t addr);
    dc_set_t set_idx;
    dc_tag_t tag;

    set_idx = set_index(addr);
    tag     = tag_of(addr);

    find_hit_way = -1;

    for (int way = 0; way < NUMWAYS; way++) begin
      if (shadow[set_idx][way].valid &&
          shadow[set_idx][way].tag == tag) begin
        find_hit_way = way;
        break;
      end
    end
  endfunction

  function automatic bit shadow_dirty(input dc_addr_t addr);
    int way;

    way = find_hit_way(addr);
    if (way < 0)
      return 1'b0;

    return shadow[set_index(addr)][way].dirty;
  endfunction

  function automatic int find_invalid_way(input dc_set_t set_idx);
    find_invalid_way = -1;

    for (int way = 0; way < NUMWAYS; way++) begin
      if (!shadow[set_idx][way].valid) begin
        find_invalid_way = way;
        break;
      end
    end
  endfunction

endclass
