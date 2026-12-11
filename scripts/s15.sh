#!/usr/bin/env bash
# S15 on the VM: the sound / RAM size bench (sim/s15: the SE machine + a 40-instruction micro ROM written for this bench + se_audio) and, with `s11`, the full-top
# checks of the new RAM_CFG / TIME registers. Needs ~/MacPlus, ~/lbmactwo (VIA substitute) as s2.sh; `sudo apt install -y binutils-m68k-linux-gnu` once (the assembler).
#   bash ~/mac-plan/scripts/s15.sh build     verilate in ~/mac-plan/s15_work (a few minutes)
#   bash ~/mac-plan/scripts/s15.sh bench     5 runs (about 1-2 min each): 1 MB / 4 MB square wave + RAM mirrors, volume 3, the wrong buffer address (control), sound disabled
# Output (ignored by git): ~/mac-plan/s15_out/. No ROM of any kind is read: the micro ROM is assembled from sim/s15/s15_rom.s.
set -euo pipefail
MP=${MP:-$HOME/MacPlus}; LBM=${LBM:-$HOME/lbmactwo}
PLAN=$(cd "$(dirname "$0")/.." && pwd); WORK=$PLAN/s15_work; OUT=$PLAN/s15_out
export PATH=$HOME/tools/oss-cad-suite/bin:$PATH
AS=${AS:-m68k-linux-gnu-as}; OC=${OC:-m68k-linux-gnu-objcopy}
case "${1:-}" in
build)
  command -v verilator >/dev/null || { echo "FATAL: verilator not found"; exit 1; }
  mkdir -p "$WORK"; rm -rf "$WORK/rtl"; cp -r "$MP/rtl" "$WORK/rtl"
  bash "$PLAN/scripts/macse_apply.sh" "$WORK/rtl"
  sed 's/^module via6522 *(/module via6522_lbm (/' "$LBM/rtl/via6522.sv" > "$WORK/via6522_lbm.sv"
  [ -z "${PS2_STUB:-}" ] || cp "$PS2_STUB" "$WORK/rtl/ps2_kbd.sv"       # local Verilator 5.020 only
  cp "$PLAN"/sim/s2/{via6522_adapt.sv,s2_machine.sv,s2_mem.sv} "$PLAN"/sim/s15/{Makefile,sim_main15.cpp,s15_top.sv} "$PLAN/rtl/se_audio.v" "$WORK/"
  cp "$MP"/rtl/fx68k/microrom.mem "$MP"/rtl/fx68k/nanorom.mem "$WORK/"
  (cd "$WORK" && make -j2 > build.log 2>&1) || { grep -E '%Error' "$WORK/build.log" | head -5; echo "FATAL: build failed ($WORK/build.log)"; exit 1; }
  echo "S15 build: OK"
  ;;
bench)
  [ -x "$WORK/obj_dir/Vs15_top" ] || { echo "FATAL: run 'build' first"; exit 1; }
  command -v "$AS" >/dev/null || { echo "FATAL: $AS not found: sudo apt install -y binutils-m68k-linux-gnu"; exit 1; }
  mkdir -p "$OUT"; rm -f "$OUT"/*.log
  # rom <name> <BUF> <VOL> <DIS>: assemble, make the 16-bit big-endian word hex that s2_mem loads (ROM slot 1)
  rom() { local n=$1; "$AS" -m68000 --defsym BUF=$2 --defsym VOL=$3 --defsym DIS=$4 --defsym HIW=0xF000 --defsym LOW=0x1000 -o "$OUT/$n.o" "$PLAN/sim/s15/s15_rom.s"
          "$OC" -O binary "$OUT/$n.o" "$OUT/$n.bin"; od -An -v -tx1 -w2 "$OUT/$n.bin" | tr -d ' ' > "$OUT/$n.hex"; }
  rom r1 0x0FFD00 7 0; rom r2 0x3FFD00 7 0; rom r3 0x0FFD00 7 0; rom r4 0x0FFD00 3 0; rom r5 0x0FFD00 7 1
  run() { local tag=$1 hex=$2; shift 2; ( cd "$WORK" && ./obj_dir/Vs15_top +rom_hex="$OUT/$hex.hex" "$@" ) > "$OUT/$tag.log" 2>&1 || true; grep -E '^S15 (ram|audio|se_audio|FAIL|CONTROL|run)' "$OUT/$tag.log" || { echo "FATAL: $tag produced no result"; tail -3 "$OUT/$tag.log"; }; }
  run 1MB  r1 +big=0 +frames=70 +expect=square   +amp=784
  run 4MB  r2 +big=1 +frames=70 +expect=square   +amp=784
  run vol3 r4 +big=0 +frames=70 +expect=square   +amp=336
  run wrongbuf r3 +big=1 +frames=70 +expect=nosquare +amp=784
  run off  r5 +big=0 +frames=70 +expect=constant +const=889
  n=$(grep -h 'S15 run' "$OUT"/*.log | grep -c PASS || true)
  echo "S15 bench: $n of 5 runs PASS (wrongbuf is the control: its PASS means the square wave did NOT appear)"
  ;;
*) echo "usage: s15.sh build|bench"; exit 1 ;;
esac
