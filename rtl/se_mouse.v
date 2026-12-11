// S6: the application's mouse (host counters, as the Amiga / Atari ST ports: cores/amiga1200 amiga_regs mouse_dx / mouse_dy / mouse_btn / mouse_tgl)
// as MacPlus' adb.sv `ps2_mouse` input (the ADB mouse is behind that). Written for this project (pattern of atarist-trx64u st_mouse.v).
//   In : mouse_dx, mouse_dy  8 bit two's complement counts of one report (dy > 0 = DOWN, as the Amiga / ST registers), quasi static,
//        mouse_tgl           toggles when a new pair is there (the dy write in amiga_regs), mouse_btn[2:0] levels (left, right, middle: any of
//                            the first two is the Mac's one button; the middle is ignored)
//   Out: ps2_mouse[24:0]     [24] toggle per event, [23:16] / [5] Y (9 bit, PS/2 convention dy > 0 = UP: negated here), [15:8] / [4] X, [3] = 1, [0] button;
//                            adb.sv scales it (x5 / mouseDiv) into the ADB counts and queues it until the Mac polls.
// S14: `speed` (register MOUSE_SPEED, 1..4, default 3) multiplies every host count before it is accumulated: the user had the app's sensitivity at its maximum
// and the pointer was still too slow. adb.sv queues what it can not hand out in one ADB report (X / Y are 7 bit = +-63 per report, the rest waits in its
// backlog, saturated at 16383 / 5 counts) and the 12 bit accumulator here splits a big move into events of <= 255, so a x4 flick is never clipped to one report.
// Counts are accumulated (12 bit, saturating at +-AMAX) and handed out as at most +-255 per event, one event per GAP clocks (adb.sv samples the
// toggle with its 7.8 MHz enable: GAP >= 8). clk = the (gated) MACHINE clock: events are paced in machine time.
`timescale 1ns / 1ps
module se_mouse #(
    parameter integer AMAX = 2047,
    parameter integer GAP  = 64
) (
    input  wire        clk,
    input  wire        rst,
    input  wire [7:0]  mouse_dx,
    input  wire [7:0]  mouse_dy,
    input  wire [2:0]  mouse_btn,
    input  wire [2:0]  speed,
    input  wire        mouse_tgl,
    output reg  [24:0] ps2_mouse = 25'h0000008,
    output reg  [15:0] st_events = 16'd0,
    output reg  [15:0] st_sat = 16'd0
);
    (* ASYNC_REG = "TRUE" *) reg [2:0] t_s = 3'b000;
    (* ASYNC_REG = "TRUE" *) reg [2:0] b_a = 3'd0, b_b = 3'd0;
    reg b_q = 1'b0;
    wire ev = t_s[2] ^ t_s[1];
    reg signed [11:0] ax = 12'sd0, ay = 12'sd0;
    reg [15:0] gap = 16'd0;
    function signed [8:0] lim8(input [7:0] v);
        lim8 = (v == 8'h80) ? -9'sd127 : $signed({v[7], v});
    endfunction
    function signed [9:0] cl(input signed [11:0] v);          // +-255
        cl = (v > 12'sd255) ? 10'sd255 : (v < -12'sd255) ? -10'sd255 : v[9:0];
    endfunction
    wire signed [3:0] spc = (speed == 3'd0) ? 4'sd1 : (speed > 3'd4) ? 4'sd4 : {1'b0, speed};
    wire signed [12:0] mx = lim8(mouse_dx) * spc;                // +-127 x 4 = +-508
    wire signed [12:0] my = lim8(mouse_dy) * spc;
    wire signed [10:0] nx = ev ? mx[10:0] : 11'sd0;
    wire signed [10:0] ny = ev ? my[10:0] : 11'sd0;
    wire signed [9:0] cx = cl(ax);
    wire signed [9:0] cy = cl(ay);
    wire emit = (gap == 16'd0) && (ax != 12'sd0 || ay != 12'sd0);
    wire signed [9:0] oy = -cy;                                 // PS/2: up positive
    wire signed [12:0] sx = {ax[11], ax} + {{2{nx[10]}}, nx} - (emit ? {{3{cx[9]}}, cx} : 13'sd0);
    wire signed [12:0] sy = {ay[11], ay} + {{2{ny[10]}}, ny} - (emit ? {{3{cy[9]}}, cy} : 13'sd0);
    wire hit_x = (sx > AMAX) || (sx < -AMAX);
    wire hit_y = (sy > AMAX) || (sy < -AMAX);
    always @(posedge clk) begin
        t_s <= {t_s[1:0], mouse_tgl};
        b_a <= mouse_btn; b_b <= b_a; if (b_a == b_b) b_q <= b_b[0] | b_b[1];
        if (rst) begin
            ax <= 12'sd0; ay <= 12'sd0; gap <= 16'd0; ps2_mouse <= 25'h0000008; st_events <= 16'd0;
        end else begin
            ax <= hit_x ? (sx[12] ? -AMAX : AMAX) : sx[11:0];
            ay <= hit_y ? (sy[12] ? -AMAX : AMAX) : sy[11:0];
            if (ev && (hit_x || hit_y)) st_sat <= st_sat + 16'd1;
            if (gap != 16'd0) gap <= gap - 16'd1;
            if (emit) begin
                gap <= GAP;
                st_events <= st_events + 16'd1;
                ps2_mouse[24]    <= ~ps2_mouse[24];
                ps2_mouse[23:16] <= oy[7:0];
                ps2_mouse[15:8]  <= cx[7:0];
                ps2_mouse[5]     <= oy[8];
                ps2_mouse[4]     <= cx[8];
            end
            ps2_mouse[3] <= 1'b1;
            ps2_mouse[0] <= b_q;
        end
    end
endmodule
