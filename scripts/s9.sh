#!/usr/bin/env bash
# S9 on the VM / in the workspace: unit bench of the SCSI hard disk path (sim/s9/tb_hdd.v: the REAL scsi.v target + se_hdd + se_regs mailbox + se_eport + a
# DDR2 model + a SCSI initiator model + the app model; the machine clock is gated at random).
#   bash ~/mac-plan/scripts/s9.sh bench     Verilator (--binary --timing), about a minute; prints the S9 tb lines, ends with "S9 tb: PASS"
#   bash ~/mac-plan/scripts/s9.sh control   the same with a deliberate wrong byte in one sector: must print FAIL
#   bash ~/mac-plan/scripts/s9.sh stress    S9b: + 80 random READ/WRITE(6)/(10) commands with a slow application (up to 8 ms) and the target's I/O watchdog
#                                           scaled (IOWD=21 = 67 ms): must print "S9 stress: ..." with 0 bad and "S9 tb: PASS"
#   bash ~/mac-plan/scripts/s9.sh stressctl the same with IOWD=17 (4 ms, shorter than the slow answers = the real watchdog's 535 ms vs a slow SD write): must FAIL
#   bash ~/mac-plan/scripts/s9.sh big       S9c: 4096-sector image; WRITE then READ of the same blocks back to back, 31..1000 blocks ((6) and (10)), end of disk,
#                                           out of range (CHECK CONDITION 5/21), opcodes a Mac might send; fast then slow app; "S9 big: ..." + PASS
#   bash ~/mac-plan/scripts/s9.sh wb        S9d: write-behind ring: 213-block WRITE with a slow app (no hold-off > 1 ms, ring still loaded at the status), read-after-write
#                                           from the ring, newest wins, ring full (400 blocks), machine reset with a loaded ring; image exact after the drain; "S9 wb: ..." + PASS
#   bash ~/mac-plan/scripts/s9.sh long      S9e: long randomized READ/WRITE test against a reference model (LONGN=300 commands, env LONGN=n): every read byte checked at the time
#                                           of the read, image after the drain; overlapping reads/writes, rewrites, ring full/wrap, slow app, resets; "S9 long: ..." + PASS
#   bash ~/mac-plan/scripts/s9.sh mnt       S14: mount event with the ring loaded + a batch announced: ring emptied, batch discarded, nothing reaches the new image; "S9 mnt: ..." + PASS
#   bash ~/mac-plan/scripts/s9.sh mntctl    the same against a se_hdd without the mount-event clear (mutated copy): must FAIL
#   bash ~/mac-plan/scripts/s9.sh two       S16: two SCSI targets (ID 6 / ID 5) on one se_hdd: INQUIRY / capacity / mode sense of unit 1, interleaved reads and writes (same LBA, different data,
#                                           ring holds both), per-unit mount and size, machine reset (both re-announced), 60 random commands; "S16 two: ..." + PASS
#   bash ~/mac-plan/scripts/s9.sh twoctl    S17: `two` against a se_hdd that drops unit 1's mount event when both arrive at the same clock (section 7 of the bench): must FAIL
#   bash ~/mac-plan/scripts/s9.sh speed     S9e: drain speed with an app model (8 ms a file write + 0.3 ms a sector, time scale 1:10): prints KB/s (real-time equivalent) >= 100
# The bench is built with the PATCHED scsi.v (scripts/macse_patch.py: INQUIRY text; the I/O watchdog is a parameter of the bench).
# Needs ~/MacPlus (scsi.v, cd_audio.sv, cd_vol_lut.vh; s2.sh fetch) and Verilator 5 (OSS CAD Suite in ~/tools, or apt). Output in ~/mac-plan/s9_out (ignored by git).
set -euo pipefail
MP=${MP:-$HOME/MacPlus}
PLAN=$(cd "$(dirname "$0")/.." && pwd)
OUT=${S9OUT:-$PLAN/s9_out}
export PATH=$HOME/tools/oss-cad-suite/bin:$PATH
command -v verilator >/dev/null || { echo "FATAL: verilator not found"; exit 1; }
# Verilator >= 5.05x: USEBEFOREDECL is an error (scsi.v declares SPINUP_LOG after use); older ones do not know the flag
UBD=""; printf 'module ubd_probe; endmodule\n' > /tmp/s9_ubd_probe.v
verilator -Wno-USEBEFOREDECL --lint-only /tmp/s9_ubd_probe.v >/dev/null 2>&1 && UBD=-Wno-USEBEFOREDECL
[ -f "$MP/rtl/scsi.v" ] || { echo "FATAL: $MP/rtl/scsi.v missing (bash $PLAN/scripts/s2.sh fetch)"; exit 1; }
mkdir -p "$OUT"
case "${1:-}" in
bench|control|stress|stressctl|big|wb|long|speed|mnt|mntctl|two|twoctl)
  D=""; M=obj
  case "$1" in control) D="-DCTRL"; M=objc;; stress) D="-DSTRESS -DIOWD=21"; M=objs;; stressctl) D="-DSTRESS -DIOWD=17"; M=objx;; big) D="-DBIG -DIOWD=21 -DSLOWP=2"; M=objb;; wb) D="-DWB -DIOWD=29 -DSLOWP=30 -DPERSEC=12000"; M=objw;; long) D="-DLONG -DLONGN=${LONGN:-300} -DIOWD=29 -DSLOWP=40 -DPERSEC=16000"; M=objl;; speed) D="-DSPEED -DIOWD=29"; M=objp;; two) D="-DTWO -DIOWD=29 -DSLOWP=20 -DPERSEC=6000"; M=objt;; twoctl) D="-DTWO -DIOWD=29 -DSLOWP=20 -DPERSEC=6000"; M=objq;; mnt|mntctl) D="-DMNT -DIOWD=29"; M=objm; [ "$1" = mntctl ] && M=objn;; esac
  HDD=$PLAN/rtl/se_hdd.v
  if [ "$1" = mntctl ]; then   # control: se_hdd without the mount-event clear of the ring
    python3 -I - "$PLAN/rtl/se_hdd.v" "$OUT/se_hdd_mut.v" <<'PY'
import sys
s = open(sys.argv[1]).read()
a = "        if (mt_ev) begin\n            cnt <= 9'd0;"
assert s.count(a) == 1
open(sys.argv[2], "w").write(s.replace(a, "        if (1'b0) begin\n            cnt <= 9'd0;"))
PY
    HDD=$OUT/se_hdd_mut.v
  fi
  if [ "$1" = twoctl ]; then   # S17 control: the old else-if (unit 1's mount event is dropped when both units' events arrive at the same clock)
    python3 -I - "$PLAN/rtl/se_hdd.v" "$OUT/se_hdd_mut2.v" <<'PY'
import sys
s = open(sys.argv[1]).read()
a = "wire [1:0]  mp_new = mp | {mt_ev1, mt_ev0};"
assert s.count(a) == 1
open(sys.argv[2], "w").write(s.replace(a, "wire [1:0]  mp_new = mt_ev0 ? 2'b01 : {mt_ev1, 1'b0};"))
PY
    HDD=$OUT/se_hdd_mut2.v
  fi
  python3 -I "$PLAN/scripts/macse_patch.py" scsi.v "$MP/rtl/scsi.v" "$OUT/scsi_patched.v" > /dev/null || { echo "FATAL: scsi.v patch failed"; exit 1; }
  verilator --binary --timing $UBD -Wno-fatal -Wno-lint -Wno-style -Wno-TIMESCALEMOD -Wno-WIDTH -Wno-UNOPTFLAT -Wno-MULTIDRIVEN $D -I"$MP/rtl" --top-module tb_hdd \
    -Mdir "$OUT/$M" "$PLAN/sim/s9/tb_hdd.v" "$HDD" "$PLAN"/rtl/{se_eport,se_afifo_rr,se_regs}.v "$OUT/scsi_patched.v" "$MP/rtl/cd_audio.sv" > "$OUT/build_$M.log" 2>&1 \
    || { grep -E '%Error' "$OUT/build_$M.log" | head -5; echo "FATAL: build failed ($OUT/build_$M.log)"; exit 1; }
  "$OUT/$M/Vtb_hdd" | grep -E 'S9 tb:|S9 stress:|S9 big:|S9 wb:|S9 long:|S9 speed:|S9 mnt|S9 op|S16 |S17 |FAIL' | tail -60
  ;;
*) echo "usage: s9.sh bench | control | stress | stressctl | big | wb | long | speed | mnt | mntctl | two | twoctl"; exit 1 ;;
esac
