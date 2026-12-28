#!/usr/bin/env bash
# S10 App registration for the Macintosh SE core on TRX64U-MultiCore v0.3.10 (the app is cores/macse/app, installed by s8.sh install; nothing is registered in coreapp/ any more, D24).
#   bash ~/mac-plan/scripts/s10.sh register   cores/macse/tools/register.py in the TRX tree (tools/check_core_id.py, host/layers.txt; idempotent), ONE commit
#   bash ~/mac-plan/scripts/s10.sh test       the checks (toml_a_list, rtl_check, check_core_id, core_toml, large copies, layers) and CA_GROUP=macse tests/coreapp/run.sh (about 4 minutes)
#   bash ~/mac-plan/scripts/s10.sh build      prints the build command (scripts/v0310.sh)
# Idempotent. Needs: build-essential, python3, git. The tree is ~/trx-macse-0310, branch macse-0.3.10 (scripts/v0310.sh tree makes it).
set -euo pipefail
TRX=${TRX:-$HOME/trx-macse-0310}
BR=${BR:-macse-0.3.10}
fatal() { echo "FATAL: $*"; exit 1; }

need() {
  command -v c++ >/dev/null || fatal "no C++ compiler: sudo apt install -y build-essential"
  [ -f "$TRX/cores/macse/tools/register.py" ] && [ -f "$TRX/cores/macse/app/lib/macse.cc" ] || fatal "$TRX has no cores/macse/app: bash ~/mac-plan/scripts/s8.sh install first"
  [ "$(git -C "$TRX" branch --show-current)" = "$BR" ] || fatal "TRX tree is not on $BR"
}

case "${1:-}" in
  register)
    need
    cd "$TRX"
    [ -z "$(git status --porcelain)" ] || { git status --short | head -5; fatal "TRX tree is not clean (the install commits cores/macse)"; }
    python3 -I cores/macse/tools/register.py --root "$TRX"
    python3 -I tools/check_core_id.py selftest | tail -1
    python3 -I tools/check_core_id.py | grep -i macse
    if [ -n "$(git status --porcelain)" ]; then
      git add tools/check_core_id.py host/layers.txt
      git -c user.name=OldMan2525 -c user.email=81668787+OldMan2525@users.noreply.github.com commit --quiet -m "register macse (check_core_id, layers.txt)"
    fi
    git log --oneline -1; echo "register: OK (tools/d24_ledger.txt is NOT touched)" ;;
  test)
    need
    cd "$TRX"
    python3 -I tools/toml_a_list.py check macse
    python3 -I tools/rtl_check.py check --design host --list ../cores/macse/app/rtl_check_sources.tcl --top layer2_macse --bus layer2_macse:write=cw_we,read=cw_re,address=cw_addr,data=cw_wdata,response=cw_rdata --window 0x101A0000:0x10000 --toml-a cores/macse/app/gateware.toml --maps app/sdkpkg/maps | tail -1
    python3 -I tools/check_core_id.py | grep -i macse
    python3 tools/core_toml.py --check
    python3 tools/check_large_copies.py | tail -1
    bash ci/layers_check.sh | tail -1
    L=$(mktemp); CA_GROUP=macse bash tests/coreapp/run.sh > "$L" 2>&1 || { grep -E "^test |FAIL|error:" "$L" | tail -20; fatal "tests/coreapp: red (log $L)"; }
    grep -E "^test |tests/coreapp:" "$L" | tail -12; rm -f "$L" ;;
  build)
    need
    echo "No Vivado running? docker ps --format '{{.Image}} {{.Status}}' | grep vivado || echo 'no Vivado running'"
    echo "bash $(dirname "$0")/v0310.sh build && bash $(dirname "$0")/v0310.sh pack" ;;
  *) echo "usage: s10.sh register|test|build"; exit 1 ;;
esac
