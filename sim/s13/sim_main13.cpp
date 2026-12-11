// S13 driver: runs s13_top (gated machine clock, se_ce + se_mem + se_pixw + DDR2 model) for N frames and reports the CPU rate:
// machine clocks, CPU phi1/phi2 enables, E clock, bus cycles and wait states per video frame and per second of REAL time.
// Base clock: BOARD defined = 34.482759 MHz (29000 ps, the board), else 34.000 MHz as in S5. ui 75 MHz asynchronous.
// usage: Vs13_top <frames> +rom_hex=<hexfile> [+rom_slot=1]
#include <cstdio>
#include <cstdint>
#include <cstdlib>
#include <vector>
#include "Vs13_top.h"
#include "verilated.h"

#ifdef BOARD
static const long TB = 29000;
#else
static const long TB = 29412;
#endif
static const long TU = 13333;

struct Snap { uint64_t t, base; uint32_t mclk, phi1, phi2, ef, as, del, disp; };

int main(int argc, char **argv) {
	Verilated::commandArgs(argc, argv);
	int frames = 300;
	for (int i = 1; i < argc; i++) if (argv[i][0] != '+') { frames = atoi(argv[i]); break; }
	Vs13_top *top = new Vs13_top;
	long nb = TB, nu = TU;
	uint64_t base = 0, tps = 0;
	std::vector<Snap> sn;
	uint8_t vs_prev = 1;
	top->clk = 0; top->mclk = 0; top->ui_clk = 0; top->eval();
	while ((int)sn.size() < frames + 1) {
		if (nu < nb) { top->ui_clk = 1; top->eval(); top->ui_clk = 0; top->eval(); nu += TU; continue; }
		nb += TB; tps += TB;
		top->eval();
		int ce = top->ce;
		base++;
		if (ce) {
			uint8_t vs = top->vsync;
			if (vs_prev && !vs) sn.push_back({tps, base, top->k_mclk, top->k_phi1, top->k_phi2, top->k_efall, top->k_as, top->k_delayed, top->k_disp_phi1});
			vs_prev = vs;
		}
		top->clk = 1; top->mclk = ce; top->eval();
		top->clk = 0; top->mclk = 0; top->eval();
	}
	// frames 0..9 = power-up / reset: statistics from frame 10 to the end
	size_t a = 10, b = sn.size() - 1;
	double nf = b - a;
	double dt = (sn[b].t - sn[a].t) * 1e-12;
	double dm = sn[b].mclk - sn[a].mclk, d1 = sn[b].phi1 - sn[a].phi1, d2 = sn[b].phi2 - sn[a].phi2, de = sn[b].ef - sn[a].ef;
	double das = sn[b].as - sn[a].as, ddel = sn[b].del - sn[a].del;
	uint32_t pmin = ~0u, pmax = 0, mmin = ~0u, mmax = 0;
	for (size_t i = a + 1; i <= b; i++) {
		uint32_t p = sn[i].phi1 - sn[i-1].phi1, m = sn[i].mclk - sn[i-1].mclk;
		if (p < pmin) pmin = p; if (p > pmax) pmax = p; if (m < mmin) mmin = m; if (m > mmax) mmax = m;
	}
	printf("S13 frames %zu..%zu (%.0f frames), real time %.4f s (base %.3f MHz)\n", a, b, nf, dt, 1e6 / TB);
	printf("S13 machine clock: %.0f edges = %.3f MHz real; per frame %.1f (min %u max %u)\n", dm, dm / dt / 1e6, dm / nf, mmin, mmax);
	printf("S13 frame rate: %.4f Hz real (machine-clock frame = %.4f Hz at 31.3344 MHz)\n", nf / dt, 31.3344e6 / (dm / nf));
	printf("S13 CPU phi1: %.1f per frame (min %u max %u) = %.4f MHz machine time, %.4f MHz real time; phi2 per frame %.1f\n", d1 / nf, pmin, pmax, d1 / (dm / 31.3344e6) / 1e6, d1 / dt / 1e6, d2 / nf);
	printf("S13 phi1 per machine clock %.5f (expect 0.25); E clock per frame %.1f (phi1/E = %.3f, expect 10)\n", d1 / dm, de / nf, d1 / de);
	printf("S13 CPU phi1 during display %.2f %% of phi1\n", 100.0 * (sn[b].disp - sn[a].disp) / d1);
	printf("S13 bus cycles (AS) per frame %.1f = %.3f per CPU clock; average %.3f CPU clocks per bus cycle (incl. internal cycles)\n", das / nf, das / d1, d1 / das);
	// AS-low length d in phi1 clocks: d = 2 is a bus cycle without wait states (68000 minimum 4 clocks = 2 with AS low), waits = d - 2
	static const char *cn[4] = {"ROM", "RAM blank", "RAM display", "other(IO/VIA)"};
	double wtot = 0; uint64_t ntot = 0, ndel = 0;
	for (int c = 0; c < 4; c++) {
		uint64_t tot = 0, sum = 0, del = 0, w = 0;
		for (int d = 0; d < 16; d++) { uint32_t n = top->k_hist[(c*16+d)]; tot += n; sum += (uint64_t)n * d; if (d > 2) { del += n; w += (uint64_t)n * (d - 2); } }
		printf("S13 hist %-14s n=%llu (%.1f/frame) mean AS-low %.3f clk, %.1f %% with waits, wait clocks %.1f/frame:", cn[c], (unsigned long long)tot, tot / (double)b, tot ? (double)sum / tot : 0.0, tot ? 100.0 * del / tot : 0.0, w / (double)b);
		for (int d = 0; d < 16; d++) if (top->k_hist[(c*16+d)]) printf(" %d:%u", d, top->k_hist[(c*16+d)]);
		printf("\n");
		wtot += w; ntot += tot; ndel += del;
	}
	printf("S13 all bus cycles (whole run): %.1f %% with wait states; wait clocks %.2f %% of CPU clocks (of which IO/VIA E-clock sync is part)\n", 100.0 * ndel / ntot, 100.0 * wtot / ((double)top->k_phi1));
	printf("S13 se_ce: blocked %u of %llu base clocks = %.2f %% stall, lost %u, lag max %u machine clocks\n", top->st_blocked, (unsigned long long)base, 100.0 * top->st_blocked / base, top->st_lost, top->st_lag_max);
	printf("S13 se_mem: %u accesses, %u misses, %u stalled, st_viol %u\n", top->st_cycles, top->st_miss, top->st_stalled, top->st_viol);
	top->final(); delete top;
	return 0;
}
