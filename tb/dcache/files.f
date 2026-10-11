+incdir+src/config
+incdir+tb/dcache
+incdir+tb/dcache/infrastructure
+incdir+tb/dcache/sequences
+incdir+tb/dcache/tests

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

// Testbench infrastructure: package, interface, DUT harness, and components.
tb/dcache/infrastructure/dc_cfg_pkg.sv
tb/dcache/infrastructure/dc_if.sv
tb/dcache/infrastructure/dc_sva.sv
tb/dcache/infrastructure/dc_lru_sva.sv
tb/dcache/infrastructure/dc_uvm_pkg.sv
tb/dcache/infrastructure/dc_env.sv
tb/dcache/infrastructure/dc_top.sv

// Common test base, also the default SV01 entry point.
tb/dcache/tests/common/dc_test.sv

// Directed tests: S1B (reused by S2) and S3.
tb/dcache/tests/directed/dc_s1b_test.sv
tb/dcache/tests/directed/dc_s1b02_test.sv
tb/dcache/tests/directed/dc_s1b03_test.sv
tb/dcache/tests/directed/dc_s1b04a_test.sv
tb/dcache/tests/directed/dc_s1b04b_test.sv
tb/dcache/tests/directed/dc_s1b04c_test.sv
tb/dcache/tests/directed/dc_s1b05_test.sv
tb/dcache/tests/directed/dc_pipeline_sanity_test.sv
tb/dcache/tests/directed/dc_s3_h1_test.sv
tb/dcache/tests/directed/dc_s3_h2_test.sv

// Random tests.
tb/dcache/tests/random/dc_cmo_random_test.sv
