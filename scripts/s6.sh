#!/usr/bin/env bash
# S6 on the VM (see PLAN.md S6): benches of se_keys / se_mouse / se_audio (iverilog, OSS CAD Suite in ~/tools). The keys bench uses MacPlus' real adb.sv from ~/MacPlus.
#   bash ~/mac-plan/scripts/s6.sh bench     all three (about 5 min: the audio runs are 200 ms of machine time each)
# Output in ~/mac-plan/s6_out (ignored by git).
set -euo pipefail
MP=${MP:-$HOME/MacPlus}
PLAN=$(cd "$(dirname "$0")/.." && pwd)
OUT=$PLAN/s6_out
export PATH=$HOME/tools/oss-cad-suite/bin:$PATH
S=$PLAN/sim/s6; R=$PLAN/rtl
[ "${1:-}" = bench ] || { echo "usage: s6.sh bench"; exit 1; }
command -v iverilog >/dev/null || { echo "FATAL: iverilog not found"; exit 1; }
[ -f "$MP/rtl/adb.sv" ] || { echo "FATAL: $MP/rtl/adb.sv missing (s2.sh fetch)"; exit 1; }
mkdir -p "$OUT"
# adb.sv uses signals before declaring them. Newer Icarus (OSS CAD Suite) rejects that unless relaxed; pick a
# compiler/flag that accepts a use-before-declare probe: OSS iverilog + relaxing flag, else plain, else /usr/bin/iverilog.
printf 'module p; assign a = b; wire a; wire b = 1; endmodule\n' > "$OUT/ubd_probe.v"
IV=""; IVF=""
for cand in "iverilog -gno-strict-declaration" "iverilog" "/usr/bin/iverilog"; do
  set -- $cand; c=$1; f=${2:-}
  command -v "$c" >/dev/null 2>&1 || continue
  if "$c" -g2012 $f -o "$OUT/ubd_probe" "$OUT/ubd_probe.v" >/dev/null 2>&1; then IV=$c; IVF=$f; break; fi
done
set -- bench
[ -n "$IV" ] || { echo "FATAL: no iverilog accepts use-before-declare (needed for MacPlus adb.sv)"; exit 1; }
VVP="$(dirname "$(command -v "$IV")")/vvp"
echo "S6 iverilog: $IV $IVF ($("$IV" -V 2>&1 | head -1))"
ivc() { "$IV" -g2012 $IVF "$@" 2>&1 | grep -v -i "timescale" || true; }
ivc -o "$OUT/tb_keys"  "$S/tb_keys.v"  "$R/se_keys.v" "$MP/rtl/adb.sv"
"$VVP" "$OUT/tb_keys" | grep -E 'FAIL|S6 keys:'
for sp in 1 2 3 4; do     # S14: MOUSE_SPEED register 1..4 (default 3): every host count is multiplied, big flicks are split into events <= 255
  ivc -P tb_mouse.SPEED=$sp -o "$OUT/tb_mouse$sp" "$S/tb_mouse.v" "$R/se_mouse.v"
  "$VVP" "$OUT/tb_mouse$sp" | grep -E 'FAIL|S6 mouse'
done
ivc -o "$OUT/tb_audio"    "$S/tb_audio.v" "$R/se_audio.v" "$R/se_ce.v"
ivc -P tb_audio.DCSH=9 -o "$OUT/tb_audio_dc" "$S/tb_audio.v" "$R/se_audio.v" "$R/se_ce.v"
ivc -P tb_audio.AVG=0  -o "$OUT/tb_audio_pt" "$S/tb_audio.v" "$R/se_audio.v" "$R/se_ce.v"
run() { local tag=$1; shift; "$VVP" "$@" | grep -E 'FAIL|S6 audio run' | grep -E "run $tag|FAIL" ; }
run 1 "$OUT/tb_audio"    +tag=1 +hold=800 +len=40 +run=200000
run 2 "$OUT/tb_audio"    +tag=2 +hold=300 +len=40 +run=200000
run 3 "$OUT/tb_audio_dc" +tag=3 +hold=800 +len=40 +run=200000 +off=3000
# control: a point sample (AVG=0) of the staircase must NOT pass the noise limit if the box filter matters; here the Mac's sound is a staircase at 22.25 kHz
# (already band limited by the machine), so the point sample is only reported, not required to fail
"$VVP" "$OUT/tb_audio_pt" +tag=4 +hold=800 +len=40 +run=200000 | grep -E 'S6 audio (left|run 4)' | head -2 || true
