#!/usr/bin/env bash
# S5 on the VM (see PLAN.md S5): se_pixw (frame writer to the DDR2) on the S3 harness (gated clock, se_ce, se_mem, mig_ui_model).
#   bash ~/mac-plan/scripts/s5.sh build          verilate s5_top (machine on a gated clock + se_ce + se_mem + se_pixw + DDR2 model) in ~/mac-plan/s5_work
#   bash ~/mac-plan/scripts/s5.sh run [frames]   run headless (default 600); every frame the writer reports is rebuilt from the DDR2 (the latest buffer, RGB565
#                                                -> 1 bit) and hashed like the sim of S2; compared with S2's ~/mac-plan/s2_out/hashes_all.txt
# Needs: ~/TRX64U-MultiCore/host/sim/mig_ui_model.v, ~/MacPlus (s2.sh fetch), ~/lbmactwo at the pin, s2.sh run done (reference
# hashes), OSS CAD Suite in ~/tools. Output in ~/mac-plan/s5_out (ignored by git). Never commit ROMs.
set -euo pipefail
MP_PIN=47c7ecf138be071855b3a76a9279c7e80e89a0aa
LBM_PIN=938df7bc91bf838133e4f8342248035954ada128
MP=${MP:-$HOME/MacPlus}
LBM=${LBM:-$HOME/lbmactwo}
TRX=${TRX:-$HOME/TRX64U-MultiCore}
MIG=$TRX/host/sim/mig_ui_model.v
PLAN=$(cd "$(dirname "$0")/.." && pwd)
WORK=$PLAN/s5_work
OUT=$PLAN/s5_out
ROM=${ROM:-$MP/releases/boot1.rom}
export PATH=$HOME/tools/oss-cad-suite/bin:$PATH
stage=${1:-}

need_mig() { [ -f "$MIG" ] || { echo "FATAL: $MIG missing (TRX tree not at ~/TRX64U-MultiCore?)"; exit 1; }; }
need_vl()  { command -v verilator >/dev/null || { echo "FATAL: verilator not found (~/tools/oss-cad-suite/bin)"; exit 1; }; }

case "$stage" in
build)
  need_mig; need_vl
  [ "$(git -C "$MP" rev-parse HEAD 2>/dev/null)" = "$MP_PIN" ] || { echo "FATAL: run 's2.sh fetch' first (~/MacPlus not at pin)"; exit 1; }
  [ "$(git -C "$LBM" rev-parse HEAD 2>/dev/null)" = "$LBM_PIN" ] || { echo "FATAL: ~/lbmactwo not at pin: bash $PLAN/scripts/s0.sh fetch"; exit 1; }
  echo "S5 build: $(verilator --version)"
  mkdir -p "$WORK"
  rm -rf "$WORK/rtl"; cp -r "$MP/rtl" "$WORK/rtl"
  bash "$PLAN/scripts/macse_apply.sh" "$WORK/rtl"
  sed 's/^module via6522 *(/module via6522_lbm (/' "$LBM/rtl/via6522.sv" > "$WORK/via6522_lbm.sv"
  grep -q '^module via6522_lbm' "$WORK/via6522_lbm.sv" || { echo "FATAL: via6522.sv module line not renamed"; exit 1; }
  cp "$PLAN"/sim/s2/{via6522_adapt.sv,s2_machine.sv} "$PLAN"/sim/s5/{Makefile,sim_main5.cpp,s5_top.sv} "$PLAN"/rtl/{se_mem.v,se_ce.v,se_pixw.v} "$MIG" "$WORK/"
  cp "$MP"/rtl/fx68k/microrom.mem "$MP"/rtl/fx68k/nanorom.mem "$WORK/"
  [ -z "${PS2_STUB:-}" ] || cp "$PS2_STUB" "$WORK/rtl/ps2_kbd.sv"       # local Verilator 5.020 only
  (cd "$WORK" && make -j4 > build.log 2>&1) || { grep -E '%Error' "$WORK/build.log" | head -5; tail -20 "$WORK/build.log"; echo "FATAL: build failed (see $WORK/build.log)"; exit 1; }
  echo "S5 build: OK $(ls -la "$WORK/obj_dir/Vs5_top" | awk '{print $5}') bytes"
  ;;
run)
  FRAMES=${2:-600}
  [ -x "$WORK/obj_dir/Vs5_top" ] || { echo "FATAL: run 'build' first"; exit 1; }
  [ -f "$ROM" ] || { echo "FATAL: ROM $ROM missing"; exit 1; }
  mkdir -p "$OUT"
  od -An -v -tx1 -w2 "$ROM" | tr -d ' ' > "$WORK/rom.hex"
  find "$OUT" -maxdepth 1 \( -name 'f_*.pgm' -o -name sim.log -o -name 'hashes_*.txt' \) -delete
  echo "S5 run: $FRAMES frames, started $(date +%T) (S3 harness plus ~0.2 s per frame for the DDR2 readback; ~15-20 min for 600)"
  (cd "$WORK" && ./obj_dir/Vs5_top "$FRAMES" "$OUT" +rom_hex=rom.hex) > "$OUT/sim.log" 2>&1 || { tail -5 "$OUT/sim.log"; echo "FATAL: run failed"; exit 1; }
  grep -E '^(FRAME|Reached|S5 )' "$OUT/sim.log" | tail -12
  REF=${REF:-$PLAN/s2_out/hashes_all.txt}
  if [ -f "$REF" ]; then
    r=$(join "$REF" "$OUT/hashes_pw.txt" | awk '{n++; if ($2 != $3) {d++; if (!f) f = $1}} END {printf "%d compared, %d differ%s", n, d+0, d ? ", first at frame " f : ""}')
    echo "S5 DDR2 frames vs S2: $r"
  else echo "FATAL: no $REF (run s2.sh run 600 first)"; fi
  echo "S5 last frame rebuilt from the DDR2: $(tail -1 "$OUT/hashes_pw.txt")  (S2 reference at 600: bdc15b4ddcdf677c)"
  ;;
*) echo "usage: s5.sh build | run [frames]"; exit 1 ;;
esac
