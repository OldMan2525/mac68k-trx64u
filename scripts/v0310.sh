#!/usr/bin/env bash
# The Macintosh SE core on MultiCore v0.3.10 / SDK 0.9.0, in a build tree of its own (~/trx-macse-0310; no other core's tree is touched).
#   bash scripts/v0310.sh all      tree, build, pack (45 to 90 minutes; one Vivado run at a time, it refuses to start beside another)
#   bash scripts/v0310.sh tree     v0.3.10 + cores/macse (scripts/s8.sh install) + its registration (tools/register.py), checked, committed on the branch macse-0.3.10
#   bash scripts/v0310.sh build    build_core.sh (the bitstream; its own pack uses the shared app and may stop: ignored, `pack` makes the real .cor)
#   bash scripts/v0310.sh pack     the Mac's own app from the published SDK 0.9.0 + this build's bitstream -> ~/trx64-artifacts/macse-<commit>.cor
#   bash scripts/v0310.sh test     optional: the register map check, the descriptor checks and the app test programs against SDK 0.9.0's sources (a few minutes, no Vivado)
# Every step stops with "STOP:" and the reason. Safe to run again.
# Env overrides: T (tree), UP / MPUP / LBMUP (git URLs or local paths of MultiCore, MacPlus_MiSTer, lbmactwo_MiSTer), ART (output folder), BIT (bitstream).
set -euo pipefail
W=$(cd "$(dirname "$0")/.." && pwd); T=${T:-$HOME/trx-macse-0310}; TAG=v0.3.10; BR=macse-0.3.10
UP=${UP:-git@github.com:Jondalar/TRX64U-MultiCore.git}
MPUP=${MPUP:-git@github.com:MiSTer-devel/MacPlus_MiSTer.git}; MP_PIN=47c7ecf138be071855b3a76a9279c7e80e89a0aa
LBMUP=${LBMUP:-git@github.com:danifunker/lbmactwo_MiSTer.git}; LBM_PIN=938df7bc91bf838133e4f8342248035954ada128
SDK=trx64-sdk-0.9.0.tar.gz; SHA=9f5d1c6199bc913cee6baf3ccb0f3ca20aab9eefbb5f16f5b9890484e3b279b6
OUT=$W/s038_out; ART=${ART:-$HOME/trx64-artifacts}; mkdir -p "$OUT"
stop() { echo "STOP: $*"; exit 1; }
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
ready() {
  cd "$T" || stop "no $T: run tree first"
  [ "$(git branch --show-current)" = "$BR" ] && [ -d cores/macse ] || stop "$T is not on $BR with cores/macse: run tree first"
  clean "$T"
}
build() {
  ready
  [ -z "$(docker ps --format '{{.Image}}' | grep vivado || true)" ] || stop "another Vivado run is on (docker ps): wait for it, then: bash $W/scripts/v0310.sh build, then pack"
  export PATH="$HOME/bin:$PATH"; command -v build_core.sh >/dev/null || stop "no build_core.sh in ~/bin"
  rm -f "$OUT/build.ok"; date +%s > "$OUT/build.start"
  echo "build: started $(date +%H:%M), log $OUT/build.log"
  TRX_REPO="$T" build_core.sh macse > "$OUT/build.log" 2>&1 || true
  grep -nE 'mono cache|WNS|timing failed|no bitstream|=== impl' "$OUT/build.log" | tail -8 || true
  ! grep "cannot remove /srv/trx64-build/app-src" "$OUT/build.log" || stop "root-owned files: with no other build running, sudo rm -rf /srv/trx64-build/app-src, then build again"
  grep -qE 'mono cache hit|WNS' "$OUT/build.log" || { tail -25 "$OUT/build.log"; stop "no bitstream was made"; }
  ! grep -qE 'timing failed|mono macse: (no bitstream|stopped)' "$OUT/build.log" || stop "timing failed or no bitstream: keep $OUT/build.log"
  ! grep -q 'NOT the current key' "$OUT/build.log" || stop "build_core.sh took an older bitstream from its cache: keep $OUT/build.log"
  # a file Vivado could not read or a dropped constraint gives only a warning, and a wrong core
  if grep -nE 'CRITICAL WARNING.*(Synth 8-4445|Synth 8-2898|Designutils 20-1307|could not open|cannot open)' "$OUT/build.log" | head -5 | grep .; then stop "Vivado skipped a file or a constraint"; fi
  git rev-parse HEAD > "$OUT/build.ok"
  echo "build: OK"
}
sdk() {
  mkdir -p "$HOME/trx64-sdk"
  [ -s "$HOME/trx64-sdk/$SDK" ] || curl -fsSL -o "$HOME/trx64-sdk/$SDK" "https://github.com/trx64-mc/sdk-foundation/releases/download/sdk-0.9.0/$SDK" || stop "download of $SDK"
  echo "$SHA  $HOME/trx64-sdk/$SDK" | sha256sum -c --quiet || stop "the SDK file is not sdk-0.9.0's (delete $HOME/trx64-sdk/$SDK)"
}
pack() {
  ready
  local BIT=${BIT:-/srv/trx64-build/cache/multicore/runs/local/large-macse/macse_mono.bit} C; C=$(git rev-parse --short=8 HEAD)
  [ "$(cat "$OUT/build.ok" 2>/dev/null)" = "$(git rev-parse HEAD)" ] || stop "no good build of $C: run build first"
  [ -s "$BIT" ] || stop "no bitstream at $BIT: run build first"
  grep -q 'mono cache hit' "$OUT/build.log" 2>/dev/null || [ "$(stat -c %Y "$BIT")" -ge "$(cat "$OUT/build.start" 2>/dev/null || echo 9999999999)" ] || stop "the bitstream is older than this build: run build again"
  sdk; mkdir -p "$ART"; rm -rf "$OUT/app" "$OUT/cor"; mkdir -p "$OUT/app" "$OUT/cor"
  if command -v riscv32-unknown-elf-gcc >/dev/null; then bash tools/sdk_core_app.sh "$HOME/trx64-sdk/$SDK" macse "$OUT/app" > "$OUT/link.log" 2>&1 || { tail -20 "$OUT/link.log"; stop "the app does not link"; }
  else docker run --rm --init --entrypoint /bin/bash --user "$(id -u):$(id -g)" -e HOME=/tmp -v "$T:/w" -v "$HOME/trx64-sdk:/sdk:ro" -v "$OUT/app:/out" -w /w 1541u-build:latest \
    -c "RV_PREFIX=riscv32-unknown-elf- bash tools/sdk_core_app.sh /sdk/$SDK macse /out" > "$OUT/link.log" 2>&1 || { tail -20 "$OUT/link.log"; stop "the app does not link"; }; fi
  grep 'sdk_core_app: ok' "$OUT/link.log" | cut -c1-80
  mget() { TRX_CORE_DESC="$T/cores/macse/mono/core.toml" python3 tools/core_toml.py get macse "$1"; }
  bash tools/pack_large_cor.sh --id macse --name "$(mget name)" --short "$(mget short)" --version "$(mget version)" --bit "$BIT" --app-bin "$OUT/app/macse.app" --heap 0 \
    --sizes cores/macse/app/sdk.toml --bit-commit "$C" --app-commit "$C" --out "$OUT/cor" > "$OUT/pack.log" 2>&1 || { tail -20 "$OUT/pack.log"; stop "the packer stopped"; }
  cp "$OUT/cor/macse.cor" "$ART/macse-$C.cor"; ls -l "$ART/macse-$C.cor" | awk '{print $5, $9}'; sha256sum "$ART/macse-$C.cor"
  echo "pack: OK"
}
tests() { # the tree's own coreapp/src is SDK 0.8.0 / 0.8.1's: the tests run in a scratch clone with the base sources of the pinned SDK, the ones the app is linked from
  ready; sdk
  local X n; X=$(mktemp -d); trap "rm -rf '$X'" EXIT
  git clone -q "$T" "$X/t" || stop "scratch clone"
  tar -xzf "$HOME/trx64-sdk/$SDK" -C "$X" || stop "unpacking $SDK"
  cp -r "$X/${SDK%.tar.gz}"/menusim/. "$X/t/" || stop "the SDK has no menusim"     # SDK 0.9.0: coreapp, uicore, host-app and the test runner belong together
  # the runner of 0.9.0 sources tests/keepgoing.sh, which the package does not hold: its default is to do nothing
  [ -f "$X/t/tests/keepgoing.sh" ] || printf 'kg_wrap() { :; }\nkg_check() { "$@"; }\nkg_end() { :; }\n' > "$X/t/tests/keepgoing.sh"
  n=$(git -C "$X/t" status --porcelain | wc -l); echo "test: base sources of ${SDK%.tar.gz} ($n files differ from the tree's)"
  TRX=$X/t BR=$BR bash "$W/scripts/s10.sh" test || stop "a check is red"
  echo "test: OK"
}
case "${1:-}" in tree|build|pack) "$1" ;; test) tests ;; all) tree; build; pack ;; *) sed -n '2,10p' "$0"; exit 2 ;; esac
