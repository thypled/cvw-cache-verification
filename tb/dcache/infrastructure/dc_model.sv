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
    dc_addr_t    addr;
    dc_set_t     set_idx;
    dc_line_t    line;
    int unsigned way;
  } flush_expect_t;

  /*
    The pending struct records the information that we need
    to remember every time a CPU_REQUEST comes. That's to say,
    we store the context of every CPU_REQUEST into a pending
    struct.
  */
  typedef struct {
    bit              valid;
    longint unsigned op_id;
    longint unsigned epoch;
    bit              bus_completed;
    dc_op_e          op;
    dc_addr_t        addr;
    dc_set_t         set_idx;
    dc_tag_t         tag;
    bit              hit;
    int unsigned     way;
    int unsigned     lru_way; // ZERO-only history candidate; ordinary accesses use way.
    dc_word_t        expected_data;
    dc_word_t        wdata;
    dc_mask_t        mask;
  } pending_t;

  shadow_line_t shadow[NUMSETS][NUMWAYS];
  plru_t        plru[NUMSETS];

  byte unsigned expected_mem[dc_addr_t];

  pending_t      pending;
  bus_expect_t   bus_plan[$];
  flush_expect_t flush_plan[$];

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
    pending.epoch         = '0;
    pending.bus_completed = 1'b0;
    pending.op            = DC_OP_LOAD;
    pending.addr          = '0;
    pending.set_idx       = '0;
    pending.tag           = '0;
    pending.hit           = 1'b0;
    pending.way           = '0;
    pending.lru_way       = '0;
    pending.expected_data = '0;
    pending.wdata         = '0;
    pending.mask          = '0;
    bus_plan.delete();
    flush_plan.delete();
  endfunction

  /*

    A review of the four conditions:

    1. Load hit.
      a. begin_op: Find the hit way and calculate the expected load data.
      b. complete_bus: Does not occur because no external memory access is needed.
      c. finish_op: Finish the operation and clear the pending request without modifying the shadow cache.

    2. Load miss.
      a. begin_op: Find an invalid way and create a FETCH bus plan for the requested cache line.
      b. complete_bus: Install the fetched cache line into the selected shadow way.
      c. finish_op: Finish the operation and clear the pending request without further modifying the shadow cache.

    3. Store hit.
      a. begin_op: Find the hit way and save the store data and byte mask in the pending request.
      b. complete_bus: Does not occur because no external memory access is needed.
      c. finish_op: Merge the store data into the hit cache line according to the byte mask and set the dirty bit.

    4. Store miss.
      a. begin_op: Find an invalid way, create a FETCH bus plan, and save the store data and byte mask.
      b. complete_bus: Install the fetched memory line into the selected shadow way.
      c. finish_op: Merge the store data into the fetched line according to the byte mask and set the dirty bit.

  */

  function bit begin_op(input dc_event ev);

    int          hit_way;
    int          invalid_way;
    int          victim_way;
    dc_set_t     set_idx;
    dc_tag_t     tag;
    dc_line_t    fetch_line;
    bus_expect_t fetch_plan;
    pending_t    next_pending;
    bit          need_fetch;
    bit          need_writeback;
    bus_expect_t wb_plan;

    begin_op   = 1'b0;
    need_fetch = 1'b0;
    need_writeback = 1'b0;

    /*
      In the function begin_op we check if it is the time to go on to
      a new operation and if it is, we primarily construct a pending
      struct for the new operation.

      Before moving on to a new operation, we should first check:
      1. Is this a req-kind event?
      2. Does it have a valid id?
      3. Is the operation that's still in flight valid?
         Don't depart a valid operation.
      4. Is it a supported kind of operation?
    */

    if (ev.kind != DC_EV_CPU_REQUEST)
      return 0;

    if (ev.op_id == 0)
      return 0;

    if (pending.valid)
      return 0;

    if ((bus_plan.size() != 0) || (flush_plan.size() != 0))
      return 0;

    if (!(ev.op inside {DC_OP_LOAD, DC_OP_STORE,
                        DC_OP_FLUSH_ALL, DC_OP_CBO_INVAL,
                        DC_OP_CBO_CLEAN, DC_OP_CBO_FLUSH,
                        DC_OP_CBO_ZERO}))
      return 0;

    // Explicit fields avoid unpacked-struct scalar assignment on VCS18.
    next_pending.valid         = 1'b1;
    next_pending.op_id         = ev.op_id;
    next_pending.epoch         = ev.epoch;
    next_pending.bus_completed = 1'b0;
    next_pending.op            = ev.op;
    next_pending.addr          = ev.addr;
    next_pending.set_idx       = '0;
    next_pending.tag           = '0;
    next_pending.hit           = 1'b0;
    next_pending.way           = '0;
    next_pending.lru_way       = '0;
    next_pending.expected_data = '0;
    next_pending.wdata         = '0;
    next_pending.mask          = '0;

    if (ev.op == DC_OP_FLUSH_ALL) begin
      // Snapshot a set of dirty lines; actual writeback order is unrestricted.
      foreach (shadow[i, j]) begin
        if (shadow[i][j].dirty && shadow[i][j].valid) begin
          flush_expect_t new_plan;
          new_plan.addr = shadow_line_addr(
            dc_set_t'(i), shadow[i][j].tag
          );
          new_plan.set_idx = dc_set_t'(i);
          new_plan.line = shadow[i][j].data;
          new_plan.way = j;
          flush_plan.push_back(new_plan);
        end
      end

      pending = next_pending;
      begin_op = 1'b1;
      return 1'b1;
    end

    /*
      Find the set index, tag, and if there's a hit first.
      Then set the next pending struct.
    */

    set_idx = set_index(ev.addr);
    tag     = tag_of(ev.addr);
    hit_way = find_hit_way(ev.addr);

    next_pending.set_idx = set_idx;
    next_pending.tag     = tag;
    next_pending.wdata   = ev.wdata;
    next_pending.mask    = ev.mask;

    // CBOs plan their own side effects and must not enter the LOAD/STORE
    // miss path. In particular, ZERO never fetches the old target contents.
    if (ev.op inside {DC_OP_CBO_INVAL, DC_OP_CBO_CLEAN,
                      DC_OP_CBO_FLUSH, DC_OP_CBO_ZERO}) begin
      if (hit_way >= 0) begin
        next_pending.hit = 1'b1;
        next_pending.way = hit_way;
      end

      case (ev.op)
        DC_OP_CBO_INVAL: begin
          // Even a dirty hit is discarded without writing it back.
        end

        DC_OP_CBO_CLEAN,
        DC_OP_CBO_FLUSH: begin
          if (hit_way >= 0) begin
            if (shadow[set_idx][hit_way].dirty) begin
              need_writeback = 1'b1;
              wb_plan.kind = DC_EV_BUS_WRITEBACK;
              wb_plan.addr = shadow_line_addr(
                set_idx, shadow[set_idx][hit_way].tag
              );
              wb_plan.line = shadow[set_idx][hit_way].data;
            end
          end
        end

        DC_OP_CBO_ZERO: begin
          // CVW uses its allocation candidate for ZERO replacement history,
          // including a hit. Predict it before installing/zeroing the line;
          // the data target remains the hit way when one exists.
          invalid_way = find_invalid_way(set_idx);
          if (invalid_way < 0) begin
            invalid_way = plru_victim(set_idx);
            if ((invalid_way < 0) || (invalid_way >= NUMWAYS))
              return 0;
            if (!shadow[set_idx][invalid_way].valid)
              return 0;
          end
          next_pending.lru_way = invalid_way;
          if (hit_way < 0) begin
            if (shadow[set_idx][invalid_way].valid && shadow[set_idx][invalid_way].dirty) begin
              need_writeback = 1'b1;
              wb_plan.kind = DC_EV_BUS_WRITEBACK;
              wb_plan.addr = shadow_line_addr(
                set_idx, shadow[set_idx][invalid_way].tag
              );
              wb_plan.line = shadow[set_idx][invalid_way].data;
            end
            next_pending.way = invalid_way;
          end
        end

        default:
          return 0;
      endcase

      pending = next_pending;
      bus_plan.delete();
      if (need_writeback)
        bus_plan.push_back(wb_plan);

      begin_op = 1'b1;
      return 1'b1;
    end

    /*
      Time to use the result we got from the previous three function calls.
      1. Is there a hit way?
      2. Yes? Mark the new operation as a hit and assign the way hit to it.
      3. No? Then is there a invalid way?
      4. Yes? Hooray! Not a hit though, we don't have to evict a line.
         We can make a fetch plan and let the new operation remember it is the
         invalid way it should operate on afterwards.
         And we should also push the fetch plan into the plan queue.
      5. No? We should use the function plru_victim to find out the victim to
        evict. If we can find a clean victim, then it is nice since we don't have
        consider the writeback. If the victim found is a dirty one, well, let's
        wait and support that afterwards.
    */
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
      invalid_way = find_invalid_way(set_idx);

      if (invalid_way < 0) begin
        victim_way = plru_victim(set_idx);

        if ((victim_way < 0) ||
            (victim_way >= NUMWAYS))
          return 0;

        if (!shadow[set_idx][victim_way].valid)
          return 0;

        if (shadow[set_idx][victim_way].dirty) begin
          need_writeback = 1'b1;
          wb_plan.kind = DC_EV_BUS_WRITEBACK;
          wb_plan.addr = shadow_line_addr(
            set_idx,
            shadow[set_idx][victim_way].tag
          );
          wb_plan.line = shadow[set_idx][victim_way].data;
        end

        invalid_way = victim_way;
      end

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

    if (need_writeback)
      bus_plan.push_back(wb_plan);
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

    if (!(pending.op inside {DC_OP_LOAD, DC_OP_STORE,
                             DC_OP_CBO_CLEAN, DC_OP_CBO_FLUSH,
                             DC_OP_CBO_ZERO}))
      return 0;

    if (pending.way >= NUMWAYS)
      return 0;

    expected_bus = bus_plan[0];

    case (expected_bus.kind)
      DC_EV_BUS_FETCH: begin
        // CBOs may write back a target/victim, but never fetch a line.
        if (!(pending.op inside {DC_OP_LOAD, DC_OP_STORE}))
          return 0;

        if (expected_bus.addr != line_addr(pending.addr))
          return 0;

        // Commit the completed FETCH into the selected shadow line.
        shadow[pending.set_idx][pending.way].valid = 1'b1;
        shadow[pending.set_idx][pending.way].dirty = 1'b0;
        shadow[pending.set_idx][pending.way].tag   = pending.tag;
        shadow[pending.set_idx][pending.way].data  = expected_bus.line;
        plru_touch(pending.set_idx, pending.way);
      end
      DC_EV_BUS_WRITEBACK: begin
        write_mem_line(expected_bus.addr, expected_bus.line);
      end
      default: begin
        return 0;
      end
    endcase

    bus_plan.pop_front();
    pending.bus_completed = 1'b1;
    complete_bus = 1'b1;

    return complete_bus;
  endfunction

  // Commit only after the SCB has checked the writeback transaction and ACK.
  function bit complete_flush_bus(
    input dc_addr_t addr
  );
    int matched_index;
    matched_index = -1;
    complete_flush_bus = 1'b0;

    if (!pending.valid) begin
      return 0;
    end
    if (pending.op != DC_OP_FLUSH_ALL) begin
      return 0;
    end

    foreach (flush_plan[i]) begin
      if (flush_plan[i].addr == addr) begin
        matched_index = i;
        break;
      end
    end

    if (matched_index < 0) begin
      return 0;
    end

    write_mem_line(
      flush_plan[matched_index].addr,
      flush_plan[matched_index].line
    );
    // Retain valid/tag/data and PLRU; flush is not an eviction.
    shadow[flush_plan[matched_index].set_idx][flush_plan[matched_index].way].dirty = 1'b0;

    flush_plan.delete(matched_index);
    pending.bus_completed = 1'b1;
    complete_flush_bus = 1'b1;

    return complete_flush_bus;
  endfunction

  // The monitor/SCB admit only a first-action-edge, bus-free kill. No shadow
  // or memory effect has been committed yet; discard predictions only.
  function bit cancel_op(input longint unsigned epoch,
                         input longint unsigned op_id);
    if (!pending.valid || pending.epoch != epoch ||
        pending.op_id != op_id || op_id == 0 || pending.bus_completed ||
        pending.op == DC_OP_FLUSH_ALL)
      return 0;
    pending.valid = 0;
    bus_plan.delete();
    flush_plan.delete();
    return 1;
  endfunction

  function bit finish_op(input longint unsigned op_id);
    int unsigned word_index;

    finish_op = 1'b0;

    /*
      Before we mark the operation in flight as finished, we should
      first check:
      1. Is it the same one as we started in begin_op?
      2. Is there any unfinished bus transactions?
         Like: if there's a transaction in the bus plan queue, it is
         a miss-fetch yet to be acknowledged, we cannot interrupt it.
    */

    if (!pending.valid)
      return 0;

    if (op_id == 0)
      return 0;

    if (op_id != pending.op_id)
      return 0;

    if (bus_plan.size() != 0)
      return 0;

    /*
      What happens then if the checks are passed?
      1. It is a load. Well, nothing happens. If it is a hit, the data lies already
      in the cache; If it is a miss, we've done fetching it in the bus_complete stage.
      2. It is a store? And yes?
      3. We should check the followings first:
         a. Is the way that we recorded before a valid one (in terms of index)?
         -- It is a valid way.
         b. Given that we marked the corresponding way as valid, we should ensure that.
         -- There is a valid line inside.
         c. Is this valid line really the one we wanted as recorded in pending?
    */
    case (pending.op)
      DC_OP_LOAD: begin
        // A LOAD does not change the shadow line at completion.
        if (pending.hit)
          plru_touch(pending.set_idx, pending.way);
      end

      DC_OP_STORE: begin
        if (pending.way >= NUMWAYS)
          return 0;

        if (!shadow[pending.set_idx][pending.way].valid)
          return 0;

        if (shadow[pending.set_idx][pending.way].tag != pending.tag)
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

        if (pending.hit)
          plru_touch(pending.set_idx, pending.way);
      end

      DC_OP_FLUSH_ALL: begin
        if (flush_plan.size() != 0) begin
          return 0;
        end
      end

      DC_OP_CBO_INVAL,
      DC_OP_CBO_CLEAN,
      DC_OP_CBO_FLUSH: begin
        // A management miss has no selected target and changes nothing.
        if (pending.hit) begin
          if (pending.way >= NUMWAYS)
            return 0;
          if (!shadow[pending.set_idx][pending.way].valid)
            return 0;
          if (shadow[pending.set_idx][pending.way].tag != pending.tag)
            return 0;

          if (pending.op != DC_OP_CBO_CLEAN)
            shadow[pending.set_idx][pending.way].valid = 1'b0;
          // Invalid dirty bits have no meaning; normalize the shadow state.
          shadow[pending.set_idx][pending.way].dirty = 1'b0;
        end
      end

      DC_OP_CBO_ZERO: begin
        if (pending.way >= NUMWAYS || pending.lru_way >= NUMWAYS)
          return 0;
        if (pending.hit) begin
          if (!shadow[pending.set_idx][pending.way].valid)
            return 0;
          if (shadow[pending.set_idx][pending.way].tag != pending.tag)
            return 0;
        end

        // Any dirty victim's WRITEBACK must have committed before this point.
        shadow[pending.set_idx][pending.way].valid = 1'b1;
        shadow[pending.set_idx][pending.way].dirty = 1'b1;
        shadow[pending.set_idx][pending.way].tag   = pending.tag;
        shadow[pending.set_idx][pending.way].data  = '0;
        // History follows the independently predicted pre-operation candidate,
        // while tag/data/dirty above follow the actual semantic target.
        plru_touch(pending.set_idx, pending.lru_way);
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
    pending.lru_way       = '0;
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

  function automatic void write_mem_line(
      input dc_addr_t addr,
      input dc_line_t line
  );
    dc_addr_t base;

    base = line_addr(addr);
    for (int b = 0; b < LINELEN/8; b++) begin
      expected_mem[base + b] = line[8*b +: 8];
    end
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

  function automatic int plru_victim(input dc_set_t set_idx);
    if (plru[set_idx].root == 1'b0) begin
      if (plru[set_idx].left == 1'b0) begin
        return 0;
      end
      else begin
        return 1;
      end
    end
    else begin
      if (plru[set_idx].right == 1'b0) begin
        return 2;
      end
      else begin
        return 3;
      end
    end
  endfunction

  function void plru_touch(
      input dc_set_t set_idx,
      input int unsigned way
  );
    case (way)
      0: begin
        plru[set_idx].root = 1'b1;
        plru[set_idx].left = 1'b1;
      end

      1: begin
        plru[set_idx].root = 1'b1;
        plru[set_idx].left = 1'b0;
      end

      2: begin
        plru[set_idx].root  = 1'b0;
        plru[set_idx].right = 1'b1;
      end

      3: begin
        plru[set_idx].root  = 1'b0;
        plru[set_idx].right = 1'b0;
      end
    endcase
  endfunction

  function automatic dc_addr_t shadow_line_addr(
    input dc_set_t set_idx,
    input dc_tag_t tag
  );
    return {tag, set_idx, {OFFSET_BITS{1'b0}}};
  endfunction
endclass
