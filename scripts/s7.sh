#!/usr/bin/env bash
# S7 on the VM (see PLAN.md S7): the S5 harness (gated clock, se_ce, se_mem, se_pixw, DDR2 model) + se_fdd + se_keys/se_mouse/se_audio, with a floppy image preloaded into the
# DDR2 model's disk staging area, booted until the Finder desktop appears.
#   bash ~/mac-plan/scripts/s7.sh bench          check 1: sim/s7/tb_fdd.v (iverilog)
#   bash ~/mac-plan/scripts/s7.sh build          verilate s7_top in ~/mac-plan/s7_work
#   bash ~/mac-plan/scripts/s7.sh run [frames]   run headless (default 3000, stops 40 frames after the menu bar first appears); PGM every 100 frames + at the desktop in
#                                                ~/mac-plan/s7_out, one status line per 100 frames (disk inserted / motor / image words read)
# DSK_EXT=1 (S16): the image goes into the SECOND (external) drive, the internal one stays empty: the SE ROM must boot from it (splash at about f800 as with the internal drive).
# DISK=path overrides the image (default ~/MacPlus/releases/Disk605.dsk, 819,200 bytes = 800K; a 409,600 byte image runs with DSK_MODE=1).
# Needs: ~/TRX64U-MultiCore/host/sim/mig_ui_model.v, ~/MacPlus + ~/lbmactwo at the pins (s2.sh / s0.sh fetch), OSS CAD Suite in ~/tools. Output is ignored by git. Never commit ROMs or disks.
set -euo pipefail
MP_PIN=47c7ecf138be071855b3a76a9279c7e80e89a0aa
LBM_PIN=938df7bc91bf838133e4f8342248035954ada128
MP=${MP:-$HOME/MacPlus}
LBM=${LBM:-$HOME/lbmactwo}
TRX=${TRX:-$HOME/TRX64U-MultiCore}
MIG=$TRX/host/sim/mig_ui_model.v
PLAN=$(cd "$(dirname "$0")/.." && pwd)
WORK=$PLAN/s7_work
OUT=$PLAN/s7_out
ROM=${ROM:-$MP/releases/boot1.rom}
DISK=${DISK:-$MP/releases/Disk605.dsk}
DSK_MODE=${DSK_MODE:-2}
export PATH=$HOME/tools/oss-cad-suite/bin:$PATH
stage=${1:-}

need_mig() { [ -f "$MIG" ] || { echo "FATAL: $MIG missing (TRX tree not at ~/TRX64U-MultiCore?)"; exit 1; }; }
need_vl()  { command -v verilator >/dev/null || { echo "FATAL: verilator not found (~/tools/oss-cad-suite/bin)"; exit 1; }; }

case "$stage" in
bench)
  command -v iverilog >/dev/null || { echo "FATAL: iverilog not found"; exit 1; }
  mkdir -p "$OUT"
  iverilog -g2012 -Wall -o "$OUT/tb_fdd" "$PLAN/sim/s7/tb_fdd.v" "$PLAN/rtl/se_fdd.v" 2>&1 | grep -v "timescale" || true
  vvp "$OUT/tb_fdd" | grep -E 'FAIL|S7 fdd:'
  # S15: the swap race (late words of the old disk's sector vs the new image) and its control (gate off must FAIL)
  iverilog -g2012 -Wall -o "$OUT/tb_swap" "$PLAN/sim/s7/tb_swap.v" "$PLAN/rtl/se_fdd.v" "$PLAN/rtl/se_dskgate.v" 2>&1 | grep -v "timescale" || true
  vvp "$OUT/tb_swap" | grep -E 'FAIL|S15 swap EN'
  iverilog -g2012 -P tb_swap.EN=0 -o "$OUT/tb_swap0" "$PLAN/sim/s7/tb_swap.v" "$PLAN/rtl/se_fdd.v" "$PLAN/rtl/se_dskgate.v" 2>&1 | grep -v "timescale" || true
  vvp "$OUT/tb_swap0" | grep -E 'S15 swap EN' | sed 's/$/ (control: FAIL expected)/'
  # S17: two mounts back to back with the machine stopped must not insert both disks on the same machine edge (control STAG=0 must FAIL)
  iverilog -g2012 -o "$OUT/tb_stag" "$PLAN/sim/s7/tb_stag.v" "$PLAN/rtl/se_fdd.v" 2>&1 | grep -v "timescale" || true
  vvp "$OUT/tb_stag" | grep -E 'FAIL|S17 stag STAG'
  iverilog -g2012 -P tb_stag.STAG=0 -o "$OUT/tb_stag0" "$PLAN/sim/s7/tb_stag.v" "$PLAN/rtl/se_fdd.v" 2>&1 | grep -v "timescale" || true
  vvp "$OUT/tb_stag0" | grep -E 'S17 stag STAG' | sed 's/$/ (control: FAIL expected)/'
  ;;
build)
  need_mig; need_vl
  [ "$(git -C "$MP" rev-parse HEAD 2>/dev/null)" = "$MP_PIN" ] || { echo "FATAL: run 's2.sh fetch' first (~/MacPlus not at pin)"; exit 1; }
  [ "$(git -C "$LBM" rev-parse HEAD 2>/dev/null)" = "$LBM_PIN" ] || { echo "FATAL: ~/lbmactwo not at pin: bash $PLAN/scripts/s0.sh fetch"; exit 1; }
  echo "S7 build: $(verilator --version)"
  mkdir -p "$WORK"
  rm -rf "$WORK/rtl"; cp -r "$MP/rtl" "$WORK/rtl"
  bash "$PLAN/scripts/macse_apply.sh" "$WORK/rtl"
  sed 's/^module via6522 *(/module via6522_lbm (/' "$LBM/rtl/via6522.sv" > "$WORK/via6522_lbm.sv"
  grep -q '^module via6522_lbm' "$WORK/via6522_lbm.sv" || { echo "FATAL: via6522.sv module line not renamed"; exit 1; }
  cp "$PLAN"/sim/s2/{via6522_adapt.sv,s2_machine.sv} "$PLAN"/sim/s7/{Makefile,sim_main7.cpp,s7_top.sv} "$PLAN"/rtl/{se_mem.v,se_ce.v,se_pixw.v,se_fdd.v,se_keys.v,se_mouse.v,se_audio.v} "$MIG" "$WORK/"
  cp "$MP"/rtl/fx68k/microrom.mem "$MP"/rtl/fx68k/nanorom.mem "$WORK/"
  [ -z "${PS2_STUB:-}" ] || cp "$PS2_STUB" "$WORK/rtl/ps2_kbd.sv"       # local Verilator 5.020 only
  (cd "$WORK" && make -j4 > build.log 2>&1) || { grep -E '%Error' "$WORK/build.log" | head -5; tail -20 "$WORK/build.log"; echo "FATAL: build failed (see $WORK/build.log)"; exit 1; }
  echo "S7 build: OK $(ls -la "$WORK/obj_dir/Vs7_top" | awk '{print $5}') bytes"
  ;;
run)
  FRAMES=${2:-3000}
  [ -x "$WORK/obj_dir/Vs7_top" ] || { echo "FATAL: run 'build' first"; exit 1; }
  [ -f "$ROM" ] || { echo "FATAL: ROM $ROM missing"; exit 1; }
  [ -f "$DISK" ] || { echo "FATAL: disk image $DISK missing"; exit 1; }
  sz=$(stat -c %s "$DISK")
  case "$DSK_MODE:$sz" in 2:819200|1:409600) ;; *) echo "FATAL: DSK_MODE=$DSK_MODE does not match the image size $sz (819200 = mode 2, 409600 = mode 1)"; exit 1 ;; esac
  mkdir -p "$OUT"
  od -An -v -tx1 -w2 "$ROM" | tr -d ' ' > "$WORK/rom.hex"
  od -An -v -tx1 -w2 "$DISK" | tr -d ' ' > "$WORK/dsk.hex"
  find "$OUT" -maxdepth 1 \( -name 'f_*.pgm' -o -name sim.log -o -name 'hashes_*.txt' \) -delete
  echo "S7 run: up to $FRAMES frames, started $(date +%T) (~15-20 min per 600 frames on the VM); disk $(basename "$DISK") $sz bytes, mode $DSK_MODE"
  (cd "$WORK" && ./obj_dir/Vs7_top "$FRAMES" "$OUT" +rom_hex=rom.hex +dsk_hex=dsk.hex +dsk_mode="$DSK_MODE" +dsk_ext="${DSK_EXT:-0}") > "$OUT/sim.log" 2>&1 || { tail -5 "$OUT/sim.log"; echo "FATAL: run failed"; exit 1; }
  grep -E '^(S7 |Reached)' "$OUT/sim.log" | tail -45
  REF=${REF:-$PLAN/s2_out/hashes_all.txt}
  if [ -f "$REF" ]; then
    r=$(join "$REF" "$OUT/hashes_all.txt" | awk '$1 <= 380 {n++; if ($2 != $3) {d++; if (!f) f = $1}} END {printf "%d compared, %d differ%s", n, d+0, d ? ", first at frame " f : ""}')
    echo "S7 frames 1-380 vs S2 (no disk yet: should be identical until the ROM looks at the drive): $r"
  fi
  ;;
*) echo "usage: s7.sh bench | build | run [frames]"; exit 1 ;;
esac
