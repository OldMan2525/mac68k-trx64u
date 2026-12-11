# Credits

This repository contains only the TRX64U glue for the Macintosh SE core. The
upstream sources are not vendored here; the build scripts fetch them at pinned commits.

## Upstream projects
- **MacPlus_MiSTer** (MiSTer-devel), pin `47c7ecf138be071855b3a76a9279c7e80e89a0aa`: the Mac Plus/SE machine
  (VIA, SCC, IWM, NCR5380, ADB, RTC, video). A port of the MiST "Plus Too" core, itself from the
  **Plus Too** project by BigMessOWires (bigmessowires.com). Licence: GPL v2 or later.
- **fx68k** (Jorge Cwik): cycle-exact MC68000. Has its own LICENSE upstream.
- **lbmactwo_MiSTer** by danifunker (pin `938df7bc91bf838133e4f8342248035954ada128`): only `rtl/via6522.sv`
  is used, unchanged, by the simulations and by the default build. Its header names Gideon Zweijtzer as author
  (with thanks to gyurco) and states "GPL 3.0". Set `SE_VIA_VHDL=1` to use MacPlus_MiSTer's own VHDL VIA instead.
- **MacIIvi_MiSTer** by danifunker (GPL-2.0 LICENSE): the earlier SE/30 attempt used its TG68K CPU; nothing from it
  is used in the Mac SE core.
- **TRX64U-MultiCore** (Alex / Jondalar): the host the core runs on.

## This repository
- TRX64U glue, DDR2 memory adapter, pixel writer, keys/mouse/audio/floppy/HDD bridges, core app and
  scripts: OldMan2525, with Claude (Anthropic) as coding assistant.

## Licence
GPL-3.0. MacPlus_MiSTer's source headers (e.g. `MacPlus.sv`, (C) 2017-2019 Sorgelig) allow "version 2 of the
License, or (at your option) any later version", and the default build includes Gideon Zweijtzer's VIA, which is
GPL 3.0, so the combined core is distributed under GPL-3.0. The text in `LICENSE` is GPL-3.0.
