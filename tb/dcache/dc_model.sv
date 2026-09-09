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
        shadow[set_idx][way] = '0;
      end
    end

    pending = '0;
    bus_plan.delete();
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

    // TODO: install expected_bus.line into shadow[pending.set_idx][pending.way].
    // TODO: set the installed line valid, clean, and tagged with pending.tag.
    // TODO: pop_front() only after the shadow side effect is committed.
    // TODO: set complete_bus = 1'b1 after the implementation is complete.

    return 0;
  endfunction
