#!/usr/bin/env python3
"""Applies the registration of the Macintosh SE core to a TRX64U-MultiCore v0.4.0 checkout (tag v0.4.0, bc311c3b).

  python3 cores/macse/tools/register.py [--root <checkout>]

  tools/check_core_id.py   the pair se_regs.v / macse.cc: the identity the core answers must be the one the app names
  host/layers.txt          every tracked file of cores/ is in exactly one section (ci/layers_check.sh); a large core is in ignore:
MultiCore since v0.3.10 keeps the released cores in repositories of their own, so the 0.3.5 edits of tools/release_notes_mc.py, tests/rtl_check/test_rtl_check.py and
tools/core_logos/build.py have no place there any more; the register map check itself is scripts/s10.sh test (tools/rtl_check.py on this core).

Each edit is matched exactly once; an edit whose new text is already there is skipped, so a second run changes nothing.
A text that is found zero or several times stops the run with a non-zero status and nothing is written."""
import argparse, os, sys

# (file, old, new): `new` contains `old`
EDITS = [
    ("tools/check_core_id.py",
     'PAIRS = (("cores/diag/rtl/diag_regs.v", "cores/diag/app/lib/portdiag.cc"),',
     'PAIRS = (("cores/diag/rtl/diag_regs.v", "cores/diag/app/lib/portdiag.cc"),\n         ("cores/macse/rtl/trx/se_regs.v", "cores/macse/app/lib/macse.cc"),'),
    ("host/layers.txt", "\ncores/diag\n", "\ncores/diag\ncores/macse\n"),
]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--root", default=os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "..")))
    a = ap.parse_args()
    if not os.path.isfile(os.path.join(a.root, "release", "external_cores.txt")):
        sys.exit("register: %s is no MultiCore 0.4.0 tree (release/external_cores.txt missing)" % a.root)
    texts, rc = {}, 0
    for f, old, new in EDITS:
        t = texts.get(f) or open(os.path.join(a.root, f), encoding="utf-8").read()
        if t.count(new) == 1:
            print("register: %s: already there" % f)
        elif t.count(old) == 1 and new not in t:
            t = t.replace(old, new)
            print("register: %s: edited" % f)
        else:
            print("register: %s: FAIL, the old text occurs %d times" % (f, t.count(old)))
            rc = 1
        texts[f] = t
    if rc:
        return rc
    for f, t in texts.items():
        p = os.path.join(a.root, f)
        if open(p, encoding="utf-8").read() != t:
            open(p, "w", encoding="utf-8").write(t)
    return 0


if __name__ == "__main__":
    sys.exit(main())
