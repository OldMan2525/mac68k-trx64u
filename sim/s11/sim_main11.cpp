// S11a driver: the app's sequence (coreapp/macse.cc) against rtl/macse_core.v. Options (+key=value):
//   +rom=<file> +dsk=<file> +frames=N +out=<dir>
//   +mount=F      at frame F: win_mount (zero-fill 1 MB, write the .dsk) then FLOPPY = 2 (macse.mount)
//   +mountreset=1 after the mount: boot_cold_reset (HOLD, 20 ms, release hook: CTRL=0, FLOPPY again)
//   +restart=F    at frame F: the base app's restart: HOLD, [put ROM again if +rerom=1], 20 ms, release
//   +cold=F       at frame F: boot_cold_reset only (HOLD, 20 ms, release), no ROM
//   +ram=0|1     S15: RAM_CFG (0C4) written at every hold (0 = 1 MB, 1 = 4 MB); +time=<unix seconds>: TIME (0C0..0C3) written at every hold (the app's me_init/release)
//   +hdu=0|1      S17: the SCSI unit the +hd image is announced on (0 = ID 6 at 180/184, 1 = ID 5 at 188/18C); the app model checks the unit of every request
//   +hd2=<image>  S17: a second image on the OTHER unit (both disks mounted: the ROM's scan reads ID 6, then ID 5); every request is served from the image of its unit
//   +hd=<image>   S9: the SCSI disk. The image is announced at every hold (sec_reannounce: size in sectors at 184, then 180 = 1) and served by the app model
//                 (5 ms poll, immediately again after a request: read = ddr_write of the sector to the staging sector at 0xA00000, write = ddr_read of it
//                 into the image, then DONE with the tag). The machine side is checked at every machine edge: each word scsi.v is given (hd_wstrobe) against
//                 the image at the sector hd_lba asked for. A +hdwr=1 option flips one byte of the image copy after the run and compares nothing more.
//   +pram=1|2     S17: at the first hold the PRAM staging bytes are loaded into the RTC through the registers (200..213, 220) as the app's restore does: 1 = the gateware's
//                 default PRAM with one byte changed (valid, A8 first byte: the ROM must leave it alone), 2 = zeros (zap: the ROM must re-initialise it). The PRAM and
//                 the Mac's write counter (224) are printed before the load, after it and at the end (`S11 pram:`).
// Output: a status line every 50 frames, PGM every 100 frames and 30 frames after an action.
#include <cstdio>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>
#include "Vs11_top.h"
#include "verilated.h"
#include "Vs11_top___024root.h"
static const int W = 512, H = 342;
static Vs11_top *t;
static const long TB = 29000, TU = 13333, TC = 20000;
static long nb = TB, nu = TU, nc = TC;
static uint64_t cpu_ticks = 0, base_ticks = 0, cyc = 0;
static std::vector<uint8_t> cur(W * H, 0), dsk;
static int idx = 0, frames = 0; static uint8_t vs_prev = 1;
static std::string outdir = ".";
static uint32_t mon_n = 0, mon_bad = 0, mon_first = 0, mon_got = 0, mon_exp = 0, mon_xor = 0; static bool mon_on = false;
static uint32_t lastpc = 0, ejects = 0; static uint8_t ej_prev = 0;
static uint64_t hash(const std::vector<uint8_t> &v) { uint64_t h = 1469598103934665603ULL; for (uint8_t b : v) { h ^= b; h *= 1099511628211ULL; } return h; }
static void write_pgm(const char *tag) {
	char n[256]; snprintf(n, sizeof n, "%s/%s_%04d.pgm", outdir.c_str(), tag, frames);
	FILE *f = fopen(n, "wb"); if (!f) return;
	fprintf(f, "P5\n%d %d\n255\n", W, H); for (uint8_t b : cur) fputc(b ? 255 : 0, f); fclose(f);
}
static uint8_t reg_rd(uint32_t a);
static int pram_mode = 0; static uint8_t pram_pat[20];
static int ovv = 0, ramcfg = -1; static uint32_t unixtime = 0; static bool timeset = false;
static std::vector<uint8_t> hdimg; static bool hd_on = false, in_svc = false; static uint64_t next_svc = 0;
static std::vector<uint8_t> hdimg2; static bool hd2_on = false; static uint32_t hd_nrd_u[2] = {0, 0};
static int hd_unit = 0; static uint32_t hd_wrong_unit = 0;
static uint32_t hd_nrd = 0, hd_nwr = 0, hd_words = 0, hd_bad = 0, hd_cur = 0, hd_first_bad = 0, hd_lastl = 0, hd_ndone = 0; static uint8_t hd_rd_prev = 0, hd_cur_u = 0;
static void hd_svc();
static void mac_probe();
static void status() {
	if (frames % 100 == 0) mac_probe();
	printf("f%d: ins %u motor %u ejects %u running %u pc~%06x, drive bytes %u bad %u xor %02x", frames, t->ins, t->motor, ejects, t->running, lastpc, mon_n, mon_bad, mon_xor & 0xff);
	if (mon_bad) printf(" (first bad at %u got %02x want %02x)", mon_first, mon_got, mon_exp);
	printf(" hash %016llx\n", (unsigned long long)hash(cur)); fflush(stdout);
}
static uint8_t peek(uint32_t off);
static void mac_probe() {   // S15: what the ROM / System left in the Mac's low memory (the DDR2 model's array behind the write-through cache): RAM at window offset 0
	auto lw = [](uint32_t a) { return ((uint32_t)peek(a) << 24) | ((uint32_t)peek(a + 1) << 16) | ((uint32_t)peek(a + 2) << 8) | peek(a + 3); };
	printf("S11 mac: f%d RAM_CFG(set)=%d MemTop(108)=%08x BufPtr(10C)=%08x SoundBase(266)=%08x ScrnBase(824)=%08x Time(20C)=%08x (unix %u)\n", frames, ramcfg, lw(0x108), lw(0x10C), lw(0x266), lw(0x824), lw(0x20C), lw(0x20C) - 2082844800u);
}
static int shot_at = -1;
static void step() {
	// next edge: base, ui or cpu
#ifdef REAL
	if (nu <= nb && nu <= nc) { t->ui_clk = 1; t->eval(); t->ui_clk = 0; t->eval(); nu += TU; return; }
	if (nc <= nb) { t->eval(); bool acc = t->h_req && t->h_ack; t->cpu_clk = 1; t->eval(); t->cpu_clk = 0; if (acc) t->h_req = 0; t->eval(); nc += TC; cpu_ticks++; return; }
#else
	if (nu <= nb && nu <= nc) { t->eval(); bool acc = t->h_req && t->h_ack; t->ui_clk = 1; t->eval(); t->ui_clk = 0; if (acc) t->h_req = 0; t->eval(); nu += TU; return; }
	if (nc <= nb) { t->cpu_clk = 1; t->eval(); t->cpu_clk = 0; t->eval(); nc += TC; cpu_ticks++; return; }
#endif
	nb += TB; t->eval(); int ce = t->ce_o; base_ticks++;
	if (ce) {
		if (t->mon_ack && mon_on) {
			uint32_t a = t->mon_addr; uint8_t d = t->mon_data; mon_n++; mon_xor ^= d;
			uint8_t e = a < dsk.size() ? dsk[a] : 0;
			if (mon_n <= 12) printf("S11 drive[%u] addr %06x got %02x want %02x\n", mon_n, a, d, e);
			if (d != e) { if (!mon_bad) { mon_first = a; mon_got = d; mon_exp = e; } mon_bad++; }
		}
		uint8_t ej = t->ejectp & 1; if (ej && !ej_prev) ejects++; ej_prev = ej;
		if (t->ce_pix && t->de && idx < W * H) cur[idx++] = t->pix; else if (t->ce_pix && t->de) idx++;
		if (!t->cpu_as_n && (t->cpu_fc == 2 || t->cpu_fc == 6)) lastpc = ((uint32_t)t->cpu_addr) << 1;
		uint8_t vs = t->vsync;
		if (vs_prev && !vs) {
			if (cyc > 0 && idx == W * H) {
				frames++;
				if (frames % 50 == 0) status();
				if (frames % 100 == 0 || frames == shot_at) write_pgm("f");
			}
			idx = 0;
		}
		vs_prev = vs; cyc++;
	}
	if (hd_on && ce) {
		uint8_t r = t->hd_rd_o; if (r && !hd_rd_prev && !t->hd_ack_o) { hd_cur = t->hd_lba_o; hd_lastl = hd_cur; hd_cur_u = t->hd_u_o; } hd_rd_prev = r;
		if (t->hd_str_o) {
			uint32_t a = t->hd_a_o; uint16_t d = t->hd_d_o; uint64_t o = (uint64_t)hd_cur * 512 + 2 * a;
			const std::vector<uint8_t> &im = (hd_cur_u == (uint8_t)hd_unit) ? hdimg : hdimg2;
			uint16_t e = o + 1 < im.size() ? (uint16_t)(im[o] | (im[o + 1] << 8)) : 0; hd_words++;
			if (d != e) { if (!hd_bad) hd_first_bad = hd_cur * 256 + a; hd_bad++; }
		}
	}
	t->clk = 1; t->eval(); t->clk = 0; t->eval();
	if (hd_on && !in_svc && base_ticks >= next_svc) { in_svc = true; hd_svc(); in_svc = false; }
}
static void cpu_wait(int n) { uint64_t e = cpu_ticks + n; while (cpu_ticks < e) step(); }
static void ms_wait(double ms) { uint64_t e = base_ticks + (uint64_t)(ms * 34482.759); while (base_ticks < e) step(); }
static void run_to(int f) { while (frames < f) step(); }
static void reg_wr(uint32_t a, uint8_t v) {
	t->cw_addr = a; t->cw_wdata = v; t->cw_we = 1; cpu_wait(1); t->cw_we = 0; cpu_wait(6);
}
static uint8_t reg_rd(uint32_t a) {
	t->cw_addr = a; t->cw_re = 1; cpu_wait(1); t->cw_re = 0; cpu_wait(6); return t->cw_rdata;
}
// c->io->ddr_write(off, p, n): 32-bit stores, one every 8 cpu clocks (posted CPU stores)
static void ddr_write(uint32_t off, const uint8_t *p, uint32_t n) {
	for (uint32_t i = 0; i < n; i += 4) {
		uint32_t d = 0; uint32_t m = 0;
		for (int k = 0; k < 4 && i + k < n; k++) { d |= (uint32_t)p[i + k] << (8 * k); m |= 1u << k; }
		t->h_addr = off + i; t->h_data = d; t->h_mask = m; t->h_req = 1;
		while (t->h_req) step();
		cpu_wait(8);
	}
}
// backdoor read of the window byte (the DDR2 model's array)
static const uint32_t ME_W_STAGE = 0xA00000;
static uint8_t peek(uint32_t off) { uint32_t b = 0x01000000u + off; auto &w = t->rootp->s11_top__DOT__ddr__DOT__mem[b >> 4]; uint32_t k = b & 15; return (w.m_storage[k >> 2] >> (8 * (k & 3))) & 0xff; }
static void pram_show(const char *what) {
	printf("S11 pram: %s cnt %u:", what, reg_rd(0x224)); for (int i = 0; i < 20; i++) printf(" %02x", reg_rd(0x200 + i)); printf("\n");
}
static bool pram_same() { for (int i = 0; i < 20; i++) if (reg_rd(0x200 + i) != pram_pat[i]) return false; return true; }
static void hd_announce() {                                   // sec_reannounce / announce: the size (sectors, FEATURES b5), then MOUNT = 1
	uint32_t n = (uint32_t)(hdimg.size() / 512);
	for (int i = 0; i < 4; i++) reg_wr(0x184 + 8 * hd_unit + i, (uint8_t)(n >> (8 * i)));
	reg_wr(0x180 + 8 * hd_unit, 1);
	if (hd2_on) {
		int u2 = 1 - hd_unit; uint32_t n2 = (uint32_t)(hdimg2.size() / 512);
		for (int i = 0; i < 4; i++) reg_wr(0x184 + 8 * u2 + i, (uint8_t)(n2 >> (8 * i)));
		reg_wr(0x180 + 8 * u2, 1);
	}
}
static void hd_svc() {                                        // sec_service / serve_one
	uint8_t st = reg_rd(0x1A0);
	if (!(st & 1)) { next_svc = base_ticks + 172414; return; }  // 5 ms
	bool wr = (st & 2) != 0; uint32_t lba = 0; int su = (st >> 2) & 1; std::vector<uint8_t> &img = (su == hd_unit) ? hdimg : hdimg2; hd_nrd_u[su]++;
	if (su != hd_unit && !hd2_on) hd_wrong_unit++;
	for (int i = 3; i >= 0; i--) lba = (lba << 8) | reg_rd(0x1A4 + i);
	uint8_t sec[512]; uint64_t off = (uint64_t)lba * 512;
	if (wr) {
		for (int i = 0; i < 512; i++) sec[i] = peek(ME_W_STAGE + i);
		if (off + 512 <= img.size()) memcpy(img.data() + off, sec, 512);
		hd_nwr++;
	} else {
		memset(sec, 0, sizeof sec); if (off + 512 <= img.size()) memcpy(sec, img.data() + off, 512);
		ddr_write(ME_W_STAGE, sec, 512); hd_nrd++;
	}
	reg_wr(0x1A8, st & 0xF0); hd_ndone++;
	next_svc = base_ticks + 3448;                              // 0.1 ms: the next one at once
}
static std::vector<uint8_t> rd_file(const std::string &p) {
	std::vector<uint8_t> v; FILE *f = fopen(p.c_str(), "rb"); if (!f) { fprintf(stderr, "FATAL: %s\n", p.c_str()); exit(1); }
	uint8_t b[65536]; size_t n; while ((n = fread(b, 1, sizeof b, f)) > 0) v.insert(v.end(), b, b + n); fclose(f); return v;
}
static const uint32_t ME_CTRL = 0x0A0, ME_FLOPPY = 0x0A4, ME_STATUS = 0x0A8, ME_W_ROM = 0x880000, ME_W_DF0 = 0x500000;
static std::vector<uint8_t> rom;
static bool mounted = false;
static void put_rom() { ddr_write(ME_W_ROM, rom.data(), rom.size()); }
static void hold() { reg_wr(ME_CTRL, 1); t->reset_req = 1; if (ramcfg >= 0) reg_wr(0x0C4, (uint8_t)ramcfg); if (timeset) for (int i = 0; i < 4; i++) reg_wr(0x0C0 + i, (uint8_t)(unixtime >> (8 * i))); if (hd_on) hd_announce(); }                                   // me_init: CTRL = HOLD, mode_reset(true)
static void release() { reg_wr(ME_CTRL, 0); t->reset_req = 0; cpu_wait(2); if (mounted) reg_wr(ME_FLOPPY, 2); }   // me_release
static void win_mount() {
	static uint8_t z[4096]; memset(z, 0, sizeof z);
	for (uint32_t o = 0; o < 0x100000; o += sizeof z) ddr_write(ME_W_DF0 + o, z, sizeof z);
	for (uint32_t o = 0; o < dsk.size(); o += 4096) ddr_write(ME_W_DF0 + o, dsk.data() + o, 4096);
	mounted = true; mon_n = mon_bad = mon_xor = 0; mon_on = true;
	reg_wr(ME_FLOPPY, 2);
}
int main(int argc, char **argv) {
	Verilated::commandArgs(argc, argv);
	std::string romf, dskf; int total = 700, mount = -1, restart = -1, cold = -1, mountreset = 0, rerom = 1;
	for (int i = 1; i < argc; i++) {
		const char *a = argv[i];
		if (!strncmp(a, "+rom=", 5)) romf = a + 5; else if (!strncmp(a, "+dsk=", 5)) dskf = a + 5; else if (!strncmp(a, "+out=", 5)) outdir = a + 5;
		else if (!strncmp(a, "+frames=", 8)) total = atoi(a + 8); else if (!strncmp(a, "+mount=", 7)) mount = atoi(a + 7);
		else if (!strncmp(a, "+restart=", 9)) restart = atoi(a + 9); else if (!strncmp(a, "+cold=", 6)) cold = atoi(a + 6);
		else if (!strncmp(a, "+pram=", 6)) pram_mode = atoi(a + 6); else if (!strncmp(a, "+hd2=", 5)) { hdimg2 = rd_file(a + 5); hd2_on = true; } else if (!strncmp(a, "+hdu=", 5)) hd_unit = atoi(a + 5); else if (!strncmp(a, "+hd=", 4)) { hdimg = rd_file(a + 4); hd_on = true; } else if (!strncmp(a, "+mountreset=", 12)) mountreset = atoi(a + 12); else if (!strncmp(a, "+rerom=", 7)) rerom = atoi(a + 7); else if (!strncmp(a, "+ov=", 4)) ovv = atoi(a + 4);
		else if (!strncmp(a, "+ram=", 5)) ramcfg = atoi(a + 5); else if (!strncmp(a, "+time=", 6)) { unixtime = (uint32_t)strtoul(a + 6, 0, 10); timeset = true; }
	}
	rom = rd_file(romf); if (!dskf.empty()) dsk = rd_file(dskf);
	t = new Vs11_top; t->clk = t->ui_clk = t->cpu_clk = 0; t->reset_req = t->pause_req = 0; t->cw_we = t->cw_re = 0; t->h_req = 0; t->eval();
	cpu_wait(40);
	// the app's start: the core is held (CTRL.HOLD = 1 after power-up); hold, put ROM, release
	printf("S11 start: CTRL=%02x STATUS=%02x\n", reg_rd(ME_CTRL), reg_rd(ME_STATUS));
	hold(); put_rom();
	if (pram_mode) {
		pram_show("power-up state");
		for (int i = 0; i < 20; i++) pram_pat[i] = reg_rd(0x200 + i);
		if (pram_mode == 1) pram_pat[12] ^= 0x55; else memset(pram_pat, 0, sizeof pram_pat);
		for (int i = 0; i < 20; i++) reg_wr(0x200 + i, pram_pat[i]);
		reg_wr(0x220, 1); ms_wait(1);
		pram_show("after the load (the machine clock is stopped while the core is held: the RTC takes the bytes at the first clock after the release)");
	}
	{ int bad = 0; for (uint32_t i = 0; i < rom.size(); i++) if (peek(ME_W_ROM + i) != rom[i]) { if (!bad) printf("S11 ROM mismatch at %u: %02x vs %02x\n", i, peek(ME_W_ROM + i), rom[i]); bad++; } printf("S11 ROM backdoor check: %d bad bytes; first 8: %02x %02x %02x %02x %02x %02x %02x %02x\n", bad, peek(ME_W_ROM), peek(ME_W_ROM+1), peek(ME_W_ROM+2), peek(ME_W_ROM+3), peek(ME_W_ROM+4), peek(ME_W_ROM+5), peek(ME_W_ROM+6), peek(ME_W_ROM+7)); }
	ms_wait(20); release(); if (ovv) reg_wr(0x0A6, ovv);               // S9c: +ov=1 floppy/memory words, +ov=3 SCSI hard disk words
	printf("S11 start done at base tick %llu; STATUS=%02x\n", (unsigned long long)base_ticks, reg_rd(ME_STATUS));
	int next_act = 0;
	while (frames < total) {
		int stop = total;
		if (mount >= 0 && !mounted) stop = mount; else if (restart >= 0) stop = restart; else if (cold >= 0) stop = cold;
		run_to(stop);
		if (frames >= total) break;
		if (mount >= 0 && !mounted) {
			printf("S11 action: win_mount + FLOPPY at f%d\n", frames); win_mount(); shot_at = frames + 30;
			if (mountreset) { hold(); ms_wait(20); release(); printf("S11 action: cold reset after mount\n"); }
			mount = -1;
		} else if (restart >= 0) {
			printf("S11 action: restart (hold%s, 20 ms, release) at f%d\n", rerom ? ", put ROM" : "", frames);
			hold(); if (rerom) put_rom(); ms_wait(20); release(); shot_at = frames + 30; restart = -1;
		} else if (cold >= 0) {
			printf("S11 action: cold reset at f%d\n", frames); hold(); ms_wait(20); release(); shot_at = frames + 30; cold = -1;
		}
		(void)next_act;
	}
	write_pgm("end"); status();
	printf("S11 se_mem: ui_lat_max %u ui_lat_gt40 %u st_age_max %u st_viol %u\n", t->rootp->s11_top__DOT__dut__DOT__ui_lat_max, t->rootp->s11_top__DOT__dut__DOT__ui_lat_gt, t->rootp->s11_top__DOT__dut__DOT__st_age_max, t->rootp->s11_top__DOT__dut__DOT__st_viol);
	if (!dsk.empty()) { uint32_t bad = 0, first = 0; for (uint32_t i = 0; i < dsk.size(); i++) if (peek(ME_W_DF0 + i) != dsk[i]) { if (!bad) first = i; bad++; } printf("S11 slot backdoor check at end: %u bad bytes (first %u)\n", bad, first); }
	if (hd_on) { printf("S11 hd: unit %d, requests for the wrong unit %u, app served %u reads, %u writes; machine side: %u words strobed into scsi.v, %u differ from the image (first at word %u); last lba %u; requests per unit: ID 6 %u, ID 5 %u\n", hd_unit, hd_wrong_unit, hd_nrd, hd_nwr, hd_words, hd_bad, hd_first_bad, hd_lastl, hd_nrd_u[0], hd_nrd_u[1]); }
	if (pram_mode) {
		bool same = pram_same();
		pram_show("at the end");
		printf("S11 pram: mode %d: PRAM %s the loaded bytes after the boot (%s)\n", pram_mode, same ? "=" : "differs from", pram_mode == 1 ? (same ? "OK: the ROM kept a valid PRAM" : "FAIL") : (!same ? "OK: the ROM re-initialised the zapped PRAM" : "FAIL"));
	}
	mac_probe();
	printf("S11 end: STATUS=%02x FLOPPY=%02x\n", reg_rd(ME_STATUS), reg_rd(ME_FLOPPY));
	for (int sel = 0; sel < 22; sel++) { reg_wr(0x0B8, sel); uint32_t v = 0; for (int k = 0; k < 4; k++) v |= (uint32_t)reg_rd(0x0BC + k) << (8 * k); printf("S11 STAT[%d] = %u (0x%08x)\n", sel, v, v); }
	t->final(); delete t; return 0;
}
