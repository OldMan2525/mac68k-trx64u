# Development notes (Mac SE core)

## Design
- **Core:** core id `macse`, a large (flat) core on the XC7A50T and the XC7A100T, `experimental = true`.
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
- `app/`: the core's own SDK app (`lib/macse.cc`, `macse_regs.h`, `macse_hdtpl.h`, desc.toml, gateware.toml, tests).
- `scripts/`: one script per development step. They assume this repo checked out as `~/mac-plan`,
  the TRX tree as `~/trx-macse-040` (tag v0.4.0, branch `macse-0.4.0`), MacPlus_MiSTer as `~/MacPlus` and lbmactwo_MiSTer as `~/lbmactwo`.
- `sim/`: Verilator/iverilog benches. `tools/`: generators and helpers.

## Build (TRX64U-MultiCore v0.4.0, SDK 0.10.0)
```
bash scripts/v0400.sh tree      # clones MultiCore v0.4.0 into ~/trx-macse-040, MacPlus_MiSTer and lbmactwo_MiSTer at the pins; vendors and registers the core, commits
bash scripts/v0400.sh test      # optional: register map check, descriptor checks and app tests
bash scripts/v0400.sh app       # links the app from SDK 0.10.0
bash scripts/v0400.sh build     # the XC7A100T bitstream (Vivado 2024.1 in the image vivado-env:2024.1); the XC7A50T's comes out of the released v0.3.10 file, its gateware is unchanged
bash scripts/v0400.sh pack      # writes ~/trx64-artifacts/macse-<commit>.cor and macse_100T-<commit>.cor
```
The script clones over SSH; set `UP`, `MPUP` and `LBMUP` to other URLs or local paths of MultiCore, MacPlus_MiSTer and lbmactwo_MiSTer if needed.
The host copy (`cores/macse/mono/host`, made by `tools/gen_mono.py`) is the Amiga 1200's of tag v0.3.7 with the Mac's base clock and the core boot ROM
(so "Core program = Flash" starts the core); `rtl/se_raster.v` is the idle raster the A/V port locks to
(501x263 at 60 Hz, 504x312 at 50 Hz, register VMODE 0x0C8). v0.3.10: build macse-afcdf520, WNS +0.176 ns, board test passed.

## Facts
- About 12,000 LUT and 25 BRAM tiles; timing margin is small (v0.3.10: +0.176 ns).
- The vendored sources come from MacPlus_MiSTer (GPL v2 or later) and Gideon Zweijtzer's VIA (GPL 3.0), so the
  built core is GPL-3.0.
- Never commit any of: ROMs, firmware, disk images, PRAM files, sim frames or build output.
