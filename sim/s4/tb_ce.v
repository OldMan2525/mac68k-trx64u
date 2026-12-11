// S4 clock check: se_ce + a BUFGCE model, the gated machine clock measured over a window of WIN_US us of simulated time against the
// bench's own picosecond axis (not against a DUT counter). Pattern of atarist-trx64u sim/s5/tb_clk.v.
//   FB_HZ        base clock in Hz (34482759 = 1000/29 MHz, or 34000000)
//   VMODE        0..3: sets the host's sys_clk model (31.527778 / 32.725694 / 32.765152 / 31.584821 MHz). The SE clocks must not depend
//                on it (base clock from the crystal); the bench measures sys_clk too, so a run proves the mode was different.
//   HOLD_START   0 = no stalls; else stall bursts (se_mem's stall) start with HOLD_START/65536 per base clock, 1..HOLD_MAX clocks long
//   FTW_ERR_PPM  negative control: FTW off by this many ppm (200 ppm must be caught by the 100 ppm limit)
// PASS: |error| <= 100 ppm, gated edges = ce samples = st_edges, lost = 0, lag max <= LAG_LIMIT machine clocks.
// Then a pause test: pause for 55 us (1725 machine clocks): no edge, and no debt (lag after it stays far below 1725: only stall bursts).
// The window starts and ends at a base clock where se_ce owes nothing (lag == 0).
`timescale 1ps / 1fs
module tb_ce;
    parameter integer FB_HZ       = 34482759;
    parameter integer VMODE       = 0;
    parameter integer HOLD_START  = 0;
    parameter integer HOLD_MAX    = 40;
    parameter integer FTW_ERR_PPM = 0;
    parameter integer WIN_US      = 20000;
    parameter integer LAG_LIMIT   = 2000;           // 64 us of debt
    parameter real    F_SE        = 31.3344;        // MHz = 4 x 7.8336

    localparam real FB   = FB_HZ / 1.0e6;
    localparam real FSYS = (VMODE == 0) ? 31.527778 : (VMODE == 1) ? 32.725694 : (VMODE == 2) ? 32.765152 : 31.584821;
    localparam [31:0] FTW_SE = $rtoi(4294967296.0 * F_SE / FB * (1.0 + FTW_ERR_PPM * 1.0e-6) + 0.5);

    reg clk = 1'b0, sysclk = 1'b0, rst = 1'b1, pause = 1'b0;
    always #(500000.0 / FB)   clk    = ~clk;
    always #(500000.0 / FSYS) sysclk = ~sysclk;

    reg [31:0] rng = 32'h1234567;
    wire [31:0] r1 = rng ^ (rng << 13), r2 = r1 ^ (r1 >> 17), r3 = r2 ^ (r2 << 5);
    reg hold = 1'b0; integer burst = 0;
    always @(posedge clk) begin
        rng <= r3;
        if (burst != 0) begin burst <= burst - 1; hold <= 1'b1; end
        else if (HOLD_START != 0 && r3[15:0] < HOLD_START) begin burst <= r3[31:16] % HOLD_MAX; hold <= 1'b1; end
        else hold <= 1'b0;
    end

    wire ce;
    wire [31:0] st_edges, st_blocked, st_lost; wire [17:0] st_lag_max, lag;
    se_ce #(.FTW(FTW_SE)) u_ce (.clk(clk), .rst(rst), .hold(hold), .pause(pause), .ce(ce), .st_edges(st_edges), .st_blocked(st_blocked),
                                .st_lost(st_lost), .st_lag_max(st_lag_max), .lag(lag));
    reg ce_l = 1'b0;
    always @(*) if (!clk) ce_l = ce;                // BUFGCE: CE latched while the clock is low
    wire gclk = clk & ce_l;

    integer ph = 0, cyc = 0;
    reg meas = 1'b0;
    real t0 = 0.0, t1 = 0.0;
    reg [31:0] ed0 = 0, ed1 = 0;
    integer p_edges = 0, p_clk = 0, p_post = 0, p_lagmax_post = 0;
    always @(posedge clk) begin
        cyc <= cyc + 1;
        case (ph)
            0: if (cyc >= 10) begin rst <= 1'b0; ph <= 1; end
            1: if ($realtime >= 1.0e9) ph <= 2;
            2: if (lag == 0) begin meas <= 1'b1; t0 <= $realtime; ed0 <= st_edges; ph <= 3; end
            3: begin
                if ($realtime - t0 >= WIN_US * 1.0e6 && lag == 0) begin meas <= 1'b0; t1 <= $realtime; ed1 <= st_edges; ph <= 4; end
                if ($realtime - t0 > WIN_US * 1.0e6 + 2.0e9) begin $display("S4 FATAL: lag never back to 0"); $finish; end
            end
            4: if (lag == 0 && !hold) begin pause <= 1'b1; p_clk <= 0; ph <= 5; end        // pause test
            5: begin p_clk <= p_clk + 1; if (ce) p_edges <= p_edges + 1; if (p_clk >= 1724) begin pause <= 1'b0; p_clk <= 0; ph <= 6; end end
            6: begin p_clk <= p_clk + 1; if (lag > p_lagmax_post) p_lagmax_post <= lag; if (p_clk >= 2000) ph <= 7; end
            default: ;
        endcase
    end

    integer n_g = 0, n_ce = 0, n_hold = 0, n_clk = 0, gap_max = 0, gap = 0;
    real tg_first = 0.0, tg_last = 0.0;
    always @(posedge gclk) if (meas) begin n_g = n_g + 1; if (n_g == 1) tg_first = $realtime; tg_last = $realtime; end
    always @(posedge clk) if (meas) begin
        n_clk = n_clk + 1;
        if (hold) n_hold = n_hold + 1;
        if (ce) begin n_ce = n_ce + 1; if (gap > gap_max) gap_max = gap; gap = 0; end else gap = gap + 1;
    end
    integer n_sys = 0;
    always @(posedge sysclk) if (meas) n_sys = n_sys + 1;

    real f_g, f_sys, ppm, hold_pct;
    integer bad;
    initial begin
        if (FB <= F_SE) begin $display("S4 FATAL: base %f MHz is not above the SE rate", FB); $finish; end
        wait (ph == 7); #1;
        f_g   = (n_g - 1) / (tg_last - tg_first) * 1.0e6;
        f_sys = n_sys / (t1 - t0) * 1.0e6;
        ppm   = 1.0e6 * (f_g / F_SE - 1.0);
        hold_pct = 100.0 * n_hold / n_clk;
        bad = 0;
        if (ppm > 100.0 || ppm < -100.0) bad = bad + 1;
        if (n_g != n_ce || ed1 - ed0 != n_ce) bad = bad + 1;
        if (st_lost != 0) bad = bad + 1;
        if (st_lag_max > LAG_LIMIT) bad = bad + 1;
        if (p_edges != 0 || p_lagmax_post > 400) bad = bad + 1;                  // pause: no edge, no debt, no catch-up
        $display("S4 vmode=%0d base=%9.6f sys=%9.6f hold=%5.2f%% gated=%10.6f err=%8.2f ppm lagmax=%0d (%0.1f us) lost=%0d pause: edges %0d lag-after %0d | %s",
                 VMODE, FB, f_sys, hold_pct, f_g, ppm, st_lag_max, st_lag_max / F_SE, st_lost, p_edges, p_lagmax_post, bad == 0 ? "PASS" : "FAIL");
        $display("S4   window %7.4f ms, %0d machine edges, headroom %0.2f %%, longest gap between machine edges %0d base clk",
                 (t1 - t0) / 1.0e9, n_g, 100.0 * (1.0 - F_SE / FB), gap_max + 1);
        $finish;
    end
endmodule
