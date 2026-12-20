#!/usr/bin/env bash
# S10 / S19 App registration for the Macintosh SE core on TRX64U-MultiCore v0.3.5 (the app is cores/macse/app, installed by s8.sh install; nothing is registered in coreapp/ any more, D24).
#   bash ~/mac-plan/scripts/s10.sh register   cores/macse/tools/register.py in the TRX tree (tools/check_core_id.py, core_logos, tests/rtl_check, release notes; idempotent), ONE commit
#   bash ~/mac-plan/scripts/s10.sh test       the checks (toml_a_list, rtl_check, check_core_id, core_toml, contract) and CA_GROUP=macse tests/coreapp/run.sh (about 4 minutes)
#   bash ~/mac-plan/scripts/s10.sh build      prints the build command (cores/macse/tools/build_ownapp.sh)
# Idempotent. Needs: build-essential, python3, git, python3-pil (core_logos). The tree is ~/trx-macse, branch macse-035 (cores/macse/VM_STEPS.md section A).
set -euo pipefail
TRX=${TRX:-$HOME/trx-macse}
BR=${BR:-macse-035}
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
    python3 -I cores/macse/tools/register.py --root "$TRX" --no-logos
    python3 -I tools/check_core_id.py selftest | tail -1
    python3 -I tools/check_core_id.py | grep -i macse
    if [ -n "$(git status --porcelain)" ]; then
      git add -A tools tests
      git -c user.name=OldMan2525 -c user.email=OldMan2525@users.noreply.github.com commit --quiet -m "S19: register macse (check_core_id, core_logos, rtl_check case, release notes)"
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
    CA_GROUP=macse bash tests/coreapp/run.sh 2>&1 | grep -E "^test |tests/coreapp:|FAIL" | tail -12 ;;
  build)
    need
    echo "No Vivado running? docker ps --format '{{.Image}} {{.Status}}' | grep vivado || echo 'no Vivado running'"
    echo "cd $TRX && bash cores/macse/tools/build_ownapp.sh macse $TRX" ;;
  *) echo "usage: s10.sh register|test|build"; exit 1 ;;
esac
