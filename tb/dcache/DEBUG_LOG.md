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

## 1B completion regression — 2026-09-22

The completed 1B source was rebuilt from a fresh private work library and run
in the `VCS-CentOS7` VMware guest. The repository base was
`19debf9ffedb77723c38b91b542d0ab2f07fed77`; the simulated guest snapshot also
included the then-current uncommitted testbench comments, and its combined
`src/` plus `tb/dcache/` source-manifest SHA-256 (excluding this log) was
`ccf2c27b4798312359e9064df6dce737d95dcce7f08a215c9406f752da32b487`.

Both version gates reported `VCS O-2018.09-SP2_Full64`. `VCS_USE_MALLOC=1`
and `VCS_TARGET_ARCH=linux64` were set, `VCS_ARCH_OVERRIDE` was unset, and the
build used a private `synopsys_sim.setup`, work library, and the VCS18 UVM DPI.
UVM compilation, design compilation, and elaboration all returned zero.

Build and run directory:

```text
/home/vcs/projects/cache_extracted_vcs18_20260922/out/vcs18_1b_20260922_001
```

### Normal regression

The final normal regression contains 36 runs: all eight tests at baseline for
seeds 1, 2, and 3 (24 runs), plus the four fixed delay profiles for B03, B04B,
and B04C at seed 1 (12 runs).

| Scope | Tests / profiles | Seeds | Runs | Process RC | UVM_ERROR / UVM_FATAL | Assertion failures | Result |
|---|---|---:|---:|---:|---:|---:|---|
| Baseline | `dc_test`, `dc_s1b_test`, `dc_s1b02_test`, `dc_s1b03_test`, `dc_s1b04a_test`, `dc_s1b04b_test`, `dc_s1b04c_test`, `dc_s1b05_test` | 1–3 | 24 | all 0 | all 0 / 0 | 0 | Pass |
| Delay | B03, B04B, B04C × `first2`, `gap1`, `last2`, `combined212` | 1 | 12 | all 0 | all 0 / 0 | 0 | Pass |

An independent post-run checker parsed the real `DC_SUMMARY` line from every
normal log. All observed CPU request/completion, STORE, FLUSH, FETCH, WB, beat,
ACK, CPU comparison, and WB-line comparison counts matched the table in
`tb/dcache/README.md`; `cpu_pending`, `bus_plan`, `flush_plan`, and
`bus_pending` were zero in all 36 runs. Its final result was:

```text
VERIFY_PASS normal=36 negative=2 counts=matched pending=zero
```

The per-run details are retained in `regression.tsv`, with one normal log and
one coverage database per run under `log/normal/` and `cov/normal/`.

### 06E expected-fail evidence

The two negative runs used separate logs and coverage databases and were not
included in the normal pass count or normal coverage merge.

| Test | Fault | RC | UVM_ERROR / UVM_FATAL | Required checker evidence | Result |
|---|---|---:|---:|---|---|
| `dc_test` | `expected_byte` | 0 | 1 / 0 | `DC_INJECT` followed by the intended `DC_SCB Load mismatch` at `0x48` | Detected as expected |
| `dc_s1b04b_test` | `drop_wb_beat` | 0 | 7 / 0 | beat-3 injection followed by beat-order, 7-vs-8 count, and WB-line mismatch diagnostics | Detected as expected |

The zero process return codes are expected UVM behavior and were not used to
judge these negative tests; the exact injection and checker messages were
verified instead.

### Coverage result

Coverage was enabled at elaboration and for every simulation. Each run wrote a
separate test database. The final VCS18 URG merge combined the elaboration
design database with all 36 normal test databases and completed with RC 0 and
no URG error diagnostics. Negative databases remained separate.

Final merged database and report:

```text
/home/vcs/projects/cache_extracted_vcs18_20260922/out/vcs18_1b_20260922_001/cov/merged_normal_final.vdb
/home/vcs/projects/cache_extracted_vcs18_20260922/out/vcs18_1b_20260922_001/cov/report_normal_final
```

| Metric | Result |
|---|---:|
| Tests merged | 36 |
| Total coverage score | 82.16% |
| Line / condition / toggle / FSM / branch | 78.40% / 88.99% / 82.90% / 61.11% / 73.84% |
| Assertion metric | 100.00% |
| Functional group score | 89.88% |
| Required cover properties | 5 / 5 matched |

`store_cg`, `wb_cg`, `wb_beat_cg`, and `set_cg` reached 100%. `delay_cg`
reached 83.33%, with only the deliberately out-of-matrix `other` profile
uncovered. `flush_cg` reached 66.67% because the documented observational
one-WB flush bin is not an acceptance gate. `path_cg` reached 79.17%; its
uncovered operation/path cross combinations are likewise documented as
observations rather than scenario requirements in `1B06_D.md`.

### Debug incidents and bug outcome

No RTL, UVM testbench, reference-model, scoreboard, sequence, assertion, or
coverage-model defect was found, so this run made no SystemVerilog behavior
change.

Two flow/infrastructure incidents were resolved and are not classified as TB
bugs:

1. After the VM resumed, the first elaboration attempt could not contact the
   local license server. The existing `lmgrd`/`snpslmd` service was started
   from `/home/vcs/synopsys_apps/scl/2021.03/Synopsys.dat`, after which the same
   fresh build elaborated successfully.
2. The first URG command supplied only per-run test databases. VCS18 returned
   RC 0 but logged `Design Not Loaded Yet`; that report was rejected. The valid
   merge supplied `cov/elab.vdb` together with all normal run databases and
   produced the 36-test report above with zero URG errors.

VCS18 also warns that `-cm` is not a `vlogan` option; coverage instrumentation
was correctly applied at `vcs` elaboration and `simv` runtime. This warning did
not remove or invalidate the collected coverage.


## S2 reproducible-flow acceptance — 2026-09-22

S2-01 through S2-04 are complete. The repository entry point is
`python scripts/dcache/run.py --suite acceptance --out out/<new-directory>`.
The runner pins the VCS18 absolute path, checks both version IDs, separates
UVM/design compilation and elaboration, and retains commands, RCs, effective
configuration, source hashes, per-run verdicts and coverage references.

The accepted snapshot is based on `1c655ae1aa9e25110d3e13e3dec1da641085a4bd`
plus the new runner/passive probe and the existing uncommitted monitor/coverage
comments. Its source-and-runner manifest SHA-256 is:

```text
496d0c0b4cee02b0b283a96585d805f67a583d0cd555847506b85d3dbfc36c43
```

The manifest was unchanged before/after execution and matched the host source
at archive time. It is a different manifest scope from the earlier S1B digest:
this one also includes the runner and standalone SV01/probe sources.

Fresh guest project/build directory:

```text
/home/vcs/projects/cache_extracted_s2_20260922_001/out/s2_acceptance_001
```

| Check | Result |
|---|---|
| VCS18 vlogan/vcs version gates | O-2018.09-SP2_Full64, RC 0 |
| UVM/design compilation and elaboration | RC 0 |
| Normal regression | 36/36 PASS; RC 0, UVM_ERROR/FATAL 0/0, assertion failures 0 |
| DC_SUMMARY | All transaction/comparison counts matched; pending/plans zero |
| expected_byte self-test | One injection, intended load mismatch, 1 error / 0 fatal, RC 0 |
| drop_wb_beat self-test | Beat-3 injection, specified order/count/line errors, 7 errors / 0 fatal, RC 0 |
| URG | RC 0, no error diagnostics, design DB + 36 normal test DBs; negatives excluded |
| Coverage | SCORE 82.16%, ASSERT 100%, GROUP 89.88%, required covers 5/5 |
| SV01 equivalence | Separate original-SV and UVM runs passed; six ordered event records match |
| Source inventory | 32 normal-platform SV files, 4014 physical lines; passive probe separate |

The SV01 comparison uses the same explicit two loads at 0x48, initial line,
zero extra delays, and VCS18. A read-only bind probe records requests,
completions/returned words, fetch address, ACK beat/line and cycles relative to
the first request. Both sides match at cycles 0 (request/fetch), 9 (ACK),
10 (first completion), and 13 (second request/completion). Existing testbench
checks also pass. No DUT or existing SV01 protocol was modified; the probe is
not compiled into normal coverage runs. This closes the previously unindexed
S1A trace evidence without constructing SV copies of new S1B scenarios.

Four adversarial parser test groups pass on host Python 3 and guest Python 2.7.
Downloaded real run logs were rechecked offline with the same verdict code;
all 38 results pass and both trace files match. The complete verdict, source
manifest, command list, result rows and text coverage extracts are checked in
under `tb/dcache/acceptance/s2_20260922/`; the human-readable index is
`tb/dcache/S2_ACCEPTANCE.md`. Full logs/reports are also copied to the host's
ignored `out/s2_acceptance_20260922/`; VDBs remain in the guest build directory.

No RTL/TB behavior defect was found. One development build's elaboration failed
with `Feature removed during lmreread` while the existing license vendor daemon
restarted. That failed build remains under
`/home/vcs/projects/cache_extracted_s2_dev01/out/equiv01`; it was not counted as
PASS. After service recovery, independent new snapshots/builds passed. No
license files or global tool configuration were changed.

S2 has no remaining work. S3 H1/H2 bug reproduction is the next stage.


## Checker simplification — 2026-09-23 (no new EDA run)

The user requested a limited cleanup after a read-only checker review, then
explicitly instructed that it be committed without running regression.

- Removed the request-only bus alignment assertion already covered by the
  broader known-and-aligned property. Removed the redundant <=7 range check
  on a known 3-bit WB beat index; X/Z detection remains.
- Removed the two post-STORE checks of Model's own dirty bit/external memory.
  DUT read-data, beat/line, ownership, count and final independent-memory checks
  remain; no Model or DUT behavior was changed.
- Replaced count-dependent `scenario_done` with SCB `is_idle()` for drain.
  Outstanding CPU/bus/flush work still blocks drain. Expected operation counts
  remain check-phase errors rather than determining whether drain can finish.
- Negative-log acceptance requires the intended injection and primary checker,
  allows only fault-specific downstream diagnostics, and cross-checks the UVM
  error total against actual messages. It no longer requires exactly seven
  cascaded errors for the dropped-beat self-test.

Completed validation: six Python checker test groups passed, including primary
errors without cascades and rejection of unrelated/missing/wrong diagnostics.
The updated parser also accepted all 36 normal and two negative historical S2
logs. This checks parser compatibility, not the modified SV behavior.

No VCS compilation, elaboration, simulation or coverage merge was started.
The planned dynamic drain boundary checks and full regression were not run, per
user instruction. A source snapshot was exported to
`/home/vcs/projects/cache_checks_drain_20260923_001/`, but no build/run PASS is
claimed for it. Prior S1B/S2 evidence remains specific to its original snapshot.

## S3-01 pipeline scheduling rewrite — 2026-09-27 (static only)

Scope: one M item and one E preview address; opt-in LOAD/STORE scheduling,
pre-posedge completion/data sampling, enabled tag/data read qualification,
STORE-to-LOAD setup bubble, finite 0–3-cycle hit holds, and causal monitor
ordering (old bus service, old CPU completion, new CPU request, new bus begin).
Legacy BFM tasks, raw event schema, Model/SCB and production RTL are unchanged.
The existing partial pipeline edits were completed; unrelated workspace edits
and historical log additions are retained separately. Contract and timing table:
[PIPELINE_SCHEDULING.md](PIPELINE_SCHEDULING.md).

At the user's explicit request, no VCS compilation, elaboration, simulation or
coverage tools were run. The VM was opened during initial preparation before
that request; no EDA command was executed. There are no compile/elab/run RCs,
UVM counts, assertion results or VDB/report paths for this rewrite. S2 PASS is
not reused; S3-01 dynamic acceptance remains outstanding.

Static checks completed:

- Filelist/package include closure: 34 normal SV sources, including the two
  scheduling sanity files.
- Python result-gate tests: 7 passed, including rejection of missing/incorrect
  scheduling evidence at RC=0.
- Baseline acceptance matrix remains 38 rows (36 normal, 2 checker negatives);
  SV01 equivalence entry is unchanged.
- New single-test recipe has fixed expected CPU/bus/scheduling counts and
  retains the existing watchdog and VCS18-only runner configuration. It has
  not been run.
- Source review covers E promise consumption, full-address match, stalled M
  retention, delayed follower fallback and sequence-end pending preview.

SV/Python/filelist manifest SHA-256 for the static snapshot:
`d4f4685c3ed10a429927e1a2d75129e4586e9d1a9e850eb9248861e341f9e3cd`. This identifies source bytes, not a simulator PASS.

No H1/H2 checker or bug reproduction, mutation, CMO/kill, RTL modification or
S3 coverage closure was implemented.

## S3 H1 same-set dirty SVA — 2026-09-29

Added a read-only `cacheway` bind checker in the existing `dc_sva.sv`. It checks
that a same-set dirty update is visible on `Dirty` at the next SVA sampling
edge, after the update edge's NBA region. A separate cover records the
uninitialized-safe, clean-to-dirty same-set window. This is checker work only;
the H1 stimulus matrix and S3 acceptance are not complete.

VCS18 `vlogan -ID` and `vcs -ID` both reported `O-2018.09-SP2_Full64`.
Each run used a fresh guest source snapshot and output directory, with
`VCS_USE_MALLOC=1`, `VCS_TARGET_ARCH=linux64`, and `VCS_ARCH_OVERRIDE` cleared.

| Run | Source manifest SHA-256 | Result |
| --- | --- | --- |
| Normal `dc_s1b04b_test`, seed 1 | `7379cfe31a315d2e2452c090dad2902113ef6d767bf22594b7f6d7fed053f16c` | compile/elab/run/URG RC 0; 0 UVM errors/fatals, 0 assertion failures; same-set assertion succeeded in all four ways; clean-to-dirty cover hit once in way 0; `DC_SUMMARY` 8 requests/done, 1 store, 1 WB, 8 beats, 1 WB line compare, no pending work |
| Isolated `M_H1_NO_DIRTY_FORWARD` on the same test | `6c7cc0b33e05daacac786dde7e6ab9ed3194aaaace1b4c52606e2e23b2ccb7ee` | compile/elab RC 0; run intentionally fails at 165 ps with `S3_H1_DIRTY_FORWARD` in way 0 |

Normal evidence: `/home/vcs/projects/cvw_s3_sva_20260929_src/out/sva_single_01/`
(`status.json`, `results.json`, per-run log, `cov/report_normal/asserts.txt`,
normal VDB, and source manifest). Mutation evidence:
`/home/vcs/projects/cvw_s3_sva_20260929_mut/out/sva_mutation_03/`
(`status.json`, per-run log, source manifest). The mutation only replaced the
same-set `Dirty` forwarding assignment in the isolated snapshot; repository
RTL was unchanged. Two earlier mutation attempts were invalidated by host
sleep/network loss and a stopped license daemon; neither is counted.

`python3 scripts/dcache/test_checks.py` passed all 7 parser tests. No full
acceptance, H1 four-way recipe, or H2 validation was run for this source.

## S3 H1/H2 completion — 2026-10-03

Integrated independent four-way hit-history and unauthorized-storage-write SVA
in dc_lru_sva.sv. The expected update uses the sampled stored tree and actual
HitWay, never DUT CurrLRU/NextLRU or its read-address mux. Added the known
different-set dirty-read check and three per-way dirty trigger covers.
New UVM recipes exercise all four H1 EQ/NEQ ways, H2 control/same-set/1-3
cycle holds/swapped sets, and tree-PLRU versus true-LRU. Production RTL,
legacy BFM, Model/SCB prediction and raw event schema are unchanged.

VCS18-only gates both report O-2018.09-SP2_Full64. Every valid build/run uses
VCS_USE_MALLOC=1, VCS_TARGET_ARCH=linux64, and cleared VCS_ARCH_OVERRIDE,
private WORK/setup and the VCS18 UVM DPI. Compile/elaboration RCs are 0.

- Normal: 16 S3 directed configurations plus pipeline sanity, and all 36
  baseline normal runs: 53 runs, RC=0, UVM_ERROR/FATAL=0, SVA failures=0,
  exact operation/bus/comparison counts and drained pending/plan state.
- Two original checker-fault negatives detected their designated diagnostics.
- SV01 legacy/UVM pair both RC=0; all six transaction/data traces agree.
- H1 isolated set-dirty-forward mutation: genuine clean-to-dirty trigger at
  1095 ps, dirty storage becomes 1 but Dirty remains 0;
  S3_H1_DIRTY_FORWARD detects at 1105 ps.
- H2 isolated no-Stall-LRU-selection mutation: S old tree=110, S way3 hit;
  release at 1665 ps writes 000 instead of independent 010;
  S3_H2_LRU_WRITE detects at 1675 ps before downstream bus replacement.
- Both RTL-negative process RCs are 0 but the intended SVA fatal is present.
  Final UVM severity/DC_SUMMARY are unavailable due to early termination;
  trigger, property failure context, precise primary ID and source are required.
- H1/H2 mandatory cover entries: 14/14 nonzero. Baseline original assertions
  have real successes 13/13, all five original covers hit, GROUP=89.88%.
  PLRU discriminator first WB is 0x3040 (way2), at 840 ps.

URG loaded each elaboration design DB together with normal run DBs; normal
and negative databases are isolated. The new per-set properties expand the
global ASSERT denominator with unvisited S5 sets (S3 global ASSERT=46.90%,
baseline=44.25%). The old total-score baseline gate therefore reported FAIL
after all runs passed. Original status is preserved. Current gates check the
original 13 properties individually and all S3 target covers; all existing
logs were rechecked after byte-exact SV/SVH/VH/filelist identity validation.
This is explicit Python postprocessing, not a claim of new simulation.
13 adversarial parser/recheck tests passed. No SV changed after the valid
normal/mutation snapshots were compiled.

Invalid development attempts are not counted: source _001 failed elaboration
on VCS18's unsupported direct-interface dump argument; the initial h1
mutation removed clear forwarding too and failed at the first refill's
unknown old dirty read; initial h2 detection was rejected by the old parser's
single-line Fatal assumption. The valid _002 h1 mutation preserves clear
forwarding and targets set-dirty forwarding only; both valid negatives require
the actual intended trigger and VCS18 property failure context.

Normal guest source: /home/vcs/projects/cvw_s3_close_20261003_002; outputs
out/s3_001, out/acceptance_001 and out/equivalence_001. Mutation guest sources:
/home/vcs/projects/cvw_s3_close_20261003_mut_h1_002 and
/home/vcs/projects/cvw_s3_close_20261003_mut_h2_002; output out/mutation_001.

Normal source manifest: `d2b1b5138bff6509291b119498f460c3731f4f7c921e086caf6bcf731e2d817b`.
H1 mutation source manifest: `8302cd6cfc2883a197c639a7b7697b4189f9974386d0845ac5cbd96abf8b4904`.
H2 mutation source manifest: `34ad05e02cc29377a65eb950d0c840d94a333bfd379a88c0ba791f5723c44977`.

Committed evidence index: tb/dcache/acceptance/s3_20261003/summary.json,
source/commands/results/status, current recheck verdicts, actual filelists,
cover/assert reports, mutation patches/logs, and four VCD-extracted SVG/PNG/
CSV/JSON windows. Full VCD/VDB/builds stay under the corresponding host out/
directories; S3_VCD_evidence.zip bundles the four full original VCDs.
Report: tb/dcache/S3_REPORT.md and output/pdf/s3_h1_h2_report.pdf.

S3 exit conditions are met in the fixed-cache historical-mechanism scope.
No complete old CPU/SoC replay, CMO/kill or full-set coverage claim is made.
Next stage: S4, awaiting the user's next task.


## CBO BFM timing reference — 2026-10-05

Established the current cache's request/hold/completion protocol from the parent
controller, LSU and hazard source plus current cache/FSM/array source, then
measured it in a standalone fresh VCS18 snapshot. Reference and complete BFM
example: `CMO_BFM_TIMING.md`. Production RTL and the in-progress UVM CBO work
were not edited by this task. The standalone source/filelist/runner, 26 case
results, source manifest, command RCs, 8 VCD-derived images and PRE/POST cycle
extract are retained in `acceptance/cmo_timing_20261005/`.

Both vlogan/vcs gates report O-2018.09-SP2_Full64. Compile/elab/sim/URG RCs are
0. VCS_USE_MALLOC=1 and VCS_TARGET_ARCH=linux64 were set, VCS_ARCH_OVERRIDE
cleared, and URG loaded the design and run DBs together. 17 assertion properties:
13 with real success, four different-set H1 properties uncovered, zero failures.
UVM is not instantiated; UVM_ERROR/FATAL are N/A. DC_SUMMARY: cpu_req/done=209,
LOAD compares=167, FETCH=50, WB=9, WB beats=72, ACK=59, pending=0, CBO cases=26.
All 26 immediate follower LOADs hit with no extra E setup bubble. Measured CBO
posedge samples: no-WB=2, baseline WB=11, delay(2,1,2) WB=22; ADDRESS_SETUP
hold 1/3 adds exactly 1/3. Completion has PRE CacheCommitted=1: drivers must
use CacheStall/Stall qualification and not wait for CacheCommitted to clear.
This is normal interface-timing evidence, not S4 UVM/CANCEL/reset acceptance.

Guest project: `/home/vcs/projects/cvw_cmo_timing_20261005_001`, output
`out/timing_002`. Source manifest SHA-256:
`50e0f0810d0f9053e932ca3adc6630614e64891b6f91b89bf45a43a424d5f9e9`.
Host evidence/source/parent-source copies:
`out/cmo_timing_20261005_001/`. VCD SHA-256 and compiled-source hashes are in
`acceptance/cmo_timing_20261005/summary.json`. The prior `out/timing_001`
failed elaboration (RC=255) while the restored vendor license service was
starting; its status/logs remain available and it is excluded from PASS.


## S4 CBO Model integration — 2026-10-05 (static only)

Reviewed the user's CBO Model proposal and completed `dc_model.sv`'s existing
partial CBO entry. `begin_op()` now snapshots INVAL/CLEAN/FLUSH/ZERO into pending
and an optional single WRITEBACK plan, then returns before LOAD/STORE miss
handling. ZERO selects the hit way, first invalid way or independent PLRU victim;
it never requests FETCH. CLEAN/FLUSH plan WB only for the independent shadow
target's dirty state, not for the DUT's aggregate HitLineDirty signal.

`complete_bus()` accepts CLEAN/FLUSH/ZERO WRITEBACK and commits expected memory
at the matched ACK; FETCH installation remains restricted to LOAD/STORE.
`finish_op()` implements invalidate/clean/flush and zero-line installation,
validates hit-way/tag ownership, and updates independent PLRU for every ZERO.
Unfinished plans still prevent CPU completion. Existing LOAD/STORE/FLUSH_ALL
source paths were compared and remain unchanged.

Static checks: no empty condition, balanced SV declaration/block/delimiter
structure, no shadow/memory/PLRU updates or FETCH creation in CBO planning, and
`git diff --check` passed. Model SHA-256:
`1d2c87c1b1e918d38eea138c71583ad3dcd26bacd376f1787712a3cd788d7480`.
No SV compile/elaboration/simulation was performed for this revision, as the
user requested no simulation; prior timing/S3 evidence does not cover this
Model change. SCB's CPU completion dispatch still needs separate CBO handling;
this is Model implementation only, not complete S4 integration or acceptance.


## S4-01 serial CBO infrastructure — 2026-10-05 (compile/elab only)

Implemented the non-test portions of the user's integration proposal.
`dc_if.cpu_cbo(op, addr)` uses the measured CMO timing contract: prepare PAdr
and NextSet for a verified enabled SRAM read; launch on negedge; qualify
CacheStall/Stall from mon_cb's pre-posedge snapshot; publish done and withdraw
CMOpM on the following negedge. The watchdog is initialized, ZERO uses all-one
ByteMask, other CMOs use zero mask, WriteData/done_data are zero, and reset/kill
are rejected in this normal profile. Existing LOAD/STORE/FLUSH_ALL BFMs remain
byte-identical to their prior implementations.

Driver groups the four serial CBO cases. SCB accepts CBO CPU_COMPLETE without a
LOAD comparison and retains ownership/unfinished-plan checks plus finish_op.
Monitor checks declared CBO operation against observed one-hot CMOpM and
CacheRW=00 before publishing CPU_REQUEST. Raw event shape and bus beat/ACK
metadata ownership are unchanged. Model and drive_pipeline were not modified;
ZERO-hit PLRU and the extra-WB policy remain deferred to later S4 work.

Using current tb/dcache/files.f, VCS18 vlogan/vcs -ID gates both report
O-2018.09-SP2_Full64. UVM compile, design compile and full dc_top elaboration
all returned RC=0. VCS_USE_MALLOC=1, VCS_TARGET_ARCH=linux64 and the cleared
VCS_ARCH_OVERRIDE/private-library/UVM-DPI adapter were used. No sequence/test
was added, no simv or URG was run, and there are no dynamic UVM/assertion/count
results or S4 acceptance claim for this revision. Previous timing/S3 PASS is not
transferred to this implementation.

Fresh guest project: /home/vcs/projects/cvw_cbo_integration_20261005_001.
Output: out/compile_001. Host evidence and exact source snapshot:
`out/cbo_integration_20261005_001/`. status.json records
compile_elaboration_only=true and simulation_run=false; commands.json retains
all five RC=0 commands and their logs. Source manifest SHA-256:
`03c085065f98f207a709f6b8f9c50ad3dde4f2896d50f7b66d69d58087360f70`.
The compile snapshot includes pre-existing user COV edits and monitor comments;
those unrelated edits are retained in the working tree, not included in this
commit. Source bytes were verified unchanged after compilation/elaboration.


## S4 infrastructure support — 2026-10-06

Scope: infrastructure only. Formal tests/sequences, SVA, COV and DUT are unchanged.
The user authorized temporary, uncommitted fixtures under out/.

Added CBO E/M handoff, strict E-read reuse, ADDRESS_SETUP-only finite holds,
E-only cancellation, first-action/bus-free CPU_KILL, runtime reset and epochs.
SCB now excludes completed CBOs from LOAD comparison counts and separately
accounts COMPLETE/KILL/RESET and ACK/reset bus terminals. Model cancellation
removes only uncommitted predictions; reset preserves already ACKed expected_mem.
Driver interrupts its held item once, withdraws old M and clears E promises,
including while idle between items. End checks include monitor/driver ownership.

The temporary E-only cancellation check found a real responder race: after a
qualified hit completion edge read E, old M could look like a miss during the
half-cycle before negedge withdrawal. The responder accepted that transient,
then supplied old-line data to the following cold FETCH. BUS_IDLE now rejects
old-M requests on a previously qualified completion edge. Busy CBO/WB/FETCH
service timing is unchanged; no expected-data or DUT workaround was applied.

Final fresh guest project: /home/vcs/projects/cvw_s4_infra_20261006_005.
Source manifest: `57b111d459e8e3c3d4af3ed3c8c501374df61a6196de6f28a2c6e72865b16890` (base 8f51010).
VCS18 vlogan/vcs gates both report O-2018.09-SP2_Full64; all final tool commands
have RC=0. VCS_USE_MALLOC=1, VCS_TARGET_ARCH=linux64, VCS_ARCH_OVERRIDE cleared;
existing split compilation/UVM DPI/setup used; URG loads design and run DBs.

| Group | Actual verdict |
| --- | --- |
| acceptance | 36 normal runs PASS, 2 checker negatives detect intended faults (UVM_ERROR=1/7), SV01 6-record traces identical; GROUP=89.88%; all 13 legacy obligations succeed; zero assertion failures |
| S3 | 17/17 PASS, including pipeline sanity; all 14 target covers matched; zero UVM errors/fatals/assertion failures |
| Temporary infrastructure | 12/12 PASS; 96 requests = 83 done + 7 kill + 6 reset; 47 bus requests = 43 ACK + 4 reset; 78 WB beats, 59 LOAD and 8 WB line comparisons; no pending; independent memory checks pass |
| Existing CBO timing recipes | 26/26 through actual current driver/responder; every per-case cycle/bus count matches old reference; 26 adjacent followers have zero setup bubbles |

Evidence/index: out/s4_infra_20261006_001/index.json; exact source copy, logs,
reports, SV01 traces, fixture bytes/hash and 16 VCDs retained on host. Complete
normal/negative VDBs retained in guest out/acceptance_001, out/s3_001,
out/infra_probe_001 and out/cmo_driver_001. Compact evidence is recorded in
[tb/dcache/acceptance/s4_infra_20261006/README.md](acceptance/s4_infra_20261006/README.md).
The source snapshot includes pre-existing user COV/monitor comment edits;
those edits are preserved but excluded from this task's commit.

Superseded 001/002/004 outputs and failed/interrupted 003 attempts are excluded.
003 includes the diagnosed half-cycle race and host-sleep license/network
failures; final 005 is a new source/build/run, not a rejudged historical PASS.

No full S4 acceptance claim: ZERO-hit PLRU policy and other-dirty extra WB remain
unresolved and independently checked; formal S4 scenes/SVA/COV/mutations belong
to the user. No mid-transfer ordinary kill or AHB acceptance protocol was added.
