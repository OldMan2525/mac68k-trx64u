# Macintosh SE core for TRX64U-MultiCore

This is a Macintosh SE for the [TRX64U-MultiCore](https://github.com/jondalar/TRX64U-MultiCore) host on the
Commodore 64 Ultimate. It has a 68000 CPU (fx68k), 512x342 1-bpp video, sound, an ADB keyboard and mouse,
two 800K floppy drives and two SCSI hard disks.

It is a large core: the host and the core are one bitstream. The machine logic comes from MacPlus_MiSTer, run as
model SE, and this repo holds the TRX64U glue. See [CREDITS.md](CREDITS.md).

## Status

**Experimental, but in daily use.** Core id `macse`. Release v0.4.0 is built on and for the TRX64U-MultiCore **0.4.0** host
(use v0.3.5 with host 0.3.5). Tested on a C64 Ultimate (XC7A50T) with System 6.0.5 to 6.0.8. The XC7A100T file runs on real hardware too (2026-12-31), the same as the other one.

What works:
- **Basics:** chime, boot to the Finder, full 68000 speed (7.8336 MHz), and 1 MB or 4 MB of RAM.
- **Keyboard and mouse:** C64 keys mapped to the Mac keyboard; mouse speed 1x to 4x.
- **Floppies:** two drives, read and write, swapping disks during installs, and blank 800K disks.
- **Hard disks:** two SCSI disks (IDs 6 and 5) from `.vhd`/`.img`/`.hda` images, install and boot from the hard
  disk, and "New 20/40/80 MB disk from this template".
- **Clock and PRAM:** clock set from the C64U, and PRAM saved to the stick.
- **Video:** Settings → Video system (NTSC 60 Hz, PAL 50 Hz, PAL-60) for HDMI and the analog A/V output; the
  app menu shows complete at 60 Hz on both. "Core program = Flash" starts the core.

Known issues:
- Disk writes have been unreliable at times. Work on copies of your disk images.
- Apple HD SC Setup 2.0.3 does not find the drive. Use the template task instead (below).
- Every alert sound plays the same short beep.
- `/` has no key yet.
- Replacing a floppy from the menu while the Installer is waiting for another disk can cause a system error.

The **debug overlay** (Settings → Debug overlay) prints status words under the picture. If you report a bug, a photo
of the screen with the overlay on helps a lot. Please report bugs in [Issues](../../issues).

## Install

1. Download the file for your FPGA from the [latest release](../../releases/latest): `macse.cor` for the XC7A50T (C64 Ultimate), `macse_100T.cor` for the XC7A100T. The host refuses the other one.
2. Copy it to the cores folder of the host as `macse.cor`.

## Files you must supply

None of these are included or distributed here.

- **Your own Macintosh SE ROM**, exactly 262,144 bytes, in `roms/macse/` as `MacSE.rom`. The names
  `mac_se.rom`, `macse.rom`, `MacSE.bin` and `se.rom` also work. The core checks the checksum: it accepts the SE ROM
  (B2E362A8), but not the SE FDHD ROM (B306E171), which needs SWIM, which this core does not have.
- **Floppy images:** `.dsk`, 800K raw.
- **Hard disk images:** raw `.vhd`/`.img`/`.hda` with an Apple partition map and driver.

## A new hard disk

The Mac only uses a disk that has Apple's driver on it, and that driver can't be shipped here. To make a new disk:

1. In the library, select a working hard-disk image of your own and choose **New 20/40/80 MB disk from this
   template**. This copies the partition map and driver from your image and leaves the volume empty.
2. Mount the new disk and reset. The Mac offers to initialise it.

## PRAM

PRAM is saved next to the settings (`macse.pram`) and restored at start-up. To reset it, use the
**Reset PRAM (zap)** task, or Command-Option-P-R at a cold boot.

## Build

The core is built inside a TRX64U-MultiCore v0.4.0 tree (`cores/macse/`, with its own app), not on its own. See
[docs/DEVELOPMENT.md](docs/DEVELOPMENT.md).

| Core | Host |
|---|---|
| v0.2.1 | 0.2.0 / 0.2.1 (also runs under host app 0.3.0) |
| v0.3.5 | 0.3.5 |
| v0.3.10 | 0.3.10 |
| v0.4.0 | 0.4.0 (first file for the XC7A100T) |

## Licence

GPL-3.0, see [LICENSE](LICENSE). Credits: [CREDITS.md](CREDITS.md).
