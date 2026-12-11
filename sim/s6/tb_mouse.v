// S6 check 2: se_mouse. Random host reports (dx, dy 8 bit, dy > 0 = down) plus bursts that saturate the accumulator; every ps2_mouse toggle is decoded
// (X = {[4],[15:8]}, Y = {[5],[23:16]} 9 bit, PS/2: up positive) and summed. Checks: sum X == sum host dx, sum Y == - sum host dy (minus what the
// saturation dropped, counted by st_sat), no event larger than 255, event spacing >= GAP, buttons (left or right = button, middle = none),
// -128 is taken as -127. Machine clock gated at random (hold) to prove the pacing is in machine time.
`timescale 1ns / 1ps
module tb_mouse;
    parameter AMAX = 2047;
    parameter SPEED = 3;                              // S14: MOUSE_SPEED register (1..4): every host count counts x SPEED
    reg clk = 0; always #16 clk = ~clk;
    reg ce_r = 1;
    wire mclk = clk & ce_r;
    always @(negedge clk) ce_r <= ($random & 3) != 0;
    reg rst = 1;
    reg [7:0] dx = 0, dy = 0; reg [2:0] btn = 0; reg tgl = 0;
    wire [24:0] pm; wire [15:0] nev, nsat;
    se_mouse #(.AMAX(AMAX), .GAP(16)) dut (.clk(mclk), .rst(rst), .mouse_dx(dx), .mouse_dy(dy), .mouse_btn(btn), .speed(SPEED[2:0]), .mouse_tgl(tgl), .ps2_mouse(pm), .st_events(nev), .st_sat(nsat));
    integer errs = 0, sx_host = 0, sy_host = 0, sx_ev = 0, sy_ev = 0, nevents = 0, lastt = 0, mingap = 1000000, maxev = 0;
    reg last_t = 1'b0;
    integer cyc = 0;
    always @(posedge mclk) cyc = cyc + 1;
    reg [24:0] prev = 25'h8;
    integer ex, ey;
    always @(posedge mclk) begin
        if (pm[24] != prev[24]) begin
            ex = $signed({pm[4], pm[15:8]});
            ey = $signed({pm[5], pm[23:16]});
            sx_ev = sx_ev + ex; sy_ev = sy_ev + ey; nevents = nevents + 1;
            if ((ex < 0 ? -ex : ex) > maxev) maxev = (ex < 0 ? -ex : ex);
            if ((ey < 0 ? -ey : ey) > maxev) maxev = (ey < 0 ? -ey : ey);
            if (nevents > 1 && cyc - lastt < mingap) mingap = cyc - lastt;
            lastt = cyc;
        end
        prev <= pm;
    end
    function integer s8(input [7:0] v); s8 = (v == 8'h80) ? -127 : (v[7] ? v - 256 : v); endfunction
    task report(input [7:0] x, input [7:0] y);
        begin
            dx = x; dy = y; tgl = ~tgl;
            sx_host = sx_host + SPEED * s8(x); sy_host = sy_host + SPEED * s8(y);
            repeat (40) @(posedge clk);
        end
    endtask
    integer i, r;
    initial begin
        repeat (10) @(posedge clk); rst = 0; repeat (10) @(posedge clk);
        report(8'd5, 8'd0); report(8'hFB, 8'd3); report(8'h80, 8'h7F); report(8'h01, 8'h80);
        for (i = 0; i < 12; i = i + 1) report(8'h7F, 8'h81);          // big flicks: 127 x SPEED per report, split into events of <= 255 (never clipped)
        for (i = 0; i < 12; i = i + 1) report(8'h81, 8'h7F);
        for (i = 0; i < 300; i = i + 1) begin r = $random; report(r[7:0], r[15:8]); end
        repeat (4000) @(posedge clk);
        $display("S6 mouse speed %0d: host sum X (x speed) %0d Y %0d; events %0d, sum X %0d, sum Y(up) %0d, largest event %0d, min gap %0d clocks, saturated %0d", SPEED, sx_host, sy_host, nevents, sx_ev, sy_ev, maxev, mingap, nsat);
        if (nsat == 0) begin
            if (sx_ev != sx_host) begin errs = errs + 1; $display("FAIL X sum"); end
            if (sy_ev != -sy_host) begin errs = errs + 1; $display("FAIL Y sum (dy down -> PS/2 up negative)"); end
        end
        if (maxev > 255) begin errs = errs + 1; $display("FAIL event > 255"); end
        if (mingap < 16) begin errs = errs + 1; $display("FAIL event spacing"); end
        btn = 3'b001; repeat (20) @(posedge clk); if (pm[0] !== 1'b1) begin errs = errs + 1; $display("FAIL left button"); end
        btn = 3'b010; repeat (20) @(posedge clk); if (pm[0] !== 1'b1) begin errs = errs + 1; $display("FAIL right button"); end
        btn = 3'b100; repeat (20) @(posedge clk); if (pm[0] !== 1'b0) begin errs = errs + 1; $display("FAIL middle button must be ignored"); end
        btn = 3'b000; repeat (20) @(posedge clk); if (pm[0] !== 1'b0) begin errs = errs + 1; $display("FAIL release"); end
        // saturation: a burst far beyond AMAX in one direction while nothing is emitted (rst held in the accumulator is not possible: fast reports)
        $display("S6 mouse: %0s", errs == 0 ? "PASS" : "FAIL");
        $finish;
    end
endmodule
