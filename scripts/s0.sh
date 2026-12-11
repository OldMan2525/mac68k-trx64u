#!/usr/bin/env bash
# S0 on the VM (see PLAN.md S0).
#   bash ~/mac-plan/scripts/s0.sh fetch        clone lbmactwo + MacIIvi at the pins (~/lbmactwo, ~/MacIIvi)
#   bash ~/mac-plan/scripts/s0.sh sim [frames] build lbmactwo's Verilator sim (on a COPY) and run it headless
#                                              (default 400 frames; screenshots every 50). Long: run in tmux.
# Env: ROM=<file> picks the ROM (default: the only *.rom/*.ROM/*.bin in ~/mac-roms).
# Output in ~/mac-plan/s0_out/ (ignored by git): sim.log, screenshot_frame_*.png, rom.sha256.
set -euo pipefail
LBM_PIN=938df7bc91bf838133e4f8342248035954ada128
IIVI_PIN=1a89646256dff99ae928634df01202bb1af52d5a
LBM=$HOME/lbmactwo
IIVI=$HOME/MacIIvi
PLAN=$(cd "$(dirname "$0")/.." && pwd)
OUT=$HOME/mac-plan/s0_out
WORK=$HOME/mac-plan/s0_work          # build copy; the clones stay pristine
ROMS=$HOME/mac-roms
TOOLS=$HOME/tools
stage=${1:-}

clone_pin() {  # url dir pin
  if [ ! -d "$2/.git" ]; then GIT_LFS_SKIP_SMUDGE=1 git clone "$1" "$2"; fi
  # lbmactwo has a symlink with an over-long target (verilator/boot2.hex): check it out as a plain file
  git -C "$2" config core.symlinks false
  GIT_LFS_SKIP_SMUDGE=1 git -C "$2" fetch -q origin
  GIT_LFS_SKIP_SMUDGE=1 git -C "$2" checkout -q -f "$3" || { echo "FATAL: cannot check out $3 in $2"; exit 1; }
  [ "$(git -C "$2" rev-parse HEAD)" = "$3" ] || { echo "FATAL: $2 HEAD is not $3"; exit 1; }
  echo "S0 fetch: $2 at $3 ($(git -C "$2" log -1 --format=%cd))"
}

case "$stage" in
fetch)
  clone_pin https://github.com/danifunker/lbmactwo_MiSTer "$LBM" "$LBM_PIN"
  clone_pin https://github.com/danifunker/MacIIvi_MiSTer "$IIVI" "$IIVI_PIN"
  test -f "$LBM/verilator/sim_main.cpp" || { echo "FATAL: lbmactwo verilator/sim_main.cpp missing"; exit 1; }
  test -f "$IIVI/rtl/tg68k/tg68k.v" || { echo "FATAL: MacIIvi rtl/tg68k/tg68k.v missing"; exit 1; }
  echo "S0 fetch: OK"
  ;;
sim)
  FRAMES=${2:-400}
  [ "$(git -C "$LBM" rev-parse HEAD 2>/dev/null)" = "$LBM_PIN" ] || { echo "FATAL: run 'fetch' first (~/lbmactwo not at pin)"; exit 1; }
  export PATH="$TOOLS/oss-cad-suite/bin:$PATH"
  command -v verilator >/dev/null || { echo "FATAL: verilator not found; install OSS CAD Suite into $TOOLS/oss-cad-suite"; exit 1; }
  command -v sdl2-config >/dev/null || { echo "FATAL: sdl2-config missing (the sim links SDL2/OpenGL even headless): sudo apt-get install -y libsdl2-dev libgl1-mesa-dev build-essential"; exit 1; }
  echo "S0 sim: $(verilator --version)"
  # ROM
  if [ -n "${ROM:-}" ]; then R=$ROM; else
    mapfile -t C < <(find "$ROMS" -maxdepth 1 -type f \( -iname '*.rom' -o -iname '*.bin' \) 2>/dev/null)
    [ "${#C[@]}" -eq 1 ] || { echo "FATAL: need exactly one ROM in $ROMS (found ${#C[@]}); set ROM=<file>"; printf '  %s\n' "${C[@]:-}"; exit 1; }
    R=${C[0]}
  fi
  [ -f "$R" ] || { echo "FATAL: ROM $R not found"; exit 1; }
  mkdir -p "$OUT"
  sha256sum "$R" | tee "$OUT/rom.sha256"
  echo "S0 sim: ROM size $(stat -c %s "$R") bytes (expect 262144 for the 256K Mac II/universal ROM)"
  # build on a copy
  mkdir -p "$WORK"
  rsync -a --delete --exclude .git --exclude verilator/obj_dir "$LBM/" "$WORK/lbmactwo/"
  # the sim also loads ../releases/boot2.rom (NuBus video decl ROM, shipped in the repo): must be real data, not an LFS pointer
  B2=$WORK/lbmactwo/releases/boot2.rom
  [ -f "$B2" ] && [ "$(stat -c %s "$B2")" -gt 1024 ] || { echo "FATAL: $B2 missing or an LFS pointer (sim needs it as the NuBus ROM)"; exit 1; }
  cd "$WORK/lbmactwo/verilator"
  # Verilator >= 5.05x makes USEBEFOREDECL an error (ncr5380.sv): waive it in the work copy only
  grep -q Wno-USEBEFOREDECL Makefile || sed -i '0,/^V_DEFINE += -Wno-WIDTH/s//V_DEFINE += -Wno-USEBEFOREDECL -Wno-WIDTH/' Makefile
  grep -q Wno-USEBEFOREDECL Makefile || { echo "FATAL: could not add -Wno-USEBEFOREDECL to the Makefile"; exit 1; }
  # this Verilator keeps top-level ports on Vemu, not in rootp: read ports through top->, internals stay on rootp
  perl -pi -e 's/VERTOPINTERN->(?!emu__DOT__)/top->/g' sim_main.cpp
  rm -f obj_dir/sim_main.o
  # this Verilator optimises away internals sim_main.cpp reads (emu__DOT__...): keep them all visible
  sed -i 's/^V_OPT = /V_OPT = --public-flat-rw /' Makefile
  grep -q -- '--public-flat-rw' Makefile || { echo "FATAL: could not add --public-flat-rw to V_OPT"; exit 1; }
  [ -f obj_dir/.s0_pf ] || rm -rf obj_dir   # one full re-verilate with the new flag
  if [ ! -x obj_dir/Vemu ]; then
    echo "S0 sim: building (make, several minutes) ..."
    make > "$OUT/build.log" 2>&1 || { tail -20 "$OUT/build.log"; echo "FATAL: sim build failed, see $OUT/build.log"; exit 1; }
  fi
  [ -x obj_dir/Vemu ] || { echo "FATAL: obj_dir/Vemu not built"; exit 1; }
  touch obj_dir/.s0_pf
  SHOTS=$(seq -s, 50 50 "$FRAMES")
  rm -f screenshot_frame_*.png
  echo "S0 sim: running $FRAMES frames, screenshots at $SHOTS"
  # --rom overrides ../releases/boot0.rom (the ROM image is loaded by the sim's bus download, ioctl index 0)
  ./obj_dir/Vemu --headless --no-cpu-trace --no-via-debug --rom "$R" \
    --screenshot "$SHOTS" --stop-at-frame "$FRAMES" > "$OUT/sim.log" 2>&1 || echo "S0 sim: Vemu exit code $?"
  cp -f screenshot_frame_*.png "$OUT/" 2>/dev/null || echo "S0 sim: WARNING no screenshots written"
  echo "--- tail of sim.log"; tail -5 "$OUT/sim.log" | cut -c1-200
  grep -E "Reached stop frame|Machine type|loading ROM" "$OUT/sim.log" | head -5 | cut -c1-200
  ls "$OUT"/screenshot_frame_*.png 2>/dev/null | wc -l | sed 's/^/S0 sim: screenshots: /'
  echo "S0 sim: look at the last screenshots (floppy '?' / chime point) and note the frame in PLAN.md"
  ;;
*) echo "usage: s0.sh fetch | sim [frames]"; exit 1 ;;
esac
