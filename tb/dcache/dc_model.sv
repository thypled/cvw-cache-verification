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

endclass
