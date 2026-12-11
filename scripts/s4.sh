#!/usr/bin/env bash
# S4 clock check (see PLAN.md S4). Pure iverilog: no ROM, no TRX tree. Output in ~/mac-plan/s4_out (ignored by git).
#   bash ~/mac-plan/scripts/s4.sh bench    se_ce + BUFGCE model measured over 20 ms of simulated time on the bench's own time axis, in all 4 vmodes,
#                                          two base clocks (34.482759 MHz = 1000/29, 34.000 MHz), without and with stall bursts, plus a pause test and
#                                          a negative control (FTW 200 ppm off must FAIL). 16 runs + control, ~1-2 min.
# PASS per run: |error| <= 100 ppm, BUFGCE edges = ce samples = st_edges, lost 0, lag max <= 2000 machine clocks, pause = no edge and no debt.
set -euo pipefail
PLAN=$(cd "$(dirname "$0")/.." && pwd)
OUT=$PLAN/s4_out
SRC="$PLAN/sim/s4/tb_ce.v $PLAN/rtl/se_ce.v"
oss_env() {
  if ! command -v iverilog >/dev/null 2>&1; then
    [ -f ~/tools/oss-cad-suite/environment ] || { echo "FATAL: no iverilog and no OSS CAD Suite"; exit 1; }
    # shellcheck disable=SC1091
    source ~/tools/oss-cad-suite/environment
  fi
}
one() {   # one <tag> <FB_HZ> <VMODE> <HOLD_START> [FTW_ERR_PPM]
  local tag=$1 fb=$2 vm=$3 hs=$4 ppm=${5:-0}
  # shellcheck disable=SC2086
  iverilog -g2012 -o "$OUT/t_$tag" -Ptb_ce.FB_HZ="$fb" -Ptb_ce.VMODE="$vm" -Ptb_ce.HOLD_START="$hs" -Ptb_ce.FTW_ERR_PPM="$ppm" $SRC || { echo "FATAL: compile $tag"; exit 1; }
  vvp "$OUT/t_$tag" > "$OUT/r_$tag.log" 2>&1 || true
}
case "${1:-}" in
bench)
  oss_env
  rm -rf "$OUT"; mkdir -p "$OUT"
  n=0
  for fb in 34482759 34000000; do for vm in 0 1 2 3; do for hs in 0 64; do
    one "${fb}_v${vm}_h${hs}" "$fb" "$vm" "$hs" & n=$((n+1)); [ $((n % 8)) -eq 0 ] && wait
  done; done; done
  one control 34482759 0 0 200 &
  wait
  for fb in 34482759 34000000; do for vm in 0 1 2 3; do for hs in 0 64; do grep -h '^S4 vmode' "$OUT/r_${fb}_v${vm}_h${hs}.log"; done; done; done
  grep -h '^S4   ' "$OUT/r_34482759_v0_h64.log" || true
  pass=$(cat "$OUT"/r_*_v*_h*.log | grep -c '^S4 vmode.*| PASS$' || true)
  [ "$pass" -eq 16 ] || { echo "FATAL: only $pass of 16 PASS"; exit 1; }
  echo "check 1: 4 vmodes x 2 bases x (no stalls, stall bursts): 16 PASS (<= 100 ppm, lost 0, lag bounded, pause clean): OK"
  grep -q '^S4 vmode.*| FAIL$' "$OUT/r_control.log" && echo "check 1 control: FTW 200 ppm off is caught (FAIL as it must): OK" || { echo "FATAL: control did not fail"; exit 1; }
  echo "S4 clock bench: PASS" ;;
*) echo "usage: s4.sh bench"; exit 1 ;;
esac
