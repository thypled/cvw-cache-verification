+incdir+src/config
+incdir+tb/dcache

// CORE-V-Wally configuration package.  BranchPredictorType.vh is included by cvw.sv.
src/cvw.sv

// Generic RTL dependencies used by the cache.
src/generic/mux.sv
src/generic/or_rows.sv
src/generic/priorityonehot.sv
src/generic/binencoder.sv
src/generic/decoder.sv
src/generic/flop/flop.sv
src/generic/flop/flopen.sv
src/generic/flop/flopenl.sv
src/generic/flop/flopenr.sv
src/generic/flop/flopenrc.sv
src/generic/mem/ram1p1rwe.sv
src/generic/mem/ram1p1rwbe.sv
src/generic/mem/ram1p1rwbe_64x22.sv
src/generic/mem/ram1p1rwbe_64x44.sv
src/generic/mem/ram1p1rwbe_64x128.sv

// Cache RTL.
src/cache/subcachelineread.sv
src/cache/cacheLRU.sv
src/cache/cachefsm.sv
src/cache/cacheway.sv
src/cache/cache.sv

// Testbench package/interface and UVM startup framework.
tb/dcache/dc_cfg_pkg.sv
tb/dcache/dc_if.sv
tb/dcache/dc_sva.sv
tb/dcache/dc_uvm_pkg.sv
tb/dcache/dc_env.sv
tb/dcache/dc_test.sv
tb/dcache/dc_s1b_test.sv
tb/dcache/dc_s1b02_test.sv
tb/dcache/dc_s1b03_test.sv
tb/dcache/dc_s1b04a_test.sv
tb/dcache/dc_s1b04b_test.sv
tb/dcache/dc_s1b04c_test.sv
tb/dcache/dc_top.sv
