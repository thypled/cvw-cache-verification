class dc_set_random_sequence extends dc_cmo_range_sequence;
  `uvm_object_utils(dc_set_random_sequence)

  function new(string name = "dc_set_random_sequence");
    super.new(name);
  endfunction

  function void build_stream(dc_cmo_stream target, dc_set_t set_id,
                             input dc_addr_t pool[$], int operations,
                             bit pipe_mode = 1);
    dc_addr_t resident[$], history[$], fresh[$], absent[$], candidates[$], probes[$];
    bit seen[dc_addr_t];
    dc_addr_t addr;
    dc_op_e op;
    dc_word_t data;
    dc_mask_t mask;
    int weights[7];
    int valid_lines, dirty_lines, total, pick, hit_percent, bucket, selected;
    if (target == null || operations < 1 || pool.size() <= NUMWAYS)
      `uvm_fatal("DC_RANDOM_CFG", "Invalid random segment")
    stream = target;
    first = stream.items.size();
    foreach (pool[i]) begin
      if (set_index(pool[i]) != set_id || line_addr(pool[i]) != pool[i])
        `uvm_fatal("DC_RANDOM_CFG", "Pool must contain aligned lines in one set")
      seen[pool[i]] = (stream.planner.find_hit_way(pool[i]) >= 0);
    end

    repeat (operations) begin
      resident.delete(); history.delete(); fresh.delete(); absent.delete();
      valid_lines = 0; dirty_lines = 0;
      for (int w = 0; w < NUMWAYS; w++) begin
        if (stream.planner.shadow[set_id][w].valid) begin
          valid_lines++;
          if (stream.planner.shadow[set_id][w].dirty) dirty_lines++;
        end
      end
      foreach (pool[i]) begin
        if (stream.planner.find_hit_way(pool[i]) >= 0) resident.push_back(pool[i]);
        else begin
          absent.push_back(pool[i]);
          if (seen[pool[i]]) history.push_back(pool[i]);
          else fresh.push_back(pool[i]);
        end
      end
      // Six operations, not fourteen scenario recipes. FLUSH_ALL is excluded.
      weights[DC_OP_LOAD] = 20;
      weights[DC_OP_STORE] = 30;
      weights[DC_OP_FLUSH_ALL] = 0;
      weights[DC_OP_CBO_INVAL] = 10;
      weights[DC_OP_CBO_CLEAN] = 10;
      weights[DC_OP_CBO_FLUSH] = 10;
      weights[DC_OP_CBO_ZERO] = 20;
      if (valid_lines < NUMWAYS) begin
        weights[DC_OP_LOAD] += 20;
        weights[DC_OP_STORE] += 20;
      end
      if (dirty_lines < 2) weights[DC_OP_STORE] += 25;
      if (dirty_lines == NUMWAYS) weights[DC_OP_CBO_CLEAN] += 30;
      total = 0;
      foreach (weights[i]) total += weights[i];
      pick = $urandom_range(1, total);
      selected = 0;
      for (int i = 0; i < 7; i++) begin
        pick -= weights[i];
        if (pick <= 0) begin selected = i; break; end
      end
      op = dc_op_e'(selected);
      // Management ops need resident targets often; allocation ops need
      // misses often. A 15% broad choice keeps all pool addresses possible.
      hit_percent = (op inside {DC_OP_CBO_CLEAN, DC_OP_CBO_FLUSH, DC_OP_CBO_INVAL}) ? 75 : 40;
      if (op == DC_OP_STORE && dirty_lines < 2 && resident.size() != 0) hit_percent = 75;
      candidates.delete();
      if ($urandom_range(0, 99) < 15) candidates = pool;
      else if (resident.size() != 0 && $urandom_range(0, 99) < hit_percent)
        candidates = resident;
      else begin
        bucket = $urandom_range(0, 1);
        if (bucket == 0 && history.size() != 0) candidates = history;
        else if (fresh.size() != 0) candidates = fresh;
        else candidates = absent;
      end
      if (candidates.size() == 0) candidates = pool;
      addr = candidates[$urandom_range(0, candidates.size()-1)];
      seen[addr] = 1;
      // Ordinary transfers are word-aligned. CMO may name any byte in its line.
      addr += dc_addr_t'(is_cbo(op) ? $urandom_range(0, 63) : $urandom_range(0, NUM_BEATS-1)*8);
      data = {$urandom(), $urandom()};
      mask = dc_mask_t'($urandom_range(1, 255));
      stream.append(op, addr, DC_CMO_RANDOM, data, mask);
      if (pipe_mode && is_cbo(op) && $urandom_range(0, 7) == 0)
        stream.items[stream.items.size()-1].cbo_stall_cycles = $urandom_range(1, 3);
    end

    // Bounded end observation: revisit every used pool line, every word, in
    // shuffled order. Legitimate overwrites/discards are interpreted by Model;
    // this does not claim to observe values overwritten earlier in the stream.
    foreach (pool[i]) if (seen[pool[i]]) probes.push_back(pool[i]);
    probes.shuffle();
    foreach (probes[i]) begin
      int words[$];
      for (int w = 0; w < NUM_BEATS; w++) words.push_back(w);
      words.shuffle();
      foreach (words[w])
        stream.append(DC_OP_LOAD, probes[i] + dc_addr_t'(words[w]*8), DC_CMO_PROBE);
    end
    count = stream.items.size() - first;
    stream.link_range(first, count, pipe_mode);
  endfunction
endclass
