#!/bin/bash
# build_ownapp.sh <id> [checkout]: build a 0.3.x LARGE core (0.3.0 .. 0.3.5) that has its own app (cores/<id>/app/sdk.toml) into a .cor that starts.
# build_core.sh packs the shared coreapp.bin, which has no code of such a core ("the code of the core ... is not in this application");
# this runs build_core.sh, then links the core's own app from the SDK that build produced and repacks the .cor around the new bitstream.
# The checkout defaults to ~/trx-<id> (one checkout per core: other sessions switch the branch of ~/TRX64U-MultiCore). No tmux needed.
set -euo pipefail
die() { echo "build_ownapp: $*" >&2; exit 1; }
id=${1:?usage: build_ownapp.sh <id> [checkout]}
repo=${2:-$HOME/trx-$id}
[ -d "$repo/.git" ] || die "$repo is not a git checkout"
cd "$repo"
[ -d "cores/$id" ] || die "$repo has no cores/$id (wrong checkout?)"
[ -f "cores/$id/app/sdk.toml" ] || die "cores/$id has no own app: plain build_core.sh is enough"
[ -f "cores/$id/mono/core.toml" ] || die "cores/$id is not a large core"
[ -z "$(git status --short)" ] || die "uncommitted changes in $repo: commit first (build_core.sh builds only the committed state)"
echo "GUARD OK: $repo, branch $(git branch --show-current), $(git log --oneline -1)"
if docker ps --format '{{.Image}}' | grep -q vivado; then die "a Vivado container is running: one build at a time"; fi

start=$(date +%s)
log=~/"$id-build.log"
echo "=== build_core.sh $id (log $log)"
set +e
TRX_REPO="$repo" build_core.sh "$id" > "$log" 2>&1
set -e
grep -E "core WNS|^RED|\.cor  *:" "$log" || true
if grep -q "cannot remove /srv/trx64-build/app-src" "$log"; then
    die "root-owned files in /srv/trx64-build/app-src: when no other build runs, 'sudo rm -rf /srv/trx64-build/app-src' and run again"
fi
grep -q "^RED target" "$log" && die "build_core.sh reported RED (tail -40 $log)"

bit=/srv/trx64-build/cache/multicore/runs/local/large-$id/${id}_mono.bit
[ -s "$bit" ] || die "no bitstream at $bit"
[ "$(stat -c %Y "$bit")" -ge "$start" ] || die "$bit is older than this build"
sdk=$(ls -t /srv/trx64-build/app-src/.dev-out/trxapps/trx64-sdk-*.tar.gz 2>/dev/null | head -1)
[ -n "$sdk" ] || die "no SDK tarball under /srv/trx64-build/app-src/.dev-out/trxapps"

sha=$(git rev-parse --short=8 HEAD)
app=~/"$id-app"; cor=~/"$id-cor"
rm -rf "$app" "$cor"; mkdir -p "$app" "$cor"
echo "=== link the core's own app ($(basename "$sdk"))"
docker run --rm --entrypoint /bin/bash --user "$(id -u):$(id -g)" -e HOME=/tmp -v "$repo":/w -v "$(dirname "$sdk")":/sdk:ro -v "$app":/out -w /w \
    1541u-build:latest -c "RV_PREFIX=riscv32-unknown-elf- bash tools/sdk_core_app.sh /sdk/$(basename "$sdk") $id /out" 2>&1 | tail -2
[ -s "$app/$id.app" ] || die "the app was not linked"

name=$(sed -n 's/^name *= *"\(.*\)".*/\1/p' "cores/$id/mono/core.toml" | head -1)
version=$(sed -n 's/^version *= *"\(.*\)".*/\1/p' "cores/$id/mono/core.toml" | head -1)
echo "=== pack $name $version"
tools/pack_large_cor.sh --id "$id" --name "$name" --version "$version" --bit "$bit" --app-bin "$app/$id.app" --heap 0 \
    --sizes "cores/$id/app/sdk.toml" --bit-commit "$sha" --app-commit "$sha" --out "$cor" 2>&1 | tail -2
out=~/trx64-artifacts/"$id-$sha-ownapp.cor"
cp "$cor/$id.cor" "$out"
ls -l "$out"; sha256sum "$out"
echo "Copy to the Mac:  scp multicore:$out ~/Downloads/   (use this -ownapp.cor, not $id-$sha.cor)"
