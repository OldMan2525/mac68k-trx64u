#!/usr/bin/env bash
# S11a on the VM: the full-top sim (sim/s11: rtl/macse_core.v + se_regs + the app's register/DDR2 sequence of coreapp/macse.cc, see PLAN.md S11a).
#   bash ~/mac-plan/scripts/s11.sh build                      verilate into ~/mac-plan/s11_work (same sources as s7.sh build)
#   REAL=1 [RDLAT=24 RDMISS=6 STALLP=8 REFB=40 VP=2200 VB=128] build / run   S11e: the host's real mig_arb (c_ > e_ > video v_ burst client > window writes, tagged
#                                                reads) + DDR2 model with a long jittery latency; run prints the S11 probes and the slot backdoor check at the end
#   (S9) +hd=<image> [+hdu=0|1 S17: the SCSI unit]: the SCSI disk, announced at every hold and served like the app (see sim_main11.cpp); run 560 +hd=... shows `S11 hd:` at the end
#   bash ~/mac-plan/scripts/s11.sh run <frames> [args...]     e.g. run 700 +mount=450   |   run 520 +restart=450 +rerom=1   (ROM=, DISK= override)
# Output (ignored by git): ~/mac-plan/s11_out/ (log, PGM every 100 frames and 30 frames after an action).
set -euo pipefail
MP=${MP:-$HOME/MacPlus}; LBM=${LBM:-$HOME/lbmactwo}; TRX=${TRX:-$HOME/TRX64U-MultiCore}
PLAN=$(cd "$(dirname "$0")/.." && pwd); WORK=$PLAN/s11_work; OUT=$PLAN/s11_out
ROM=${ROM:-$MP/releases/boot1.rom}; DISK=${DISK:-$MP/releases/Disk605.dsk}
export PATH=$HOME/tools/oss-cad-suite/bin:$PATH
case "${1:-}" in
build)
  [ -f "$TRX/host/sim/mig_ui_model.v" ] || { echo "FATAL: $TRX/host/sim/mig_ui_model.v missing"; exit 1; }
  mkdir -p "$WORK"; rm -rf "$WORK/rtl"; cp -r "$MP/rtl" "$WORK/rtl"
  bash "$PLAN/scripts/macse_apply.sh" "$WORK/rtl"
  sed 's/^module via6522 *(/module via6522_lbm (/' "$LBM/rtl/via6522.sv" > "$WORK/via6522_lbm.sv"
  sed 's/^module s2_machine/module se_machine/' "$PLAN/sim/s2/s2_machine.sv" > "$WORK/se_machine.sv"
  cp "$PLAN"/sim/s2/via6522_adapt.sv "$PLAN"/sim/s11/{Makefile,sim_main11.cpp,s11_top.sv,xil_models.v} "$PLAN"/rtl/*.v "$TRX/host/sim/mig_ui_model.v" "$WORK/"
  cp "$MP"/rtl/fx68k/microrom.mem "$MP"/rtl/fx68k/nanorom.mem "$WORK/"
  [ -z "${PS2_STUB:-}" ] || cp "$PS2_STUB" "$WORK/rtl/ps2_kbd.sv"       # local Verilator 5.020 only
  sed -n '/^module mig_arb/,/^endmodule/p' "$TRX/host/ddr2_port.v" > "$WORK/mig_arb.v"     # S11e: the host's real arbiter, unchanged
  [ "${REAL:-0}" = 1 ] && { rm -rf "$WORK/obj_real"; MK="REAL=1 RDLAT=${RDLAT:-24} RDMISS=${RDMISS:-6} STALLP=${STALLP:-8} REFB=${REFB:-40} VP=${VP:-2200} VB=${VB:-128}"; } || MK=""
  (cd "$WORK" && make $MK -j4 > build.log 2>&1) || { grep -E '%Error' "$WORK/build.log" | head -5; echo "FATAL: build failed ($WORK/build.log)"; exit 1; }
  echo "S11 build: OK"
  ;;
run)
  FR=${2:?frames}; shift 2
  [ -x "$WORK/obj_dir/Vs11_top" ] || [ -x "$WORK/obj_real/Vs11_top" ] || { echo "FATAL: run 'build' first"; exit 1; }
  mkdir -p "$OUT"
  BIN=$WORK/obj_dir/Vs11_top; [ "${REAL:-0}" = 1 ] && BIN=$WORK/obj_real/Vs11_top
  cd "$WORK"                                            # S17: fx68k's microrom.mem / nanorom.mem are read from the current directory
  "$BIN" +rom="$ROM" +dsk="$DISK" +out="$OUT" +frames="$FR" "$@" | tee "$OUT/log" | grep -aE 'S11 (start|ROM|action|se_mem|probes|slot|hd|mac|pram|end)|^f[0-9]+[05]0:'
  ;;
*) echo "usage: s11.sh build | run <frames> [+mount=F] [+mountreset=1] [+restart=F] [+rerom=0|1] [+cold=F]"; exit 1 ;;
esac
