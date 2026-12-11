// The Macintosh SE core's register block and DDR2 window (rtl/se_regs.v of the work repo, cores/macse/rtl/trx/se_regs.v in the TRX tree; S8).
// Byte registers at the core window (page 0). tests/coreapp/test_desc.cc and tools/check_core_id.py read the gateware's ID; the numbers are se_regs.v's header.
#ifndef COREAPP_MACSE_REGS_H
#define COREAPP_MACSE_REGS_H

#define ME_FEAT         0x00C   // R 0x33: b0 floppy, b1 audio KPIs, b4 frame writer registers, b5 hard disk size in sectors (S9)
#define ME_FEAT_SECT    0x20
#define ME_CTRL         0x0A0   // b0 HOLD (machine in reset; 1 after power-up: the app loads the ROM (and a disk), then writes 0)
#define ME_HOLD         0x01
#define ME_FLOPPY       0x0A4   // b1:0 mode 0 none, 1 = 409,600 byte image, 2 = 819,200 byte image; b2 (S14) the file is writable; EVERY write is a mount event (eject, flush, insert)
#define ME_FLOPPY_WREN  0x04
#define ME_FLOPPY_WP    0x0A7   // S14: b0 = 1: the disk is write protected whatever the file says (the "Floppy write protect" setting; live, no mount event)
#define ME_FLOPPY_NONE  0
#define ME_FLOPPY_400K  1
#define ME_FLOPPY_800K  2
#define ME_KEY_CFG      0x0A5   // b0 Caps Lock: every change is one tap (not used by the app yet)
#define ME_TIME         0x0C0   // S15: RW 32 bit: unix seconds (the C64U's clock as if UTC) for the Mac's RTC; written while the core is held, the RTC takes it once (first release after power-up); 0 = none
#define ME_RAM_CFG      0x0C4   // S15: RW b0 = 4 MB (0: 1 MB; the machine reads it only while in reset), b1 = "set clock from the C64U" (app only; the gateware keeps it)
#define ME_RAM_4MB      0x01
#define ME_CLOCK_ON     0x02
#define ME_STATUS       0x0A8   // R b0 hold, b1 running, b2 PAUSED (Freeze), b3 disk inserted, b4 drive motor
#define ME_ST_PAUSED    0x04
#define ME_DBG_OV       0x0A6   // S9c: debug overlay on the picture: 0 off, 1 floppy / memory words (S11c), 3 SCSI hard disk words (PLAN.md S9c)
#define ME_UNUSED_W     0x0A9   // a register that ignores writes: the window engine's "mount" register (the mount mode is ME_FLOPPY, written by macse.mount)
#define ME_DLOG_STATUS  0x1F0   // S14: the floppy's dirty log (the base's window-slot log): R b0 not empty, b1 overflow (W b1 clears); 1F1 head slab (5120 bytes = 10 sectors), 1F2 drive (0 internal, 1 external, S16), 1F3 W pop
#define ME_DLOG_TRACK   0x1F1
#define ME_DLOG_DRIVE   0x1F2
#define ME_DLOG_POP     0x1F3
#define ME_FLOPPY2      0x0F0   // S16: second floppy drive (the IWM's external drive): the same bits as ME_FLOPPY; EVERY write is a mount event of drive 2
#define ME_STATUS2      0x0F1   // S16: R b0 disk inserted in drive 2, b1 its motor
#define ME_FD2_STAT     0x0F4   // S16: R 32 bit {ejects[15:0], inserts[15:0]} of drive 2
#define ME_FRAMES       0x0AA   // 16 bit little endian
#define ME_FB_LATEST    0x0AC   // b7 valid, b1:0 buffer
#define ME_FRAME_SEQ    0x0AF
#define ME_FB_OVERRUNS  0x0B0   // 16 bit
#define ME_BAD_LINES    0x0B2   // 16 bit
#define ME_STAT_SEL     0x0B8
#define ME_STAT_VAL     0x0BC   // 32 bit little endian
#define ME_DISK_N       0x0E0   // R 32 bit: 16-bit words the machine read from the disk region since the last mount / hold (se_mem monitor, S11a)
#define ME_DISK_X       0x0E4   // R 16 bit: XOR of those words
#define ME_DISK_SUM     0x0E8   // R 32 bit: their sum
#define ME_FD_STAT      0x0EC   // R 32 bit: {drive ejects[15:0], inserts[15:0]} (se_fdd)
#define ME_FB_BASE      0x0D0   // 32 bit
#define ME_FB_STRIDE    0x0D4
// S9 SCSI hard disk (ID 6), the base's sector-media engine (coreapp/src/sectors.h): the Amiga/ZX Next register layout
#define ME_HD_MOUNT     0x180   // RW b0 present (every write = mount event); 184..187 the size in 512-byte sectors (W), written first by the engine; S16: unit 1 (SCSI ID 5) = 188 / 18C (step 8)
#define ME_MBOX_STATUS  0x1A0   // R b0 pending, b1 write, b2 unit (S16: 0 = ID 6, 1 = ID 5), b7:4 tag of the request (DONE must carry it)
#define ME_MBOX_LBA     0x1A4   // R 32 bit
#define ME_MBOX_DONE    0x1A8   // W the answer (the staging sector holds / has given the data)
#define ME_DR_STATUS    0x1B0   // S9e R b0 a drain batch is waiting, b1 its unit (S16), b7:4 its tag (DR_DONE must carry it). The write-behind ring is drained in runs, not through the mailbox
#define ME_DR_LBA       0x1B4   // R 32 bit: first LBA of the run
#define ME_DR_SLOT      0x1B8   // R first ring slot of the run (slots and LBAs are consecutive; the run never crosses the end of the ring)
#define ME_DR_RUN       0x1B9   // R sectors in the run, 1..ME_DR_RUN_MAX
#define ME_DR_DONE      0x1BC   // W {tag, 4'b0}: the run is in the file, the core frees the slots
#define ME_DR_RUN_MAX   64
#define ME_HD_STAT      0x1D4   // R 32 bit {writes[15:0], reads[15:0]} the machine has requested since power-up
#define ME_HD_RING      0x1D8   // R 32 bit {max[31:16], count[15:0]}: sectors in the write-behind ring that are not in the file yet (S9d); 0 = all written
// S17: the Mac's PRAM (the 20 bytes of the RTC, rtc.v patched by scripts/macse_patch.py)
#define ME_PRAM         0x200   // R the live PRAM bytes 0..19 (0x200..0x213); W the staging bytes
#define ME_PRAM_LOAD    0x220   // W b0 = 1: the staging bytes become the RTC's PRAM (also while the core is held)
#define ME_PRAM_CNT     0x224   // R 8 bit: count of the Mac's PRAM data writes (wraps): a change = the PRAM was written, save it
#define ME_PRAM_BYTES   20
#define ME_MOUSE_DX     0x1C0
#define ME_MOUSE_DY     0x1C1   // this write sends the pair
#define ME_MOUSE_BTN    0x1C2
#define ME_MOUSE_SPEED  0x1C4   // S14: RW b2:0 the host counts are multiplied by 1..4 (gateware default 3, the "Mouse speed" setting)

// the DDR2 window: offsets from 0x01000000 (macse_core.v header: se_mem RAM_BASE, DISK_BASE, ROM_BASE; se_pixw defaults)
#define ME_W_RAM        0x000000u   // RAM 4 MB (se_mem RAM_BASE word 0x0800000)
#define ME_W_DISK       0x400000u   // disk staging 4 MB (DISK_BASE word 0x0A00000)
#define ME_W_DF0        0x500000u   // the .dsk goes to DISK_BASE + 1 MB, file order; S16: drive 2 = slot 1 = DISK_BASE + 2 MB (the machine's DSK_EXT_BYTE_OFF), window offset 0x600000, inside the 4 MB disk region
#define ME_DF_STRIDE    0x100000u
#define ME_W_ROM        0x880000u   // ROM_BASE (word 0x0C00000 = byte 0x1800000) + 0x80000: the 256 KB SE ROM, file order
#define ME_W_FB         0xC00000u   // four buffers 0x80000 apart (FB_BASE 0x01C00000, FB_STRIDE 0x00080000)
#define ME_FB_STRIDE_BYTES 0x80000u
#define ME_W_RING       0xA80000u   // S9d: the write-behind ring, 256 slots of 512 bytes (se_hdd RING_W, word 0x0D40000)
#define ME_W_STAGE      0xA00000u   // the hard disk's staging sector, 512 bytes (se_hdd STAGE_W, word 0x0D00000)
#define ME_ROM_BYTES    262144u
#define ME_DSK400_BYTES 409600u
#define ME_DSK800_BYTES 819200u

#endif
