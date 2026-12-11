#!/usr/bin/env bash
# S1 area measurement on the VM (see PLAN.md S1).
#   bash ~/mac-plan/scripts/s1.sh fetch            check both upstream clones are at the pins (run s0.sh fetch first)
#   bash ~/mac-plan/scripts/s1.sh synth [cfgs]     Vivado OOC synth, default "cpu030 cpu030_nc dev dec"
#   bash ~/mac-plan/scripts/s1.sh report           the summary lines + per-entity tables again
# Output in ~/mac-plan/s1_out/ (ignored by git). Start in tmux: ~1-2 h.
set -euo pipefail
LBM_PIN=938df7bc91bf838133e4f8342248035954ada128
IIVI_PIN=1a89646256dff99ae928634df01202bb1af52d5a
LBM=$HOME/lbmactwo
IIVI=$HOME/MacIIvi
PLAN=$(cd "$(dirname "$0")/.." && pwd)
OUT=$PLAN/s1_out
stage=${1:-}
case "$stage" in
fetch)
  for p in "$LBM:$LBM_PIN" "$IIVI:$IIVI_PIN"; do
    d=${p%%:*}; pin=${p##*:}
    [ -d "$d/.git" ] || { echo "FATAL: $d missing, run: bash $PLAN/scripts/s0.sh fetch"; exit 1; }
    [ "$(git -C "$d" rev-parse HEAD)" = "$pin" ] || { echo "FATAL: $d is not at $pin"; exit 1; }
    echo "S1 fetch: $d at $pin OK"
  done
  test -f "$IIVI/rtl/tg68k/TG68K_PMMU_030.vhd" || { echo "FATAL: PMMU VHDL missing"; exit 1; }
  test -f "$LBM/rtl/dataController_top.sv" || { echo "FATAL: dataController_top.sv missing"; exit 1; }
  ;;
synth)
  shift
  CFGS=${*:-"cpu030t cpu030t_nc cpu030t_nb dev"}
  bash "$0" fetch
  mkdir -p "$OUT"
  docker run --rm --user "$(id -u):$(id -g)" -e HOME=/tmp -v "$HOME:$HOME" -w "$OUT" \
    -e LBM="$LBM" -e IIVI="$IIVI" -e PLAN="$PLAN" -e OUT="$OUT" -e S1_CFGS="$CFGS" vivado-env:2024.1 \
    vivado -mode batch -nojournal -nolog -source "$PLAN/scripts/s1_synth.tcl" > "$OUT/s1.log" 2>&1 || true
  grep -E "^=== S1|^ERROR" "$OUT/s1.log" | head -40
  ;;
report)
  grep -E "^=== S1|^ERROR" "$OUT/s1.log" | head -40
  for f in "$OUT"/*.hier.rpt; do [ -f "$f" ] && { echo "--- $(basename "$f")"; sed -n '/^| Instance/,$p' "$f" | head -30 | cut -c1-110; }; done
  ;;
*) echo "usage: s1.sh fetch|synth [cfgs]|report"; exit 1 ;;
esac
