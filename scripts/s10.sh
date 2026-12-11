#!/usr/bin/env bash
# S10 App registration for the Macintosh SE core (after atarist-trx64u scripts/s10.sh). Works on the TRX tree ~/TRX64U-MultiCore, branch macse-core.
#   bash ~/mac-plan/scripts/s10.sh register   scripts/s10_register.py in the TRX tree (clean tree or an earlier registration), check_core_id, ONE commit "S10: ..."
#   bash ~/mac-plan/scripts/s10.sh test       CA_GROUP=macse and shared and cross (UPDATE_GOLDEN=1 first for cross + shared: writes menu_macse.txt, ids.txt,
#                                             keywalk.txt; then a normal run of the three), tools/check_d24.py (red is EXPECTED: needs Alex). ~25 min: tmux.
#   bash ~/mac-plan/scripts/s10.sh build      prints the build command (app-only change after the gateware was built: about 2 min)
# Idempotent. Needs: build-essential, python3, git.
set -euo pipefail
PLAN=${PLAN:-$HOME/mac-plan}
TRX=${TRX:-$HOME/TRX64U-MultiCore}
BR=macse-core
OUT=$PLAN/s10_out
REG="$PLAN/scripts/s10_register.py"
fatal() { echo "FATAL: $*"; exit 1; }
mkdir -p "$OUT"
REGPAT=' (ci/trxapps.sh|coreapp/|host-app/software/hostapp/romreq_table.inc|host-app/target/u64ii/riscv/coreapp/Makefile|tests/coreapp/|tools/(build_coreapp.sh|check_core_id.py|release_notes_mc.py)|CORES.md|LICENSING.md|PROVENANCE.md|docs/manual/12-roms.md)'

need() {
  command -v c++ >/dev/null || fatal "no C++ compiler: sudo apt install -y build-essential"
  [ -f "$REG" ] && [ -f "$PLAN/coreapp/macse.cc" ] && [ -f "$PLAN/coreapp/macse_regs.h" ] || fatal "work repo files missing: git -C $PLAN pull -q"
  [ -f "$TRX/cores/macse/rtl/trx/se_regs.v" ] || fatal "$TRX/cores/macse/rtl/trx/se_regs.v missing: S8 is not installed (s8.sh install)"
  [ "$(git -C "$TRX" branch --show-current)" = "$BR" ] || fatal "TRX tree is not on $BR"
}

stage_register() {
  need
  cd "$TRX"
  rm -f host/clockInfo.txt host/tight_setup_hold_pins.txt
  local extra; extra=$(git status --porcelain | grep -v -E "$REGPAT" || true)
  [ -z "$extra" ] || { echo "$extra" | head; fatal "TRX tree is not clean (commit or stash the above)"; }
  python3 -I "$REG" "$TRX" "$PLAN"
  python3 -I tools/check_core_id.py selftest | tail -1
  python3 -I tools/check_core_id.py | grep -i macse | tee "$OUT/id.txt"
  grep -q MISMATCH "$OUT/id.txt" && fatal "check_core_id: MCSE mismatch"
  echo "register: OK (tools/d24_ledger.txt is NOT touched)"
}

stage_commit() {
  cd "$TRX"
  [ -n "$(git status --porcelain)" ] || { echo "commit: nothing to commit"; return; }
  git ls-files -m -o --exclude-standard | grep -q d24_ledger && fatal "d24_ledger.txt is touched: not ours"
  git add -A ci coreapp tests/coreapp tools host-app/software/hostapp/romreq_table.inc host-app/target/u64ii/riscv/coreapp/Makefile CORES.md LICENSING.md PROVENANCE.md docs/manual/12-roms.md
  git commit --quiet -m "S10: register macse in the app (coreapp/cores/macse.cc + macse_regs.h, table, Makefile, BLUEPRINT_CORES, check_core_id, tests, romreq_table, docs rows). d24 ledger not touched." \
    -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>" -m "Claude-Session: https://claude.ai/code/session_01FSCNkinMzfAYzDzrLwfvr6"
  git log --oneline -1
}

# one run of the tests/coreapp group $2 (env of $1 may hold UPDATE_GOLDEN=1)
grp() {
  local ug=$1 g=$2 log="$OUT/test_${2}${1:+_golden}.log"
  env ${ug:+UPDATE_GOLDEN=1} CA_GROUP=$g bash tests/coreapp/run.sh > "$log" 2>&1 \
    || { grep -E "FAIL|error:|CONTROL|stale|differs" "$log" | head -15; fatal "CA_GROUP=$g ${ug:+(UPDATE_GOLDEN) }failed (log $log)"; }
  echo "test: $g ${ug:+golden }$(grep -E '^tests/coreapp' "$log" | tail -1)"
}

stage_test() {
  need
  cd "$TRX"
  grp "" macse
  grp 1 shared || true
  grp 1 cross
  git status --short tests/coreapp/golden host-app/software/hostapp | head
  echo "test: goldens written (only menu_macse.txt new, ids.txt and keywalk.txt lines for macse may change); now the normal runs"
  grp "" shared
  grp "" cross
  if python3 -I tools/check_d24.py > "$OUT/d24.log" 2>&1; then echo "test: check_d24 green"
  else head -5 "$OUT/d24.log"; echo "test: check_d24 RED = expected, needs Alex (ledger lines or an exception for coreapp/cores/macse*): continuing"; fi
  git add -A tests/coreapp host-app/software/hostapp/romreq_table.inc
  git commit --quiet -m "S10: goldens for macse (menu_macse.txt, ids.txt, keywalk.txt)" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>" -m "Claude-Session: https://claude.ai/code/session_01FSCNkinMzfAYzDzrLwfvr6" || true
  echo "test: OK"
}

stage_build() {
  need
  echo "No Vivado running? docker ps --format '{{.Image}} {{.Status}}' | grep vivado || echo 'no Vivado running'"
  echo "cd ~/TRX64U-MultiCore && git status --short | head -3 && time build_core.sh macse   # app-only change: lanes cached, a few minutes"
}

case "${1:-}" in
  register) stage_register; stage_commit ;;
  test) stage_test ;;
  build) stage_build ;;
  *) echo "usage: s10.sh register|test|build"; exit 1 ;;
esac
