#!/usr/bin/env python3
"""The Mac SE core's own copy of the host files (cores/macse/mono/host) for TRX64U-MultiCore v0.3.5, out of the Amiga 1200's copy
(cores/amiga1200/mono/host), plus mono/avid_pins.xdc. Every edit must match exactly once, else this stops (the copy changed: follow it by hand).

    python3 -I tools/gen_mono.py <TRX tree root> [--check]

Why the Amiga 1200's copy (and not host/ like CP/M, or the PET's): the SE's picture is a RGB565 frame buffer in DDR2 shown through the host's pixel layer
(format 1), the same path as the A1200 / Atari ST; this copy has the T316 fetch margin in pix_layer.v (a 1280 x 1024 HDMI line request pauses an A/V line)
and the A/V port counts the raster's lines itself (av_hs / av_vs of layer 2 = layer2_extra of mono/core.toml, so no av_v60 port is needed).
Edits (cores/macse/mono/host):
  1. top.v: mmcm_ddr CLKOUT3_DIVIDE(29) (VCO 1000 MHz -> 34.483 MHz) and CLKOUT3 -> se_mmcm (unbuffered: macse_core puts BUFG and BUFGCEs on it)
  2. top.v: the wire se_mmcm, and .se_base_raw(se_mmcm) on the layer2 instance
  3. bootrom_pkg.vhd is host/bootrom_core_pkg.vhd (T320, MultiCore #392: the core's boot ROM; the A1200 copy has the host's boot ROM, which takes the fast-start
     marker FTST for a failed fast start and hangs 'Core program = Flash')
Checked in the v0.3.5 A1200 copy and left as it is: pins.xdc already configures the flash x1 / CONFIGRATE 16 (as every large core), top.v has no TRNG."""
import filecmp, os, shutil, sys, tempfile

SRC_COMMIT = "c3435dcf6cf15335e6434227eddf563c140d312a"   # tag v0.3.5
BOOT_BLOB = "886c4cff07"


def sub1(s, a, b, what):
    n = s.count(a)
    if n != 1:
        sys.exit("gen_mono: %s: expected exactly one match, found %d: %r" % (what, n, a[:80]))
    return s.replace(a, b)


def build(root, out):
    src = os.path.join(root, "cores/amiga1200/mono/host")
    if not os.path.isdir(src):
        sys.exit("gen_mono: %s missing" % src)
    dst = os.path.join(out, "mono/host")
    shutil.copytree(src, dst)
    shutil.copy(os.path.join(root, "cores/amiga1200/mono/avid_pins.xdc"), os.path.join(out, "mono/avid_pins.xdc"))
    shutil.copy(os.path.join(root, "host/bootrom_core_pkg.vhd"), os.path.join(dst, "bootrom_pkg.vhd"))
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
    note = ("\nMac SE core (cores/macse), 2026-12-19: this directory is the Amiga 1200's copy of TRX64U-MultiCore v0.3.5 (%s), made by tools/gen_mono.py of OldMan2525/mac68k-trx64u-dev,\n"
          "with these edits: top.v: mmcm_ddr CLKOUT3 = 34.483 MHz (CLKOUT3_DIVIDE 29, wire se_mmcm) and .se_base_raw(se_mmcm) on the layer2 instance;\n"
          "bootrom_pkg.vhd = host/bootrom_core_pkg.vhd (blob %s, T320 / #392: the core's boot ROM, Core program = Flash starts).\n"
          "The A1200's pins.xdc already has the flash x1 / CONFIGRATE 16 setting and its top.v no TRNG. Nothing else differs from cores/amiga1200/mono/host.\n" % (SRC_COMMIT, BOOT_BLOB))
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
