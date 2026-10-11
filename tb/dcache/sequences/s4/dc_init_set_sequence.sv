class dc_init_set_sequence extends dc_cmo_range_sequence;
  `uvm_object_utils(dc_init_set_sequence)

  dc_set_t set_id;
  dc_addr_t pool[$];
  int valid_count, dirty_count;

  function new(string name = "dc_init_set_sequence");
    super.new(name);
  endfunction

  function void build_stream(dc_cmo_stream target, dc_set_t selected_set,
                             int pool_size, int requested_valid = -1,
                             int requested_dirty = -1);
    dc_tag_t tag;
    dc_addr_t addr;
    dc_word_t data;
    dc_mask_t mask;
    dc_addr_t old_lines[$];
    int dirty_indices[$];
    bit duplicate;
    int touches, index;
    if (target == null || pool_size < NUMWAYS+1 || pool_size > 32 ||
        requested_valid < -1 || requested_valid > NUMWAYS ||
        requested_dirty < -1 || requested_dirty > NUMWAYS)
      `uvm_fatal("DC_RANDOM_CFG", "Invalid initialization parameters")
    stream = target;
    first = stream.items.size();
    set_id = selected_set;
    pool.delete();

    // Reusing a set clears only its known resident lines via real requests.
    // Memory and PLRU history survive; a new sequence is not a reset.
    for (int w = 0; w < NUMWAYS; w++)
      if (stream.planner.shadow[set_id][w].valid)
        old_lines.push_back(shadow_address(w));
    old_lines.shuffle();
    foreach (old_lines[i])
      stream.append(DC_OP_CBO_INVAL, old_lines[i], DC_CMO_INIT);

    while (pool.size() < pool_size) begin
      tag = dc_tag_t'({$urandom(), $urandom()});
      addr = {tag, set_id, {OFFSET_BITS{1'b0}}};
      duplicate = 0;
      foreach (pool[i]) if (pool[i] == addr) duplicate = 1;
      if (!duplicate) pool.push_back(addr);
    end
    // Full sets are common, but empty and partially occupied sets remain legal.
    valid_count = requested_valid;
    if (valid_count < 0)
      valid_count = ($urandom_range(0, 99) < 65) ? NUMWAYS : $urandom_range(0, NUMWAYS-1);
    dirty_count = (requested_dirty < 0) ? $urandom_range(0, valid_count) : requested_dirty;
    if (dirty_count > valid_count)
      `uvm_fatal("DC_RANDOM_CFG", "dirty_count exceeds valid_count")

    for (int i = 0; i < valid_count; i++) begin
      stream.append(DC_OP_LOAD, pool[i], DC_CMO_INIT);
      dirty_indices.push_back(i);
    end
    dirty_indices.shuffle();
    for (int i = 0; i < dirty_count; i++) begin
      data = {$urandom(), $urandom()};
      mask = dc_mask_t'($urandom_range(1, 255));
      addr = pool[dirty_indices[i]] + dc_addr_t'($urandom_range(0, NUM_BEATS-1)*8);
      stream.append(DC_OP_STORE, addr, DC_CMO_INIT, data, mask);
    end
    touches = (valid_count == 0) ? 0 : $urandom_range(0, 12);
    repeat (touches) begin
      index = $urandom_range(0, valid_count-1);
      stream.append(DC_OP_LOAD, pool[index] + dc_addr_t'($urandom_range(0, NUM_BEATS-1)*8), DC_CMO_INIT);
    end
    count = stream.items.size() - first;
    stream.link_range(first, count, 0);
    `uvm_info("DC_RANDOM_INIT", $sformatf(
      "set=%0d valid=%0d dirty=%0d pool=%0d touches=%0d requests=%0d",
      set_id, valid_count, dirty_count, pool_size, touches, count), UVM_LOW)
  endfunction

  function dc_addr_t shadow_address(int way);
    return {stream.planner.shadow[set_id][way].tag, set_id, {OFFSET_BITS{1'b0}}};
  endfunction
endclass
