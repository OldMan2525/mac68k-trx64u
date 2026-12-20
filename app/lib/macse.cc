// The Macintosh SE descriptor (PLAN.md S10): MacPlus_MiSTer's machine at model SE (fx68k 68000, VIA, SCC, IWM, ADB, 512 x 342 1 bpp) as a large core.
// S19 (v0.3.5): the core's own app (cores/macse/app, sdk.toml; the data of the descriptor is also in desc.toml). Written the 0.2.0 way, after coreapp/cores/atarist.cc (same base): a plain ROM with a put operation (the 256 KB SE ROM goes through the DDR2 window,
// NOT the C64 ROM aperture), one floppy in a window slot (winslot.h) with a mount operation that writes the drive's mode, the mouse a sink (mousesink.h).
//
// How the data reaches the core: c->io->ddr_write(window offset, ...) writes the core's 16 MB DDR2 window (0x01000000..0x01FFFFFF). The ROM goes to
// ME_W_ROM, the .dsk to ME_W_DF0 (win_mount writes the file there and zero-fills the slot); the core's se_mem reads both from DDR2 behind its cache.
// Start: the core powers up held (CTRL.HOLD = 1); the application puts the ROM (and a disk) into the window, then writes CTRL = 0.
// S14: the floppy is written: the machine's IWM write path puts every decoded sector into the DDR2 slot and logs its 5120-byte slab in the core's dirty log (se_wlog,
// ME_DLOG_*), which is the base's window-slot log: winslot.cc pops it, and writes the slabs back to the .dsk after 1 s without a write, at most 5 s after the first,
// and before eject / unmount / reset / core exit (fd_flush below pops the log first: the poll that does it does not run while the menu is open).
// S9: one SCSI hard disk (target ID 6) from an image file (.vhd/.img/.hda, any size that is a multiple of 512 up to 2 TB), served block by block by the base's
// sector-media engine (sectors.cc, as the Amiga's HDF and the ZX Next's SD card): the core posts {read|write, lba} into a mailbox, the application reads or
// writes 512 bytes of the file and moves them through a staging sector in the DDR2 window (ME_W_STAGE); a write is taken by the core's write-behind ring (S9d) and reaches the file through the mailbox, synced
// 2 s after the last one (and at eject / reset / Freeze). The Mac only scans the SCSI bus at start: "Mount hard disk" is seen after a reset.
#include "hk_defaults.h"
#include "ctx.h"
#include "memops.h"
#include "cores.h"
#include "boot.h"
#include "engines.h"
#include "winslot.h"
#include "sectors.h"
#include "mousesink.h"
#include "macse_regs.h"
#include "regset.h"
#include "freeze.h"
#include "video.h"
#include "newfile.h"
#include "picture.h"
#include "videomode.h"
#include "macse_hdtpl.h"
#include <stdio.h>
#include <string.h>

static const char *const video_names[]      = { "NTSC 60 Hz", "PAL 50 Hz", "PAL-60" };   // the "Video system" row: picture_set_system and the core's own 60 Hz raster bit (below)
static const char *const mouse_sens_names[] = { "1", "2", "3", "4", "5", "6", "7", "8", "9", "10", "11", "12", "13", "14", "15", "16" };
static const char *const mouse_acc_names[]  = { "Off", "Adaptive" };
static const char *const dbg_ov_names[]     = { "Off", "Floppy and memory", "SCSI hard disk", "SCSI hard disk 2" };
static const uint8_t dbg_ov_bytes[]         = { 0, 1, 3, 7 };               // value -> DBG_OV (b0 on, b1 = the SCSI words, b2 = the command trace of target 1 (ID 5) instead of target 0)
static const RegBind b_dbg_ov               = { ME_DBG_OV, 0, 0xFF, dbg_ov_bytes };
static const char *const mouse_speed_names[] = { "1x", "2x", "3x", "4x" };       // S14: host counts x 1..4 in the gateware (se_mouse), default 3x
static const uint8_t mouse_speed_bytes[]    = { 1, 2, 3, 4 };
static const RegBind b_mouse_speed          = { ME_MOUSE_SPEED, 0, 0x07, mouse_speed_bytes };
static const char *const fd_wp_names[]      = { "Off", "On" };                  // S14: a write protect tab on every floppy (a read only file is protected anyway)
static const uint8_t fd_wp_bytes[]          = { 0, 1 };
static const RegBind b_fd_wp                = { ME_FLOPPY_WP, 0, 0x01, fd_wp_bytes };

// S15: RAM size (MacPlus' mac_model: the SE has SIMM sockets for 1 MB or 4 MB; 2.5 MB is not in its address decode) and the RTC start time, two bits of ONE register byte
static const char *const ram_names[]       = { "1 MB", "4 MB" };
static const uint8_t ram_bytes[]           = { 0, ME_RAM_4MB };
static const RegBind b_ram                 = { ME_RAM_CFG, 0, 0x01, ram_bytes };
static const char *const clock_names[]     = { "Off", "On" };
static const RegBind b_clock               = { ME_RAM_CFG, 1, 0x01, 0 };        // value 0/1 -> bit 1 (ME_CLOCK_ON)

// ---- ROM -------------------------------------------------------------------------------------------------------------------------------
static const RomSpec roms[] = {
    { "SE ROM", { "MacSE.rom", "mac_se.rom", "macse.rom", "MacSE.bin", "se.rom", 0 }, { ME_ROM_BYTES, 0 }, true, 0, "macse.put_rom", 0, false },
};

// Video system (rix-multicore-management notes/large-core-60hz-menu-recipe.md): picture_set_system ONLY (no C64_VIDEOFORMAT write: it would move sys_clk, the HDMI synthesizer's
// reference, and the HDMI comes out at 62 / 52 Hz) and the core's own register bit ME_VMODE b0 = 60 Hz (NTSC and PAL-60) for the idle raster the host's scaler and the A/V port
// lock to (501 x 263 / 504 x 312 dots; se_regs.v VMODE). The bit is NOT reg_bind'ed: a bound register is composed from its settings at every commit and never read back.
static int op_video(CoreCtx *c, const OpArgs &a, OpOut &)
{
    int v = a.i(0);
    picture_set_system(c, v == 1 ? VID_SYS_PAL50 : v == 2 ? VID_SYS_PAL60 : VID_SYS_NTSC60);
    c->io->wr(ME_VMODE, v == 1 ? 0 : 1);
    return OPE_OK;
}
static const ArgSpec video_arg[] = { ARG_INT("value", 0, 2) };

static int op_put_rom(CoreCtx *c, const OpArgs &a, OpOut &o)
{
    // S12a: the classic Mac ROM checksum = sum of the 16-bit big-endian words after the first 4 bytes, which hold it. Names a wrong ROM.
    uint32_t sum = 0, hdr = 0;
    const uint8_t *rp = a.p(0);
    if (a.len(0) >= 8) {
        hdr = ((uint32_t)rp[0] << 24) | ((uint32_t)rp[1] << 16) | ((uint32_t)rp[2] << 8) | rp[3];
        for (uint32_t i = 4; i + 1 < (uint32_t)a.len(0); i += 2) sum += ((uint32_t)rp[i] << 8) | rp[i + 1];
    }
    if (sum == 0xB306E171u || hdr == 0xB306E171u) {
        snprintf(o.msg, o.msglen, "This is the Mac SE FDHD ROM; it needs the SWIM floppy controller, not in this core yet. Use the original Mac SE ROM (checksum B2E362A8).");
        return OPE_FAILED;
    }
    if (a.len(0) != ME_ROM_BYTES) {
        snprintf(o.msg, o.msglen, "SE ROM: %u bytes, %u expected (checksum found %08X; the Mac SE ROM is B2E362A8)", (unsigned)a.len(0), (unsigned)ME_ROM_BYTES, (unsigned)sum);
        return OPE_FAILED;
    }
    if (sum != 0xB2E362A8u) {                                 // not refused (other SE-compatible ROMs), but named
        printf("[macse] WARNING: ROM checksum %08X (header %08X), not the Mac SE ROM B2E362A8\n", (unsigned)sum, (unsigned)hdr);
        snprintf(o.msg, o.msglen, "Warning: ROM checksum %08X is not the Mac SE ROM (B2E362A8); loaded anyway", (unsigned)sum);
    }
    c->io->ddr_write(ME_W_ROM, a.p(0), ME_ROM_BYTES);
    static uint8_t back[4096];
    for (uint32_t ofs = 0; ofs < ME_ROM_BYTES; ofs += sizeof(back)) {       // read back in pieces: no 256 KB buffer in the application
        c->io->ddr_read(ME_W_ROM + ofs, back, sizeof(back));
        if (memcmp(back, a.p(0) + ofs, sizeof(back)) != 0) {
            snprintf(o.msg, o.msglen, "SE ROM: the core's memory did not take it (read-back differs at %u)", (unsigned)ofs);
            return OPE_FAILED;
        }
    }
    return OPE_OK;
}
static const ArgSpec rom_arg[] = { ARG_BLOB("data") };

// ---- media -----------------------------------------------------------------------------------------------------------------------------
// DF0: one slot. The window engine's mount register is a register that ignores writes (the mode needs the image size, so macse.mount writes ME_FLOPPY
// itself); its dirty log is the core's (S14). 160 slabs of 5120 bytes = 819,200 (a slab = 10 sectors of the image; the log names slab = sector / 10).
static const WindowMediaSpec floppies = {
    "DF", 2, ME_W_DF0, ME_DF_STRIDE, ME_DSK800_BYTES, ME_UNUSED_W, 0x10, 5120, 160,
    ME_DLOG_STATUS, ME_DLOG_TRACK, ME_DLOG_DRIVE, ME_DLOG_POP, 1000, 5000,
};

// ---- SCSI hard disk -------------------------------------------------------------------------------------------------------------------
static const SectorMediaSpec hard_disk = {
    "HD", 2, ME_HD_MOUNT, 8, ME_FEAT, ME_FEAT_SECT, ME_MBOX_STATUS, ME_MBOX_LBA, ME_MBOX_DONE, ME_W_STAGE, 2000, 0xF0,
};

// S9d: the core acknowledges a SCSI WRITE as soon as the sector is in its write-behind ring (DDR2) and hands the ring to this application one sector at a time
// through the mailbox. Before the file is let go (eject, another image, a flush at reset / reload) the ring must be empty: 0 when it is, 1 and the reason in msg
// when it is not after `limit_ms` (the app keeps answering the mailbox itself meanwhile, so this works from an op as well as from the poll).
static uint32_t hd_ring_count(CoreCtx *c)
{
    return (uint32_t)c->io->rd(ME_HD_RING) | ((uint32_t)c->io->rd(ME_HD_RING + 1) << 8);
}
// S9e: the ring is drained in runs. The core announces {first LBA, first slot, count} of consecutive sectors (DR_*); the app reads them straight from the ring window
// and writes the file ONCE for the whole run (count x 512 bytes, at most 32 KB = the base file layer's chunk), then answers DR_DONE. Statistics for the serial line.
static uint8_t g_drbuf[ME_DR_RUN_MAX * SEC_BYTES];
static uint32_t g_dr_runs, g_dr_secs, g_dr_ms, g_dr_max;
static bool drain_one(CoreCtx *c)
{
    uint8_t st = c->io->rd(ME_DR_STATUS);
    if (!(st & 1) || !c->eng) {
        return false;
    }
    uint32_t lba = 0;
    for (int i = 3; i >= 0; i--) {
        lba = (lba << 8) | c->io->rd(ME_DR_LBA + i);
    }
    uint32_t slot = c->io->rd(ME_DR_SLOT), run = c->io->rd(ME_DR_RUN);
    SecUnit &h = c->eng->sec.unit[(st >> 1) & 1];          // S16: the run belongs to SCSI unit 0 (ID 6) or 1 (ID 5)
    uint32_t t0 = c->io->now_ms();
    if (run == 0 || run > ME_DR_RUN_MAX || slot + run > 256) {
        printf("[macse] bad drain batch slot %u run %u: answered without writing\n", (unsigned)slot, (unsigned)run);
    } else {
        uint64_t off = (uint64_t)lba * SEC_BYTES;
        if (h.mounted && h.writable && off + (uint64_t)run * SEC_BYTES <= h.size) {
            c->io->ddr_read(ME_W_RING + slot * SEC_BYTES, g_drbuf, run * SEC_BYTES);
            if (!h.file->write(off, g_drbuf, run * SEC_BYTES)) {
                printf("[macse] unit %u: write of %u sectors at %u failed\n", (unsigned)((st >> 1) & 1), (unsigned)run, (unsigned)lba);
            } else {
                h.unsynced = true;
                h.last_write_ms = c->io->now_ms();
            }
        }
        g_dr_runs++;
        g_dr_secs += run;
        if (run > g_dr_max) {
            g_dr_max = run;
        }
    }
    uint32_t dt = c->io->now_ms() - t0;
    g_dr_ms += dt;
    {
        static int slow_lines = 0;
        if (dt >= 100 && slow_lines < 20) {
            slow_lines++;
            printf("[macse] drain of %u sectors at %u took %u ms\n", (unsigned)run, (unsigned)lba, (unsigned)dt);
        }
    }
    c->io->wr(ME_DR_DONE, (uint8_t)(st & 0xF0));
    return true;
}
// Serves read misses first (the Mac waits for them), then drain runs, for at most budget_ms (the rest of the poll must not starve); returns the runs served.
static int drain_service(CoreCtx *c, uint32_t budget_ms)
{
    int n = 0;
    uint32_t t0 = c->io->now_ms();
    do {
        sec_service(c, 16);
        if (!drain_one(c)) {
            break;
        }
        n++;
    } while (c->io->now_ms() - t0 < budget_ms);
    return n;
}
// The ring is drained by the core's own machine clock (se_hdd's FSM D): with the menu open the machine is stopped (Freeze, C64_STOP) and the ring can not move, so a
// drain from an operation (eject, mount, reset hook: all of them run with the menu open) used to wait for the whole limit and then fail. S14: while a drain is needed
// and the machine is stopped, it runs (the menu stays on the screen), and it is stopped again, PAUSED awaited, when the ring is empty.
static bool core_stopped(CoreCtx *c) { return c->frozen || c->paused; }
static void core_stop_again(CoreCtx *c)
{
    c->io->stop(true);
    uint32_t t0 = c->io->now_ms();
    while ((c->io->rd(ME_STATUS) & ME_ST_PAUSED) == 0 && c->io->now_ms() - t0 < c->desc->freeze.timeout_ms) {     // S15: freeze_status() is in freeze.cc, which the descriptor tests do not link
        c->io->delay_ms(1);
    }
}
static int hd_drain(CoreCtx *c, char *msg, int msglen, uint32_t limit_ms = 30000)
{
    if (!c->eng || (!c->eng->sec.unit[0].mounted && !c->eng->sec.unit[1].mounted)) {
        return 0;
    }
    uint32_t t0 = c->io->now_ms();
    uint32_t n = hd_ring_count(c);
    if (n == 0) {
        return 0;
    }
    bool run = core_stopped(c);
    if (run) {
        c->io->stop(false);
    }
    int rc = 0;
    while (n != 0) {
        drain_service(c, 50);
        n = hd_ring_count(c);
        if (n == 0) {
            break;
        }
        if (c->io->now_ms() - t0 >= limit_ms) {
            if (msg && msglen) {
                snprintf(msg, msglen, "Hard disk: %u sectors still waiting to be written (the Mac is in reset or the card is slow)", (unsigned)n);
            }
            rc = 1;
            break;
        }
        c->io->delay_ms(2);
    }
    if (run) {
        core_stop_again(c);
    }
    return rc;
}
// S14: after a mount event the core has emptied its ring and dropped the batch it had announced (se_hdd); the application answers that batch WITHOUT writing it (it is
// the old image's data), so the core's drain state machine is not left waiting.
static void drain_discard(CoreCtx *c)
{
    uint8_t st = c->io->rd(ME_DR_STATUS);
    if (st & 1) {
        c->io->wr(ME_DR_DONE, (uint8_t)(st & 0xF0));
    }
}
static int op_hd_eject(CoreCtx *c, const OpArgs &a, OpOut &o)
{
    if (hd_drain(c, o.msg, o.msglen)) {
        return OPE_FAILED;                      // stays mounted, the ring keeps draining
    }
    return sec_eject(c, a.i(0), o.msg, o.msglen) ? OPE_FAILED : OPE_OK;
}
static const ArgSpec hd_eject_arg[] = { ARG_INT("unit", 0, 1) };

// S16: two SCSI disks, unit 0 = ID 6, unit 1 = ID 5. The Mac's SCSI Manager scans the bus ONCE, at start, for volumes (System 6 has no rescan; the ROM does look again
// while it sits at the flashing "?" because it keeps searching for a startup disk): a disk mounted while the Mac runs is not seen until the next reset. So every mount
// offered in the menu is "... and reset" (the Mac restarts, the disk is announced again at the reset release); the plain mount stays for the "?" screen.
static int hd_mount_file(CoreCtx *c, int unit, const char *path, OpOut &o)
{
    if (hd_drain(c, o.msg, o.msglen)) {         // an image that is mounted now gets what the Mac wrote to it first
        return OPE_FAILED;
    }
    uint64_t size = 0;
    bool dir = false;
    if (c->fs->stat(path, &size, &dir) && !dir && (size % SEC_BYTES) != 0) {
        snprintf(o.msg, o.msglen, "Not a disk image: %llu bytes is not a multiple of 512", (unsigned long long)size);
        return OPE_FAILED;
    }
    int rc = sec_mount(c, unit, path, o.msg, o.msglen);
    if (rc) {
        return OPE_FAILED;
    }
    drain_discard(c);                           // S14: the core dropped the old image's ring and batch at the mount event
    snprintf(o.msg, o.msglen, "Hard disk %d mounted (%u MB). A running Mac only looks for disks at start: use \"and reset\"", unit + 1, (unsigned)(c->eng->sec.unit[unit].size >> 20));
    return OPE_OK;
}
static int hd_mount_reset(CoreCtx *c, int unit, const char *path, OpOut &o)
{
    int r = hd_mount_file(c, unit, path, o);
    if (r != OPE_OK) {
        return r;
    }
    snprintf(o.msg, o.msglen, "Hard disk %d mounted (%u MB), Mac restarted", unit + 1, (unsigned)(c->eng->sec.unit[unit].size >> 20));
    return boot_cold_reset(c, o.msg, o.msglen) ? OPE_FAILED : OPE_OK;
}
static int op_hd_mount(CoreCtx *c, const OpArgs &a, OpOut &o) { return hd_mount_file(c, 0, a.s(0), o); }
static int op_hd_mount_reset(CoreCtx *c, const OpArgs &a, OpOut &o) { return hd_mount_reset(c, 0, a.s(0), o); }
static int op_hd2_mount(CoreCtx *c, const OpArgs &a, OpOut &o) { return hd_mount_file(c, 1, a.s(0), o); }
static int op_hd2_mount_reset(CoreCtx *c, const OpArgs &a, OpOut &o) { return hd_mount_reset(c, 1, a.s(0), o); }

static const MouseSinkSpec mouse = { ME_MOUSE_DX, ME_MOUSE_DY, ME_MOUSE_BTN, 4000, 127, 2, MOUSE_COUNTERS };

static uint8_t mode_of(uint32_t size)
{
    return size == ME_DSK400_BYTES ? ME_FLOPPY_400K : size == ME_DSK800_BYTES ? ME_FLOPPY_800K : ME_FLOPPY_NONE;
}
// What ME_FLOPPY (drive 1) / ME_FLOPPY2 (drive 2) gets for the disk that is mounted: the size mode, plus b2 when the file may be written (else the Mac sees a write protected disk).
// S16: two drives, n = 0 the internal drive (window slot DF0), n = 1 the external one (DF1); everything below is per drive.
static uint16_t fd_reg(int n) { return n ? ME_FLOPPY2 : ME_FLOPPY; }
static uint8_t fd_mode_byte(CoreCtx *c, int n)
{
    if (!c->eng || !win_name(c, n)) {
        return ME_FLOPPY_NONE;
    }
    const WinSlot &f = c->eng->win.slot[n];
    uint8_t m = mode_of(f.size);
    return m == ME_FLOPPY_NONE ? m : (uint8_t)(m | (f.writable ? ME_FLOPPY_WREN : 0));
}
static void fd_announce(CoreCtx *c, int n)
{
    c->io->wr(fd_reg(n), fd_mode_byte(c, n));     // every write is a mount event: out, flush, in again after the core's gap
}
static bool fd_in(CoreCtx *c, int n) { return n ? (c->io->rd(ME_STATUS2) & 0x01) != 0 : (c->io->rd(ME_STATUS) & 0x08) != 0; }
static bool fd_any(CoreCtx *c) { return c->eng && (win_name(c, 0) || win_name(c, 1)); }
// The Mac's sector writes are in the DDR2 slot at once (the machine puts them there); the application learns of them through the core's log, which the poll pops every
// 5 ms and winslot.cc turns into write-backs after 1 s without a write. The poll does not run while the menu is open, and the operations below (eject, mount, reset,
// exit) must not lose what is still in the log: pop everything, wait for the machine's last write to reach the DDR2 (a few microseconds), pop again, write it all back.
static void fd_collect(CoreCtx *c)
{
    if (!fd_any(c)) {
        return;
    }
    for (int i = 0; i < 4; i++) {
        win_service(c);
        if (!(c->io->rd(ME_DLOG_STATUS) & 1)) {
            break;
        }
    }
}
static int fd_flush(CoreCtx *c, char *msg, int msglen)
{
    if (!fd_any(c)) {
        return 0;
    }
    fd_collect(c);
    c->io->delay_us(300);
    fd_collect(c);
    return win_flush_all(c, msg, msglen) ? 0 : 1;
}

// ---- S17: the Mac's PRAM (RAM Cache size, alert sound, ... : the 20 bytes of the RTC) kept in a file next to the settings -----------------------------------------
// The gateware keeps it across a Mac reset but it is lost whenever the core is loaded (power-up): macse.pram (25 bytes: "MPR1", the 20 bytes, a check byte) restores it in
// me_init at the start, BEFORE the machine is released; the poll saves it 1.5 s after the Mac's last PRAM write (ME_PRAM_CNT changed), and media_flush_hook before a reset /
// reload / exit. No file: the ROM's own initial values stay. Task "Reset PRAM (zap)": zeros into the RTC (the ROM re-initialises), the file deleted, the Mac restarted.
static uint8_t g_pram_last, g_pram_saved;
static uint32_t g_pram_due;
static bool g_pram_known, g_pram_warned;
static bool pram_path(CoreCtx *c, char *out, int n)
{
    const char *sp = ctx_settings_path(c);
    if (!sp || !sp[0]) {
        return false;
    }
    const char *sl = strrchr(sp, '/');
    size_t k = sl ? (size_t)(sl - sp) + 1 : 0;
    if (k + 11 >= (size_t)n) {
        return false;
    }
    nf_copy(out, n, sp, k);
    snprintf(out + k, n - (int)k, "macse.pram");
    return true;
}
static uint8_t pram_sum(const uint8_t *b)
{
    uint8_t x = 0x5A;
    for (int i = 0; i < ME_PRAM_BYTES; i++) {
        x = (uint8_t)(x + b[i] * 3 + i);
    }
    return x;
}
// The live PRAM and the counter it belongs to (read twice around the bytes: the Mac may write meanwhile).
static uint8_t pram_read_live(CoreCtx *c, uint8_t *out)
{
    uint8_t c1 = 0;
    for (int tries = 0; tries < 5; tries++) {
        c1 = c->io->rd(ME_PRAM_CNT);
        for (int i = 0; i < ME_PRAM_BYTES; i++) {
            out[i] = c->io->rd(ME_PRAM + i);
        }
        if (c->io->rd(ME_PRAM_CNT) == c1) {
            break;
        }
    }
    return c1;
}
static void pram_load(CoreCtx *c, const uint8_t *b)
{
    for (int i = 0; i < ME_PRAM_BYTES; i++) {
        c->io->wr(ME_PRAM + i, b[i]);
    }
    c->io->wr(ME_PRAM_LOAD, 1);
}
static void pram_baseline(CoreCtx *c)
{
    g_pram_last = g_pram_saved = c->io->rd(ME_PRAM_CNT);
    g_pram_known = true;
    g_pram_due = 0;
}
// The file's bytes into the RTC (at the start only). True when a valid file was loaded.
static bool pram_restore(CoreCtx *c)
{
    char path[260];
    uint8_t f[4 + ME_PRAM_BYTES + 1];
    if (!pram_path(c, path, sizeof(path))) {
        return false;
    }
    uint64_t sz = 0;
    bool dir = false;
    if (!c->fs || !c->fs->stat(path, &sz, &dir) || dir) {
        return false;                                          // no file: the ROM's default PRAM stays
    }
    if (sz != sizeof(f) || c->fs->load(path, f, sizeof(f)) != (int)sizeof(f) || memcmp(f, "MPR1", 4) != 0 || f[4 + ME_PRAM_BYTES] != pram_sum(f + 4)) {
        printf("[macse] %s is not a valid PRAM file: ignored\n", path);
        return false;
    }
    pram_load(c, f + 4);
    c->io->delay_ms(2);
    uint8_t back[ME_PRAM_BYTES];
    pram_read_live(c, back);
    if (memcmp(back, f + 4, ME_PRAM_BYTES) != 0) {
        printf("[macse] PRAM restore: the core did not take the bytes\n");
    } else {
        printf("[macse] PRAM restored from %s\n", path);
    }
    return true;
}
static bool pram_save_now(CoreCtx *c)
{
    char path[260];
    uint8_t f[4 + ME_PRAM_BYTES + 1];
    if (!pram_path(c, path, sizeof(path)) || !c->fs) {
        return false;
    }
    memcpy(f, "MPR1", 4);
    uint8_t cnt = pram_read_live(c, f + 4);
    f[4 + ME_PRAM_BYTES] = pram_sum(f + 4);
    if (!c->fs->save(path, f, sizeof(f))) {
        if (!g_pram_warned) {
            g_pram_warned = true;
            printf("[macse] cannot write %s (read only medium?): the PRAM is not kept\n", path);
        }
        return false;
    }
    g_pram_saved = g_pram_last = cnt;
    g_pram_due = 0;
    return true;
}
// Every poll: the counter changed = the Mac wrote its PRAM; saved once it has been quiet for 1.5 s.
static void pram_poll(CoreCtx *c, uint32_t now)
{
    if (!g_pram_known) {
        pram_baseline(c);
        return;
    }
    uint8_t cnt = c->io->rd(ME_PRAM_CNT);
    if (cnt != g_pram_last) {
        g_pram_last = cnt;
        g_pram_due = now + 1500;
        if (g_pram_due == 0) {
            g_pram_due = 1;
        }
    }
    if (g_pram_last != g_pram_saved && g_pram_due && (int32_t)(now - g_pram_due) >= 0) {
        pram_save_now(c);
    }
}
static int pram_flush(CoreCtx *c)
{
    if (g_pram_known && c->io->rd(ME_PRAM_CNT) != g_pram_saved) {
        return pram_save_now(c) ? 0 : 1;
    }
    return 0;
}
static int op_pram_zap(CoreCtx *c, const OpArgs &, OpOut &o)
{
    uint8_t z[ME_PRAM_BYTES];
    memset(z, 0, sizeof(z));
    pram_load(c, z);
    char path[260];
    if (pram_path(c, path, sizeof(path)) && c->fs) {
        c->fs->remove(path);
    }
    c->io->delay_ms(2);
    pram_baseline(c);                           // the ROM's re-initialisation after the reset is a change again and is saved
    snprintf(o.msg, o.msglen, "PRAM cleared: the Mac sets its defaults (RAM cache, sound, ...) at the restart");
    return boot_cold_reset(c, o.msg, o.msglen) ? OPE_FAILED : OPE_OK;
}

// The descriptor's media_flush (called by media_writeback before a reset / reload / restart / return to the host menu, after the base's own window flush): the floppy's log
// first (the poll is not running), then the hard disk's ring. 1 and the first reason when something could not be written.
static int media_flush_hook(CoreCtx *c, char *msg, int msglen)
{
    char m2[160];
    m2[0] = 0;
    int r = fd_flush(c, msg, msglen);
    int h = hd_drain(c, r ? m2 : msg, r ? (int)sizeof(m2) : msglen, 10000);
    pram_flush(c);                              // S17: the PRAM too (a failure is only printed: the Mac's state is not at risk)
    return r || h;
}

// S11a: after win_mount the slot is read back from the DDR2 window (ddr_read) and compared with the file, in 4 KB pieces, then the 1 MB slot's tail
// must still be zero. A difference is reported with its offset and the bytes seen, so the menu shows where the core's memory differs from the image.
static uint32_t g_recheck_ms = 0;       // S11e: when to read the slot back a second time (0 = not due)
static int g_recheck_n = 0;
static int verify_slot(CoreCtx *c, int n, char *msg, int msglen, uint32_t limit = 0xFFFFFFFFu)
{
    WinSlot &f = c->eng->win.slot[n];
    static uint8_t want[4096], got[4096];
    for (uint32_t ofs = 0; ofs < f.size && ofs < limit; ofs += sizeof(want)) {
        uint32_t k0 = f.size - ofs < sizeof(want) ? f.size - ofs : (uint32_t)sizeof(want);
        if (!f.file->read(ofs, want, k0)) {
            snprintf(msg, msglen, "read-back: reading the file failed at %u", (unsigned)ofs);
            return 1;
        }
        c->io->ddr_read(ME_W_DF0 + n * ME_DF_STRIDE + ofs, got, k0);
        if (memcmp(got, want, k0) != 0) {
            uint32_t k = 0;
            while (got[k] == want[k]) {
                k++;
            }
            snprintf(msg, msglen, "Disk read-back differs at %u: core %02x %02x %02x %02x, file %02x %02x %02x %02x",
                     (unsigned)(ofs + k), got[k], got[k + 1], got[k + 2], got[k + 3], want[k], want[k + 1], want[k + 2], want[k + 3]);
            return 1;
        }
    }
    return 0;
}

// S15: the Mac runs (the menu stays up) while a floppy is taken out and put in. With the menu open the machine is stopped, and everything the drive model does is counted in
// MACHINE time (the 0.4 s the disk stays out, the Mac's own eject timer): a mount made while stopped returned to the menu before the Mac had seen the disk go, come, or finish
// its read of the new volume, and the Mac resumed in the middle of that = the bombs after a quick "mount, leave the menu". Now an operation that changes the disk
//   1. lets the Mac run for 100 ms with the OLD disk still in (a sector the IWM was writing lands in the slot and its slab in the dirty log),
//   2. takes the disk out (mode = 0), runs 80 ms more (the Mac sees the disk go; the gateware drops anything the committer still writes with no disk in),
//   3. writes the old disk's slabs to its file, loads the new image into the slot and reads it back,
//   4. inserts it and keeps the Mac running until the drive reports the disk IN (STATUS b3 / STATUS2 b0) and the Mac has read the new volume (the words it reads from the disk
//      stop increasing for 400 ms; at most 2.5 s),
// and stops the machine again only then. A machine that was running stays running; during the boot (not started) or when a reset follows the waits are skipped.
static bool fd_run_begin(CoreCtx *c, bool wait)
{
    if (wait && c->started && core_stopped(c) && (c->io->rd(ME_STATUS) & 0x02)) {
        c->io->stop(false);
        return true;
    }
    return false;
}
static void fd_run_end(CoreCtx *c, bool restop)
{
    if (restop) {
        core_stop_again(c);
    }
}
static uint32_t fd_disk_words(CoreCtx *c)
{
    uint32_t n = 0;
    for (int i = 0; i < 4; i++) {
        n |= (uint32_t)c->io->rd(ME_DISK_N + i) << (8 * i);
    }
    return n;
}
// After mode = m: true when the disk is in the drive and the Mac has settled on it (see above), false when the drive did not report it in 4 s.
static bool fd_wait_inserted(CoreCtx *c, int n)
{
    uint32_t t0 = c->io->now_ms();
    while (!fd_in(c, n)) {
        if (c->io->now_ms() - t0 > 4000) {
            return false;
        }
        c->io->delay_ms(10);
    }
    uint32_t t1 = c->io->now_ms(), last = fd_disk_words(c), tq = t1;
    while (c->io->now_ms() - t1 < 2500) {
        c->io->delay_ms(50);
        uint32_t k = fd_disk_words(c);
        if (k != last) {
            last = k;
            tq = c->io->now_ms();
        } else if (last != 0 && c->io->now_ms() - tq >= 400) {
            break;
        }
    }
    return true;
}
// The disk goes out and what the Mac wrote is saved. 0 = done (the drive is empty), 1 = the write-back failed (the old disk is back in).
static int fd_take_out(CoreCtx *c, int n, bool run, char *msg, int msglen)
{
    if (!c->eng || !win_name(c, n)) {
        return 0;
    }
    if (run) {
        c->io->delay_ms(100);                     // step 1: the machine runs, the old disk is still in
    }
    c->io->wr(fd_reg(n), ME_FLOPPY_NONE);         // step 2: out
    c->io->delay_ms(run ? 80 : 5);                // a sector the IWM was writing lands in the slot
    if (fd_flush(c, msg, msglen)) {
        fd_announce(c, n);                        // the old disk goes back in
        return 1;
    }
    return 0;
}

// "Mount": see the comment above. `wait` = the Mac is run until it has the new disk (not when a reset follows).
static int mount_floppy(CoreCtx *c, int n, const char *path, OpOut &o, bool wait)
{
    bool restop = fd_run_begin(c, wait);
    bool live = restop || (wait && c->started && !core_stopped(c));      // the Mac runs while we work (it was stopped and is run, or it was never stopped)
    if (fd_take_out(c, n, live, o.msg, o.msglen)) {
        fd_run_end(c, restop);
        return OPE_FAILED;
    }
    if (win_mount(c, n, path, o.msg, o.msglen)) {
        fd_announce(c, n);                        // refused: the old disk (if any) stays
        fd_run_end(c, restop);
        return OPE_FAILED;
    }
    uint8_t m = fd_mode_byte(c, n);
    if ((m & 3) == ME_FLOPPY_NONE) {
        win_eject(c, n, 0, 0);
        c->io->wr(fd_reg(n), ME_FLOPPY_NONE);
        snprintf(o.msg, o.msglen, "Not a Mac floppy image: 409,600 (400K) or 819,200 (800K) bytes expected");
        fd_run_end(c, restop);
        return OPE_FAILED;
    }
    if (verify_slot(c, n, o.msg, o.msglen)) {
        printf("[macse] %s\n", o.msg);
        fd_run_end(c, restop);
        return OPE_FAILED;
    }
    c->io->wr(fd_reg(n), m);
    g_recheck_ms = c->io->now_ms() + 4000;
    g_recheck_n = n;
    if (g_recheck_ms == 0) {
        g_recheck_ms = 1;
    }
    bool in = true;
    if (live) {
        in = fd_wait_inserted(c, n);              // step 4: the machine is stopped again only when the Mac has the disk
    }
    fd_run_end(c, restop);
    snprintf(o.msg, o.msglen, "Mounted%s%s (read-back of %u bytes OK%s)", n ? " in drive 2" : "", (m & ME_FLOPPY_WREN) ? "" : ", write protected: the file is read only", (unsigned)c->eng->win.slot[n].size,
             in ? "" : "; the drive did not report the disk in time");
    return OPE_OK;
}
static int op_mount(CoreCtx *c, const OpArgs &a, OpOut &o) { return mount_floppy(c, 0, a.s(0), o, true); }
static int op_mount2(CoreCtx *c, const OpArgs &a, OpOut &o) { return mount_floppy(c, 1, a.s(0), o, true); }
static int eject_floppy(CoreCtx *c, int n, OpOut &o)
{
    bool restop = fd_run_begin(c, true);
    if (fd_take_out(c, n, restop || (c->started && !core_stopped(c)), o.msg, o.msglen)) {        // out first: the Mac writes nothing more, then everything it wrote goes to the file
        fd_run_end(c, restop);
        return OPE_FAILED;
    }
    int r = win_eject(c, n, o.msg, o.msglen);
    if (r) {
        fd_announce(c, n);                        // a failed write-back keeps the disk mounted (and in the drive)
        fd_run_end(c, restop);
        return OPE_FAILED;
    }
    c->io->wr(fd_reg(n), ME_FLOPPY_NONE);
    fd_run_end(c, restop);
    return OPE_OK;
}
static int op_eject(CoreCtx *c, const OpArgs &, OpOut &o) { return eject_floppy(c, 0, o); }
static int op_eject2(CoreCtx *c, const OpArgs &, OpOut &o) { return eject_floppy(c, 1, o); }
static int op_mount_reset(CoreCtx *c, const OpArgs &a, OpOut &o)
{
    int r = mount_floppy(c, 0, a.s(0), o, false);
    if (r != OPE_OK) {
        return r;
    }
    return boot_cold_reset(c, o.msg, o.msglen) ? OPE_FAILED : OPE_OK;
}
static int op_mount2_reset(CoreCtx *c, const OpArgs &a, OpOut &o)
{
    int r = mount_floppy(c, 1, a.s(0), o, false);
    if (r != OPE_OK) {
        return r;
    }
    return boot_cold_reset(c, o.msg, o.msglen) ? OPE_FAILED : OPE_OK;
}
static const ArgSpec mount_arg[] = { ARG_PATH("path") };
static const OpBind mount_bind[] = { B_FILE("path") };


// ---- S15: new blank media --------------------------------------------------------------------------------------------------------------
// "Create blank ..." the way the base's disk.create works (newdisk.cc: the menu asks for the folder, then the name, the operation is called again for as long as it answers
// `more`, c->job_pct shows the progress), but the base's builders know only the 8-bit formats and keep the whole image in a buffer; a blank Mac disk is all zeros and up to
// 160 MB, so this writes zero chunks of its own into a file placed by newfile.h's rule (never over a file that is there; a name, a folder or nothing).
//   floppy:    819,200 zero bytes, .dsk: the Mac asks "This disk is unreadable. Initialize?" and formats it (Mount floppy, then Initialize).
//   hard disk: N MB of zeros, .vhd (raw, like boot.vhd): the Mac does not see a volume on it until Apple HD SC Setup (or the 6.0.8 "Drive Setup" of the Utilities disk) has
//              initialised it (partition map + driver); a minimal partition map is NOT written here.
#define NB_CHUNK 32768u
#define NB_PER_STEP 4u
static CoreFile *g_nb;
static char g_nb_full[260], g_nb_key[300];
static uint64_t g_nb_done, g_nb_total;
static uint8_t g_nb_zero[NB_CHUNK];
static uint8_t g_nb_pre[HDT_MAX_PREFIX * HDT_BLK];      // S16: the template's driver / partition blocks, patched (hdtpl_apply), written first
static uint32_t g_nb_pre_bytes;

static void nb_drop(CoreCtx *c)
{
    if (g_nb) {
        c->fs->close(g_nb);
        g_nb = 0;
        c->fs->remove(g_nb_full);                 // a half written image is not left behind
    }
    g_nb_key[0] = 0;
}
static int nb_fail(CoreCtx *c, OpOut &o, const char *what)
{
    snprintf(o.msg, o.msglen, "Cannot write %s (%s).", g_nb_full, what);
    nb_drop(c);
    return OPE_FAILED;
}
// tpl != 0 (S16, "New hard disk from template"; S17: a task that asks for the folder and the name, shows the progress): the new file starts with the template's driver descriptor, partition map and driver
// (everything before its Apple_HFS partition, hdtpl_apply), the rest zeros.
static int new_blank(CoreCtx *c, const OpArgs &a, OpOut &o, uint64_t bytes, const char *stem, const char *ext, const char *name, const char *tpl = 0)
{
    char key[sizeof(g_nb_key)];
    snprintf(key, sizeof(key), "%s|%s|%llu", tpl ? tpl : "", name, (unsigned long long)bytes);
    bool going = g_nb && !strcmp(key, g_nb_key);
    if (going && c->job_cancel) {
        nb_drop(c);
        c->job_cancel = false;
        snprintf(o.msg, o.msglen, "Cancelled: nothing was written.");
        return OPE_OK;
    }
    if (!going) {
        nb_drop(c);
        c->job_cancel = false;
        if (!c->fs) {
            snprintf(o.msg, o.msglen, "Cannot create an image: no medium.");
            return OPE_FAILED;
        }
        uint64_t freeb = 0;
        char full[260];
        g_nb_pre_bytes = 0;
        if (tpl) {                                // read + patch the template's blocks before the file is created: a refused template leaves nothing behind
            CoreFile *tf = c->fs->open(tpl, false);
            uint64_t tsize = 0;
            bool tdir = false;
            if (!tf || !c->fs->stat(tpl, &tsize, &tdir) || tdir) {
                if (tf) {
                    c->fs->close(tf);
                }
                snprintf(o.msg, o.msglen, "Cannot read the template.");
                return OPE_FAILED;
            }
            uint32_t avail = tsize / HDT_BLK < HDT_MAX_PREFIX ? (uint32_t)(tsize / HDT_BLK) : HDT_MAX_PREFIX;
            bool rd_ok = tf->read(0, g_nb_pre, avail * HDT_BLK);
            c->fs->close(tf);
            uint32_t prefix = 0;
            if (!rd_ok) {
                snprintf(o.msg, o.msglen, "Cannot read the template.");
                return OPE_FAILED;
            }
            if (hdtpl_apply(g_nb_pre, avail, bytes / HDT_BLK, &prefix, o.msg, o.msglen)) {
                return OPE_FAILED;
            }
            g_nb_pre_bytes = prefix * HDT_BLK;
        }
        // place the (empty) file by the one rule of newfile.h: the file exists afterwards, the zeros are appended in steps
        if (nf_write_new(c->fs, c->media_dir, name, stem, ext, g_nb_zero, 0, full, sizeof(full), o.msg, o.msglen)) {
            return OPE_FAILED;
        }
        snprintf(g_nb_full, sizeof(g_nb_full), "%s", full);
        if (c->fs->free_bytes(full, &freeb) && freeb < bytes) {
            c->fs->remove(full);
            snprintf(o.msg, o.msglen, "Not enough free space for %u MB on that medium.", (unsigned)(bytes >> 20));
            return OPE_FAILED;
        }
        g_nb = c->fs->open(full, true);
        if (!g_nb || !g_nb->writable()) {
            return nb_fail(c, o, "it cannot be opened for writing");
        }
        g_nb_done = 0;
        g_nb_total = bytes;
        snprintf(g_nb_key, sizeof(g_nb_key), "%s", key);
    }
    bool more = true;
    if (g_nb_done == 0 && g_nb_pre_bytes) {       // the template's blocks first (one write of at most 64 KB)
        if (!g_nb->write(0, g_nb_pre, g_nb_pre_bytes)) {
            return nb_fail(c, o, "read-only medium, full, or gone");
        }
        g_nb_done = g_nb_pre_bytes;
    }
    for (uint32_t k = 0; more && k < (c->job_step ? NB_PER_STEP : 0xFFFFFFFFu); k++) {
        uint32_t n = g_nb_total - g_nb_done > NB_CHUNK ? NB_CHUNK : (uint32_t)(g_nb_total - g_nb_done);
        if (!g_nb->write(g_nb_done, g_nb_zero, n)) {
            return nb_fail(c, o, "read-only medium, full, or gone");
        }
        g_nb_done += n;
        more = g_nb_done < g_nb_total;
    }
    if (more) {
        c->job_pct = (int)(g_nb_done * 100 / g_nb_total);
        snprintf(c->job_path, sizeof(c->job_path), "%s", g_nb_full);
        o.more = true;
        o.msg[0] = 0;
        return OPE_OK;
    }
    bool ok = g_nb->sync();
    c->fs->close(g_nb);
    g_nb = 0;
    g_nb_key[0] = 0;
    if (!ok) {
        c->fs->remove(g_nb_full);
        snprintf(o.msg, o.msglen, "Cannot write %s (the medium did not take the last sector).", g_nb_full);
        return OPE_FAILED;
    }
    c->job_pct = 100;
    snprintf(c->job_path, sizeof(c->job_path), "%s", g_nb_full);
    snprintf(o.msg, o.msglen, "Created %s.%s", g_nb_full, g_nb_total == ME_DSK800_BYTES ? " Mount it: the Mac offers to initialize it." :
             g_nb_pre_bytes ? " Mount it and reset: the Mac asks to initialize the new volume." : " Mount it, then initialize it with Apple HD SC Setup.");
    snprintf(c->notice, sizeof(c->notice), "%s", o.msg);
    c->notice_pending = true;
    return OPE_OK;
}
static int op_new_floppy(CoreCtx *c, const OpArgs &a, OpOut &o) { return new_blank(c, a, o, ME_DSK800_BYTES, "blank", ".dsk", a.s(0)); }
static int op_new_hd(CoreCtx *c, const OpArgs &a, OpOut &o) { return new_blank(c, a, o, (uint64_t)a.i(1) << 20, "blank_hd", ".vhd", a.s(0)); }
// S17: "New 20/40/80 MB disk from template" is a TASK now (folder, then the name, default mac_hd_20MB.vhd, never over an existing file; the base's stepped job shows
// "Writing <file>: N %" and cancels): the template is the image chosen with the Library action "Use as template for new disks", else the hard disk that is mounted.
// The old Library actions ran the whole 20-100 s write in one call without a word on the screen.
static char g_tpl[260];
static int op_hd_set_tpl(CoreCtx *c, const OpArgs &a, OpOut &o)
{
    (void)c;
    snprintf(g_tpl, sizeof(g_tpl), "%s", a.s(0));
    snprintf(o.msg, o.msglen, "Template for new disks: %s. Now Tasks > New 20 MB disk from template", nf_base(g_tpl));
    return OPE_OK;
}
static int op_new_hd_tpl(CoreCtx *c, const OpArgs &a, OpOut &o)
{
    const char *tpl = g_tpl[0] ? g_tpl : 0;
    if (!tpl && c->eng) {
        for (int u = 0; u < 2 && !tpl; u++) {
            if (c->eng->sec.unit[u].mounted && c->eng->sec.unit[u].spec[0]) {
                tpl = c->eng->sec.unit[u].spec;
            }
        }
    }
    if (!tpl) {
        snprintf(o.msg, o.msglen, "No template: mount a hard disk that Apple HD SC Setup has initialised, or pick one in the Library with \"Use as template for new disks\".");
        return OPE_FAILED;
    }
    return new_blank(c, a, o, (uint64_t)a.i(1) << 20, "mac_hd", ".vhd", a.s(0), tpl);
}
static const ArgSpec new_hd_tpl_arg[] = { ARG_STRING("path", 255), ARG_INT("mb", 1, 2047) };
static const ArgSpec set_tpl_arg[] = { ARG_PATH("path") };
static const ArgSpec new_floppy_arg[] = { ARG_STRING("path", 255) };
static const ArgSpec new_hd_arg[] = { ARG_STRING("path", 255), ARG_INT("mb", 1, 2047) };
static const char *suggest_dsk(CoreCtx *c)
{
    static char buf[48];
    return c->fs ? (nf_suggest(c->fs, c->media_dir, "blank", ".dsk", buf, sizeof(buf)), buf) : 0;
}
static const char *suggest_vhd(CoreCtx *c)
{
    static char buf[48];
    return c->fs ? (nf_suggest(c->fs, c->media_dir, "blank_hd", ".vhd", buf, sizeof(buf)), buf) : 0;
}
static const char *suggest_tpl(CoreCtx *c, const char *stem)
{
    static char buf[48];
    return c->fs ? (nf_suggest(c->fs, c->media_dir, stem, ".vhd", buf, sizeof(buf)), buf) : 0;
}
static const char *suggest_tpl20(CoreCtx *c) { return suggest_tpl(c, "mac_hd_20MB"); }
static const char *suggest_tpl40(CoreCtx *c) { return suggest_tpl(c, "mac_hd_40MB"); }
static const char *suggest_tpl80(CoreCtx *c) { return suggest_tpl(c, "mac_hd_80MB"); }
static const OpBind new_floppy_bind[] = { B_TEXT("path") };
static const OpBind new_hd20[] = { B_TEXT("path"), B_INT("mb", 20) }, new_hd40[] = { B_TEXT("path"), B_INT("mb", 40) },
                    new_hd80[] = { B_TEXT("path"), B_INT("mb", 80) }, new_hd160[] = { B_TEXT("path"), B_INT("mb", 160) };

static const OpBind hd_unit[] = { B_INT("unit", 0) }, hd_unit2[] = { B_INT("unit", 1) };
static const OpBind tpl20[] = { B_TEXT("path"), B_INT("mb", 20) }, tpl40[] = { B_TEXT("path"), B_INT("mb", 40) }, tpl80[] = { B_TEXT("path"), B_INT("mb", 80) };

static const Task tasks[] = {
    { "Reset",              "machine.cold_reset",  0, 0, true },
    { "Reload ROM, Reset",  "machine.reload_roms", 0, 0, true },
    { "Reset PRAM (zap)",   "macse.pram_zap",      0, 0, true },
    { "Eject floppy",       "macse.eject",         0, 0, false },
    { "Eject floppy 2",     "macse.eject2",        0, 0, false },
    { "Eject hard disk",    "macse.hd_eject",      hd_unit, 1, false },
    { "Eject hard disk 2",  "macse.hd_eject",      hd_unit2, 1, false },
    { "Create blank floppy 800K", "macse.new_floppy", new_floppy_bind, 1, false, "Name of the new floppy image", "macse.suggest.dsk", true },
    { "Create blank hard disk 20 MB",  "macse.new_hd", new_hd20,  2, false, "Name of the new hard disk image", "macse.suggest.vhd", true },
    { "Create blank hard disk 40 MB",  "macse.new_hd", new_hd40,  2, false, "Name of the new hard disk image", "macse.suggest.vhd", true },
    { "Create blank hard disk 80 MB",  "macse.new_hd", new_hd80,  2, false, "Name of the new hard disk image", "macse.suggest.vhd", true },
    { "Create blank hard disk 160 MB", "macse.new_hd", new_hd160, 2, false, "Name of the new hard disk image", "macse.suggest.vhd", true },
    { "New 20 MB disk from template", "macse.new_hd_tpl", tpl20, 2, false, "Name of the new hard disk image", "macse.suggest.tpl20", true },
    { "New 40 MB disk from template", "macse.new_hd_tpl", tpl40, 2, false, "Name of the new hard disk image", "macse.suggest.tpl40", true },
    { "New 80 MB disk from template", "macse.new_hd_tpl", tpl80, 2, false, "Name of the new hard disk image", "macse.suggest.tpl80", true },
};

// S14: the Mac's writes go back to the file (a read only file or the "Floppy Write Protect" setting give a locked disk).
static const FileAction dsk_actions[] = {
    { "Mount floppy", "macse.mount", mount_bind, 1, false },
    { "Mount floppy and reset", "macse.mount_reset", mount_bind, 1, true },
    { "Mount floppy 2", "macse.mount2", mount_bind, 1, false },
    { "Mount floppy 2 and reset", "macse.mount2_reset", mount_bind, 1, true },
};
// S16: a Mac that runs looks for SCSI disks only at start, so the first entries restart it ("... and reset"); the plain ones are for the flashing "?" screen (the ROM keeps looking there).
// "New ... from this template" takes THIS file as the template: a hard disk image that Apple HD SC Setup has initialised (its driver and partition map are copied, nothing of Apple's is in the app).
static const FileAction hd_actions[] = {
    { "Mount hard disk and reset", "macse.hd_mount_reset", mount_bind, 1, true },
    { "Mount hard disk 2 and reset", "macse.hd2_mount_reset", mount_bind, 1, true },
    { "Mount hard disk (no reset)", "macse.hd_mount", mount_bind, 1, false },
    { "Mount hard disk 2 (no reset)", "macse.hd2_mount", mount_bind, 1, false },
    { "Use as template for new disks", "macse.hd_set_tpl", mount_bind, 1, false },
};
static const FileType filetypes[] = { { ".dsk", dsk_actions, 4 }, { ".vhd", hd_actions, 5 }, { ".img", hd_actions, 5 }, { ".hda", hd_actions, 5 } };

static const MediaSlot media[] = {
    { "Floppy", "macse.df0.image", "macse.eject", 0, 0, 0, ".dsk", "Mount floppy", "Create blank floppy 800K", 0 },
    { "Floppy 2", "macse.df1.image", "macse.eject2", 0, 0, 0, ".dsk", "Mount floppy 2", "Create blank floppy 800K", 0 },
    { "Hard disk", "macse.hd.image", "macse.hd_eject", hd_unit, 1, 0, ".vhd", "Mount hard disk and reset", "Create blank hard disk 20 MB,Create blank hard disk 40 MB,Create blank hard disk 80 MB,Create blank hard disk 160 MB", 0 },
    { "Hard disk 2", "macse.hd2.image", "macse.hd_eject", hd_unit2, 1, 0, ".vhd", "Mount hard disk 2 and reset", "Create blank hard disk 20 MB,Create blank hard disk 40 MB,Create blank hard disk 80 MB,Create blank hard disk 160 MB", 0 },
};

static const ReportReg report_regs[] = {
    { "CTRL (b0 hold)", ME_CTRL, 1 }, { "FLOPPY mode", ME_FLOPPY, 1 }, { "STATUS (b2 paused, b3 disk, b4 motor)", ME_STATUS, 1 },
    { "DISK_N (words read from the disk, since mount)", ME_DISK_N, 4 }, { "DISK_X (xor of them)", ME_DISK_X, 2 }, { "DISK_SUM", ME_DISK_SUM, 4 },
    { "FD_STAT (ejects, inserts)", ME_FD_STAT, 4 }, { "FD2_STAT (drive 2 ejects, inserts)", ME_FD2_STAT, 4 }, { "STATUS2 (drive 2: b0 disk, b1 motor)", ME_STATUS2, 1 },
    { "HD_STAT (SCSI writes, reads requested)", ME_HD_STAT, 4 }, { "MBOX_STATUS (b0 pending, b1 write)", ME_MBOX_STATUS, 1 }, { "MBOX_LBA", ME_MBOX_LBA, 4 },
    { "FB_LATEST", ME_FB_LATEST, 1 }, { "FRAME_SEQ", ME_FRAME_SEQ, 1 }, { "FB_OVERRUNS", ME_FB_OVERRUNS, 2 }, { "BAD_LINES", ME_BAD_LINES, 2 },
};

static int op_me_poll(CoreCtx *c, const OpArgs &, OpOut &o)
{
    static uint32_t last;
    static bool disk_was_in[2];
    o.more = engines_poll(c);
    for (int n = 0; n < 2; n++) {   // S14: the Mac ejected the disk (STATUS b3 / STATUS2 b0 fell): what it wrote goes to the file now, not after the idle time (the person may pull the card or mount the image again)
        bool in = fd_in(c, n);
        if (disk_was_in[n] && !in && c->eng && win_name(c, n)) {
            fd_flush(c, 0, 0);
        }
        disk_was_in[n] = in;
    }
    if (drain_service(c, 40)) {
        o.more = true;                          // runs follow each other as fast as the file takes them
    }
    uint32_t now = c->io->now_ms();
    pram_poll(c, now);
    if (g_recheck_ms && (int32_t)(now - g_recheck_ms) >= 0 && c->started && !c->frozen && c->eng && win_name(c, g_recheck_n)) {
        // S11e: the slot's first 256 KB read back again 4 s after the mount (the Mac has read the disk and ejected it by then): does the DDR2 still hold the file?
        char m[160];
        g_recheck_ms = 0;
        if (verify_slot(c, g_recheck_n, m, sizeof(m), 0x40000)) {
            printf("[macse] slot re-check 4 s after the mount: %s\n", m);
        } else {
            printf("[macse] slot re-check 4 s after the mount: first 256 KB still equal to the file\n");
        }
    }
    if (c->started && !c->frozen && now - last >= 10000) {
        last = now;
        uint32_t fc = (uint32_t)c->io->rd(ME_FRAMES) | ((uint32_t)c->io->rd(ME_FRAMES + 1) << 8);
        uint32_t dn = 0, dsum = 0, fds = 0;
        for (int i = 0; i < 4; i++) {
            dn |= (uint32_t)c->io->rd(ME_DISK_N + i) << (8 * i);
            dsum |= (uint32_t)c->io->rd(ME_DISK_SUM + i) << (8 * i);
            fds |= (uint32_t)c->io->rd(ME_FD_STAT + i) << (8 * i);
        }
        uint32_t dx = (uint32_t)c->io->rd(ME_DISK_X) | ((uint32_t)c->io->rd(ME_DISK_X + 1) << 8);
        uint32_t hds = 0;
        for (int i = 0; i < 4; i++) {
            hds |= (uint32_t)c->io->rd(ME_HD_STAT + i) << (8 * i);
        }
        printf("[macse] status %02x frames %u at %u ms; disk words %u xor %04x sum %08x, inserts %u ejects %u; SCSI reads %u writes %u, ring %u (max %u); drain %u runs %u sectors (largest %u) %u ms in file writes\n", (unsigned)c->io->rd(ME_STATUS), (unsigned)fc, (unsigned)now,
               (unsigned)dn, (unsigned)dx, (unsigned)dsum, (unsigned)(fds & 0xFFFF), (unsigned)(fds >> 16), (unsigned)(hds & 0xFFFF), (unsigned)(hds >> 16), (unsigned)hd_ring_count(c), (unsigned)c->io->rd(ME_HD_RING + 2) | ((unsigned)c->io->rd(ME_HD_RING + 3) << 8),
               (unsigned)g_dr_runs, (unsigned)g_dr_secs, (unsigned)g_dr_max, (unsigned)g_dr_ms);
    }
    return OPE_OK;
}

static const MemMap me_mem = { 0, 0, false, "The SE's RAM is in the core's DDR2 window behind a cache; no window of the application reaches it" };

static void macse_register(OpRegistry &r)
{
    r.contributor("macse");
    MEM_OPS(r, me_mem, 0xFFFFFF);
    r.add_op("macse.set_video", video_arg, 1, op_video);
    r.add_op("macse.put_rom", rom_arg, 1, op_put_rom);
    r.add_op("macse.mount", mount_arg, 1, op_mount);
    r.add_op("macse.mount_reset", mount_arg, 1, op_mount_reset);
    r.add_op("macse.mount2", mount_arg, 1, op_mount2);
    r.add_op("macse.mount2_reset", mount_arg, 1, op_mount2_reset);
    r.add_op("macse.hd_mount", mount_arg, 1, op_hd_mount);
    r.add_op("macse.hd_mount_reset", mount_arg, 1, op_hd_mount_reset);
    r.add_op("macse.hd2_mount", mount_arg, 1, op_hd2_mount);
    r.add_op("macse.hd2_mount_reset", mount_arg, 1, op_hd2_mount_reset);
    r.add_op("macse.new_hd_tpl", new_hd_tpl_arg, 2, op_new_hd_tpl);
    r.add_op("macse.hd_set_tpl", set_tpl_arg, 1, op_hd_set_tpl);
    r.add_state("macse.suggest.tpl20", suggest_tpl20);
    r.add_state("macse.suggest.tpl40", suggest_tpl40);
    r.add_state("macse.suggest.tpl80", suggest_tpl80);
    r.add_op("macse.eject", 0, 0, op_eject);
    r.add_op("macse.eject2", 0, 0, op_eject2);
    r.add_op("macse.new_floppy", new_floppy_arg, 1, op_new_floppy);
    r.add_op("macse.new_hd", new_hd_arg, 2, op_new_hd);
    r.add_state("macse.suggest.dsk", suggest_dsk);
    r.add_state("macse.suggest.vhd", suggest_vhd);
    r.add_op("macse.hd_eject", hd_eject_arg, 1, op_hd_eject);
    r.add_op("macse.pram_zap", 0, 0, op_pram_zap);
    r.add_op("macse.poll", 0, 0, op_me_poll);
    r.add_state("macse.df0.image", win_state<0>);
    r.add_state("macse.hd.image", sec_state<0>);
    r.add_state("macse.df1.image", win_state<1>);
    r.add_state("macse.hd2.image", sec_state<1>);
}

// Hold: the disk is announced again only at release (the mode register is a mount event).
static int me_init(CoreCtx *c, char *, int)
{
    fd_collect(c);                              // S14: the floppy's log first: engines_before_hold writes back what is marked
    engines_before_hold(c);
    c->io->wr(ME_CTRL, ME_HOLD);
    c->io->mode_reset(true);
    if (!c->started) {
        pram_restore(c);                        // S17: the saved PRAM goes in before the machine is released (the RTC's bytes are lost at every power-up)
        pram_baseline(c);
    }
    engines_after_hold(c);
    return 0;
}

// Release: the machine runs, then the mounted disk is inserted again (the drive's mode survives a reset in the gateware, this makes it certain).
// unix seconds of a civil date (Howard Hinnant's days_from_civil); the C64U's local time is taken as if it were UTC, which is what a Mac clock shows
static uint32_t unix_of(unsigned y, unsigned m, unsigned d, unsigned hh, unsigned mi, unsigned ss)
{
    int yy = (int)y - (m <= 2 ? 1 : 0);
    int era = (yy >= 0 ? yy : yy - 399) / 400;
    unsigned yoe = (unsigned)(yy - era * 400);
    unsigned doy = (153 * (m > 2 ? m - 3 : m + 9) + 2) / 5 + d - 1;
    unsigned doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    int64_t days = (int64_t)era * 146097 + (int64_t)doe - 719468;
    return (uint32_t)(days * 86400 + hh * 3600 + mi * 60 + ss);
}
// S15: the Mac's RTC (rtc.v) loads its seconds ONCE, at the first release after power-up, from TIME; the register is written here while the core is held (every release: it is
// harmless later, the RTC keeps counting). With the setting off, or a C64U whose clock was never set (wall_time false), TIME = 0 = 1 Jan 1970 as before.
static void clock_load(CoreCtx *c)
{
    uint32_t ts = 0;
    uint8_t t[6];
    if ((c->io->rd(ME_RAM_CFG) & ME_CLOCK_ON) && c->io->wall_time(t) && t[1] >= 1 && t[1] <= 12 && t[2] >= 1) {
        ts = unix_of(2000u + t[0], t[1], t[2], t[3], t[4], t[5]);
    }
    for (int i = 0; i < 4; i++) {
        c->io->wr(ME_TIME + i, (uint8_t)(ts >> (8 * i)));
    }
}

static int me_release(CoreCtx *c, char *, int)
{
    clock_load(c);
    c->io->wr(ME_CTRL, 0);
    c->io->mode_reset(false);
    for (int n = 0; n < 2; n++) {
        if (c->eng && win_name(c, n)) {
            fd_announce(c, n);                  // S14: mode + write enable of the disk that is mounted (S16: in each drive)
        }
    }
    if (!c->started) {
        sec_reannounce(c);                      // S15: the hard disk of the stored mounts is announced once more as the machine starts (the gateware does too, at every reset release)
    }
    return 0;
}

static const char *const caps[] = { "floppy", "mouse" };
static const char ME_ID[4] = { 'M', 'C', 'S', 'E' };   // se_regs.v answers {"E","S","C","M"} (byte 3 first): tools/check_core_id.py compares

static const Setting settings[] = {
    { "Mouse Sensitivity", mouse_sens_names, 16, 7, WHEN_LIVE, "mouse.sens", 0, 1, "input", 0, 0, "Mouse sensitivity" },   // S19: group "input" (T273 D4: the Input tab lists it, descrec refuses the label elsewhere)
    { "Mouse Acceleration", mouse_acc_names, 2, 0, WHEN_LIVE, "mouse.accel", 0, 0, "input", 0, 0, "Mouse acceleration" },
    { "Mouse Speed", mouse_speed_names, 4, 2, WHEN_LIVE, 0, &b_mouse_speed, 0, "input", 0, 0, "Mouse speed" },   // S14: x1..x4 on top of the sensitivity, default x3
    { "Floppy Write Protect", fd_wp_names, 2, 0, WHEN_LIVE, 0, &b_fd_wp, 0, "storage", 0, 0, "Floppy write protect" },
    { "RAM Size (at next reset)", ram_names, 2, 1, WHEN_RESET, 0, &b_ram, 0, 0, 0, 0, "RAM size" },                       // S15: default 4 MB
    { "Set Clock From C64U (at next reset)", clock_names, 2, 1, WHEN_RESET, 0, &b_clock, 0, 0, 0, 0, "Set clock from C64U" },   // S15: the Mac's clock starts at the C64U's date and time
    { "Debug overlay", dbg_ov_names, 4, 0, WHEN_LIVE, 0, &b_dbg_ov, 0, 0, 0, 0, "Debug overlay" },   // S9c: counters drawn on the bottom of the picture, no rebuild needed
    { "Video system", video_names, 3, 0, WHEN_LIVE, "macse.set_video", 0, 0, 0, 0, 0, "Video system" },   // S19: appended last, the stored values of the rows above keep their meaning
};

static CoreDesc make()
{
    CoreDesc d;
    memset(&d, 0, sizeof(d));
    memcpy(d.id, ME_ID, 4);
    d.cor_name = "Macintosh SE";                 // cores/macse/mono/core.toml `name`
    d.title = "Macintosh SE";
    d.short_title = "SE";
    d.folder = "macse";                          // roms/macse: MacSE.rom
    d.store = "Macintosh SE Settings";
    d.min_contract = 1;
    d.roms = roms; d.nroms = 1;
    d.settings = settings; d.nsettings = (int)(sizeof(settings) / sizeof(settings[0]));
    d.tasks = tasks; d.ntasks = (int)(sizeof(tasks) / sizeof(tasks[0]));
    d.filetypes = filetypes; d.nfiletypes = 4;
    d.media = media; d.nmedia = 4;
    // 512 x 342 RGB565 at scale 2 on 1920 x 1080 (x0 448, y0 198); four buffers 0x80000 apart, 1024 bytes a row
    d.video = { 512, 342, 2, 448, 198, 0x01000000u + ME_W_FB, ME_FB_STRIDE_BYTES, 4, ME_FB_LATEST, ME_FRAME_SEQ, ME_FB_BASE, ME_FB_STRIDE, 2 };
    d.freeze = { ME_STATUS, ME_ST_PAUSED, 200, false };
    d.picture_rows = 0x0FE7;                   // the Picture list offers the rows of the host copy hdmi_modes_amiga.vh (0-2, 5-11); same as desc.toml picture_rows
    d.init = me_init;
    d.release = me_release;
    d.reset_ms = 20;
    d.service_op = "macse.poll";
    d.service_period_ms = 5;
    d.register_ops = macse_register;
    d.caps = caps; d.ncaps = 2;
    d.core_id = "macse";
    d.report_regs = report_regs; d.nreport_regs = (int)(sizeof(report_regs) / sizeof(report_regs[0]));
    d.window_media = &floppies;
    d.sector_media = &hard_disk;
    d.media_flush = media_flush_hook;           // S9d / S14: the write-behind ring is empty and the floppy's writes are in its file before a reset / reload lets them go
    d.mouse = &mouse;
    d.hotkeys = &hk_amiga;
    return d;
}

extern const CoreDesc macse_desc;
const CoreDesc macse_desc = make();
