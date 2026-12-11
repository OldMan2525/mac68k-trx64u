#!/usr/bin/env python3
"""S8: the Mac SE core's own copy of the host files (cores/macse/mono/host) out of the Amiga 1200's copy, with the three edits that bring in
the Mac SE base clock. Every edit must match exactly once, else this stops (the host copy changed: follow it by hand).
    python3 -I tools/mk_host_se.py <TRX tree root>
Idempotent: the destination is rebuilt from the Amiga's copy every time. The edits to top.v:
  1. mmcm_ddr: CLKOUT3_DIVIDE(29) (VCO 1000 MHz -> 34.483 MHz) and CLKOUT3 -> se_mmcm (unbuffered: st_core.v puts BUFG and BUFGCEs on it)
  2. the wire se_mmcm
  3. the layer2 instance gets .se_base_raw(se_mmcm)"""
import os, shutil, sys
root = sys.argv[1]
src = os.path.join(root, "cores/amiga1200/mono/host")
dst = os.path.join(root, "cores/macse/mono/host")
if not os.path.isdir(src):
    sys.exit("mk_host: %s missing" % src)
if os.path.isdir(dst):
    shutil.rmtree(dst)
shutil.copytree(src, dst)
p = os.path.join(dst, "top.v")
s = open(p).read()

def sub1(a, b):
    global s
    n = s.count(a)
    if n != 1:
        sys.exit("mk_host: top.v: expected exactly one match, found %d: %r" % (n, a[:80]))
    s = s.replace(a, b)

sub1("        .CLKOUT2_DIVIDE(10)                                               // 100 MHz\n",
     "        .CLKOUT2_DIVIDE(10),                                              // 100 MHz\n"
     "        .CLKOUT3_DIVIDE(29)                                               // 34.483 MHz: the Mac SE's base clock (S8, PLAN S5 option a)\n")
sub1(".CLKOUT1(clk200_mmcm), .CLKOUT1B(), .CLKOUT2(cpu_mmcm), .CLKOUT2B(), .CLKOUT3(),",
     ".CLKOUT1(clk200_mmcm), .CLKOUT1B(), .CLKOUT2(cpu_mmcm), .CLKOUT2B(), .CLKOUT3(se_mmcm),")
sub1("    wire fb3, clk200_mmcm, clk200, clk200_locked, mclk_mmcm, mclk, cpu_mmcm, cpu_clk;\n",
     "    wire fb3, clk200_mmcm, clk200, clk200_locked, mclk_mmcm, mclk, cpu_mmcm, cpu_clk;\n"
     "    wire se_mmcm;                                                      // the Mac SE base clock (unbuffered, goes to layer2 as se_base_raw)\n")
sub1("    layer2 l2 (   // parameters: layer2.v carries top.v's values (an out-of-context partition takes none)\n",
     "    layer2 l2 (   // parameters: layer2.v carries top.v's values (an out-of-context partition takes none)\n"
     "        .se_base_raw(se_mmcm),\n")
open(p, "w").write(s)
f = os.path.join(dst, "FROM")
t = open(f).read()
t += ("\nS8 (Mac SE core, 2026-11-23): this directory is the Amiga 1200's copy (cores/amiga1200/mono/host) made by tools/mk_host_se.py of the mac68k work repo,\n"
      "with three edits in top.v: mmcm_ddr CLKOUT3 = 34.483 MHz (CLKOUT3_DIVIDE 29, wire se_mmcm) and .se_base_raw(se_mmcm) on the layer2 instance.\n"
      "Nothing else differs from cores/amiga1200/mono/host.\n")
open(f, "w").write(t)
print("mk_host: %s written (3 edits in top.v)" % dst)
