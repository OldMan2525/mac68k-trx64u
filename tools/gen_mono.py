#!/usr/bin/env python3
"""The Mac SE core's own copy of the host files (cores/macse/mono/host) for TRX64U-MultiCore v0.3.8, out of the Amiga 1200's copy
(cores/amiga1200/mono/host), plus mono/avid_pins.xdc. Every edit must match exactly once, else this stops (the copy changed: follow it by hand).

    python3 -I tools/gen_mono.py <TRX tree root> [--check]

v0.3.8 has no Amiga cores in its tree any more (they moved to trx64-mc/amiga): the copy, its avid_pins.xdc and layer2_amiga.v (tools/mk_layer2_se.py)
are taken out of the git objects of the tag v0.3.7, their object ids checked. The checkout must have that tag (scripts/v038.sh tree fetches it).
These files are the same in v0.3.5 (the Mac SE's release 0.3.5) and v0.3.7.

Why the Amiga 1200's copy (and not host/ like CP/M, or the PET's): the SE's picture is a RGB565 frame buffer in DDR2 shown through the host's pixel layer
(format 1), the same path as the A1200 / Atari ST; this copy has the T316 fetch margin in pix_layer.v (a 1280 x 1024 HDMI line request pauses an A/V line)
and the A/V port counts the raster's lines itself (av_hs / av_vs of layer 2, so no av_v60 port is needed).
Edits (cores/macse/mono/host):
  1. top.v: mmcm_ddr CLKOUT3_DIVIDE(29) (VCO 1000 MHz -> 34.483 MHz) and CLKOUT3 -> se_mmcm (unbuffered: macse_core puts BUFG and BUFGCEs on it)
  2. top.v: the wire se_mmcm, and .se_base_raw(se_mmcm) on the layer2 instance
  3. bootrom_pkg.vhd is host/bootrom_core_pkg.vhd of the checkout (T320, MultiCore #392: the core's boot ROM; the A1200 copy has the host's boot ROM, which takes the
     fast-start marker FTST for a failed fast start and hangs 'Core program = Flash')
  4. overlay.v: the two font paths name this folder (cores/amiga is not in v0.3.8: the menu would have no letters, and Vivado only warns)
Checked in the A1200 copy and left as it is: pins.xdc already configures the flash x1 / CONFIGRATE 16 (as every large core), top.v has no TRNG."""
import filecmp, hashlib, io, os, shutil, subprocess, sys, tarfile, tempfile

TAG = "v0.3.7"
SRC = {"cores/amiga1200/mono/host": "dce738be677e99ac25175f6a7c4017d606f66166",           # git object ids in the tag
       "cores/amiga1200/mono/avid_pins.xdc": "4182b2c0bd1f6a8c25a209095ccd993c8abffa4d"}
BOOT_BLOB = "886c4cff075681ba3df1a55db1cf78de51772815"


def sub1(s, a, b, what):
    n = s.count(a)
    if n != 1:
        sys.exit("gen_mono: %s: expected exactly one match, found %d: %r" % (what, n, a[:80]))
    return s.replace(a, b)


def git(root, *a):
    r = subprocess.run(["git", "-C", root] + list(a), capture_output=True)
    if r.returncode:
        sys.exit("gen_mono: git %s: %s (does the checkout have the tag %s?)" % (" ".join(a)[:80], r.stderr.decode().strip()[:200], TAG))
    return r.stdout


def build(root, out):
    for path, want in SRC.items():
        got = git(root, "rev-parse", "%s:%s" % (TAG, path)).decode().strip()
        if got != want:
            sys.exit("gen_mono: %s:%s is %s, not %s" % (TAG, path, got, want))
    dst = os.path.join(out, "mono/host")
    with tempfile.TemporaryDirectory() as t:
        tarfile.open(fileobj=io.BytesIO(git(root, "archive", TAG, *SRC))).extractall(t)
        shutil.copytree(os.path.join(t, "cores/amiga1200/mono/host"), dst)
        shutil.copy(os.path.join(t, "cores/amiga1200/mono/avid_pins.xdc"), os.path.join(out, "mono/avid_pins.xdc"))
    rom = open(os.path.join(root, "host/bootrom_core_pkg.vhd"), "rb").read()
    blob = hashlib.sha1(b"blob %d\0" % len(rom) + rom).hexdigest()
    if blob != BOOT_BLOB:
        sys.exit("gen_mono: host/bootrom_core_pkg.vhd is blob %s, not the core boot ROM %s" % (blob, BOOT_BLOB))
    open(os.path.join(dst, "bootrom_pkg.vhd"), "wb").write(rom)
    p = os.path.join(dst, "overlay.v")
    s = open(p).read()
    for font in ("ovl_font8.mem", "ovl_font12.mem"):
        s = sub1(s, '"../cores/amiga/mono/host/mem/%s"' % font, '"../cores/macse/mono/host/mem/%s"' % font, "overlay.v font path")
    if "cores/amiga" in s:
        sys.exit("gen_mono: overlay.v still names cores/amiga")
    open(p, "w").write(s)
    p = os.path.join(dst, "top.v")
    s = open(p).read()
    s = sub1(s, "        .CLKOUT2_DIVIDE(10)                                               // 100 MHz\n",
             "        .CLKOUT2_DIVIDE(10),                                              // 100 MHz\n"
             "        .CLKOUT3_DIVIDE(29)                                               // 34.483 MHz: the Mac SE's base clock (S8, PLAN S5 option a)\n", "top.v CLKOUT3_DIVIDE")
    s = sub1(s, ".CLKOUT1(clk200_mmcm), .CLKOUT1B(), .CLKOUT2(cpu_mmcm), .CLKOUT2B(), .CLKOUT3(),",
             ".CLKOUT1(clk200_mmcm), .CLKOUT1B(), .CLKOUT2(cpu_mmcm), .CLKOUT2B(), .CLKOUT3(se_mmcm),", "top.v CLKOUT3")
    s = sub1(s, "    wire fb3, clk200_mmcm, clk200, clk200_locked, mclk_mmcm, mclk, cpu_mmcm, cpu_clk;\n",
             "    wire fb3, clk200_mmcm, clk200, clk200_locked, mclk_mmcm, mclk, cpu_mmcm, cpu_clk;\n"
             "    wire se_mmcm;                                                      // the Mac SE base clock (unbuffered, goes to layer2 as se_base_raw)\n", "top.v se_mmcm wire")
    s = sub1(s, "    layer2 l2 (   // parameters: layer2.v carries top.v's values (an out-of-context partition takes none)\n",
             "    layer2 l2 (   // parameters: layer2.v carries top.v's values (an out-of-context partition takes none)\n"
             "        .se_base_raw(se_mmcm),\n", "top.v layer2 instance")
    open(p, "w").write(s)
    f = os.path.join(dst, "FROM")
    t = open(f).read()
    note = ("\nMac SE core (cores/macse), 2026-12-26: this directory is the Amiga 1200's copy of TRX64U-MultiCore %s (tree %s), made by tools/gen_mono.py of OldMan2525/mac68k-trx64u-dev,\n"
            "with these edits: top.v: mmcm_ddr CLKOUT3 = 34.483 MHz (CLKOUT3_DIVIDE 29, wire se_mmcm) and .se_base_raw(se_mmcm) on the layer2 instance;\n"
            "overlay.v: the two font paths name this folder (v0.3.8 has no cores/amiga);\n"
            "bootrom_pkg.vhd = host/bootrom_core_pkg.vhd (blob %s, T320 / #392: the core's boot ROM, Core program = Flash starts).\n"
            "The A1200's pins.xdc already has the flash x1 / CONFIGRATE 16 setting and its top.v no TRNG. Nothing else differs from cores/amiga1200/mono/host.\n" % (TAG, SRC["cores/amiga1200/mono/host"], BOOT_BLOB))
    k = t.index("\nFiles:\n")                       # tools/check_large_copies.py: the file list is the last part of FROM
    t = t[:k] + note + t[k:]
    open(f, "w").write(t)


def listing(d):
    return sorted(os.path.relpath(os.path.join(r, f), d) for r, _, fs in os.walk(d) for f in fs)


def main():
    a = [x for x in sys.argv[1:] if not x.startswith("--")]
    root = a[0]
    if os.path.isdir(os.path.join(root, "host")) is False:
        sys.exit("gen_mono: %s is not a TRX tree" % root)
    if "--check" in sys.argv:
        tmp = tempfile.mkdtemp()
        try:
            build(root, tmp)
            cur = os.path.join(root, "cores/macse")
            same = True
            for rel in listing(tmp):
                q = os.path.join(cur, rel)
                if not os.path.isfile(q) or not filecmp.cmp(os.path.join(tmp, rel), q, shallow=False):
                    print("differs: " + rel)
                    same = False
            have = [r for r in listing(os.path.join(cur, "mono/host"))]
            want = [os.path.relpath(r, "mono/host") for r in listing(tmp) if r.startswith("mono/host/")]
            if sorted(have) != sorted(want):
                print("differs: the host folder's file list")
                same = False
            print("gen_mono --check: " + ("identical" if same else "differs"))
            sys.exit(0 if same else 1)
        finally:
            shutil.rmtree(tmp, ignore_errors=True)
    out = os.path.join(root, "cores/macse")
    shutil.rmtree(os.path.join(out, "mono/host"), ignore_errors=True)
    os.makedirs(out, exist_ok=True)
    build(root, out)
    print("gen_mono: %s/mono/host and mono/avid_pins.xdc written" % out)


main()
