#!/usr/bin/env bash
set -euo pipefail

variant=${1:?provide fixed or old}
case "$variant" in
  fixed) historical=0 ;;
  old) historical=1 ;;
  *) echo "unknown RTL variant: $variant" >&2; exit 2 ;;
esac
suite=${2:-p0}
options=(+TRACE)
case "$suite" in
  p0) ;;
  visibility)
    if test "$variant" != fixed; then
      echo "the visibility suite requires fixed RTL" >&2
      exit 2
    fi
    options+=(+VISIBILITY)
    ;;
  *) echo "unknown simulation suite: $suite" >&2; exit 2 ;;
esac
root=$(cd "$(dirname "$0")/../.." && pwd)
run_dir=$(mktemp -d "$root/sim-run.XXXXXX")
cd "$run_dir"
echo "SIM_DIR=$run_dir"

export VCS_HOME=/home/vcs/synopsys_apps/vcs18_verdi18/vcs/O-2018.09-SP2
export SCL_HOME=/home/vcs/synopsys_apps/scl/2021.03
export VCS_USE_MALLOC=1 VCS_TARGET_ARCH=linux64
unset VCS_ARCH_OVERRIDE
export LM_LICENSE_FILE=27000@localhost.localdomain
export SNPSLMD_LICENSE_FILE=27000@localhost.localdomain
export PATH="$VCS_HOME/bin:$SCL_HOME/linux64/bin:$PATH"
"$VCS_HOME/bin/vlogan" -ID > vlogan_id.log 2>&1
"$VCS_HOME/bin/vcs" -ID > vcs_id.log 2>&1
grep -q 'O-2018.09-SP2' vlogan_id.log
grep -q 'O-2018.09-SP2' vcs_id.log
mkdir work
printf 'WORK > DEFAULT\nDEFAULT : %s/work\nTIMEBASE = NS\n' "$run_dir" > synopsys_sim.setup
export SYNOPSYS_SIM_SETUP="$run_dir/synopsys_sim.setup"

mapfile -t dut < "$root/Prototyping/rtl/dut.f"
for i in "${!dut[@]}"; do dut[$i]="$root/${dut[$i]}"; done
"$VCS_HOME/bin/vlogan" -full64 -sverilog -timescale=1ns/1ps "+incdir+$root/src/config" \
  "${dut[@]}" "$root/Prototyping/rtl/dc_proto_pkg.sv" "$root/generated/dc_proto_vectors.sv" \
  "$root/Prototyping/rtl/dc_proto_memory.sv" "$root/Prototyping/rtl/dc_proto_core.sv" \
  "$root/Prototyping/sim/tb_dc_proto.sv" > compile.log 2>&1
"$VCS_HOME/bin/vcs" -full64 -sverilog -debug_acc+all -top tb_dc_proto \
  -pvalue+tb_dc_proto.HISTORICAL="$historical" -o simv > elaborate.log 2>&1
./simv "${options[@]}" > sim.log 2>&1
grep -Fx "PROTO_SIM_PASS historical=$historical" sim.log
