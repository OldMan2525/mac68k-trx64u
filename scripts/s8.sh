#!/usr/bin/env bash
# S8 Mac SE as a LARGE core of the TRX64U-MultiCore: install into the TRX tree, synth check, build. Lives in the work repo; builds in ~/TRX64U-MultiCore.
#   bash ~/mac-plan/scripts/s8.sh install   branch macse-core in the TRX tree (from its current HEAD if missing), vendor MacPlus_MiSTer (unchanged, NOTICE
#                                           with sha256), copy our RTL, generate layer2_macse.v and mono/host, write core.toml, checks, ONE commit
#   bash ~/mac-plan/scripts/s8.sh check     the install checks only
#   bash ~/mac-plan/scripts/s8.sh quick     out-of-context synth of macse_core alone (a few minutes): LUT / BRAM / DSP, ERROR / CRITICAL lines
#   bash ~/mac-plan/scripts/s8.sh synth     the flat design up to synth_design (host + core, 10-20 min, tmux): the S8 util line for layer2
#   bash ~/mac-plan/scripts/s8.sh build     prints the build_core.sh command and how to read its result (does not start it)
#   bash ~/mac-plan/scripts/s8.sh report    util line again from the last synth (ROUTED=1: from the routed reports)
#   bash ~/mac-plan/scripts/s8.sh paths     worst paths from the routed checkpoint (DCP=routed_pass1.dcp)
# Idempotent: install rewrites cores/macse from the work repo every time. Needs ~/MacPlus at the pin (scripts/s2.sh fetch), python3, docker (synth).
set -euo pipefail
PLAN=${PLAN:-$(cd "$(dirname "$0")/.." && pwd)}
TRX=${TRX:-$HOME/TRX64U-MultiCore}
MP=${MP:-$HOME/MacPlus}
MP_PIN=47c7ecf138be071855b3a76a9279c7e80e89a0aa
BR=macse-core
D=cores/macse
BD=build_mono_macse
OUT=$PLAN/s8_out
OWN="macse_core se_regs se_mem se_ce se_pixw se_dbgov se_keys se_mouse se_audio se_fdd se_wlog se_dskgate se_hdd se_eport se_afifo_rr"
fatal() { echo "FATAL: $*"; exit 1; }
mkdir -p "$OUT"
LIST=$(grep -v -e '^#' -e '^$' "$PLAN/scripts/s8_files.txt")

novivado() { if docker ps --format '{{.Image}}' | grep -q vivado; then fatal "a Vivado container is running (one Vivado run at a time): docker ps"; fi; }

stage_install() {
  [ -d "$TRX/.git" ] || fatal "$TRX is not a git checkout"
  [ "$(git -C "$MP" rev-parse HEAD 2>/dev/null)" = "$MP_PIN" ] || fatal "$MP is not at $MP_PIN (bash $PLAN/scripts/s2.sh fetch)"
  cd "$TRX"
  local cur; cur=$(git branch --show-current)
  if [ "$cur" != "$BR" ]; then
    [ -z "$(git status --porcelain)" ] || fatal "TRX tree is on $cur and not clean: commit or stash first"
    if git rev-parse --verify -q "$BR" >/dev/null; then git checkout --quiet "$BR"; echo "install: branch $BR exists, checked out"
    else git checkout --quiet -b "$BR"; echo "install: branch $BR created from $cur $(git rev-parse --short HEAD)"; fi
  else echo "install: on $BR ($(git rev-parse --short HEAD))"; fi
  [ -f cores/amiga/layer2_amiga.v ] && [ -d cores/amiga1200/mono/host ] || fatal "cores/amiga/layer2_amiga.v or cores/amiga1200/mono/host missing in the TRX tree"
  [ -d vendor/gideon/fpga ] || fatal "vendor/gideon/fpga missing: tools/vendor_gideon.sh"
  grep -qx 'host/build_mono_macse/' .git/info/exclude 2>/dev/null || echo 'host/build_mono_macse/' >> .git/info/exclude
  grep -qx 'macse-synth-out/' .git/info/exclude 2>/dev/null || echo 'macse-synth-out/' >> .git/info/exclude
  # vendored upstream, unchanged
  local f
  for f in $LIST; do [ -f "$MP/rtl/$f" ] || fatal "missing in MacPlus: rtl/$f"; done
  rm -rf "$D/rtl/src"; mkdir -p "$D/rtl/src" "$D/rtl/trx" "$D/mono" "$D/sim"
  for f in $LIST; do mkdir -p "$D/rtl/src/$(dirname "$f")"; cp -p "$MP/rtl/$f" "$D/rtl/src/$f"; done
  # S9b: two documented patches (scripts/macse_patch.py: each checks the pristine sha256 and matches its anchor exactly once), applied to the copies
  local psum_scsi psum_ncr psum_dc psum_rtc; psum_rtc=$(sha256sum "$D/rtl/src/rtc.v" | cut -d' ' -f1); psum_scsi=$(sha256sum "$D/rtl/src/scsi.v" | cut -d' ' -f1); psum_ncr=$(sha256sum "$D/rtl/src/ncr5380.sv" | cut -d' ' -f1); psum_dc=$(sha256sum "$D/rtl/src/dataController_top.sv" | cut -d' ' -f1)
  for f in scsi.v ncr5380.sv dataController_top.sv rtc.v; do
    python3 -I "$PLAN/scripts/macse_patch.py" "$f" "$D/rtl/src/$f" "$D/rtl/src/$f.new" || fatal "patch of $f failed"
    mv "$D/rtl/src/$f.new" "$D/rtl/src/$f"
  done
  local sums; sums=$(cd "$D/rtl/src" && for f in $LIST; do sha256sum "$f"; done)
  # S11g: the VIA the sims boot with (lbmactwo's SV port of the same Gideon core), unchanged; core_sources.tcl renames it in the build dir
  LBM=${LBM:-$HOME/lbmactwo}; LBM_PIN=938df7bc91bf838133e4f8342248035954ada128
  [ "$(git -C "$LBM" rev-parse HEAD 2>/dev/null)" = "$LBM_PIN" ] || fatal "~/lbmactwo not at $LBM_PIN: bash $PLAN/scripts/s0.sh fetch"
  rm -rf "$D/rtl/lbm"; mkdir -p "$D/rtl/lbm"; cp -p "$LBM/rtl/via6522.sv" "$D/rtl/lbm/via6522.sv"
  local lsum; lsum=$(cd "$D/rtl/lbm" && sha256sum via6522.sv)
  cat > "$D/rtl/NOTICE" <<NOTICE_EOF
Macintosh SE core (cores/macse): third-party gateware. No Apple ROM, disk image or firmware is in this repository (the 256 KB SE ROM is loaded
from the stick). Rights holders who see a problem with any part listed here: please contact us, and we remove the part concerned.

MacPlus_MiSTer - the Mac Plus / SE core for MiSTer, source of rtl/src
  URL        https://github.com/MiSTer-devel/MacPlus_MiSTer
  Commit     $MP_PIN
  Licence    GNU General Public License (the project's files carry the GPL notice; derived from Plus Too by Till Harbaum)
  Taken      the files listed below under rtl/src/ with the upstream layout of its rtl/ directory, UNCHANGED except four, patched by
             scripts/macse_patch.py of the work repo (each patch checks the pristine file and matches its anchor exactly once):
               scsi.v      (pristine sha256 $psum_scsi) the hard disk's INQUIRY text: vendor "SEAGATE " at bytes 8-15, product "ST225N" at 16-31
                           (upstream: " SEAGATE" and "ST225" + "N"+ID = "ST225T" at ID 6, which Apple HD SC Setup does not accept as a drive);
                           S9c: REZERO, SEEK(6/10), RESERVE, RELEASE, START STOP, SEND DIAGNOSTIC, PREVENT/ALLOW, SYNCHRONIZE CACHE answer GOOD (were
                           CHECK CONDITION), WRITE AND VERIFY (2E) is served as WRITE(10); a diagnostics block (error record, counters) with an output port
               dataController_top.sv (pristine sha256 $psum_dc) S9c: the diagnostics port (scsi_dbg) passed up from ncr5380.sv; S17: the PRAM ports of rtc.v passed up
               rtc.v       (pristine sha256 $psum_rtc) S17: the Mac's PRAM (20 bytes) gets a load port, a read port and a write counter, so the application can keep it in a
                           file across power-ups; nothing else changes
               ncr5380.sv  (pristine sha256 $psum_ncr) default IOWDOG_LOG 24 -> 29: the target's I/O-stall watchdog 535 ms -> 17 s (an application
                           sector write that took longer aborted the command: Mac error -36); S9c: the diagnostics port (scsi_dbg);
                           S9d: default WDOG_LOG 22 -> 24, the bus watchdog 134 ms -> 535 ms (safety net behind the write-behind ring)
             The sha256 list below is of the files as installed (the two patched ones included). The machine is stalled by gating its clock
             (macse_core.v), not by editing it.

fx68k - the 68000 (rtl/src/fx68k/), by Jorge Cwik
  Licence    GNU General Public License, version 3: rtl/src/fx68k/LICENSE, copied unchanged
  Microcode  microrom.mem and nanorom.mem are part of fx68k (its GPL source, not Apple ROMs) and are vendored with it.

lbmactwo_MiSTer - rtl/lbm/via6522.sv, the SystemVerilog port of the same Gideon Zweijtzer VIA core (the one the simulations use)
  URL        https://github.com/danifunker/lbmactwo_MiSTer
  Commit     $LBM_PIN
  Licence    GPL-3.0, as stated in the file's own header: the 6522 VIA by Gideon Zweijtzer (GPL 3.0), ported to SystemVerilog in
             lbmactwo (that repository has no LICENSE file; the file's header is the licence statement). Author credit kept as asked.
  Taken      rtl/via6522.sv, UNCHANGED (sha256 $lsum). The build renames its module (via6522_lbm) in a copy; rtl/trx/se_via6522.sv adapts it
             to the ports of MacPlus' VHDL VIA, which is not used.

rtl/trx/ - written for this project (the glue). rtl/trx/se_machine.sv is derived from MacPlus.sv's wiring of the same modules (GPL, as the above).

Not taken, on purpose: releases/ (Apple ROM images), sdram.v, the PLLs, tg68k, MacPlus.sv, sys/, everything not listed.

sha256 of every pristine file (sha256sum -c format, relative to rtl/src; "bash scripts/s8.sh check" verifies them):
$sums
NOTICE_EOF
  # our RTL (work repo) and the machine top
  for f in $OWN; do [ -f "$PLAN/rtl/$f.v" ] || fatal "$PLAN/rtl/$f.v missing (git pull in $PLAN)"; cp -p "$PLAN/rtl/$f.v" "$D/rtl/trx/$f.v"; done
  { echo "// Copied by scripts/s8.sh from sim/s2/s2_machine.sv of the mac-plan work repo (module renamed s2_machine -> se_machine). GPL v2, derived from MacPlus.sv @ $MP_PIN."
    sed 's/^module s2_machine/module se_machine/' "$PLAN/sim/s2/s2_machine.sv"; } > "$D/rtl/trx/se_machine.sv"
  grep -q '^module se_machine' "$D/rtl/trx/se_machine.sv" || fatal "se_machine: the module line was not found"
  { echo "// Copied by scripts/s8.sh from sim/s2/via6522_adapt.sv of the mac-plan work repo (module renamed via6522 -> se_via6522)."
    sed 's/^module via6522$/module se_via6522/' "$PLAN/sim/s2/via6522_adapt.sv"; } > "$D/rtl/trx/se_via6522.sv"
  grep -q '^module se_via6522$' "$D/rtl/trx/se_via6522.sv" || fatal "se_via6522: the module line was not found"
  # layer-2 shell and the host copy, generated from this tree (every edit must match exactly once, else the generator stops)
  python3 -I "$PLAN/tools/mk_layer2_se.py" cores/amiga/layer2_amiga.v > "$D/rtl/layer2_macse.v" || fatal "mk_layer2_se.py stopped (the Amiga wrapper changed?)"
  python3 -I "$PLAN/tools/mk_host_se.py" "$TRX" || fatal "mk_host_se.py stopped (the host top.v changed?)"
  cp -p "$PLAN/trx/core_sources.tcl" "$PLAN/trx/synth_check.tcl" "$D/"
  for f in core.toml build.sh build_mono.tcl macse_timing.xdc; do cp -p "$PLAN/trx/mono/$f" "$D/mono/$f"; done
  chmod +x "$D/mono/build.sh"
  echo "install: files written ($(echo "$LIST" | wc -l) vendored, $(echo $OWN | wc -w) own + se_machine + layer2_macse, mono/host from cores/amiga1200)"
  stage_check
  git add -f "$D"
  local SUBJ="S8: Mac SE (macse) mono core: vendored MacPlus_MiSTer @47c7ecf, glue RTL, layer2_macse, mono build"
  if git log --format=%s | grep -q '^S8: Mac SE'; then SUBJ="S9b: macse core RTL updated (SCSI hard disk write watchdog, INQUIRY, floppy remount; rerun of install)"; fi
  if git diff --cached --quiet; then echo "install: nothing to commit"; return 0; fi
  git -c user.name="${GIT_AUTHOR_NAME:-$(git config user.name || echo user)}" -c user.email="${GIT_AUTHOR_EMAIL:-$(git config user.email || echo user@localhost)}" commit --quiet \
    -m "$SUBJ" \
    -m "cores/macse: rtl/src (unchanged upstream + NOTICE with sha256), rtl/trx (macse_core, se_*), generated layer2_macse.v and mono/host (3 edits: base clock mmcm_ddr CLKOUT3/29), mono/{core.toml,build_mono.tcl,build.sh,macse_timing.xdc}. Not registered in the app (S10). No ROMs." \
    -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01FSCNkinMzfAYzDzrLwfvr6"
  echo "install: $(git log --oneline -1)"
}

stage_check() {
  cd "$TRX"
  local bad=0 n
  [ "$(git branch --show-current)" = "$BR" ] || fatal "TRX tree is not on $BR"
  n=$(git status --short | grep -v " $D" | wc -l || true)
  if [ "$n" = 0 ]; then echo "S8 check 1: git status outside $D empty: OK"; else echo "S8 check 1: FAIL ($n lines outside $D)"; git status --short | grep -v " $D" | head -5; bad=1; fi
  n=$(find "$D" -path "$D/mono/host" -prune -o \( -iname '*.rom' -o -iname '*.img' -o -iname '*.dsk' -o -iname '*.hda' -o -iname '*.iso' -o -iname '*.bin' -o -iname 'boot*.hex' \) -print | wc -l || true)
  if [ "$n" = 0 ]; then echo "S8 check 2: no ROM, disk image or firmware under $D (the host copy's own files aside): OK"; else echo "S8 check 2: FAIL ($n files)"; bad=1; fi
  if (cd "$D/rtl/src" && grep -E '^[0-9a-f]{64}  ' ../NOTICE | sha256sum -c --quiet -); then
    echo "S8 check 3: sha256 of $(grep -cE '^[0-9a-f]{64}  ' "$D/rtl/NOTICE") vendored files match NOTICE: OK"
  else echo "S8 check 3: FAIL"; bad=1; fi
  n=$(cd "$D/rtl/src" && find . -type f | sed 's|^\./||' | sort | comm -3 - <(echo "$LIST" | sort) || true)
  if [ -z "$n" ]; then echo "S8 check 4: rtl/src = file list: OK"; else echo "S8 check 4: FAIL"; echo "$n" | head; bad=1; fi
  if python3 tools/core_toml.py --check > "$OUT/toml.log" 2>&1; then echo "S8 check 5: tools/core_toml.py --check passes (macse mono descriptor, unique order): OK"
  else echo "S8 check 5: FAIL"; tail -5 "$OUT/toml.log"; bad=1; fi
  local miss=0
  for f in rtl/layer2_macse.v rtl/trx/macse_core.v rtl/trx/se_machine.sv mono/core.toml mono/build.sh mono/build_mono.tcl mono/macse_timing.xdc mono/host/top.v core_sources.tcl synth_check.tcl; do
    [ -f "$D/$f" ] || { echo "  missing $D/$f"; miss=1; }; done
  grep -q 'CLKOUT3_DIVIDE(29)' "$D/mono/host/top.v" && grep -q 'se_base_raw(se_mmcm)' "$D/mono/host/top.v" || { echo "  host copy lacks the base clock edits"; miss=1; }
  if [ "$miss" = 0 ]; then echo "S8 check 6: files and host copy edits present: OK"; else echo "S8 check 6: FAIL"; bad=1; fi
  [ "$bad" = 0 ] && echo "S8 checks 1-6: OK" || { echo "S8 checks: FAIL"; exit 1; }
}

stage_quick() {
  cd "$TRX"; command -v docker >/dev/null || fatal "no docker"; novivado
  [ -f "$D/core_sources.tcl" ] || fatal "run install first"
  rm -rf "$TRX/macse-synth-out"; mkdir -p "$TRX/macse-synth-out"
  docker run --rm --init --shm-size=8g --user "$(id -u):$(id -g)" -e HOME=/tmp -v "$TRX":/w -w /w/host vivado-env:2024.1 \
    vivado -mode batch -nojournal -nolog -source /w/$D/synth_check.tcl 2>&1 | tee "$OUT/quick.log" | grep -E "ERROR|CRITICAL|=== |Finished Synth" | cut -c1-200 || true
  [ -f "$TRX/macse-synth-out/utilization_hier.rpt" ] || fatal "no report: see $OUT/quick.log"
  awk -F'|' '
    function trim(s) { gsub(/^ +| +$/, "", s); return s }
    /^\| *Instance/ { next }
    /^\|/ && NF > 11 { n++; inst = trim($2); mod = trim($3); lut = trim($4)+0; ff = trim($8)+0; r36 = trim($9)+0; r18 = trim($10)+0; dsp = trim($11)+0
      if (n == 1) { tl = lut; tt = r36 + r18/2; tf = ff; td = dsp }
      if (n == 1 || lut >= 250) printf("%-24s %-22s %7d LUT %7d FF %4d RAMB36 %4d RAMB18 %3d DSP\n", inst, mod, lut, ff, r36, r18, dsp) }
    END { printf("S8 quick: macse_core = %d LUT (limit 17000), %.1f BRAM tiles (limit 58), %d FF, %d DSP: %s\n", tl, tt, tf, td, (tl <= 17000 && tt <= 58) ? "OK" : "OVER") }' \
    "$TRX/macse-synth-out/utilization_hier.rpt" | head -30
  rm -rf "$TRX/macse-synth-out"
}

stage_report() {
  local b="$TRX/host/$BD" rpt
  if [ "${ROUTED:-0}" = 1 ]; then rpt="$b/utilization_hier.rpt"; else rpt="$b/utilization_hier_synth.rpt"; fi
  [ -f "$rpt" ] || fatal "$rpt missing (run synth / build first)"
  awk -F'|' -v lim=17000 -v tl=58 '
    function trim(s) { gsub(/^ +| +$/, "", s); return s }
    /^\| *Instance/ { next }
    /^\|/ && NF > 11 {
      inst = $2; ind = match(inst, /[^ ]/) - 1; name = trim(inst); mod = trim($3); lut = trim($4) + 0; ff = trim($8) + 0; r36 = trim($9) + 0; r18 = trim($10) + 0; dsp = trim($11) + 0
      if (!inl2 && mod == "layer2") { inl2 = 1; l2ind = ind; l2lut = lut; l2ff = ff; l2r36 = r36; l2r18 = r18; l2dsp = dsp; printf("%-28s %-22s %7d LUT %7d FF %4d RAMB36 %4d RAMB18 %3d DSP\n", name, mod, lut, ff, r36, r18, dsp); next }
      if (inl2) {
        if (ind <= l2ind) { inl2 = 0; next }
        if (lut >= 250 && ind <= l2ind + 8) printf("%-28s %-22s %7d LUT %7d FF %4d RAMB36 %4d RAMB18 %3d DSP\n", name, mod, lut, ff, r36, r18, dsp)
      }
    }
    END {
      tiles = l2r36 + l2r18 / 2
      printf("S8 util: core + glue (layer2) = %d LUT (limit %d), %.1f BRAM tiles (limit %d), %d FF, %d DSP: %s\n", l2lut, lim, tiles, tl, l2ff, l2dsp, (l2lut <= lim && tiles <= tl) ? "OK" : "OVER")
    }' "$rpt" | tee "$OUT/report.txt" | head -40
  local tot; if [ "${ROUTED:-0}" = 1 ]; then tot="$b/utilization.rpt"; else tot="$b/utilization_synth.rpt"; fi
  grep -E "^\| (Slice LUTs|Block RAM Tile|DSPs)" "$tot" 2>/dev/null | cut -c1-90 || true
}

stage_synth() {
  cd "$TRX"; command -v docker >/dev/null || fatal "no docker"; novivado
  docker run --rm --init --shm-size=8g --name macse-synth -v "$TRX":/src -w /src vivado-env:2024.1 nice -n 15 timeout 3h $D/mono/build.sh --stop synth 2>&1 \
    | tee "$OUT/synth.log" | grep -E "=== (S8|bitstream|impl)|WNS|FATAL|ERROR|CRITICAL WARNING|no bitstream|readmem" | cut -c1-200 || true
  stage_report
}

stage_build() {
  cat <<BUILD_EOF
One Vivado run at a time: docker ps --format '{{.Image}} {{.Status}}' | grep vivado || echo 'no Vivado running'
The tree must be clean and committed (build_core.sh refuses untracked files): git -C ~/TRX64U-MultiCore status --short | head
In tmux (about 35-60 min):
  tmux new -s build
  cd ~/TRX64U-MultiCore && time build_core.sh macse 2>&1 | tee ~/mac-plan/s8_out/build_core.log | grep -E "WNS|timing failed|no bitstream|FATAL|ERROR|CRITICAL WARNING|RED|mono macse|\.cor"
Result (paste these back):
  grep -E "WNS|\.cor|sha256|RED" ~/mac-plan/s8_out/build_core.log | tail -8
  ls -l ~/trx64-artifacts/macse-*.cor 2>/dev/null | tail -2 ; sha256sum ~/trx64-artifacts/macse-*.cor 2>/dev/null | tail -1
  ROUTED=1 bash ~/mac-plan/scripts/s8.sh report | tail -12         (utilisation of layer2 and the whole design, from host/$BD)
  grep -E "routing errors|Fully routed" ~/TRX64U-MultiCore/host/$BD/route_status.rpt | head -3
  grep -A3 "WNS(ns)" ~/TRX64U-MultiCore/host/$BD/timing.rpt | head -5
If build_core.sh stops after the bitstream stage (no app / .cor for an unregistered id: registration is S10), the flat bitstream alone is
  cd ~/TRX64U-MultiCore && docker run --rm --init --shm-size=8g --name macse-mono -v \$PWD:/src -w /src vivado-env:2024.1 nice -n 15 timeout 3h cores/macse/mono/build.sh 2>&1 | grep -E "WNS|timing failed|FATAL|ERROR|bitstream"
(output host/$BD/macse_mono.bit). A negative WNS: stop and report it (bash ~/mac-plan/scripts/s8.sh paths), do not grind.
BUILD_EOF
}

stage_paths() {
  cd "$TRX"
  docker run --rm --init --shm-size=8g -v "$TRX":/src -v "$PLAN":/plan -w /src/host vivado-env:2024.1 vivado -mode batch -nojournal -nolog -source /plan/scripts/s8_paths.tcl \
    -tclargs "$BD" "/plan/s8_out/paths.txt" "${DCP:-routed_pass1.dcp}" > "$OUT/paths.log" 2>&1 || { tail -5 "$OUT/paths.log"; fatal "vivado failed"; }
  head -150 "$OUT/paths.txt"
}

case "${1:-}" in
  install) stage_install;;
  check) stage_check;;
  quick) stage_quick;;
  synth) stage_synth;;
  report) stage_report;;
  build) stage_build;;
  paths) stage_paths;;
  *) sed -n '2,11p' "$0"; exit 2;;
esac
