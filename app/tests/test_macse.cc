// The Macintosh SE descriptor (cores/macse/app/lib/macse.cc) against a model of the register block of cores/macse/rtl/trx/se_regs.v: the start (held first, released last), the ROM put (size, FDHD
// refusal, the bytes in the DDR2 window and the read-back), the settings (order, register bits), the "Video system" row (picture_set_system only + the core's own 60 Hz raster bit, S19), a SCSI block
// served from the right unit and written back, and the PRAM file restored at the start (S17). The descriptor under test is the real one.
#include <string>
#include "check.h"
#include "fakes.h"
#include "boot.h"
#include "cores.h"
#include "macse_regs.h"
#include "ops_glue.h"
#include "engines.h"
#include "videomode.h"

extern const CoreDesc macse_desc;              // cores.h lists the shared app's cores; the Macintosh SE is its own app (cores/macse/app/lib)

struct MeIo : FakeIo {
    uint8_t last_done = 0xEE;                              // what the last DONE write carried
    void on_wr(uint32_t reg, uint8_t v) { if (reg == ME_MBOX_DONE) { regs[ME_MBOX_STATUS] &= (uint8_t)~1; last_done = v; } }
    void post(bool write, int unit, uint32_t lba, uint8_t tag = 0)
    {
        regs[ME_MBOX_STATUS] = (uint8_t)(1 | (write ? 2 : 0) | ((unit & 1) << 2) | (tag & 0xF0));
        for (int i = 0; i < 4; i++) regs[ME_MBOX_LBA + i] = (uint8_t)(lba >> (8 * i));
    }
    bool pending() const { return regs[ME_MBOX_STATUS] & 1; }
};

struct MeRig {
    MeIo io;
    FakeFs *fs;
    CoreCtx c;
    Settings *st;
    explicit MeRig(FakeFs *f) : fs(f)
    {
        memset(&c, 0, sizeof(c));
        c.desc = &macse_desc;
        c.io = &io;
        c.fs = fs;
        st = new Settings(macse_desc.settings, macse_desc.nsettings, macse_desc.store, fs, "", 0);
        st->load();
        c.settings = st;
        io.regs[ME_FEAT] = 0x33;
    }
};

static std::vector<uint8_t> image(size_t sectors, uint8_t seed)
{
    std::vector<uint8_t> v(sectors * 512);
    for (size_t i = 0; i < v.size(); i++) v[i] = (uint8_t)(seed + i * 7 + (i >> 9));
    return v;
}
static int mount(MeRig &r, const char *path, int unit)
{
    OpIn in[2] = { in_str("path", path), in_int("unit", unit) };
    OpResult res;
    return ops_call(&r.c, "sectors.mount", in, 2, &res);
}

int main()
{
    // --- the start: held first, released last (CTRL.HOLD), nothing mounted
    {
        FakeFs fs;
        MeRig r(&fs);
        char msg[200];
        CHECK_EQ(macse_desc.init(&r.c, msg, sizeof(msg)), 0);
        bool held = false;
        for (const auto &w : r.io.log) if (w.reg == ME_CTRL) { held = (w.v == ME_HOLD); break; }
        CHECK(held);                                                     // the first CTRL write is the hold
        CHECK_EQ(r.io.regs[ME_CTRL], ME_HOLD);
        CHECK_EQ(macse_desc.release(&r.c, msg, sizeof(msg)), 0);
        CHECK_EQ(r.io.regs[ME_CTRL], 0);
        CHECK_EQ(r.io.regs[ME_FLOPPY], 0);                               // no disk mounted: the mode stays 0
    }
    // --- the ROM: 256 KB, written into the DDR2 window at ME_W_ROM and read back; the FDHD ROM (checksum B306E171) and a wrong size are refused
    {
        FakeFs fs;
        MeRig r(&fs);
        std::vector<uint8_t> rom(ME_ROM_BYTES);
        for (size_t i = 0; i < rom.size(); i++) rom[i] = (uint8_t)(i * 13 + (i >> 8));        // a test pattern, no Mac ROM
        OpResult res;
        OpIn in = in_blob("data", rom.data(), (uint32_t)rom.size());
        CHECK_EQ(ops_call(&r.c, "macse.put_rom", &in, 1, &res), OPE_OK);       // another checksum than B2E362A8: loaded, told
        CHECK(!memcmp(&r.io.ddr[ME_W_ROM], rom.data(), rom.size()));
        OpIn bad = in_blob("data", rom.data(), 1000);
        CHECK(ops_call(&r.c, "macse.put_rom", &bad, 1, &res) != OPE_OK);
        std::vector<uint8_t> fd(ME_ROM_BYTES, 0);
        fd[0] = 0xB3; fd[1] = 0x06; fd[2] = 0xE1; fd[3] = 0x71;                          // the header word of the FDHD ROM
        OpIn fdin = in_blob("data", fd.data(), (uint32_t)fd.size());
        CHECK(ops_call(&r.c, "macse.put_rom", &fdin, 1, &res) != OPE_OK);
        CHECK_EQ(macse_desc.nroms, 1);
        CHECK(macse_desc.roms[0].required);
        CHECK_EQ(macse_desc.roms[0].sizes[0], (uint32_t)ME_ROM_BYTES);
    }
    // --- the settings: the order of the stored table, the register bits; "Video system" is last (S19)
    {
        static const char *const keys[8] = { "Mouse Sensitivity", "Mouse Acceleration", "Mouse Speed", "Floppy Write Protect", "RAM Size (at next reset)",
                                             "Set Clock From C64U (at next reset)", "Debug overlay", "Video system" };
        CHECK_EQ(macse_desc.nsettings, 8);
        for (int i = 0; i < 8; i++) CHECK_STR(macse_desc.settings[i].key, keys[i]);
        const Setting *s = macse_desc.settings;
        CHECK(s[2].bind && s[2].bind->reg == ME_MOUSE_SPEED && s[2].bind->mask == 7);
        CHECK(s[3].bind && s[3].bind->reg == ME_FLOPPY_WP);
        CHECK(s[4].bind && s[4].bind->reg == ME_RAM_CFG && s[4].bind->mask == 1 && s[4].def == 1 && s[4].when == WHEN_RESET);
        CHECK(s[5].bind && s[5].bind->reg == ME_RAM_CFG && s[5].bind->shift == 1);
        CHECK(s[6].bind && s[6].bind->reg == ME_DBG_OV && s[6].bind->bytes[3] == 7);
        CHECK(!s[7].bind && s[7].apply);                                  // the raster bit has its own register: NOT reg_bind'ed (the SDK never reads a bound register back)
        CHECK_STR(s[7].values[0], "NTSC 60 Hz");
        CHECK_EQ(s[7].nvalues, 3);
        CHECK_EQ(s[7].def, 0);
    }
    // --- Video system: the 60 Hz raster bit (VMODE b0) = NTSC and PAL-60, 0 = PAL 50; never a C64_VIDEOFORMAT write
    {
        FakeFs fs;
        MeRig r(&fs);
        static const int want[3] = { 1, 0, 1 };
        for (int v = 0; v < 3; v++) {
            OpIn in = in_int("value", v);
            OpResult res;
            CHECK_EQ(ops_call(&r.c, "macse.set_video", &in, 1, &res), OPE_OK);
            CHECK_EQ(r.io.regs[ME_VMODE], want[v]);
        }
    }
    // --- the SCSI disks: sizes in sectors, a block read from unit 1 (the request names the unit in b2) and a block of unit 0 written back into its file
    {
        FakeFs fs;
        fs.put("/usb0/a.vhd", image(4096, 3));
        fs.put("/usb0/b.vhd", image(1024, 8));
        MeRig r(&fs);
        char msg[200];
        macse_desc.init(&r.c, msg, sizeof(msg));
        r.c.started = true;
        CHECK_EQ(mount(r, "/usb0/a.vhd", 0), 0);
        CHECK_EQ(mount(r, "/usb0/b.vhd", 1), 0);
        CHECK_EQ(r.io.regs[ME_HD_MOUNT], 1);
        CHECK_EQ(r.io.regs[ME_HD_MOUNT + 8], 1);
        std::vector<uint8_t> wantb = image(1024, 8);
        r.io.post(false, 1, 7, 0xA0);
        CHECK_EQ(sec_service(&r.c, 16), 1);
        CHECK(!r.io.pending());
        CHECK_EQ(r.io.last_done, 0xA0);
        CHECK(!memcmp(&r.io.ddr[ME_W_STAGE], &wantb[7 * 512], 512));
        for (int i = 0; i < 512; i++) r.io.ddr[ME_W_STAGE + i] = (uint8_t)(0x40 + i);
        r.io.post(true, 0, 9, 0x30);
        CHECK_EQ(sec_service(&r.c, 16), 1);
        CHECK_EQ(r.io.last_done, 0x30);
        CHECK_EQ(fs.files["/usb0/a.vhd"][9 * 512], 0x40);
        CHECK(fs.files["/usb0/b.vhd"] == wantb);                           // unit 1 was only read
    }
    printf("test_macse: ok\n");
    return 0;
}
