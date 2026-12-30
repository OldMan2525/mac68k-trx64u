#!/usr/bin/env bash
# The Macintosh SE core on MultiCore v0.4.0 / SDK 0.10.0 for both FPGAs, in a build tree of its own (~/trx-macse-040; no other core's tree is touched).
#   bash scripts/v0400.sh all      tree, app, build, pack (one Vivado run at a time: it refuses to start beside another)
#   bash scripts/v0400.sh tree     v0.4.0 + cores/macse (scripts/s8.sh install) + its registration (tools/register.py), checked, committed on the branch macse-0.4.0
#   bash scripts/v0400.sh app      the core's app from the published SDK 0.10.0 (the same for both FPGAs)
#   bash scripts/v0400.sh build    the XC7A100T's bitstream (Vivado); the XC7A50T's is the tested one of the release below (its gateware is unchanged, and that is checked)
#   bash scripts/v0400.sh pack     ~/trx64-artifacts/macse-<commit>.cor and macse_100T-<commit>.cor
#   bash scripts/v0400.sh test     optional: the register map check, the descriptor checks and the app test programs against SDK 0.10.0's sources (a few minutes, no Vivado)
# Env overrides: T (tree), UP / MPUP / LBMUP (git URLs or local paths of MultiCore, MacPlus_MiSTer, lbmactwo_MiSTer), ART (output folder).
# Every step stops with "STOP:" and the reason. Safe to run again. scripts/both.sh has the steps every core shares.
set -euo pipefail
ID=macse; REPO=mac68k-trx64u
W=$(cd "$(dirname "$0")/.." && pwd); T=${T:-$HOME/trx-$ID-040}; TAG=v0.4.0; BR=$ID-0.4.0
UP=${UP:-git@github.com:Jondalar/TRX64U-MultiCore.git}
MPUP=${MPUP:-git@github.com:MiSTer-devel/MacPlus_MiSTer.git}; MP_PIN=47c7ecf138be071855b3a76a9279c7e80e89a0aa
LBMUP=${LBMUP:-git@github.com:danifunker/lbmactwo_MiSTer.git}; LBM_PIN=938df7bc91bf838133e4f8342248035954ada128
REL50=v0.3.10; COM50=afcdf520; COR50=8dc52322e25a365e2dd4a7aa94a50755200ab892ba0697bf28b7ad3a5d657b2c; GW50=b6e91050e015fd3e
source "$W/scripts/both.sh"

clean() { [ -z "$(git -C "$1" status --porcelain)" ] || stop "$1 has uncommitted changes (git -C $1 status --short)"; }

upstream() { # upstream <dir> <url> <pin>: prints a checkout of <url> at <pin>: <dir> when it is there already, else <dir>-pin
  local d=$1
  if [ "$(git -C "$d" rev-parse HEAD 2>/dev/null)" != "$3" ] || [ -n "$(git -C "$d" status --porcelain -uno -- rtl)" ]; then
    d=$1-pin
    # core.symlinks=false: lbmactwo has a symlink with an over-long target; the LFS files (disk images) are not needed
    [ -d "$d/.git" ] || GIT_LFS_SKIP_SMUDGE=1 git clone -q -n -c core.symlinks=false "$2" "$d" >&2 || stop "clone of $2" >&2
    GIT_LFS_SKIP_SMUDGE=1 git -C "$d" checkout -q -f "$3" >&2 || stop "$d has no commit $3" >&2
  fi
  echo "$d"
}

tree() {
  local t MP LBM
  clean "$W"
  [ -d "$T/.git" ] || git -c advice.detachedHead=false clone -q --branch "$TAG" "$UP" "$T" || stop "clone of $UP"
  cd "$T" || stop "no $T"
  for t in "$TAG" v0.3.7; do git rev-parse -q --verify "refs/tags/$t" >/dev/null || git fetch -q "$UP" "refs/tags/$t:refs/tags/$t" || stop "tag $t"; done
  clean "$T"
  if git rev-parse -q --verify "refs/heads/$BR" >/dev/null; then git checkout -q "$BR" || stop "checkout of $BR"; else git checkout -q -b "$BR" "$TAG" || stop "checkout of $TAG"; fi
  git merge-base --is-ancestor "$TAG" HEAD || stop "$BR in $T is not on $TAG"
  [ -d vendor/gideon/fpga ] || stop "vendor/gideon/fpga is missing in $T"
  MP=$(upstream "$HOME/MacPlus" "$MPUP" "$MP_PIN") || stop "MacPlus_MiSTer: $MP"
  LBM=$(upstream "$HOME/lbmactwo" "$LBMUP" "$LBM_PIN") || stop "lbmactwo_MiSTer: $LBM"
  TRX=$T BR=$BR MP=$MP LBM=$LBM bash "$W/scripts/s8.sh" install > "$OUT/install.log" 2>&1 || { tail -8 "$OUT/install.log"; stop "s8.sh install"; }
  grep -E '^S8 check|^install: [0-9a-f]{7,} |nothing to commit' "$OUT/install.log" | tail -3
  TRX=$T BR=$BR bash "$W/scripts/s10.sh" register > "$OUT/register.log" 2>&1 || { tail -8 "$OUT/register.log"; stop "s10.sh register"; }
  python3 -I cores/macse/tools/gen_mono.py "$T" --check || stop "the host copy is not what gen_mono.py makes"
  clean "$T"
  echo "tree: OK $(git log --oneline -1)"
}
tests() { # the tests run in a scratch clone with the base sources of the pinned SDK, the ones the app is linked from
  on_tree; get_sdk
  local X n; X=$(mktemp -d); trap "rm -rf '$X'" EXIT
  git clone -q "$T" "$X/t" || stop "scratch clone"
  tar -xzf "$SDKFILE" -C "$X" || stop "unpacking $SDK"
  cp -r "$X/${SDK%.tar.gz}"/menusim/. "$X/t/" || stop "the SDK has no menusim"     # coreapp, uicore, host-app and the test runner belong together
  # the runner sources tests/keepgoing.sh, which the package does not hold: its default is to do nothing
  [ -f "$X/t/tests/keepgoing.sh" ] || printf 'kg_wrap() { :; }\nkg_check() { "$@"; }\nkg_end() { :; }\n' > "$X/t/tests/keepgoing.sh"
  n=$(git -C "$X/t" status --porcelain | wc -l); echo "test: base sources of ${SDK%.tar.gz} ($n files differ from the tree's)"
  TRX=$X/t BR=$BR bash "$W/scripts/s10.sh" test || stop "a check is red"
  echo "test: OK"
}
if [ "${1:-}" = test ]; then tests; else main "$@"; fi
