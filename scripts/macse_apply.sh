#!/usr/bin/env bash
# S9c: apply the documented patches of scripts/macse_patch.py to the copies of scsi.v, ncr5380.sv, dataController_top.sv and rtc.v (S17) in <rtl dir> (a COPY of
# MacPlus' rtl/; the pristine files are checked by sha256, never run twice on one copy). Used by the sim scripts before they build the machine.
set -euo pipefail
D=${1:?usage: macse_apply.sh <rtl dir>}
H=$(cd "$(dirname "$0")" && pwd)
for f in scsi.v ncr5380.sv dataController_top.sv rtc.v; do
  python3 -I "$H/macse_patch.py" "$f" "$D/$f" "$D/$f.new" > /dev/null || { echo "FATAL: patch of $f failed"; exit 1; }
  mv "$D/$f.new" "$D/$f"
done
