#!/usr/bin/env python3
# S10: ONE idempotent registration of the Macintosh SE core's application in a TRX64U-MultiCore tree (release 0.2.0 way, docs/dev/core-app-guide.md
# "Registering the core: the checklist"; modelled on atarist-trx64u scripts/s10_register.py). Every edit is matched exactly once (FATAL: otherwise, nothing
# is written) and skipped when its marker is already there. Usage: s10_register.py <trx-tree> [<work-repo>]
# Copies coreapp/macse.cc + macse_regs.h of the work repo into coreapp/cores/; registers in cores.h, table.cc, the app Makefile, both BLUEPRINT_CORES
# lists, check_core_id.py, tests/coreapp (cores.txt, run.sh, test_desc.cc), romreq_table.inc, LICENSING/PROVENANCE/CORES, docs/manual/12-roms.md and
# tools/release_notes_mc.py. NOT touched: tools/d24_ledger.txt (Alex), the logo.
import os, re, sys

root = os.path.abspath(sys.argv[1]) if len(sys.argv) > 1 else None
work = os.path.abspath(sys.argv[2]) if len(sys.argv) > 2 else os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
if not root or not os.path.isdir(os.path.join(root, "coreapp", "src")):
    print("FATAL: %s is not a TRX64U-MultiCore tree (no coreapp/src)" % root)
    sys.exit(1)
changed, pending, pending_bin = [], {}, {}


def fatal(msg):
    print("FATAL: " + msg)
    sys.exit(1)


def rd(rel):
    if rel in pending:
        return pending[rel]
    p = os.path.join(root, rel)
    if not os.path.isfile(p):
        fatal("%s: missing" % rel)
    with open(p, encoding="utf-8") as f:
        return f.read()


def wr(rel, text):
    pending[rel] = text
    changed.append(rel)


def rw(rel, old, new, marker):
    t = rd(rel)
    if marker in t:
        return
    n = t.count(old)
    if n != 1:
        fatal("%s: anchor found %d times (want 1): %r" % (rel, n, old[:90]))
    wr(rel, t.replace(old, new))


def before(rel, anchor, new, marker):
    """Insert `new` in front of the (unique) `anchor`."""
    rw(rel, anchor, new + anchor, marker)


def copy(src_rel, dst_rel):
    s, d = os.path.join(work, src_rel), os.path.join(root, dst_rel)
    if not os.path.isfile(s):
        fatal("work repo file missing: %s" % s)
    data = open(s, "rb").read()
    if os.path.isfile(d) and open(d, "rb").read() == data:
        return
    pending_bin[dst_rel] = data
    changed.append(dst_rel)


# ---- 1. the files of the core ---------------------------------------------------------------------------------------------------------------
copy("coreapp/macse.cc", "coreapp/cores/macse.cc")
copy("coreapp/macse_regs.h", "coreapp/cores/macse_regs.h")
copy("coreapp/macse_hdtpl.h", "coreapp/cores/macse_hdtpl.h")      # S16

# ---- 2. table, build, identity check --------------------------------------------------------------------------------------------------------
rw("coreapp/cores/cores.h", "extern const CoreDesc amiga1200_desc;\n", "extern const CoreDesc amiga1200_desc;\nextern const CoreDesc macse_desc;\n", "macse_desc")
rw("coreapp/src/table.cc", "    &amiga1200_desc,\n", "    &amiga1200_desc,\n    &macse_desc,\n", "&macse_desc")
rw("host-app/target/u64ii/riscv/coreapp/Makefile", "\n\t\t\tamiga.cc \\\n", "\n\t\t\tamiga.cc \\\n\t\t\tmacse.cc \\\n", "macse.cc")
rw("tools/build_coreapp.sh", "c64scpu amiga diag}", "c64scpu amiga macse diag}", "amiga macse")
rw("ci/trxapps.sh", "pet amiga ddt_", "pet amiga macse ddt_", "amiga macse")
rw("tools/check_core_id.py",
   '         ("cores/neogeo/trx/neo_regs.v", "coreapp/cores/neogeo.cc"),\n',
   '         ("cores/neogeo/trx/neo_regs.v", "coreapp/cores/neogeo.cc"),\n'
   '         ("cores/macse/rtl/trx/se_regs.v", "coreapp/cores/macse.cc"),\n',
   "se_regs.v")
rw("tools/check_core_id.py",
   "    if not m:                                           # c128_regs.v: the four bytes are written one by one, `12'h000: q <= \"C\";`\n",
   "    if not m:                                           # se_regs.v (Macintosh SE): the first word of the page is the four characters, byte 3 first, `10'h000: wq <= {\"E\", \"S\", \"C\", \"M\"};`\n"
   "        w = re.search(r\"10'h000:\\s*wq\\s*<=\\s*\\{\\s*\\\"(.)\\\"\\s*,\\s*\\\"(.)\\\"\\s*,\\s*\\\"(.)\\\"\\s*,\\s*\\\"(.)\\\"\\s*\\}\", text)\n"
   "        if w:\n"
   "            return \"\".join(reversed(w.groups()))\n"
   "    if not m:                                           # c128_regs.v: the four bytes are written one by one, `12'h000: q <= \"C\";`\n",
   "se_regs.v (Macintosh SE)")
rw("tools/check_core_id.py",
   '        print("check_core_id selftest: ok (a swapped id is refused)")',
   '        sw = \'10\\\'h000: wq <= {"%s", "%s", "%s", "%s"};\'\n'
   '        sbad = compare(sw % ("M", "C", "S", "E"), "{ \'M\', \'C\', \'S\', \'E\' },")[0]\n'
   '        sgood = compare(sw % ("E", "S", "C", "M"), "{ \'M\', \'C\', \'S\', \'E\' },")[0]\n'
   '        if sbad or not sgood:\n'
   '            print("check_core_id selftest: FAILED on the concatenation form (swapped accepted %s, right refused %s)" % (sbad, not sgood))\n'
   '            return 1\n'
   '        print("check_core_id selftest: ok (a swapped id is refused)")',
   "concatenation form")

# ---- 3. the tests ---------------------------------------------------------------------------------------------------------------------------
rw("tests/coreapp/cores.txt", "amiga: amiga.cc amiga_keys.h amiga_regs.h\n", "amiga: amiga.cc amiga_keys.h amiga_regs.h\nmacse: macse.cc macse_regs.h macse_hdtpl.h\n", "macse:")

# units that link the whole table: macse.cc after table.cc (uicover, keywalk, cut), after vc20.cc where desc_check.cc is listed (desc, DESCS, DESCL)
rs = rd("tests/coreapp/run.sh").split("\n")
out, n_t, n_d = [], 0, 0
for line in rs:
    tok = line.replace('"', " ").replace("=", " = ").split()
    if "macse.cc" in tok or line.lstrip().startswith("#") or "amiga.cc" not in tok:
        out.append(line)
        continue
    if "table.cc" in tok:
        line = re.sub(r"(?<=\s)table\.cc(?=\s)", "table.cc macse.cc", line, count=1)
        n_t += 1
    elif "desc_check.cc" in tok and "vc20.cc" in tok:
        line = re.sub(r"(?<=\s)vc20\.cc(?=\s)", "vc20.cc macse.cc", line, count=1)
        n_d += 1
    out.append(line)
if n_t or n_d:
    wr("tests/coreapp/run.sh", "\n".join(out))
    print("run.sh: macse.cc added after table.cc in %d lines and after vc20.cc in %d lines" % (n_t, n_d))
else:
    have = len([1 for l in rd("tests/coreapp/run.sh").split("\n") if "macse.cc" in l.split() and "amiga.cc" in l.split()])
    if have != 6:
        fatal("tests/coreapp/run.sh: %d unit lists name macse.cc, expected 6 (3 after table.cc, 3 after vc20.cc)" % have)

_td = rd("tests/coreapp/test_desc.cc")
if "&macse_desc" not in _td:
    _i = _td.find("core_table[]")
    _j = _td.find("&amiga1200_desc,", _i) if _i >= 0 else -1
    if _j < 0 or _j - _i > 1500:
        fatal("tests/coreapp/test_desc.cc: no `&amiga1200_desc,` in core_table[]")
    _j += len("&amiga1200_desc,")
    wr("tests/coreapp/test_desc.cc", _td[:_j] + " &macse_desc," + _td[_j:])
rw("tests/coreapp/test_desc.cc", '    golden(&amiga1200_desc, "amiga1200");\n', '    golden(&amiga1200_desc, "amiga1200");\n    golden(&macse_desc, "macse");\n', 'golden(&macse_desc')

# the ROM table of the host app: s10.sh `test` compares it with gen_romreq's output (stale = red) and prints the regeneration command
rw("host-app/software/hostapp/romreq_table.inc",
   '    { "Amiga 1200 (AGA, 68020)", "amiga", "Kickstart", ".rom", { 262144, 524288, 0 }, 5, 0 },\n',
   '    { "Amiga 1200 (AGA, 68020)", "amiga", "Kickstart", ".rom", { 262144, 524288, 0 }, 5, 0 },\n'
   '    { "Macintosh SE", "macse", "SE ROM", "MacSE.rom|mac_se.rom|macse.rom|MacSE.bin|se.rom", { 262144, 0, 0 }, 1, 0 },\n',
   '"macse"')

# ---- 4. docs and release notes --------------------------------------------------------------------------------------------------------------
before("LICENSING.md", "| Apple //e (NanoApple2) |",
       "| Macintosh SE (MacPlus_MiSTer) | `cores/macse/rtl` | as the upstream files state it (GPL-3.0 for the repository; fx68k GPL-3.0), see NOTICE | |\n", "Macintosh SE (MacPlus")
rw("PROVENANCE.md", "atari800, c264, cpc, neogeo,", "atari800, c264, cpc, macse, neogeo,", "cpc, macse,")
before("PROVENANCE.md", "| `apple2` (Apple //e) |",
       "| `macse` (Macintosh SE, 68000) | MacPlus_MiSTer machine (Sebastian Gruber / Till Harbaum / Alexey Melnikov and others; pin 47c7ecf), fx68k (Jorge Cwik); glue `macse_core.v`, `se_*.v` ours | https://github.com/MiSTer-devel/MacPlus_MiSTer | as the files state it, see `cores/macse/rtl/NOTICE` (sha256 of every pristine file) |\n",
       "`macse` (Macintosh SE")
before("PROVENANCE.md", "- **`null`**: ours only.",
       "- **`macse`**: vendored MacPlus_MiSTer files unchanged, licences as stated in the files (see NOTICE); no Apple ROM, disk image or firmware.\n", "- **`macse`**")
before("CORES.md", "| Atari 800 XL |",
       "| Macintosh SE | Mac SE, 68000, 4 MB | Picture, mouse, 400K/800K `.dsk` (read only), SCSI hard disk image `.vhd`/`.img`/`.hda` (read and write), needs your own SE ROM | No floppy writes, no sound check yet | experimental (starts, being tested) | in progress |\n", "| Macintosh SE |")
before("docs/manual/12-roms.md", "| Atari 800 XL |",
       "| Macintosh SE | `cores/macse/roms/` | `MacSE.rom` (also `mac_se.rom`, `macse.rom`, `MacSE.bin`, `se.rom`) 262,144 bytes | The SE ROM |\n", "| Macintosh SE |")
before("tools/release_notes_mc.py", '    dict(id="c64scpu", match=("supercpu",)',
       '    dict(id="macse", match=("macintosh se",), title="Macintosh SE", folder="macse",\n'
       '         files="`MacSE.rom` (also `mac_se.rom`, `macse.rom`, `MacSE.bin`, `se.rom`) 262,144 bytes (the SE ROM)", needed="the SE ROM",\n'
       '         sources="coreapp/cores/macse.cc (roms[], names and sizes); coreapp/cores/macse_regs.h"),\n', 'dict(id="macse"')
rw("tools/release_notes_mc.py", '    "amiga": "any name.rom, 256 KB or 512 KB (Kickstart)",\n',
   '    "amiga": "any name.rom, 256 KB or 512 KB (Kickstart)",\n    "macse": "MacSE.rom (262,144 bytes, the SE ROM)",\n', '"macse": "MacSE.rom')
before("tools/release_notes_mc.py", '    "c128": [\n        "Needs **one system ROM image**',
       '    "macse": [\n        "Needs your own **SE ROM** of exactly 262,144 bytes in `cores/macse/roms/`, named `MacSE.rom` (`mac_se.rom`, `macse.rom`, `MacSE.bin` and `se.rom` work too).",\n    ],\n', '    "macse": [\n')
before("tools/release_notes_mc.py", '    "c128": "`.d64` `.g64` on drive 8 (the 1541), `.d81` on the 1581; `.rom` loads',
       '    "macse": "`.dsk` of 409,600 or 819,200 bytes (Mount floppy: read only); `.vhd` `.img` `.hda` SCSI hard disk image, any multiple of 512 bytes (Mount hard disk, read and write, then Reset).",\n', '    "macse": "`.dsk`')

for rel, text in pending.items():
    with open(os.path.join(root, rel), "w", encoding="utf-8", newline="\n") as f:
        f.write(text)
for rel, data in pending_bin.items():
    with open(os.path.join(root, rel), "wb") as f:
        f.write(data)
files = sorted(set(changed))
print("S10 register: %s" % ("%d files changed: %s" % (len(files), " ".join(files)) if files else "nothing to do (already registered)"))
