#!/usr/bin/env bash
# S1b area measurement on the VM (see PLAN.md S2): MacPlus_MiSTer's machine at model SE, no MiSTer shell, no sdram.v.
#   bash ~/mac-plan/scripts/s1b.sh synth [cfgs]   Vivado OOC synth, default "se se_flat fx68k"
#   bash ~/mac-plan/scripts/s1b.sh report         the summary lines + hierarchical table again
# Needs ~/MacPlus at the pin (bash ~/mac-plan/scripts/s2.sh fetch). Output in ~/mac-plan/s1b_out/ (ignored by git).
set -euo pipefail
MP_PIN=47c7ecf138be071855b3a76a9279c7e80e89a0aa
MP=$HOME/MacPlus
PLAN=$(cd "$(dirname "$0")/.." && pwd)
OUT=$PLAN/s1b_out
stage=${1:-}
case "$stage" in
synth)
  shift
  CFGS=${*:-"se se_flat fx68k"}
  [ "$(git -C "$MP" rev-parse HEAD 2>/dev/null)" = "$MP_PIN" ] || { echo "FATAL: run: bash $PLAN/scripts/s2.sh fetch"; exit 1; }
  mkdir -p "$OUT"
  cp "$MP"/rtl/fx68k/microrom.mem "$MP"/rtl/fx68k/nanorom.mem "$OUT/"   # fx68k $readmemb("microrom.mem") from the run dir
  docker run --rm --user "$(id -u):$(id -g)" -e HOME=/tmp -v "$HOME:$HOME" -w "$OUT" \
    -e MP="$MP" -e PLAN="$PLAN" -e OUT="$OUT" -e S1B_CFGS="$CFGS" vivado-env:2024.1 \
    vivado -mode batch -nojournal -nolog -source "$PLAN/scripts/s1b_synth.tcl" > "$OUT/s1b.log" 2>&1 || true
  grep -E "^=== S1b|^ERROR" "$OUT/s1b.log" | head -40
  ;;
report)
  grep -E "^=== S1b|^ERROR" "$OUT/s1b.log" | head -40
  for f in "$OUT"/*.hier.rpt; do [ -f "$f" ] && { echo "--- $(basename "$f")"; sed -n '/^| Instance/,$p' "$f" | head -40 | cut -c1-110; }; done
  ;;
*) echo "usage: s1b.sh synth [cfgs]|report"; exit 1 ;;
esac
