# D-cache UVM Debug Log

This log records testbench, reference-model, scoreboard, sequence, assertion,
and simulator-language compatibility defects found while running the complete
`tb/dcache/files.f` test set. VMware, guest networking, license-service, and
host integration incidents are tracked separately and are not classified as
testbench defects here.

## Validation contract

- Simulator: VCS `O-2018.09-SP2_Full64` only.
- Tests: `dc_test`, `dc_s1b_test`, and `dc_s1b02_test`.
- Source list: `tb/dcache/files.f`.
- Pass gate: compile and elaboration exit zero, simulation exit zero, and the
  UVM report contains zero `UVM_ERROR` and zero `UVM_FATAL` messages.
- Runtime: clear `VCS_ARCH_OVERRIDE`; set `VCS_USE_MALLOC=1` for `vlogan`,
  `vcs`, and `simv`; use a private `synopsys_sim.setup` and work library.

## Test status

| Test | Compile | Elaborate | Simulate | UVM errors/fatals | Status |
|---|---:|---:|---:|---:|---|
| `dc_test` | Pass | Pass | Pass, seeds 1–3 | 0 / 0 | Pass |
| `dc_s1b_test` | Pass | Pass | Pass, seeds 1–3 | 0 / 0 | Pass |
| `dc_s1b02_test` | Pass | Pass | Pass, seeds 1–3 | 0 / 0 | Pass |

## Debug history

### TB-001: unpacked struct clearing is rejected during VCS18 elaboration

- Stage: elaboration.
- Symptom: VCS18 reported four `Error-[ICTA] Incompatible complex type`
  diagnostics in `dc_model.sv` when assigning `'0` to unpacked
  `shadow_line_t` and `pending_t` values.
- Root cause: VCS18 interpreted the unsized unbased literal as a one-bit source
  in these unpacked-struct assignments.
- Fix: clear every struct field explicitly at reset, operation initialization,
  and operation completion. No prediction behavior or DUT behavior changed.
- Verification: fixed in build `vcs18_debug_20260912_001`; a fresh VCS18
  compile and elaboration completed with exit code zero. The former four ICTA
  diagnostics are absent.

### TB-002: completion monitor samples read data after the address is cleared

- Stage: `dc_test` simulation.
- Symptom: both loads from address `0x48` were reported as
  `0x1111000000000000` instead of `0x2222000000000001`; the UVM summary
  contained two `DC_SCB` errors.
- Root cause: `cpu_load` sampled the correct DUT return value at the falling
  edge, toggled the completion marker, and then cleared `PAdr`. The monitor
  observed the marker at the following rising edge and sampled the now-changed
  combinational `ReadDataWord`, which selected word zero.
- Fix: latch the actual return value into the CPU completion sideband before
  toggling completion; the monitor publishes that latched value. DUT inputs
  retain their original SV01 timing.
- Verification: fixed in build `vcs18_debug_20260912_002`. `dc_test` changed
  from two load mismatches to zero UVM errors, and all three tests passed seeds
  1–3.

## Final regression — 2026-09-12

The final build used a fresh private work library and passed VCS18 version/path
gates before compilation. UVM 1.2 was compiled first, design sources were then
compiled from `tb/dcache/files.f`, and elaboration explicitly linked the VCS18
UVM DPI implementation.

| Test | Seed | Process RC | UVM_ERROR | UVM_FATAL | Result |
|---|---:|---:|---:|---:|---|
| `dc_test` | 1 | 0 | 0 | 0 | Pass |
| `dc_test` | 2 | 0 | 0 | 0 | Pass |
| `dc_test` | 3 | 0 | 0 | 0 | Pass |
| `dc_s1b_test` | 1 | 0 | 0 | 0 | Pass |
| `dc_s1b_test` | 2 | 0 | 0 | 0 | Pass |
| `dc_s1b_test` | 3 | 0 | 0 | 0 | Pass |
| `dc_s1b02_test` | 1 | 0 | 0 | 0 | Pass |
| `dc_s1b02_test` | 2 | 0 | 0 | 0 | Pass |
| `dc_s1b02_test` | 3 | 0 | 0 | 0 | Pass |

Final build directory:

```text
/home/vcs/projects/cache_extracted_vcs18_codex/out/vcs18_debug_20260912_002
```

The directory contains `uvm_compile.log`, `design_compile.log`, `elab.log`,
and one `dc_<test>_seed<seed>.log` file for every final regression row.

## Run artifacts

Remote build and run logs are retained under:

```text
/home/vcs/projects/cache_extracted_vcs18_codex/out/
```
