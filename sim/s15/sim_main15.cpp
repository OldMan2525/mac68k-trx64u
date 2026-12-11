// S15 sound / RAM size bench driver. usage: Vs15_top +rom_hex=<file> +big=0|1 +frames=N [+expect=square|constant|nosquare] +amp=<machine audio amplitude> +const=<value>
// Runs s15_top (SE machine + micro ROM + se_audio) and checks (frames after the first 12 = after the machine's reset sequence and the buffer fill):
//  1. RAM probes the micro ROM left at 0x300..0x306: big=1 -> 1111 2222 3333 4444 (four different words), big=0 -> 4444 x4 (mirrors of 1 MB).
//  2. the machine's `audio` (11 bit signed, one new value per scan line): square = runs of +amp and -amp of 183..187 lines each (370 buffer words, the VIA volume applied);
//     constant = one value only; nosquare = NOT that square wave.
//  3. se_audio's 24 bit output follows it (square only): peaks within 0.85..1.2 of amp x 16 x 256 (the DC blocker, 170 ms, is still settling at frame 36: up to 15 % one-sided), the sign changes twice a frame (+-10 %), the fraction of the time
//     it is above half the peak is 35..55 %; (constant): the output settles to ~0 (|out| < 5 % of the machine's level x 4096).
#include <cstdio>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <cmath>
#include <vector>
#include <string>
#include "Vs15_top.h"
#include "verilated.h"
#include "Vs15_top___024root.h"

int main(int argc, char **argv) {
	Verilated::commandArgs(argc, argv);
	int big = 0, frames = 60, amp = 784, cval = 889; std::string expect = "square";
	for (int i = 1; i < argc; i++) {
		const char *a = argv[i];
		if (!strncmp(a, "+big=", 5)) big = atoi(a + 5); else if (!strncmp(a, "+frames=", 8)) frames = atoi(a + 8);
		else if (!strncmp(a, "+expect=", 8)) expect = a + 8; else if (!strncmp(a, "+amp=", 5)) amp = atoi(a + 5); else if (!strncmp(a, "+const=", 7)) cval = atoi(a + 7);
	}
	Vs15_top *t = new Vs15_top;
	t->mem_big = big; t->clk = 0; t->mclk = 0; t->sample_en = 0; t->eval();
	const double Tc = 1e12 / 31334400.0, Tm = 1e12 / 12288000.0;       // ps
	double nc = Tc, nm = Tm; uint64_t mcnt = 0, cc = 0;
	int fr = 0, vs_prev = 1;
	int prev = 0; bool havep = false; uint64_t run_start = 0;
	struct Run { int v; double lines; }; std::vector<Run> runs;
	std::vector<int> hist_vals;
	long A = (long)amp * 16 * 256; long maxo = -(1L << 40), mino = (1L << 40); uint64_t nhi = 0, nlo = 0, nsmp = 0; int cross = 0; int so = 0;
	long maxabs = 0;
	uint64_t sprev = 0;
	while (fr < frames) {
		if (nc <= nm) {
			t->clk = 1; t->eval(); t->clk = 0; t->eval(); nc += Tc; cc++;
			int vs = t->vsync;
			if (vs_prev && !vs) fr++;
			vs_prev = vs;
			if (fr >= 12) {
				int v = (int)t->audio; if (v & 0x400) v -= 0x800;
				if (!havep) { prev = v; havep = true; run_start = cc; }
				else if (v != prev) { runs.push_back({prev, (double)(cc - run_start) / 1408.0}); prev = v; run_start = cc; }
			}
		} else {
			// mclk edge; sample_en is one mclk cycle in 256
			t->sample_en = ((mcnt & 255) == 0); mcnt++;
			t->mclk = 1; t->eval(); t->mclk = 0; t->eval(); nm += Tm;
			if (t->sample_en && fr >= 36) {                           // the output, once per host frame (48 kHz), after the DC blocker's settling
				long o = (long)(int32_t)(t->audio_l << 8) >> 8; nsmp++;
				if (o > maxo) maxo = o; if (o < mino) mino = o; if (labs(o) > maxabs) maxabs = labs(o);
				int s = o > A / 4 ? 1 : o < -(A / 4) ? -1 : 0;
				if (s != 0 && so != 0 && s != so) cross++;
				if (s != 0) so = s;
				if (o > A / 2) nhi++; if (o < -(A / 2)) nlo++;
			}
		}
	}
	// RAM probes (s2_mem array, words)
	auto &M = t->rootp->s15_top__DOT__mem__DOT__mem;
	uint16_t r0 = M[0x300 / 2], r1 = M[0x302 / 2], r2 = M[0x304 / 2], r3 = M[0x306 / 2], mark = M[0x310 / 2];
	printf("S15 ram: big=%d probes %04x %04x %04x %04x mark %04x\n", big, r0, r1, r2, r3, mark);
	int fail = 0;
	bool ram_ok = big ? (r0 == 0x1111 && r1 == 0x2222 && r2 == 0x3333 && r3 == 0x4444) : (r0 == 0x4444 && r1 == 0x4444 && r2 == 0x4444 && r3 == 0x4444);
	if (!ram_ok || mark != 0x5A5A) { printf("S15 FAIL ram probes\n"); fail++; }
	// audio runs
	int nrun = (int)runs.size();
	printf("S15 audio: %d runs after frame 12; first:", nrun);
	for (int i = 0; i < nrun && i < 8; i++) printf(" %+d x %.1f", runs[i].v, runs[i].lines);
	printf("\n");
	int good = 0, bad = 0;
	for (size_t i = 1; i + 1 < runs.size(); i++) {                          // inner runs only
		bool ok = (runs[i].v == amp || runs[i].v == -amp) && runs[i].lines > 183.0 && runs[i].lines < 187.0;
		if (ok) good++; else bad++;
	}
	if (expect == "square") {
		if (good < 8 || bad != 0) { printf("S15 FAIL machine audio is not the written square wave (%d good runs, %d bad)\n", good, bad); fail++; }
		double perframe = (double)cross / ((double)nsmp / 800.8);
		double fhi = (double)nhi / nsmp;
		printf("S15 se_audio: out max %ld min %ld (expected +-%ld), %llu samples, sign changes %d (%.2f / frame), above half peak %.1f %%\n", maxo, mino, A, (unsigned long long)nsmp, cross, perframe, 100.0 * fhi);
		if (!(maxo > 0.85 * A && maxo < 1.2 * A && mino < -0.85 * A && mino > -1.2 * A)) { printf("S15 FAIL se_audio peaks\n"); fail++; }
		if (!(perframe > 1.8 && perframe < 2.2)) { printf("S15 FAIL se_audio sign changes per frame\n"); fail++; }
		if (!(fhi > 0.35 && fhi < 0.55)) { printf("S15 FAIL se_audio duty\n"); fail++; }
	} else if (expect == "constant") {
		bool c1 = (nrun == 0) && prev == cval;
		printf("S15 audio: constant %d (expected %d): %s\n", prev, cval, c1 ? "yes" : "NO");
		long lim = (long)labs(cval) * 4096 / 20;
		printf("S15 se_audio: max |out| %ld (limit %ld)\n", maxabs, lim);
		if (!c1 || maxabs > lim) { printf("S15 FAIL constant\n"); fail++; }
	} else {                                                                 // nosquare: the control
		if (good >= 8 && bad == 0) { printf("S15 CONTROL-FAIL: the square wave appeared although the buffer is elsewhere\n"); fail++; }
	}
	printf("S15 run big=%d expect=%s: %s\n", big, expect.c_str(), fail ? "FAIL" : "PASS");
	t->final(); delete t; return fail ? 1 : 0;
}
