// The Macintosh SE core's register block and DDR2 window (rtl/se_regs.v of the work repo, cores/macse/rtl/trx/se_regs.v in the TRX tree; S8).
// Byte registers at the core window (page 0). tests/coreapp/test_desc.cc and tools/check_core_id.py read the gateware's ID; the numbers are se_regs.v's header.
#ifndef COREAPP_MACSE_REGS_H
#define COREAPP_MACSE_REGS_H

// The registers are named by the driver table of the app (drvtab.h, made from the TOML A: cores/macse/app/gateware.toml and the blocks of the base that sdk.toml names); the offset the core's
// register interface (RegBind, CoreIo rd/wr) takes is the address in the table minus the address of the block "ident", which sits at the start of the core's window (byte registers, page 0).
#include "drvtab.h"
#define ME_OFS(addr)    ((addr) - DRV_ident_ADDR)

#define ME_FEAT          ME_OFS(DRV_se_features_feat_ADDR)   // R 0x33: b0 floppy, b1 audio KPIs, b4 frame writer registers, b5 hard disk size in sectors (S9)
#define ME_FEAT_SECT     DRV_se_features_feat_hd_sect_MASK
#define ME_CTRL          ME_OFS(DRV_se_machine_ctrl_ADDR)   // b0 HOLD (machine in reset; 1 after power-up: the app loads the ROM (and a disk), then writes 0)
#define ME_HOLD          DRV_se_machine_ctrl_hold_MASK
#define ME_FLOPPY        ME_OFS(DRV_se_machine_flp_mode_ADDR)   // b1:0 mode 0 none, 1 = 409,600 byte image, 2 = 819,200 byte image; b2 (S14) the file is writable; EVERY write is a mount event (eject, flush, insert)
#define ME_FLOPPY_WREN   DRV_se_machine_flp_mode_wren_MASK
#define ME_FLOPPY_WP     ME_OFS(DRV_se_machine_fd_wp_ADDR)   // S14: b0 = 1: the disk is write protected whatever the file says (the "Floppy write protect" setting; live, no mount event)
#define ME_FLOPPY_NONE  0
#define ME_FLOPPY_400K  1
#define ME_FLOPPY_800K  2
#define ME_KEY_CFG       ME_OFS(DRV_se_machine_key_cfg_ADDR)   // b0 Caps Lock: every change is one tap (not used by the app yet)
#define ME_TIME          ME_OFS(DRV_se_clock_rtc_time_ADDR)   // S15: RW 32 bit: unix seconds (the C64U's clock as if UTC) for the Mac's RTC; written while the core is held, the RTC takes it once (first release after power-up); 0 = none
#define ME_RAM_CFG       ME_OFS(DRV_se_clock_ram_cfg_ADDR)   // S15: RW b0 = 4 MB (0: 1 MB; the machine reads it only while in reset), b1 = "set clock from the C64U" (app only; the gateware keeps it)
#define ME_RAM_4MB       DRV_se_clock_ram_cfg_ram_4mb_MASK
#define ME_CLOCK_ON      DRV_se_clock_ram_cfg_clock_on_MASK
#define ME_STATUS        ME_OFS(DRV_se_machine_status_ADDR)   // R b0 hold, b1 running, b2 PAUSED (Freeze), b3 disk inserted, b4 drive motor
#define ME_ST_PAUSED     DRV_se_machine_status_paused_MASK
#define ME_DBG_OV        ME_OFS(DRV_se_machine_dbg_ov_ADDR)   // S9c: debug overlay on the picture: 0 off, 1 floppy / memory words (S11c), 3 SCSI hard disk words (PLAN.md S9c)
#define ME_UNUSED_W     0x0A9   // a register that ignores writes: the window engine's "mount" register (the mount mode is ME_FLOPPY, written by macse.mount)
#define ME_DLOG_STATUS   ME_OFS(DRV_se_dlog_dlog_status_ADDR)   // S14: the floppy's dirty log (the base's window-slot log): R b0 not empty, b1 overflow (W b1 clears); 1F1 head slab (5120 bytes = 10 sectors), 1F2 drive (0 internal, 1 external, S16), 1F3 W pop
#define ME_DLOG_TRACK    ME_OFS(DRV_se_dlog_dlog_track_ADDR)
#define ME_DLOG_DRIVE    ME_OFS(DRV_se_dlog_dlog_drive_ADDR)
#define ME_DLOG_POP      ME_OFS(DRV_se_dlog_dlog_pop_ADDR)
#define ME_FLOPPY2       ME_OFS(DRV_se_floppy2_flp2_mode_ADDR)   // S16: second floppy drive (the IWM's external drive): the same bits as ME_FLOPPY; EVERY write is a mount event of drive 2
#define ME_STATUS2       ME_OFS(DRV_se_floppy2_status2_ADDR)   // S16: R b0 disk inserted in drive 2, b1 its motor
#define ME_FD2_STAT      ME_OFS(DRV_se_floppy2_fd2_stat_ADDR)   // S16: R 32 bit {ejects[15:0], inserts[15:0]} of drive 2
#define ME_FRAMES        ME_OFS(DRV_se_machine_frames_ADDR)   // 16 bit little endian
#define ME_FB_LATEST     ME_OFS(DRV_se_video_fb_latest_ADDR)   // b7 valid, b1:0 buffer
#define ME_FRAME_SEQ     ME_OFS(DRV_se_video_frame_seq_ADDR)
#define ME_FB_OVERRUNS   ME_OFS(DRV_se_video_fb_overruns_ADDR)   // 16 bit
#define ME_BAD_LINES     ME_OFS(DRV_se_video_bad_lines_ADDR)   // 16 bit
#define ME_STAT_SEL      ME_OFS(DRV_se_stat_stat_sel_ADDR)
#define ME_STAT_VAL      ME_OFS(DRV_se_stat_stat_val_ADDR)   // 32 bit little endian
#define ME_DISK_N        ME_OFS(DRV_se_mon_disk_n_ADDR)   // R 32 bit: 16-bit words the machine read from the disk region since the last mount / hold (se_mem monitor, S11a)
#define ME_DISK_X        ME_OFS(DRV_se_mon_disk_x_ADDR)   // R 16 bit: XOR of those words
#define ME_DISK_SUM      ME_OFS(DRV_se_mon_disk_sum_ADDR)   // R 32 bit: their sum
#define ME_FD_STAT       ME_OFS(DRV_se_mon_fd_stat_ADDR)   // R 32 bit: {drive ejects[15:0], inserts[15:0]} (se_fdd)
#define ME_FB_BASE       ME_OFS(DRV_se_fb_fb_base_ADDR)   // 32 bit
#define ME_FB_STRIDE     ME_OFS(DRV_se_fb_fb_stride_ADDR)
// S9 SCSI hard disk (ID 6), the base's sector-media engine (coreapp/src/sectors.h): the Amiga/ZX Next register layout
#define ME_HD_MOUNT      ME_OFS(DRV_se_hd_hd_mount_ADDR)   // RW b0 present (every write = mount event); 184..187 the size in 512-byte sectors (W), written first by the engine; S16: unit 1 (SCSI ID 5) = 188 / 18C (step 8)
#define ME_MBOX_STATUS   ME_OFS(DRV_se_mbox_mbox_status_ADDR)   // R b0 pending, b1 write, b2 unit (S16: 0 = ID 6, 1 = ID 5), b7:4 tag of the request (DONE must carry it)
#define ME_MBOX_LBA      ME_OFS(DRV_se_mbox_mbox_lba_ADDR)   // R 32 bit
#define ME_MBOX_DONE     ME_OFS(DRV_se_mbox_mbox_done_ADDR)   // W the answer (the staging sector holds / has given the data)
#define ME_DR_STATUS     ME_OFS(DRV_se_drain_dr_status_ADDR)   // S9e R b0 a drain batch is waiting, b1 its unit (S16), b7:4 its tag (DR_DONE must carry it). The write-behind ring is drained in runs, not through the mailbox
#define ME_DR_LBA        ME_OFS(DRV_se_drain_dr_lba_ADDR)   // R 32 bit: first LBA of the run
#define ME_DR_SLOT       ME_OFS(DRV_se_drain_dr_slot_ADDR)   // R first ring slot of the run (slots and LBAs are consecutive; the run never crosses the end of the ring)
#define ME_DR_RUN        ME_OFS(DRV_se_drain_dr_run_ADDR)   // R sectors in the run, 1..ME_DR_RUN_MAX
#define ME_DR_DONE       ME_OFS(DRV_se_drain_dr_done_ADDR)   // W {tag, 4'b0}: the run is in the file, the core frees the slots
#define ME_DR_RUN_MAX   64
#define ME_HD_STAT       ME_OFS(DRV_se_hdstat_hd_stat_ADDR)   // R 32 bit {writes[15:0], reads[15:0]} the machine has requested since power-up
#define ME_HD_RING       ME_OFS(DRV_se_hdstat_hd_ring_ADDR)   // R 32 bit {max[31:16], count[15:0]}: sectors in the write-behind ring that are not in the file yet (S9d); 0 = all written
// S17: the Mac's PRAM (the 20 bytes of the RTC, rtc.v patched by scripts/macse_patch.py)
#define ME_PRAM          ME_OFS(DRV_se_pram_pram_ADDR)   // R the live PRAM bytes 0..19 (0x200..0x213); W the staging bytes
#define ME_PRAM_LOAD     ME_OFS(DRV_se_pram_pram_load_ADDR)   // W b0 = 1: the staging bytes become the RTC's PRAM (also while the core is held)
#define ME_PRAM_CNT      ME_OFS(DRV_se_pram_pram_cnt_ADDR)   // R 8 bit: count of the Mac's PRAM data writes (wraps): a change = the PRAM was written, save it
#define ME_PRAM_BYTES   20
#define ME_MOUSE_DX      ME_OFS(DRV_se_mouse_mouse_dx_ADDR)
#define ME_MOUSE_DY      ME_OFS(DRV_se_mouse_mouse_dy_ADDR)   // this write sends the pair
#define ME_MOUSE_BTN     ME_OFS(DRV_se_mouse_mouse_btn_ADDR)
#define ME_VMODE        ME_OFS(DRV_se_clock_vmode_ADDR)   // S19: b0 = the idle raster (what the host's scaler and the A/V port lock to) is 60 Hz; reset 1; its OWN register: no setting binds it (the SDK composes a bound register from its settings and never reads it back)
#define ME_MOUSE_SPEED   ME_OFS(DRV_se_mouse_mouse_speed_ADDR)   // S14: RW b2:0 the host counts are multiplied by 1..4 (gateware default 3, the "Mouse speed" setting)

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
