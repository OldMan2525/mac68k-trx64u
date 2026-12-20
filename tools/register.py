#!/usr/bin/env python3
"""Applies the registration of the Macintosh SE core to a TRX64U-MultiCore v0.3.5 checkout (the edits are CP/M's, the same anchors).

  python3 cores/macse/tools/register.py [--root <checkout>] [--no-logos]

Each edit is matched exactly once (the old text must occur once); an edit whose new text is already there is skipped, so a second run changes nothing.
A text that is found zero or several times stops the run with a non-zero status and nothing of that file is written.
Without --no-logos it also tries tools/core_logos/build.py (the contact sheet depends on the number of cores; the base's own run may be red on 'diag', which has no logo)."""
import argparse, os, subprocess, sys

ME_ROWS = '''    dict(id="macse", match=("macintosh",), title="Macintosh SE", folder="macse", files="`MacSE.rom` (262,144 bytes)",
         needed="the Macintosh SE ROM (256 KB, checksum B2E362A8)",
         sources="cores/macse/app/lib/macse.cc (roms[]); cores/macse/app/desc.toml"),
'''
# (file, old, new): `new` must contain `old` (an insertion) or replace it
EDITS = [
    ("tools/check_core_id.py",
     '         ("cores/zxnext/trx/zxn_regs.v", "cores/zxnext/app/lib/zxnext.cc"),\n',
     '         ("cores/zxnext/trx/zxn_regs.v", "cores/zxnext/app/lib/zxnext.cc"),\n'
     '         ("cores/macse/rtl/trx/se_regs.v", "cores/macse/app/lib/macse.cc"),\n'),
    ("tools/core_logos/build.py",
     '"cpc": "Amstrad CPC",\n',
     '"cpc": "Amstrad CPC",\n        "macse": "Macintosh SE",\n'),
    ("tools/core_logos/build.py",
     '    elif identity == "cpc":\n        centred_text(draw, "CPC", 83, y_adjust=-2)\n',
     '    elif identity == "cpc":\n        centred_text(draw, "CPC", 83, y_adjust=-2)\n'
     '    elif identity == "macse":\n        centred_text(draw, "SE", 83, y_adjust=-2)\n'),
    ("tools/core_logos/build.py",
     '"coleco", "cpc", "neogeo",',
     '"coleco", "cpc", "macse", "neogeo",'),
    ("tests/rtl_check/test_rtl_check.py",
     'rc, out = run("check", "--design", os.path.join(ROOT, "host"), "--list", "../cores/apple2/core_sources.tcl",\n',
     'rc, out = run("check", "--design", os.path.join(ROOT, "host"), "--list", "../cores/macse/app/rtl_check_sources.tcl",\n'
     '              "--top", "layer2_macse",\n'
     '              "--bus", "layer2_macse:write=cw_we,read=cw_re,address=cw_addr,data=cw_wdata,response=cw_rdata", "--window", "0x101A0000:0x10000",\n'
     '              "--toml-a", os.path.join(ROOT, "cores", "macse", "app", "gateware.toml"), "--maps", os.path.join(ROOT, "app", "sdkpkg", "maps"))\n'
     'must(rc == 0 and "18 block(s), 58 properties agree" in out, "macse: 18 blocks, 58 properties of gateware.toml agree with the RTL of the core window (se_regs.v)", out)\n\n'
     'rc, out = run("check", "--design", os.path.join(ROOT, "host"), "--list", "../cores/apple2/core_sources.tcl",\n'),
    ("tools/release_notes_mc.py",
     '         sources="cores/cpc/app/lib/cpc.cc (roms[]); cores/cpc/app/lib/cpc_regs.h (the sizes); coreapp/src/romfind.cc (sets)"),\n',
     '         sources="cores/cpc/app/lib/cpc.cc (roms[]); cores/cpc/app/lib/cpc_regs.h (the sizes); coreapp/src/romfind.cc (sets)"),\n' + ME_ROWS),
    ("tools/release_notes_mc.py",
     '    "zxnext": "next.img (a whole SD card image)",\n',
     '    "zxnext": "next.img (a whole SD card image)",\n    "macse": "MacSE.rom (the 256 KB Macintosh SE ROM); disk images are the only other files",\n'),
    ("tools/release_notes_mc.py",
     '    "cpc": [\n        "Needs the files of **one model**',
     '    "macse": [\n        "Needs the **Macintosh SE ROM** (256 KB, checksum B2E362A8) as `MacSE.rom` in `roms/macse/`; the FDHD ROM (B306E171) needs the SWIM and is refused. A floppy (`.dsk`, 400K / 800K) or a hard disk image (`.vhd`, `.img`, `.hda`, SCSI) is mounted from the F1 menu.",\n'
     '    ],\n    "cpc": [\n        "Needs the files of **one model**'),
    ("tools/release_notes_mc.py",
     '    "zxnext": "`.img` (Mount SD image and reset',
     '    "macse": "`.dsk` (Mount floppy, Mount floppy 2, with and without a reset; written back into the file), `.vhd` `.img` `.hda` (SCSI hard disk 1 or 2, \\"and reset\\": the Mac scans the SCSI bus once, at start).",\n'
     '    "zxnext": "`.img` (Mount SD image and reset'),
]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--root", default=os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "..")))
    ap.add_argument("--no-logos", action="store_true")
    a = ap.parse_args()
    texts, rc = {}, 0
    for f, old, new in EDITS:
        p = os.path.join(a.root, f)
        t = texts.get(f)
        if t is None:
            t = texts[f] = open(p, encoding="utf-8").read()
        if new in t:
            print("register: %s: already there: %s" % (f, old.strip().splitlines()[0][:60]))
        elif t.count(old) == 1:
            texts[f] = t.replace(old, new)
            print("register: %s: edited: %s" % (f, old.strip().splitlines()[0][:60]))
        else:
            print("register: %s: FAIL, the old text occurs %d times: %s" % (f, t.count(old), old.strip().splitlines()[0][:60]))
            rc = 1
    if rc:
        return rc
    for f, t in texts.items():
        p = os.path.join(a.root, f)
        if open(p, encoding="utf-8").read() != t:
            open(p, "w", encoding="utf-8").write(t)
    if not a.no_logos:
        r = subprocess.run([sys.executable, "-I", "tools/core_logos/build.py"], cwd=a.root).returncode
        if r:
            print("register: note: core_logos/build.py is red on 'diag' (no logo) upstream; the contact sheet was not regenerated, which is upstream's state")
    return rc


if __name__ == "__main__":
    sys.exit(main())
