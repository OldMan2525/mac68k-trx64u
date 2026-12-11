#!/usr/bin/env bash
# S17 (PLAN.md S17): the PRAM bench. sim/s17/tb_pram.v drives the ROM's serial protocol into MacPlus' rtc.v patched by scripts/macse_patch.py (load port, read port, write counter).
#   bash ~/mac-plan/scripts/s17.sh bench    defaults, Mac writes, warm reset, restore, zap, clock untouched: "S17 pram: PASS"; the control (restore pulse dropped) must print FAIL
# The two-floppy insert bench is part of s7.sh bench (sim/s7/tb_stag.v); the full-top checks are s11.sh run ... +pram=1|2 and +hd=<img> +hdu=1 [+hd2=<img>].
set -euo pipefail
MP=${MP:-$HOME/MacPlus}
PLAN=$(cd "$(dirname "$0")/.." && pwd)
OUT=${S17OUT:-$PLAN/s17_out}
command -v iverilog >/dev/null || { echo "FATAL: iverilog not found"; exit 1; }
[ -f "$MP/rtl/rtc.v" ] || { echo "FATAL: $MP/rtl/rtc.v missing (bash $PLAN/scripts/s2.sh fetch)"; exit 1; }
mkdir -p "$OUT"
case "${1:-}" in
bench)
  python3 -I "$PLAN/scripts/macse_patch.py" rtc.v "$MP/rtl/rtc.v" "$OUT/rtc_patched.v" > /dev/null || { echo "FATAL: rtc.v patch failed"; exit 1; }
  iverilog -g2012 -o "$OUT/tb_pram" "$PLAN/sim/s17/tb_pram.v" "$OUT/rtc_patched.v" 2>&1 | grep -v timescale || true
  vvp "$OUT/tb_pram" | grep -E 'S17 pram|FAIL'
  iverilog -g2012 -DCTRL -o "$OUT/tb_pram_c" "$PLAN/sim/s17/tb_pram.v" "$OUT/rtc_patched.v" 2>&1 | grep -v timescale || true
  vvp "$OUT/tb_pram_c" | grep -E 'S17 pram: (PASS|FAIL)' | sed 's/$/ (control: FAIL expected)/'
  ;;
*) echo "usage: s17.sh bench"; exit 1 ;;
esac
