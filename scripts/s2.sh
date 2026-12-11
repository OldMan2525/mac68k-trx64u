#!/usr/bin/env bash
# S2 on the VM (see PLAN.md S2): MacPlus_MiSTer's machine at model SE in Verilator, no MiSTer shell, no sdram.v.
#   bash ~/mac-plan/scripts/s2.sh fetch          clone MacPlus_MiSTer to ~/MacPlus at the pin, print the ROM sha256/size
#   bash ~/mac-plan/scripts/s2.sh build          verilate a COPY of the rtl in ~/mac-plan/s2_work (~minutes)
#   bash ~/mac-plan/scripts/s2.sh run [frames]   run headless (default 400 frames); PGM every 50 frames + last
# Env: ROM=<file> (default ~/MacPlus/releases/boot1.rom, the original SE ROM, 256K).
# Output in ~/mac-plan/s2_out/ (ignored by git): sim.log, f_NNNN.pgm, hashes_all.txt, rom.sha256. Never commit ROMs.
set -euo pipefail
MP_PIN=47c7ecf138be071855b3a76a9279c7e80e89a0aa
LBM_PIN=938df7bc91bf838133e4f8342248035954ada128
MP=$HOME/MacPlus
LBM=$HOME/lbmactwo
PLAN=$(cd "$(dirname "$0")/.." && pwd)
WORK=$PLAN/s2_work
OUT=$PLAN/s2_out
ROM=${ROM:-$MP/releases/boot1.rom}
export PATH=$HOME/tools/oss-cad-suite/bin:$PATH
stage=${1:-}

rom_info() {
  [ -f "$ROM" ] || { echo "FATAL: ROM $ROM missing"; exit 1; }
  local sz; sz=$(stat -c %s "$ROM")
  echo "S2 rom: $ROM size $sz sha256 $(sha256sum "$ROM" | cut -d' ' -f1)"
  [ "$sz" = 262144 ] || { echo "FATAL: SE ROM must be 262144 bytes (LFS pointer?)"; exit 1; }
}

case "$stage" in
fetch)
  if [ ! -d "$MP/.git" ]; then git clone https://github.com/MiSTer-devel/MacPlus_MiSTer "$MP"; fi
  git -C "$MP" fetch -q origin
  git -C "$MP" checkout -q -f "$MP_PIN" || { echo "FATAL: cannot check out $MP_PIN in $MP"; exit 1; }
  [ "$(git -C "$MP" rev-parse HEAD)" = "$MP_PIN" ] || { echo "FATAL: $MP HEAD is not $MP_PIN"; exit 1; }
  echo "S2 fetch: $MP at $MP_PIN ($(git -C "$MP" log -1 --format=%cd))"
  test -f "$MP/rtl/fx68k/microrom.mem" || { echo "FATAL: fx68k microrom.mem missing"; exit 1; }
  rom_info
  ;;
build)
  [ "$(git -C "$MP" rev-parse HEAD 2>/dev/null)" = "$MP_PIN" ] || { echo "FATAL: run 'fetch' first (~/MacPlus not at pin)"; exit 1; }
  [ "$(git -C "$LBM" rev-parse HEAD 2>/dev/null)" = "$LBM_PIN" ] || { echo "FATAL: ~/lbmactwo not at pin (VIA substitute): bash $PLAN/scripts/s0.sh fetch"; exit 1; }
  command -v verilator >/dev/null || { echo "FATAL: verilator not found (~/tools/oss-cad-suite/bin)"; exit 1; }
  echo "S2 build: $(verilator --version)"
  mkdir -p "$WORK"
  rm -rf "$WORK/rtl"; cp -r "$MP/rtl" "$WORK/rtl"           # copy; ~/MacPlus is never modified
  bash "$PLAN/scripts/macse_apply.sh" "$WORK/rtl"
  # the VHDL VIA cannot be read by Verilator: lbmactwo's SV port of the same core, module renamed, behind an adapter
  sed 's/^module via6522 *(/module via6522_lbm (/' "$LBM/rtl/via6522.sv" > "$WORK/via6522_lbm.sv"
  grep -q '^module via6522_lbm' "$WORK/via6522_lbm.sv" || { echo "FATAL: via6522.sv module line not renamed"; exit 1; }
  cp "$PLAN"/sim/s2/{Makefile,sim_main.cpp,s2_machine.sv,s2_mem.sv,s2_top.sv,via6522_adapt.sv} "$WORK/"
  cp "$MP"/rtl/fx68k/microrom.mem "$MP"/rtl/fx68k/nanorom.mem "$WORK/"   # fx68k $readmemb in the run dir
  (cd "$WORK" && make -j4 > build.log 2>&1) || { tail -30 "$WORK/build.log"; echo "FATAL: build failed (see $WORK/build.log)"; exit 1; }
  grep -E "^%Error" "$WORK/build.log" | head -5 || true
  echo "S2 build: OK $(ls -la "$WORK/obj_dir/Vs2_top" | awk '{print $5}') bytes"
  ;;
run)
  FRAMES=${2:-400}
  [ -x "$WORK/obj_dir/Vs2_top" ] || { echo "FATAL: run 'build' first"; exit 1; }
  mkdir -p "$OUT"
  rom_info > "$OUT/rom.sha256"; cat "$OUT/rom.sha256"
  # ROM -> hex words (big-endian, as the 68k sees it); generated, never committed
  od -An -v -tx1 -w2 "$ROM" | tr -d ' ' > "$WORK/rom.hex"
  find "$OUT" -maxdepth 1 \( -name 'f_*.pgm' -o -name sim.log -o -name hashes_all.txt \) -delete
  (cd "$WORK" && ./obj_dir/Vs2_top "$FRAMES" "$OUT" +rom_hex=rom.hex) 2>&1 | tee "$OUT/sim.log" | tail -30
  echo "S2 run: $(ls "$OUT"/f_*.pgm | wc -l) PGM in $OUT; last: $(tail -1 "$OUT/hashes_all.txt")"
  ;;
*) echo "usage: s2.sh fetch|build|run [frames]"; exit 1 ;;
esac
