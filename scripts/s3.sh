#!/usr/bin/env bash
# S3 on the VM (see PLAN.md S3): se_mem (DDR2 adapter for the Mac SE machine) unit bench and full-machine equivalence with S2.
#   bash ~/mac-plan/scripts/s3.sh bench [n]      Verilator: se_mem + mig_ui_model vs a reference array, n accesses (default 1,000,000)
#                                                in configs a b c + negative control n (stall ignored: assertions must fire). ~1 min.
#   bash ~/mac-plan/scripts/s3.sh build          verilate s3_top (machine on a gated clock + se_mem + DDR2 model) in ~/mac-plan/s3_work
#   bash ~/mac-plan/scripts/s3.sh run [frames]   run headless (default 600); prints the S3 stall lines and compares every frame hash
#                                                with S2's (~/mac-plan/s2_out/hashes_all.txt, frame 600 must be bdc15b4ddcdf677c)
# Needs: ~/trx-macse-0310/host/sim/mig_ui_model.v, ~/MacPlus (s2.sh fetch), ~/lbmactwo at the pin, s2.sh run done (reference
# hashes), OSS CAD Suite in ~/tools. Output in ~/mac-plan/s3_out (ignored by git). Never commit ROMs.
set -euo pipefail
MP_PIN=47c7ecf138be071855b3a76a9279c7e80e89a0aa
LBM_PIN=938df7bc91bf838133e4f8342248035954ada128
MP=$HOME/MacPlus
LBM=$HOME/lbmactwo
TRX=${TRX:-$HOME/trx-macse-0310}
MIG=$TRX/host/sim/mig_ui_model.v
PLAN=$(cd "$(dirname "$0")/.." && pwd)
WORK=$PLAN/s3_work
OUT=$PLAN/s3_out
ROM=${ROM:-$MP/releases/boot1.rom}
export PATH=$HOME/tools/oss-cad-suite/bin:$PATH
stage=${1:-}

need_mig() { [ -f "$MIG" ] || { echo "FATAL: $MIG missing (TRX tree not at ~/TRX64U-MultiCore?)"; exit 1; }; }
need_vl()  { command -v verilator >/dev/null || { echo "FATAL: verilator not found (~/tools/oss-cad-suite/bin)"; exit 1; }; }

case "$stage" in
bench)
  need_mig; need_vl
  N=${2:-1000000}
  mkdir -p "$OUT"
  VW="-Wno-fatal -Wno-lint -Wno-style -Wno-WIDTH -Wno-MULTIDRIVEN -Wno-BLKSEQ"
  echo "S3 bench: $(verilator --version | cut -d' ' -f1-2), $N accesses per config"
  for cfg in \
    "a|-GRD_LAT=8 -GSEED=1" \
    "b|-GRD_LAT=5 -GSTALL_PCT=0 -GBURST_P10K=0 -GSEED=2 -GTICK_PCT=100" \
    "c|-GRD_LAT=20 -GMISS_LAT=8 -GSTALL_PCT=10 -GBURST_P10K=80 -GBURST_MAX=64 -GSEED=3 -GTICK_PCT=70" \
    "n|-GRD_LAT=8 -GNOHOLD=1"; do
    name=${cfg%%|*}; args=${cfg#*|}
    nn=$N; [ "$name" = n ] && nn=$(( N < 100000 ? N : 100000 ))
    rm -rf "$OUT/v_$name"
    # shellcheck disable=SC2086
    verilator --binary --timing $VW -O2 -GNACC=$nn $args --top-module tb_se_mem --Mdir "$OUT/v_$name" -o tb \
      "$PLAN/sim/s3/tb_se_mem.v" "$PLAN/rtl/se_mem.v" "$MIG" > "$OUT/build_$name.log" 2>&1 \
      || { grep -E '%Error' "$OUT/build_$name.log" | head; echo "FATAL: bench build $name failed"; exit 1; }
    "$OUT/v_$name/tb" > "$OUT/run_$name.log" 2>&1 || true
    echo "== $name: $args"
    grep -E '^(S3 assert|S3 stall|PASS|FAIL|CONTROL)' "$OUT/run_$name.log" || { echo "FATAL: no result, see $OUT/run_$name.log"; exit 1; }
  done
  ;;
build)
  need_mig; need_vl
  [ "$(git -C "$MP" rev-parse HEAD 2>/dev/null)" = "$MP_PIN" ] || { echo "FATAL: run 's2.sh fetch' first (~/MacPlus not at pin)"; exit 1; }
  [ "$(git -C "$LBM" rev-parse HEAD 2>/dev/null)" = "$LBM_PIN" ] || { echo "FATAL: ~/lbmactwo not at pin: bash $PLAN/scripts/s0.sh fetch"; exit 1; }
  echo "S3 build: $(verilator --version)"
  mkdir -p "$WORK"
  rm -rf "$WORK/rtl"; cp -r "$MP/rtl" "$WORK/rtl"
  bash "$PLAN/scripts/macse_apply.sh" "$WORK/rtl"
  sed 's/^module via6522 *(/module via6522_lbm (/' "$LBM/rtl/via6522.sv" > "$WORK/via6522_lbm.sv"
  grep -q '^module via6522_lbm' "$WORK/via6522_lbm.sv" || { echo "FATAL: via6522.sv module line not renamed"; exit 1; }
  cp "$PLAN"/sim/s2/{via6522_adapt.sv,s2_machine.sv} "$PLAN"/sim/s3/{Makefile,sim_main3.cpp,s3_top.sv} "$PLAN/rtl/se_mem.v" "$MIG" "$WORK/"
  cp "$MP"/rtl/fx68k/microrom.mem "$MP"/rtl/fx68k/nanorom.mem "$WORK/"
  (cd "$WORK" && make -j4 > build.log 2>&1) || { grep -E '%Error' "$WORK/build.log" | head -5; tail -20 "$WORK/build.log"; echo "FATAL: build failed (see $WORK/build.log)"; exit 1; }
  echo "S3 build: OK $(ls -la "$WORK/obj_dir/Vs3_top" | awk '{print $5}') bytes"
  ;;
run)
  FRAMES=${2:-600}
  [ -x "$WORK/obj_dir/Vs3_top" ] || { echo "FATAL: run 'build' first"; exit 1; }
  [ -f "$ROM" ] || { echo "FATAL: ROM $ROM missing"; exit 1; }
  mkdir -p "$OUT"
  od -An -v -tx1 -w2 "$ROM" | tr -d ' ' > "$WORK/rom.hex"
  find "$OUT" -maxdepth 1 \( -name 'f_*.pgm' -o -name sim.log -o -name hashes_all.txt \) -delete
  echo "S3 run: $FRAMES frames, started $(date +%T) (about 1.1 s per frame x 1.5 on this harness; ~10-15 min for 600)"
  (cd "$WORK" && ./obj_dir/Vs3_top "$FRAMES" "$OUT" +rom_hex=rom.hex) > "$OUT/sim.log" 2>&1 || { tail -5 "$OUT/sim.log"; echo "FATAL: run failed"; exit 1; }
  grep -E '^(FRAME|Reached|S3 )' "$OUT/sim.log" | tail -12
  REF=$PLAN/s2_out/hashes_all.txt
  if [ -f "$REF" ]; then
    r=$(join "$REF" "$OUT/hashes_all.txt" | awk '{n++; if ($2 != $3) {d++; if (!f) f = $1}} END {printf "%d compared, %d differ%s", n, d+0, d ? ", first at frame " f : ""}')
    echo "S3 vs S2: $r"
  else echo "FATAL: no $REF (run s2.sh run 600 first)"; fi
  echo "S3 frame $FRAMES: $(tail -1 "$OUT/hashes_all.txt")  (S2 reference at 600: bdc15b4ddcdf677c)"
  ;;
*) echo "usage: s3.sh bench [n] | build | run [frames]"; exit 1 ;;
esac
