// S6 check 1: se_keys -> MacPlus' adb.sv (the real one, via +ADB path: ps2_key input) -> the ADB key codes it queues (adb.keyStrobe / keyData
// = what the Mac reads with Talk R0: bit 7 = 1 for a release). C64 matrix in, expected Mac ADB sequence out, compared event by event:
// letters, digits, shifted symbols (shift follows / forced / held back), cursor keys, return, DEL, space, F-keys, Command / Control / Option,
// the per-key modifier overrides (@ * ^ : ; = pound left-arrow, their shifted forms, CLR), real combinations (C=+Q, Option+A), event spacing
// (MGAP after every modifier event / press: adb.sv reverses two events of one poll), two keys held at once, the shift-before-key and key-release-before-shift order, shift lock = Caps Lock tap, a skewed matrix write.
`timescale 1ns / 1ps
module tb_keys;
    reg clk = 0; always #16 clk = ~clk;
    reg rst = 1;
    reg [63:0] keys = 64'd0; reg slock = 0;
    wire [10:0] pk; wire [15:0] nev;
    se_keys #(.GAP(40), .MGAP(100), .STAB(20)) dut (.clk(clk), .rst(rst), .keys(keys), .shiftlock(slock), .ps2_key(pk), .st_events(nev));
    wire adb_int, adb_listen, adb_ds, caps; wire [7:0] adb_do;
    adb a (.clk(clk), .clk_en(1'b1), .reset(rst), .st(2'b11), ._int(adb_int), .viaBusy(1'b0), .listen(adb_listen), .adb_din(8'd0), .adb_din_strobe(1'b0),
           .adb_dout(adb_do), .adb_dout_strobe(adb_ds), .capslock(caps), .ps2_mouse(25'd0), .mouseDiv(5'd8), .ps2_key(pk));
    // log of ADB key events (keyData incl. bit 7 = release)
    reg [7:0] log [0:255]; integer tlog [0:255]; integer nlog = 0, cyc = 0;
    always @(posedge clk) begin cyc = cyc + 1; if (a.keyStrobe && a.keyData[6:0] != 7'h7F) begin log[nlog] = a.keyData; tlog[nlog] = cyc; nlog = nlog + 1; end end
    function ismod(input [7:0] c); ismod = (c[6:0] == 7'h38) || (c[6:0] == 7'h3A) || (c[6:0] == 7'h36) || (c[6:0] == 7'h37); endfunction
    integer errs = 0, mark = 0;
    task chk(input [255:0] name, input [7:0] e0, input [7:0] e1, input [7:0] e2, input [7:0] e3, input integer n);
        reg [7:0] e [0:3]; integer i, bad;
        begin
            e[0] = e0; e[1] = e1; e[2] = e2; e[3] = e3; bad = 0;
            if (nlog - mark != n) bad = 1;
            for (i = 0; i < n; i = i + 1) if (log[mark + i] !== e[i]) bad = 1;
            // spacing: MGAP after a press or a modifier event, MGAP before a modifier event, else GAP
            if (nlog - mark == n) for (i = 1; i < n; i = i + 1)
                if (tlog[mark + i] - tlog[mark + i - 1] < ((!log[mark + i - 1][7] || ismod(log[mark + i - 1]) || ismod(log[mark + i])) ? 100 : 40)) begin bad = 1; $write("[gap %0d at %0d] ", tlog[mark + i] - tlog[mark + i - 1], i); end
            $write("S6 keys %0s: got", name);
            for (i = mark; i < nlog; i = i + 1) $write(" %02x", log[i]);
            $write("  want");
            for (i = 0; i < n; i = i + 1) $write(" %02x", e[i]);
            $display("  %0s", bad ? "FAIL" : "ok");
            if (bad) errs = errs + 1;
            mark = nlog;
        end
    endtask
    // tap(index): press, wait, release, wait
    task hold(input [63:0] m); begin keys = m; repeat (1000) @(posedge clk); end endtask
    localparam [63:0] SH = 64'h1 << 15;
    function [63:0] k(input integer i); k = 64'd1 << i; endfunction
    initial begin
        repeat (5) @(posedge clk); rst = 0; repeat (5) @(posedge clk);
        hold(k(10));            hold(0); chk("A",          8'h00, 8'h80, 0, 0, 2);
        hold(k(13));            hold(0); chk("S",          8'h01, 8'h81, 0, 0, 2);
        hold(k(56));            hold(0); chk("1",          8'h12, 8'h92, 0, 0, 2);
        hold(k(1));             hold(0); chk("RETURN",     8'h24, 8'hA4, 0, 0, 2);
        hold(k(60));            hold(0); chk("SPACE",      8'h31, 8'hB1, 0, 0, 2);
        hold(k(0));             hold(0); chk("DEL",        8'h33, 8'hB3, 0, 0, 2);
        hold(k(7));             hold(0); chk("CRSR DN",    8'h3D, 8'hBD, 0, 0, 2);
        hold(k(2));             hold(0); chk("CRSR RT",    8'h3C, 8'hBC, 0, 0, 2);
        hold(k(7) | SH);        hold(0); chk("shift+DN=UP",8'h3E, 8'hBE, 0, 0, 2);     // shift held back, key = up arrow
        hold(k(4));             hold(0); chk("F1",         8'h7A, 8'hFA, 0, 0, 2);
        hold(k(61));            hold(0); chk("C= = Cmd",   8'h37, 8'hB7, 0, 0, 2);
        hold(k(58));            hold(0); chk("CTRL",       8'h36, 8'hB6, 0, 0, 2);
        hold(k(63));            hold(0); chk("RUN = Opt",  8'h3A, 8'hBA, 0, 0, 2);
        hold(k(10) | SH);       hold(0); chk("shift+A",    8'h38, 8'h00, 8'h80, 8'hB8, 4);     // shift down, A, A up, shift up
        hold(k(46));            hold(0); chk("@ (forced)", 8'h38, 8'h13, 8'h93, 8'hB8, 4);     // shift+2
        hold(k(45));            hold(0); chk(": (forced)", 8'h38, 8'h29, 8'hA9, 8'hB8, 4);     // shift+;
        hold(k(24) | SH);       hold(0); chk("shift+7='",  8'h27, 8'hA7, 0, 0, 2);             // shift held back: '
        hold(k(27) | SH);       hold(0); chk("shift+8=(",  8'h38, 8'h19, 8'h99, 8'hB8, 4);     // shift + 9
        hold(k(10) | k(13));    hold(0); chk("A+S",        8'h00, 8'h01, 8'h80, 8'h81, 4);          // two keys, releases follow (order: lowest first)
        // S12a: per-key modifier overrides (by printed keycap)
        hold(k(46) | SH);       hold(0); chk("shift+@={",  8'h38, 8'h21, 8'hA1, 8'hB8, 4);
        hold(k(49));            hold(0); chk("* (forced)", 8'h38, 8'h1C, 8'h9C, 8'hB8, 4);     // shift+8
        hold(k(49) | SH);       hold(0); chk("shift+*=}",  8'h38, 8'h1E, 8'h9E, 8'hB8, 4);     // shift+]
        hold(k(54));            hold(0); chk("up-arrow ^", 8'h38, 8'h16, 8'h96, 8'hB8, 4);     // shift+6
        hold(k(45) | SH);       hold(0); chk("shift+:=[",  8'h21, 8'hA1, 0, 0, 2);             // shift held back: [
        hold(k(50));            hold(0); chk("; ",         8'h29, 8'hA9, 0, 0, 2);
        hold(k(50) | SH);       hold(0); chk("shift+;=]",  8'h1E, 8'h9E, 0, 0, 2);             // shift held back: ]
        hold(k(53));            hold(0); chk("=",          8'h18, 8'h98, 0, 0, 2);
        hold(k(53) | SH);       hold(0); chk("shift+= =",  8'h18, 8'h98, 0, 0, 2);             // shift held back: =
        hold(k(40));            hold(0); chk("+ (forced)", 8'h38, 8'h18, 8'h98, 8'hB8, 4);     // Mac shift+=
        hold(k(40) | SH);       hold(0); chk("shift++ =",  8'h18, 8'h98, 0, 0, 2);             // shift held back: =
        hold(k(48));            hold(0); chk("pound=Opt+3",8'h3A, 8'h14, 8'h94, 8'hBA, 4);     // Option added for this key only
        hold(k(48) | SH);       hold(0); chk("shift+pound |", 8'h38, 8'h2A, 8'hAA, 8'hB8, 4);  // shift+\
        hold(k(57));            hold(0); chk("left-arrow `", 8'h32, 8'hB2, 0, 0, 2);
        hold(k(57) | SH);       hold(0); chk("shift+left ~", 8'h38, 8'h32, 8'hB2, 8'hB8, 4);
        hold(k(51));            hold(0); chk("CLR = Clear",8'h47, 8'hC7, 0, 0, 2);
        hold(k(61) | k(62));    hold(0); chk("C=+Q = Cmd-Q", 8'h37, 8'h0C, 8'h8C, 8'hB7, 4);   // real Command stays, pressed before the key
        hold(k(63) | k(10));    hold(0); chk("RUN+A = Opt-A", 8'h3A, 8'h00, 8'h80, 8'hBA, 4);
        // skewed write: key first, shift 100 clocks later (inside STAB the matrix keeps changing, the press must still be shifted)
        keys = k(9); repeat (10) @(posedge clk); keys = k(9) | SH; repeat (1000) @(posedge clk); keys = 0; repeat (1000) @(posedge clk);
        chk("skew shift+W", 8'h38, 8'h0D, 8'h8D, 8'hB8, 4);
        slock = 1; repeat (1000) @(posedge clk); slock = 0; repeat (1000) @(posedge clk);
        $display("S6 keys caps: capslock LED after lock+unlock = %0d, events: %0d", caps, nlog - mark);
        chk("caps lock/unlock", 8'h39, 8'hB9, 0, 0, 2);
        $display("S6 keys: %0s (%0d events sent)", errs == 0 ? "PASS" : "FAIL", nev);
        $finish;
    end
endmodule
