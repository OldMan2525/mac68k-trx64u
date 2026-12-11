// S6: the Mac SE's sound (dataController_top `audioOut`: signed 11 bit = 8 bit sample x 3 bit volume, ONE new sample per scanline = every 704
// machine clocks = 22.25 kHz, held in between) to the host's 24 bit / 48 kHz through the AVERAGING FIFO with rate adaption of the Atari ST port
// (atarist-trx64u rtl/st_audio.v, same author, same design; see its header for the long explanation). Changes: mono (L = R), the input is the
// 11 bit signed audioOut (offset to unsigned: {~a[10], a[9:0], 4'b0}, 15 bit), CE_HZ = 31,334,400 (the machine clock), window = 652.8 machine
// clocks (652 or 653, K652 / K653), box average + one-pole DC blocker (about 1 Hz: the Mac's sound buffer idles at a pedestal while the
// sound is disabled: the DC blocker takes it out, as MacPlus.sv's cd_mix does) + 1024 pair BRAM + wall time resampler on mclk (12.288 MHz).
//   write side: clk = ungated base clock, m_edge = se_ce.ce (the machine clock's edges); machine TIME is counted, stalls do not exist for it.
//   read side : mclk, sample_en once per host frame (48 kHz); linear interpolation, step 1 +- 2 % following the fill (target 480 pairs).
//   underflow: slews to zero and waits for PRIME pairs; overflow: the read pointer jumps back to the target; mute: slews down and stays.
//   outputs: audio_l/r signed 24 bit (full scale of one unit of the 15 bit input = 256), KPIs st_*.
`timescale 1ns / 1ps
module se_audio #(
    parameter [24:0] CE_HZ  = 25'd31334400,            // machine clocks per second (the project value)
    parameter [15:0] OUT_HZ = 16'd48000,
    parameter integer TARGET = 480,
    parameter integer PRIME  = 480,
    parameter integer OVF    = 672,
    parameter integer GAIN   = 3,
    parameter integer FSH    = 9,                      // the fill average: 1/2^FSH per frame
    parameter integer MAXDEV = 1311,                   // 2 % of 65536
    parameter integer DCSH   = 13,                     // DC blocker: 2^DCSH pairs time constant (8192 pairs = 170 ms, 0.93 Hz)
    parameter integer AVG    = 1
) (
    input  wire               clk,                     // ungated base clock
    input  wire               m_edge,                  // st_ce.ce
    input  wire signed [10:0] audio,                   // gated domain: dataController_top.audioOut
    input  wire               mclk,
    input  wire               sample_en,               // mclk, once per host frame (48 kHz)
    input  wire               mute,                    // clk level (or any: crossed here)
    input  wire               clr,                     // level (HOLD): clears the min / max fill, crossed here
    output reg  signed [23:0] audio_l = 24'sd0,
    output reg  signed [23:0] audio_r = 24'sd0,
    output reg  [15:0]        st_under = 16'd0,
    output reg  [15:0]        st_over = 16'd0,
    output wire [10:0]        st_fill,
    output reg  [10:0]        st_fmin = 11'h7FF,
    output reg  [10:0]        st_fmax = 11'd0,
    output reg  [15:0]        st_pairs = 16'd0          // pairs written (clk), for the bench / overlay
);
    // ------------------------------------------------------------ write side: machine time, clk + m_edge
    localparam [15:0] K652 = 16'd25731;                 // round(2^24 / 652): the window of 652 machine clocks
    localparam [15:0] K653 = 16'd25693;                 // round(2^24 / 653): the window of 653 machine clocks
    wire [15:0] left  = {1'b0, ~audio[10], audio[9:0], 4'b0000};   // offset binary, 15 bit; mono
    wire [15:0] right = left;
    (* ram_style = "block" *) reg [31:0] mem [0:1023];
    reg [24:0] wacc = 25'd0;
    reg [24:0] suml = 25'd0, sumr = 25'd0;
    reg [9:0]  cnt = 10'd0;
    reg [24:0] ptl = 25'd0, ptr_ = 25'd0;               // a closed window waiting for the engine
    reg [9:0]  ptn = 10'd0;
    reg [3:0]  es = 4'd0;                               // engine state: 0 idle
    reg [10:0] wptr = 11'd0, wgray = 11'd0;
    wire [24:0] wsum  = wacc + {9'd0, OUT_HZ};
    wire        wtick = m_edge && (wsum >= CE_HZ);
    wire [24:0] totl  = suml + {9'd0, left[15:0]};
    wire [24:0] totr  = sumr + {9'd0, right[15:0]};
    wire [10:0] wnext = wptr + 11'd1;

    reg [15:0]  kk = 16'd0;
    reg signed [40:0] mp = 41'sd0;                      // (sum >> 2) x K
    reg [15:0]  avl = 16'd0, avr = 16'd0;               // the box average, 15 bit
    localparam [28:0] LPINIT = 29'd16384 << DCSH;       // the blocker starts at the middle of the range: no start-up step for a centred signal
    reg [28:0]  lpl = LPINIT, lpr = LPINIT;
    reg [15:0]  lastl = 16'd0, lastr = 16'd0;           // AVG = 0 only: the value at the closing edge
    reg signed [16:0] yl = 17'sd0, yr = 17'sd0;
    // DC blocker state: lp = x << DCSH scaled; (x - lp >> DCSH) is the output
    wire signed [29:0] dl = $signed({1'b0, avl, {DCSH{1'b0}}}) - $signed({1'b0, lpl});
    wire signed [29:0] dr = $signed({1'b0, avr, {DCSH{1'b0}}}) - $signed({1'b0, lpr});

    always @(posedge clk) begin
        if (m_edge) begin
            if (wtick) begin
                wacc <= wsum - CE_HZ;
                ptl <= totl; ptr_ <= totr; ptn <= cnt + 10'd1;
                if (AVG == 0) begin lastl <= left; lastr <= right; end
                suml <= 25'd0; sumr <= 25'd0; cnt <= 10'd0;
                es <= 4'd1;                              // at most one window per 652 machine edges: the engine is idle again long before
            end else begin
                wacc <= wsum;
                suml <= totl; sumr <= totr; cnt <= cnt + 10'd1;
            end
        end
        case (es)
        4'd1: begin
            kk <= (ptn == 10'd653) ? K653 : K652;
            if (AVG == 0) begin avl <= lastl; avr <= lastr; end   // control: the value at the closing edge only
            es <= 4'd2;
        end
        4'd2: begin mp <= $signed({1'b0, ptl[24:2]}) * $signed({1'b0, kk}); es <= 4'd3; end
        4'd3: begin
            if (AVG != 0) avl <= mp[37:22];
            mp <= $signed({1'b0, ptr_[24:2]}) * $signed({1'b0, kk});
            es <= 4'd4;
        end
        4'd4: begin
            if (AVG != 0) avr <= mp[37:22];
            es <= 4'd5;
        end
        4'd5: begin                                       // DC blocker: y = x - lp, lp += (x - lp) >> DCSH (in units of 2^-DCSH)
            yl <= dl[DCSH +: 17]; yr <= dr[DCSH +: 17];
            lpl <= lpl + {{DCSH{dl[29]}}, dl[29:DCSH]};
            lpr <= lpr + {{DCSH{dr[29]}}, dr[29:DCSH]};
            es <= 4'd6;
        end
        4'd6: begin
            mem[wptr[9:0]] <= {yl[15:0], yr[15:0]};
            wptr <= wnext; wgray <= wnext ^ (wnext >> 1);
            st_pairs <= st_pairs + 16'd1;
            es <= 4'd0;
        end
        default: ;
        endcase
    end

    // ------------------------------------------------------------ read side: wall time, mclk (the Amiga's resampler, 16 bit samples)
    (* ASYNC_REG = "TRUE" *) reg [10:0] wg0 = 11'd0, wg1 = 11'd0;
    (* ASYNC_REG = "TRUE" *) reg [1:0] mu = 2'b00;
    (* ASYNC_REG = "TRUE" *) reg [1:0] cs = 2'b00;
    function [10:0] g2b(input [10:0] g);
        integer i;
        begin g2b[10] = g[10]; for (i = 9; i >= 0; i = i - 1) g2b[i] = g2b[i+1] ^ g[i]; end
    endfunction
    wire [10:0] wbin = g2b(wg1);
    reg  [10:0] rptr = 11'd0;
    wire [10:0] fill = wbin - rptr;
    assign st_fill = fill;

    reg [31:0] rd = 32'd0;
    reg [9:0]  ra = 10'd0;
    always @(posedge mclk) rd <= mem[ra];

    reg        run = 1'b0;
    reg [15:0] ph = 16'd0;
    reg [24:0] fa = 25'd0;
    reg [3:0]  st = 4'd0;
    reg signed [15:0] s0l = 0, s0r = 0, s1l = 0, s1r = 0;
    reg signed [16:0] opd = 0;
    reg signed [40:0] pr = 0;
    reg signed [23:0] tl = 24'sd0, tr = 24'sd0;
    reg [16:0] inc = 17'd65536;
    reg [10:0] fl = 11'd0;

    wire signed [11:0] err  = $signed({1'b0, fa[24:14]}) - TARGET;
    wire signed [14:0] dev0 = err * GAIN;
    wire signed [14:0] dev  = (dev0 > MAXDEV) ? MAXDEV : (dev0 < -MAXDEV) ? -MAXDEV : dev0;
    wire [17:0] phn = {2'b00, ph} + {1'b0, inc};
    wire signed [26:0] fd = $signed({1'b0, fl, 14'd0}) - $signed({1'b0, fa});
    wire signed [26:0] fds = fd >>> FSH;

    wire mq = mu[1] | ~run;
    reg  [8:0] gain = 9'd0;
    wire signed [23:0] ma = (st == 4'd9) ? tl : (st == 4'd10) ? tr : {{7{opd[16]}}, opd};
    wire signed [16:0] mb = (st == 4'd9 || st == 4'd10) ? $signed({8'd0, gain}) : $signed({1'b0, ph});
    always @(posedge mclk) begin
        wg0 <= wgray; wg1 <= wg0;
        mu <= {mu[0], mute};
        cs <= {cs[0], clr};
        if (cs[1]) begin st_fmin <= 11'h7FF; st_fmax <= 11'd0; end
        else if (st == 4'd1 && run && !mu[1]) begin
            if (fill < st_fmin) st_fmin <= fill;
            if (fill > st_fmax) st_fmax <= fill;
        end
        case (st)
            4'd0: if (sample_en) st <= 4'd1;
            4'd1: if (mu[1]) st <= 4'd9;
            else begin
                fl <= fill;
                inc <= 17'd65536 + {{2{dev[14]}}, dev};
                if (fill >= OVF) begin
                    rptr <= wbin - TARGET; ph <= 16'd0; st_over <= st_over + 16'd1; st <= 4'd9;
                end else if (!run) begin
                    if (fill >= PRIME) begin run <= 1'b1; ph <= 16'd0; fa <= {fill, 14'd0}; ra <= rptr[9:0]; st <= 4'd2; end
                    else st <= 4'd9;
                end else if (fill < 11'd2) begin
                    run <= 1'b0; st_under <= st_under + 16'd1; st <= 4'd9;
                end else begin ra <= rptr[9:0]; st <= 4'd2; end
            end
            4'd2: begin ra <= rptr[9:0] + 10'd1; st <= 4'd3; end
            4'd3: begin s0l <= rd[31:16]; s0r <= rd[15:0]; st <= 4'd4; end
            4'd4: begin s1l <= rd[31:16]; s1r <= rd[15:0]; st <= 4'd5; end
            4'd5: begin opd <= s1l - s0l; st <= 4'd6; end
            4'd6: begin pr <= ma * mb; opd <= s1r - s0r; st <= 4'd7; end
            4'd7: begin
                tl <= $signed({s0l, 8'd0}) + (pr >>> 8);
                pr <= ma * mb;
                st <= 4'd8;
            end
            4'd8: begin
                tr <= $signed({s0r, 8'd0}) + (pr >>> 8);
                fa <= fa + fds[24:0];
                if (phn[17:16] >= fl) begin
                    rptr <= rptr + fl - 11'd1; ph <= 16'd0; run <= 1'b0; st_under <= st_under + 16'd1;
                end else begin
                    rptr <= rptr + {9'd0, phn[17:16]}; ph <= phn[15:0];
                end
                st <= 4'd9;
            end
            4'd9: begin
                gain <= mq ? (gain - {8'd0, gain != 9'd0}) : (gain + {8'd0, gain != 9'd256});
                pr <= ma * mb; st <= 4'd10;
            end
            4'd10: begin audio_l <= pr >>> 8; pr <= ma * mb; st <= 4'd11; end
            4'd11: begin audio_r <= pr >>> 8; st <= 4'd0; end
            default: st <= 4'd0;
        endcase
    end
endmodule
