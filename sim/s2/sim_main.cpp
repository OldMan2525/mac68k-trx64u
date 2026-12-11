// S2 sim driver: runs s2_top headless for N frames, captures the 512x342 1-bpp picture from the video outputs
// (pix sampled on ce_pix while de), writes PGM every 50 frames + the last one, prints a hash line per dumped frame.
// usage: Vs2_top <frames> <outdir> +rom_hex=<hexfile> [+rom_slot=1]
#include <cstdio>
#include <cstdint>
#include <cstdlib>
#include <string>
#include <vector>
#include "Vs2_top.h"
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
	Vs2_top *top = new Vs2_top;
	FILE *hf = fopen((outdir + "/hashes_all.txt").c_str(), "w");

	std::vector<uint8_t> cur(W * H, 0);
	int idx = 0, done = 0, partial = 0;
	uint8_t vs_prev = 1;
	uint32_t lastpc = 0;
	uint64_t cyc = 0;
	top->clk = 0;
	top->eval();
	while (done < frames) {
		// values before the rising edge = state of the previous clk
		if (top->ce_pix && top->de && idx < W * H) cur[idx++] = top->pix;
		else if (top->ce_pix && top->de) idx++;
		if (!top->cpu_as_n && (top->cpu_fc == 2 || top->cpu_fc == 6)) lastpc = ((uint32_t)top->cpu_addr) << 1;
		uint8_t vs = top->vsync;
		if (vs_prev && !vs) {                       // vsync falling = start of the next frame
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
			} else if (cyc > 0) partial++;          // power-up partial frame(s)
			idx = 0;
		}
		vs_prev = vs;
		top->clk = 1; top->eval();
		top->clk = 0; top->eval();
		cyc++;
	}
	printf("Reached stop frame %d (clk cycles %llu, partial frames skipped %d)\n", frames, (unsigned long long)cyc, partial);
	if (hf) fclose(hf);
	top->final();
	delete top;
	return 0;
}
