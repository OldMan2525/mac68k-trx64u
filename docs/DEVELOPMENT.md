# Development notes (Mac SE core)

## Design
- **Core:** core id `macse`, a large (flat) core on the XC7A50T, `experimental = true`.
- **Base machine:** MacPlus_MiSTer as model SE (pin `47c7ecf`), with the fx68k CPU. From lbmactwo_MiSTer
  (pin `938df7b`) only `rtl/via6522.sv` is used; set `SE_VIA_VHDL=1` to use MacPlus' VHDL VIA instead. Upstream
  files are fetched and patched by the scripts and never committed. `scripts/macse_patch.py` patches with
  pristine sha256 checks.
- **Memory map:** machine RAM (1 or 4 MB), ROM, floppy images and the frame buffers live in DDR2 behind a cache
  plus a whole-machine stall (`rtl/se_mem.v`).
- **Clocks:** an NCO gives the clock enables (`rtl/se_ce.v`, 7.8336 MHz CPU in all video modes).
- **SCSI:** disks are served sector by sector by the core app through a mailbox, with a write-behind ring in DDR2
  (`rtl/se_hdd.v`), for targets 6 and 5.
- **Why the SE, not the SE/30:** the SE/30 (68030) was measured too big for the 50T. Revisit on a 100T board.

## Layout
- `rtl/`: `macse_core.v` (top glue) and `se_*.v`:
  - memory, clock enables, pixel writer, regs;
  - keys, mouse, audio;
  - floppy (`se_fdd`, `se_wlog`, `se_dskgate`), SCSI (`se_hdd`);
  - debug overlay (`se_dbgov`).
- `trx/`: `core_sources.tcl`, `mono/` (core.toml, build scripts, timing).
- `coreapp/`: `macse.cc`, `macse_regs.h`, `macse_hdtpl.h` (the host-side core app).
- `scripts/`: one script per development step. They assume this repo checked out as `~/mac-plan`,
  the TRX tree as `~/TRX64U-MultiCore` (branch `macse-core`) MacPlus_MiSTer as `~/MacPlus` and lbmactwo_MiSTer as `~/lbmactwo`.
- `sim/`: Verilator/iverilog benches. `tools/`: generators and helpers.

## Build
```
bash ~/mac-plan/scripts/s8.sh install     # vendor MacPlus + glue into cores/macse, NOTICE
bash ~/mac-plan/scripts/s10.sh register   # register the core id in the app (TRX 0.2.0 checklist)
bash ~/mac-plan/scripts/s8.sh quick       # out-of-context synth, utilisation
build_core.sh macse                       # full build (Vivado 2024.1, ~30 min), WNS ~ +0.09 ns
```

## Facts
- About 12,000 LUT and 25 BRAM tiles; timing margin is small.
- The vendored sources come from MacPlus_MiSTer (GPL v2 or later) and Gideon Zweijtzer's VIA (GPL 3.0), so the
  built core is GPL-3.0.
- Never commit any of: ROMs, firmware, disk images, PRAM files, sim frames or build output.
