#!/usr/bin/env bash
# S13 (see PLAN.md S13): CPU speed check. s5's harness (gated machine clock + se_ce + se_mem + se_pixw + DDR2 model) at the BOARD base clock
# (34.482759 MHz) with counters on fx68k's enables and on AS (sim/s13/s13_top.sv). Prints machine clock, frame rate, CPU phi1 per frame and per real
# second, E clock, bus cycles with their wait states, stall.
#   bash ~/mac-plan/scripts/s13.sh build          verilate in ~/mac-plan/s13_work (~1 min)
#   bash ~/mac-plan/scripts/s13.sh run [frames]   default 450 (~7 min); log in ~/mac-plan/s13_out/sim.log
# Needs ~/MacPlus (s2.sh fetch), ~/lbmactwo at the pin, ~/TRX64U-MultiCore/host/sim/mig_ui_model.v. Env MP / LBM / TRX / ROM override the paths;
# PS2_STUB=<file> replaces rtl/ps2_kbd.sv (local Verilator 5.020 only). Output ignored by git. Never commit ROMs.
set -euo pipefail
MP_PIN=47c7ecf138be071855b3a76a9279c7e80e89a0aa
LBM_PIN=938df7bc91bf838133e4f8342248035954ada128
MP=${MP:-$HOME/MacPlus}
LBM=${LBM:-$HOME/lbmactwo}
TRX=${TRX:-$HOME/TRX64U-MultiCore}
MIG=$TRX/host/sim/mig_ui_model.v
PLAN=$(cd "$(dirname "$0")/.." && pwd)
WORK=$PLAN/s13_work
OUT=$PLAN/s13_out
ROM=${ROM:-$MP/releases/boot1.rom}
export PATH=$HOME/tools/oss-cad-suite/bin:$PATH
case "${1:-}" in
build)
  [ -f "$MIG" ] || { echo "FATAL: $MIG missing"; exit 1; }
  command -v verilator >/dev/null || { echo "FATAL: verilator not found"; exit 1; }
  [ "$(git -C "$MP" rev-parse HEAD 2>/dev/null)" = "$MP_PIN" ] || { echo "FATAL: $MP not at the pin (s2.sh fetch)"; exit 1; }
  [ "$(git -C "$LBM" rev-parse HEAD 2>/dev/null)" = "$LBM_PIN" ] || { echo "FATAL: $LBM not at the pin (s0.sh fetch)"; exit 1; }
  mkdir -p "$WORK"; rm -rf "$WORK/rtl"; cp -r "$MP/rtl" "$WORK/rtl"
  bash "$PLAN/scripts/macse_apply.sh" "$WORK/rtl"
  sed 's/^module via6522 *(/module via6522_lbm (/' "$LBM/rtl/via6522.sv" > "$WORK/via6522_lbm.sv"
  cp "$PLAN"/sim/s2/{via6522_adapt.sv,s2_machine.sv} "$PLAN"/sim/s13/{Makefile,sim_main13.cpp,s13_top.sv} "$PLAN"/rtl/{se_mem.v,se_ce.v,se_pixw.v} "$MIG" "$WORK/"
  cp "$MP"/rtl/fx68k/microrom.mem "$MP"/rtl/fx68k/nanorom.mem "$WORK/"
  [ -z "${PS2_STUB:-}" ] || cp "$PS2_STUB" "$WORK/rtl/ps2_kbd.sv"
  (cd "$WORK" && make BOARD=1 -j4 > build.log 2>&1) || { grep -E '%Error' "$WORK/build.log" | head -5; echo "FATAL: build failed ($WORK/build.log)"; exit 1; }
  echo "S13 build: OK"
  ;;
run)
  [ -x "$WORK/obj_dir/Vs13_top" ] || { echo "FATAL: run 'build' first"; exit 1; }
  mkdir -p "$OUT"; od -An -v -tx1 -w2 "$ROM" | tr -d ' ' > "$WORK/rom.hex"
  (cd "$WORK" && ./obj_dir/Vs13_top "${2:-450}" +rom_hex=rom.hex) > "$OUT/sim.log" 2>&1 || { tail -5 "$OUT/sim.log"; echo "FATAL: run failed"; exit 1; }
  grep '^S13' "$OUT/sim.log" | cut -c1-230
  ;;
*) echo "usage: s13.sh build | run [frames]"; exit 1 ;;
esac
