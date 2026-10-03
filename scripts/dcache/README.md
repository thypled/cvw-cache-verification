# D-cache VCS18 runner

This is the active UVM entry point. It uses only
`/home/vcs/synopsys_apps/vcs18_verdi18/vcs/O-2018.09-SP2` and Python's standard
library (Python 3 on the host; the existing guest's Python 2.7 is also supported).
It does not call the historical PowerShell/Verilator exercise runner.

## Run inside the VCS Linux guest

From the repository or an exported snapshot, use a **new** output directory:

```sh
python scripts/dcache/run.py --suite smoke --out out/smoke_001
python scripts/dcache/run.py --suite acceptance --out out/s2_001
```

| Suite | Runs |
| --- | --- |
| `smoke` | All 8 baseline tests, seed 1 (covers the six basic functional recipes) |
| `full` | All 8 baseline tests, seeds 1–3, plus B03/B04B/B04C × four nonzero delay profiles at seed 1: 36 normal runs |
| `negative` | Two isolated checker self-tests, seed 1 |
| `equivalence` | Standalone SV01 and UVM SV01, seed 1, zero extra waits, passive trace comparison |
| `acceptance` | `full` + `negative` + `equivalence`; S2 exit gate |
| `single` | One explicit test/seed/delay/fault configuration |
| `s3` | 16 H1/H2/PLRU configurations plus pipeline scheduling sanity |
| `s3-mutation` | One provenance-checked, isolated h1/h2 RTL expected-fail test |

```sh
python scripts/dcache/run.py --suite single --test dc_s1b04c_test \
  --seed 7 --delays 2 1 2 --out out/repro_b04c_007
python scripts/dcache/run.py --suite single --test dc_s1b04b_test \
  --fault drop_wb_beat --out out/repro_checker_001
python scripts/dcache/test_checks.py
```

The E/M scheduling-only sanity is registered for `single` as
`dc_pipeline_sanity_test`; see [the pipeline contract](../../tb/dcache/PIPELINE_SCHEDULING.md).
It is included in `s3` and passed VCS18 on 2026-10-03; it is absent from baseline matrices. See [the S3 report](../../tb/dcache/S3_REPORT.md).

```sh
python scripts/dcache/run.py --suite s3 --wave --out out/NEW_S3
python scripts/dcache/run.py --suite single --test dc_s3_h1_test \
  --case H1_EQ_w0 --wave --out out/NEW_H1
```

`--wave` records representative H1/H2/PLRU VCDs and both RTL negatives.
History taps only observe signals; they do not change raw events or Model/SCB.
Export separate mutations with `--prepare NEW_DIR --mutation h1` or `h2`.
Run that guest snapshot with `--suite s3-mutation --mutation h1|h2 --wave`.
The h1 mutation disables same-set forwarding only when setting dirty,
preserving initialization/clear behavior; h2 removes only the LRU Stall selector
term. Production worktrees are never mutated. Expected-fail requires the actual
SVA failure context after the exact trigger; timeouts/licenses/compiler failures
cannot count as detection. Negative VDBs stay separate from normal coverage.

`--delays` is first/gap/last; it is not the CPU item's `gap_cycles`.
Overrides require `single`. Unknown tests, wrong fault/test combinations and
negative delay values are rejected. Custom delays remain subject to the existing
64-cycle bus/operation watchdog; `--timeout` (default 240 seconds) only bounds
wall time and does not change any SV watchdog. Build/URG steps have a 600-second
wall limit. Timeout/failure returns nonzero; logs and command RCs remain available.

Both `vlogan -ID` and `vcs -ID` must pass before compilation. The runner sets
`VCS_USE_MALLOC=1`, `VCS_TARGET_ARCH=linux64`, clears `VCS_ARCH_OVERRIDE`, and uses
a private work library, `synopsys_sim.setup`, and explicit VCS18 UVM DPI.
UVM compilation, design compilation and elaboration are separate steps. Coverage
is enabled at elaboration/simulation, never by passing `-cm` to `vlogan`.
License settings use the existing local service documented in `AGENTS.md`; the
runner reports license failures without editing licenses or global configuration.

## Copy the current source tree to a fresh guest project

Export includes actual source bytes (including uncommitted source edits), scripts,
filelist and a `.dc-source.json` provenance record. It excludes `.git`, prior
outputs, unrelated files and credentials. The destination must not exist.

```sh
python3 scripts/dcache/run.py --prepare /tmp/dcache_s2_snapshot_001
rsync -az -e 'ssh -i /Users/apple/Migration/D-drive-full/w1465/VCS-CentOS7-VM/ssh/codex_vcs_vm_ed25519' \
  /tmp/dcache_s2_snapshot_001/ \
  vcs@192.168.2.128:/home/vcs/projects/dcache_s2_snapshot_001/
ssh -i /Users/apple/Migration/D-drive-full/w1465/VCS-CentOS7-VM/ssh/codex_vcs_vm_ed25519 \
  vcs@192.168.2.128 \
  'cd /home/vcs/projects/dcache_s2_snapshot_001 && python scripts/dcache/run.py --suite acceptance --out out/s2_001'
```

Use a new guest project name for each source snapshot. Never sync over an old
build to claim new evidence. Paths used for EDA must be ASCII and contain no
spaces (the VCS filelist format does not quote paths here). Runtime artifacts
stay under the selected output directory, not the source directories.

## Evidence and pass criteria

`status.json` is the suite verdict. A PASS requires successful tools and all
selected checks, not merely zero process return codes. `commands.json` contains
exact argument arrays, cwd, duration, RC and log paths. `config.json` records
suite/CLI settings; `matrix.json` records every effective test, seed, delay and
fault selection. `results.json`/`regression.tsv` record individual verdicts,
counts, diagnostics and log/VDB links, plus source commit and manifest hash.

`source.json` contains Git base, dirty status, per-file hashes and physical line
counts. Its manifest digest is SHA-256 over sorted UTF-8 lines
`<file sha256>  <repository-relative path>\n`. The runner checks the exported
manifest before building and verifies unchanged source after running.
`active_sources.tsv` lists the normal UVM SV source inventory; the optional
acceptance probe is separate from the 32-file platform and `files.f`.

Normal tests require RC=0, complete UVM/simulator reports, zero UVM_ERROR/FATAL,
no simulator/SVA failure, exact CPU/bus/comparison counts, and zero pending/plans.
The existing env check also enforces responder idle and independent external
memory consistency. Negative tests require exactly one intended injection followed
by its primary DC_SCB detection: the targeted load mismatch for `expected_byte`,
or a beat-order/per-transaction beat-count error for `drop_wb_beat`. Known downstream
line/global-count errors are allowed but are not required. Every reported error
must match the narrow fault-specific allowlist, and the UVM error summary must
match the diagnostics actually present. Unrelated errors, missing primary detection,
configuration failures and missing injection fail even at RC=0; the number of
cascaded messages is not an acceptance requirement.

Normal logs/VDBs and negative logs/VDBs have separate directories. Only normal
VDBs are merged with `cov/elab.vdb`. `coverage.json` points to the merged VDB and
HTML/text reports and records metrics/cover matches. URG diagnostics are checked
in addition to RC. The full/acceptance gate requires 36 tests, zero assertion
failures, all five key covers matched, real successes for all 13 assertions present before this integration (nine interface checks
plus four existing H1 bind instances),
and GROUP >=89.88%. This freezes
the accepted baseline; it does not require observational one-WB flush, unused
operation/path combinations or the out-of-matrix `other` delay bin. Smoke/single
reports do not require full-matrix cover closure.

The SV01 equivalence suite compiles the same read-only bind probe against the
original `tb/tb_cache.sv` and the UVM `dc_test`, in separate libraries. It samples
one ps after posedge, before the BFM's negedge withdrawal. Traces compare ordered
CPU requests/completions, returned data, fetch address, ACK beat/whole line and
relative cycles. Both use two explicit loads at 0x48, identical initial data and
zero extra waits. `equivalence.json` and `equivalence/*.trace` retain the verdict
and both traces. The probe drives no signals and is absent from normal coverage
builds. This is an SV01 interface-trace comparison, not formal equivalence or a
second test suite for S1B's new functionality.

## S3 coverage and existing-log recheck

New per-set history properties include S5 sets not visited by these S3 cases,
expanding URG's global ASSERT denominator. The global score stays reported; it
is never rewritten to 100%. The original assertion obligation is checked by
name, with real successes and zero failures. S3 also requires 14 target cover
entries (four ways x three dirty windows, plus S/T history writes).

`recheck.py --original COPIED_OUTPUT --equivalence EQUIV/equivalence.json --out
NEW_VERDICT` evaluates existing logs with current Python gates. It requires
byte-identical SV/SVH/VH/filelists, preserves original status and records that
no new simulation occurred. Any SV change requires a new VCS run.
