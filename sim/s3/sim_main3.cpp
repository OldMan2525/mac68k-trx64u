// S3 sim driver: runs s3_top (gated machine clock, se_mem + DDR2 model, 34 MHz base / 75 MHz ui) headless for N frames, captures the 512x342 1-bpp picture from the video outputs
// (pix sampled on ce_pix while de), writes PGM every 50 frames + the last one, prints a hash line per dumped frame.
// usage: Vs3_top <frames> <outdir> +rom_hex=<hexfile> [+rom_slot=1]
#include <cstdio>
#include <cstdint>
#include <cstdlib>
#include <string>
#include <vector>
#include "Vs3_top.h"
#include "verilated.h"

static const int W = 512, H = 342;

static uint64_t fnv(const std::vector<uint8_t> &v) {
	uint64_t h = 1469598103934665603ULL;
	for (uint8_t b : v) { h ^= b; h *= 1099511628211ULL; }
	return h;
}

static void write_pgm(const std::string &path, const std::vector<uint8_t> &v) {
	FILE *f = fopen(path.c_str(), "wb");
	if (!f) { fprintf(stderr, "FATAL: cannot write %s\n", path.c_str()); exit(1); }
	fprintf(f, "P5\n%d %d\n255\n", W, H);
	for (uint8_t b : v) fputc(b ? 255 : 0, f);
	fclose(f);
}

int main(int argc, char **argv) {
	Verilated::commandArgs(argc, argv);
	int frames = 400;
	std::string outdir = ".";
	int pos = 0;
	for (int i = 1; i < argc; i++) {
		if (argv[i][0] == '+') continue;
		if (pos == 0) frames = atoi(argv[i]);
		else if (pos == 1) outdir = argv[i];
		pos++;
	}
	Vs3_top *top = new Vs3_top;
	FILE *hf = fopen((outdir + "/hashes_all.txt").c_str(), "w");

	std::vector<uint8_t> cur(W * H, 0);
	int idx = 0, done = 0, partial = 0;
	uint8_t vs_prev = 1;
	uint32_t lastpc = 0;
	uint64_t cyc = 0;
	// clocks on a picosecond grid: base 34 MHz, ui 75 MHz (asynchronous). A machine edge = base edge with ce = 1 (mclk pulses with clk).
	// the machine edge enable is rtl/se_ce.v (S4); RATIO is only for the headroom figure.
	const double RATIO = 31.3344 / 34.0;
	const long TB = 29412, TU = 13333;
	long nb = TB, nu = TU;
	uint64_t base = 0, blocked = 0, run = 0, run_max = 0, runs_long = 0;
	top->clk = 0; top->mclk = 0; top->ui_clk = 0;
	top->eval();
	while (done < frames) {
		if (nu < nb) {
			top->ui_clk = 1; top->eval(); top->ui_clk = 0; top->eval();
			nu += TU;
			continue;
		}
		nb += TB;
		top->eval();
		int ce = top->ce;
		base++;
		if (top->stall) { run++; if (run > run_max) run_max = run; }
		else { if (run > 40) runs_long++; run = 0; }
		if (ce) {
			// values before the rising edge = state of the previous machine edge
			if (top->ce_pix && top->de && idx < W * H) cur[idx++] = top->pix;
			else if (top->ce_pix && top->de) idx++;
			if (!top->cpu_as_n && (top->cpu_fc == 2 || top->cpu_fc == 6)) lastpc = ((uint32_t)top->cpu_addr) << 1;
			uint8_t vs = top->vsync;
			if (vs_prev && !vs) {
				if (cyc > 0 && idx == W * H) {
					done++;
					uint64_t h = fnv(cur);
					if (hf) fprintf(hf, "%d %016llx\n", done, (unsigned long long)h);
					if (done % 50 == 0 || done == frames) {
						char name[64];
						snprintf(name, sizeof name, "/f_%04d.pgm", done);
						write_pgm(outdir + name, cur);
						printf("FRAME %d hash %016llx pc ~%06x\n", done, (unsigned long long)h, lastpc);
						fflush(stdout);
					}
				} else if (cyc > 0) partial++;
				idx = 0;
			}
			vs_prev = vs;
			cyc++;
		}
		top->clk = 1; top->mclk = ce; top->eval();
		top->clk = 0; top->mclk = 0; top->eval();
	}
	printf("Reached stop frame %d (machine edges %llu, base clocks %llu, partial frames skipped %d)\n", frames, (unsigned long long)cyc, (unsigned long long)base, partial);
	printf("S3 se_mem: %u accesses, %u misses, %u prefetches, %u writes, %u stalled accesses, st_viol %u, st_age_max %u\n",
	       top->st_cycles, top->st_miss, top->st_pf, top->st_writes, top->st_stalled, top->st_viol, top->st_age_max);
	blocked = top->st_blocked;
	printf("S3 stall: %llu base clocks blocked = %.2f %% of real time (NCO headroom %.2f %%), longest stall run %llu base clocks (%.2f us), runs > 40 clocks: %llu, largest lag %u machine clocks (%.2f us), lost %u\n",
	       (unsigned long long)blocked, 100.0 * blocked / base, 100.0 * (1 - RATIO), (unsigned long long)run_max, run_max * 0.029412, (unsigned long long)runs_long, (unsigned)top->st_lag_max, top->st_lag_max / 31.3344, top->st_lost);
	if (hf) fclose(hf);
	top->final();
	delete top;
	return 0;
}
