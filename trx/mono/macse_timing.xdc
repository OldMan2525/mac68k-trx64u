# The Mac SE core's clock (PLAN S8; the Atari ST's recipe, cores/atarist/mono/st_timing.xdc, S9): mmcm_ddr CLKOUT3 (34.483 MHz = 1000 / 29 MHz,
# tools/mk_host_se.py edits the host copy's top.v). The BUFG (ungated base: se_ce, se_mem cache side, se_fdd, se_audio write side, the register
# copies) and the machine's BUFGCE (CE = se_ce.ce: fx68k, addrController/dataController, se_pixw, se_keys, se_mouse) carry this one clock object, so
# Vivado times the machine as the base clock: every machine edge is a base edge, the half-rate enables inside the machine (clk8/clk16, VIA E) are
# multicycle in reality and timed single cycle here (conservative). Same group = no crossing between the base clock and the gated clock is a path.
#
# The base clock meets the host's other clocks (sys_clk, cpu_clk 100 MHz, ui_clk, mclk) only in synchronisers, quasi static registers (keys, mode,
# fb_base / fb_stride, FTW-free) and the async FIFOs inside the modules (se_afifo in se_mem, the line hand-over toggle in se_pixw, the 3-flop
# toggles in se_fdd / se_mouse / se_keys / se_regs): time none of the paths between them. ONE group on purpose: set_clock_groups with a single
# -group makes those clocks asynchronous to all other clocks (listing "all other clocks" with remove_from_collection is not XDC; Vivado drops the
# whole line with [Designutils 20-1307] and times every crossing, the ST's first route: WNS -9.7 ns).
set_clock_groups -name macse_async -asynchronous -group [get_clocks -include_generated_clocks -of_objects [get_pins mmcm_ddr/CLKOUT3]]
