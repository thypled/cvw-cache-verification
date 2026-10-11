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
