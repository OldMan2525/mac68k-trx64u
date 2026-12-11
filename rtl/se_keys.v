// S6: the C64U's keyboard (C64 matrix) as the Mac SE's ADB keyboard. Written for this project (pattern of atarist-trx64u st_keys.v).
//
// In:  keys[63:0]   the C64 matrix of the host, bit col*8+row, 1 = pressed (the table of cores/amiga1200/rtl/amiga_input.v, as st_keys.v:
//                   col 0 DEL RETURN CRSR-RT F7 F1 F3 F5 CRSR-DN, col 1 3 W A 4 Z S E LSHIFT, col 2 5 R D 6 C F T X, col 3 7 Y G 8 B H U V,
//                   col 4 9 I J 0 M K O N, col 5 + P L - . : @ ",", col 6 pound * ; HOME RSHIFT = up-arrow /, col 7 1 left-arrow CTRL 2 SPACE C= Q RUN/STOP)
//      shiftlock    level of the C64's shift-lock key if the host reports it separately (else tie 0: the mechanical lock holds LSHIFT down).
//                   Every EDGE of it is one tap of the Mac's Caps Lock key (adb.sv turns press/release of 0x58 into the locking key's
//                   down-on-lock / up-on-unlock). Placeholder: the real source of this bit is a host register (S10).
// Out: ps2_key[10:0] = {strobe toggle, pressed, extended, scan code set 2} = MacPlus' adb.sv `ps2_key` input (its table turns the Set 2 code
//      into the ADB code, so the ADB layer stays upstream's). One event per GAP clocks (the ADB FIFO holds 8).
// clk is the (gated) MACHINE clock: events are paced in machine time, a stalled / paused machine cannot miss a strobe toggle.
//
// ORDER / TIMING (S12a, found on the C64U): adb.sv puts two queued events into ONE Talk R0 batch, first event in the LOW byte, and the Mac reads
// the HIGH byte first: two events that arrive between two Mac polls reach the Mac in reverse order (key before its shift: @ gave 2, * gave 8).
// So every modifier change (Shift, Control, Command, Option, synthesised or real) is followed by MGAP clocks (more than one ADB poll) before the next
// event, a press is held MGAP before anything follows, and a key release that is followed by a modifier restore waits MGAP too.
//
// Mapping BY PRINTED KEYCAP (US Mac layout), like st_keys: mode N = the Mac shift follows the C64 shift (letters, digits, ! # $ % ( ) < > ? ...),
// U = the Mac shift is held back (the C64 shifted symbol is an unshifted Mac key: ' [ ] and the cursor / function pairs), F = the Mac shift is
// forced (@ ^ * + : need shift on the Mac, the C64 has them unshifted); a third override adds Option (pound = Option+3). Commodore = Command, CTRL = Control, RUN/STOP = Option,
// DEL = Delete (backspace), shift + DEL = forward Delete, CRSR keys = arrows (shift = up / left), F1/F3/F5/F7 = F1..F8, HOME = Home,
// pound = Option+3, left-arrow = ` (shift ~), HOME = keypad Clear. Ordering (the Mac must see the shift state BEFORE the key): releases first,
// then a shift change, then presses. Keys that the matrix can not make (Tab, Esc, F9+, forward-delete only via shift + DEL) are not mapped.
// The matrix is accepted only after it has been quiet for STAB clocks (a 64 bit host register write is not atomic: shift and key must be seen together).
`timescale 1ns / 1ps
module se_keys #(
    parameter integer GAP  = 16384,          // machine clocks between two events (0.52 ms)
    parameter integer MGAP = 1048576,        // ... after a modifier event / a press / a release before a modifier restore (33 ms, > one ADB poll)
    parameter integer STAB = 1024            // the matrix must be unchanged for this many clocks
) (
    input  wire         clk,                 // machine clock (gated)
    input  wire         rst,
    input  wire [63:0]  keys,                // async, quasi static
    input  wire         shiftlock,           // async, level
    output reg  [10:0]  ps2_key = 11'd0,
    output wire [15:0]  st_events            // events sent
);
    localparam [6:0] NONE = 7'd127;
    localparam [6:0] I_SHIFT = 7'd0, I_SPACE = 7'd47, I_RET = 7'd48, I_BS = 7'd49, I_ESC = 7'd50, I_CTRL = 7'd51, I_CMD = 7'd52, I_OPT = 7'd53,
                     I_UP = 7'd54, I_DN = 7'd55, I_LT = 7'd56, I_RT = 7'd57, I_HOME = 7'd58, I_FDEL = 7'd59, I_F1 = 7'd60, I_CAPS = 7'd68, I_GRV = 7'd69, I_CLR = 7'd70;
    localparam [6:0] I_MINUS = 7'd37, I_EQ = 7'd38, I_LBR = 7'd39, I_RBR = 7'd40, I_SEMI = 7'd41, I_APO = 7'd42, I_COMMA = 7'd43, I_DOT = 7'd44,
                     I_SLASH = 7'd45, I_BSL = 7'd46;
    localparam integer NK = 71;
    localparam [1:0] N = 2'd0, U = 2'd1, F = 2'd2;

    function [6:0] L(input [7:0] c);          // letter 'a'..'z' -> id 1..26 (c = ASCII of the lower case letter)
        L = 7'd1 + (c - 8'd97);
    endfunction
    function [6:0] D(input [3:0] d);          // digit -> id: 1..9 -> 27..35, 0 -> 36
        D = (d == 4'd0) ? 7'd36 : (7'd26 + d);
    endfunction

    // one entry {mode, id}: i = C64 matrix index, s = a C64 shift is held
    function [9:0] ent(input [5:0] i, input s);
        reg [6:0] p; reg [1:0] m; reg o;
        begin
            p = NONE; m = N; o = 1'b0;
            case (i)
            6'd0:  begin p = s ? I_FDEL : I_BS; m = s ? U : N; end
            6'd1:  p = I_RET;
            6'd2:  begin p = s ? I_LT : I_RT; m = s ? U : N; end
            6'd3:  begin p = s ? (I_F1 + 7'd7) : (I_F1 + 7'd6); m = s ? U : N; end    // F7 / F8
            6'd4:  begin p = s ? (I_F1 + 7'd1) : I_F1;          m = s ? U : N; end    // F1 / F2
            6'd5:  begin p = s ? (I_F1 + 7'd3) : (I_F1 + 7'd2); m = s ? U : N; end    // F3 / F4
            6'd6:  begin p = s ? (I_F1 + 7'd5) : (I_F1 + 7'd4); m = s ? U : N; end    // F5 / F6
            6'd7:  begin p = s ? I_UP : I_DN; m = s ? U : N; end
            6'd8:  p = D(3);
            6'd9:  p = L("w");  6'd10: p = L("a");  6'd11: p = D(4);  6'd12: p = L("z");  6'd13: p = L("s");  6'd14: p = L("e");
            6'd16: p = D(5);    6'd17: p = L("r");  6'd18: p = L("d");
            6'd19: p = s ? D(7) : D(6);                                              // 6 / &  (shift + 7 on the Mac)
            6'd20: p = L("c");  6'd21: p = L("f");  6'd22: p = L("t");  6'd23: p = L("x");
            6'd24: begin if (s) begin p = I_APO; m = U; end else p = D(7); end        // 7 / '
            6'd25: p = L("y");  6'd26: p = L("g");
            6'd27: p = s ? D(9) : D(8);                                              // 8 / (
            6'd28: p = L("b");  6'd29: p = L("h");  6'd30: p = L("u");  6'd31: p = L("v");
            6'd32: p = s ? D(0) : D(9);                                              // 9 / )
            6'd33: p = L("i");  6'd34: p = L("j");
            6'd35: p = D(0);
            6'd36: p = L("m");  6'd37: p = L("k");  6'd38: p = L("o");  6'd39: p = L("n");
            6'd40: begin p = I_EQ; m = s ? U : F; end                                // + (shift + = on the Mac) / shift-+ = '=' (shift held back)
            6'd41: p = L("p");  6'd42: p = L("l");
            6'd43: p = I_MINUS;
            6'd44: p = I_DOT;
            6'd45: begin if (s) begin p = I_LBR; m = U; end else begin p = I_SEMI; m = F; end end   // : / [
            6'd46: begin if (s) begin p = I_LBR; m = F; end else begin p = D(2); m = F; end end   // @ (shift + 2) / { (shift + [)
            6'd47: p = I_COMMA;
            6'd48: begin if (s) begin p = I_BSL; m = F; end else begin p = D(3); m = U; o = 1'b1; end end   // pound = Option+3 / | (shift + \)
            6'd49: begin if (s) begin p = I_RBR; m = F; end else begin p = D(8); m = F; end end   // * (shift + 8) / } (shift + ])
            6'd50: begin if (s) begin p = I_RBR; m = U; end else begin p = I_SEMI; m = U; end end   // ; / ]
            6'd51: p = I_CLR;                                                         // CLR/HOME = keypad Clear
            6'd53: begin p = I_EQ; m = U; end                                         // = (shift-= also '=': shift held back, as the user asked)
            6'd54: begin p = D(6); m = F; end                                        // up-arrow = ^ (shift + 6)
            6'd55: p = I_SLASH;
            6'd56: p = D(1);
            6'd57: begin p = I_GRV; m = s ? F : U; end                                // left-arrow = ` / ~ (shift + `)
            6'd58: p = I_CTRL;
            6'd59: begin p = s ? I_APO : D(2); end                                   // 2 / "  (shift + ' on the Mac)
            6'd60: p = I_SPACE;
            6'd61: p = I_CMD;
            6'd62: p = L("q");
            6'd63: p = I_OPT;
            default: p = NONE;
            endcase
            ent = {o, m, p};
        end
    endfunction

    // id -> {extended, Set 2 code}
    function [8:0] sc(input [6:0] id);
        reg [7:0] c; reg e;
        begin
            e = 1'b0; c = 8'h00;
            if (id >= 7'd1 && id <= 7'd26) begin
                case (id)
                1: c=8'h1C; 2: c=8'h32; 3: c=8'h21; 4: c=8'h23; 5: c=8'h24; 6: c=8'h2B; 7: c=8'h34; 8: c=8'h33; 9: c=8'h43; 10: c=8'h3B;
                11: c=8'h42; 12: c=8'h4B; 13: c=8'h3A; 14: c=8'h31; 15: c=8'h44; 16: c=8'h4D; 17: c=8'h15; 18: c=8'h2D; 19: c=8'h1B; 20: c=8'h2C;
                21: c=8'h3C; 22: c=8'h2A; 23: c=8'h1D; 24: c=8'h22; 25: c=8'h35; default: c=8'h1A;
                endcase
            end else case (id)
                27: c=8'h16; 28: c=8'h1E; 29: c=8'h26; 30: c=8'h25; 31: c=8'h2E; 32: c=8'h36; 33: c=8'h3D; 34: c=8'h3E; 35: c=8'h46; 36: c=8'h45;
                37: c=8'h4E; 38: c=8'h55; 39: c=8'h54; 40: c=8'h5B; 41: c=8'h4C; 42: c=8'h52; 43: c=8'h41; 44: c=8'h49; 45: c=8'h4A; 46: c=8'h5D;
                47: c=8'h29; 48: c=8'h5A; 49: c=8'h66; 50: c=8'h76; 51: c=8'h14; 52: c=8'h11;
                53: begin e=1'b1; c=8'h1F; end                   // Option = the "Windows" key
                54: begin e=1'b1; c=8'h75; end                   // up
                55: begin e=1'b1; c=8'h72; end                   // down
                56: begin e=1'b1; c=8'h6B; end                   // left
                57: begin e=1'b1; c=8'h74; end                   // right
                58: begin e=1'b1; c=8'h6C; end                   // home
                59: begin e=1'b1; c=8'h71; end                   // forward delete
                60: c=8'h05; 61: c=8'h06; 62: c=8'h04; 63: c=8'h0C; 64: c=8'h03; 65: c=8'h0B; 66: c=8'h83; 67: c=8'h0A;
                68: c=8'h58;
                69: c=8'h0E;                                     // `
                70: c=8'h77;                                     // keypad Clear (the Set 2 num lock code)
                default: c=8'h12;                                // 0 = shift
            endcase
            sc = {e, c};
        end
    endfunction

    // ---- matrix: 2 flops, then accepted when stable for STAB clocks
    (* ASYNC_REG = "TRUE" *) reg [63:0] k_a = 64'd0, k_b = 64'd0;
    (* ASYNC_REG = "TRUE" *) reg [1:0]  l_a = 2'd0;
    reg [63:0] k_q = 64'd0, k_acc = 64'd0;
    reg        l_q = 1'b0;
    reg [15:0] stab = 16'd0;
    always @(posedge clk) begin
        k_a <= keys; k_b <= k_a; l_a <= {l_a[0], shiftlock};
        k_q <= k_b;
        if (rst) begin k_acc <= 64'd0; stab <= 16'd0; end
        else if (k_b != k_q) stab <= 16'd0;
        else if (stab == STAB) k_acc <= k_q;
        else stab <= stab + 16'd1;
    end

    // ---- desired Mac key states
    reg [NK-1:0] want;
    reg          sup, frc, sh, oopt;
    reg [9:0]    e;
    integer      n;
    reg          cap_d = 1'b0;
    reg [NK-1:0] have = {NK{1'b0}};
    always @(*) begin
        want = {NK{1'b0}}; sup = 1'b0; frc = 1'b0; oopt = 1'b0;
        sh = k_acc[15] | k_acc[52];
        for (n = 0; n < 64; n = n + 1) begin
            e = ent(n[5:0], sh);
            if (k_acc[n] && e[6:0] != NONE) begin
                want[e[6:0]] = 1'b1;
                if (e[8:7] == U) sup = 1'b1;
                if (e[8:7] == F) frc = 1'b1;
                if (e[9]) oopt = 1'b1;
            end
        end
        want[I_SHIFT] = (sh & ~sup) | frc;
        want[I_OPT]   = want[I_OPT] | oopt;
        want[I_CAPS]  = cap_d;
    end

    // ---- event engine: releases, then a shift change, then presses; one event per GAP clocks
    reg [31:0] gap = 32'd0;
    reg [15:0] nev = 16'd0;
    assign st_events = nev;
    reg        found; reg [6:0] fi; reg fp;
    integer    j;
    always @(*) begin
        found = 1'b0; fi = 7'd0; fp = 1'b0;
        for (j = NK - 1; j >= 1; j = j - 1) if (have[j] & ~want[j]) begin found = 1'b1; fi = j[6:0]; fp = 1'b0; end
        if (!found && (have[0] != want[0])) begin found = 1'b1; fi = 7'd0; fp = want[0]; end
        if (!found) for (j = I_OPT; j >= I_CTRL; j = j - 1) if (~have[j] & want[j]) begin found = 1'b1; fi = j[6:0]; fp = 1'b1; end   // modifiers before keys
        if (!found) for (j = NK - 1; j >= 1; j = j - 1) if (~have[j] & want[j]) begin found = 1'b1; fi = j[6:0]; fp = 1'b1; end
    end
    wire pend_mod = (have[0] != want[0]) | (have[I_OPT:I_CTRL] != want[I_OPT:I_CTRL]);
    wire is_mod   = (fi == 7'd0) | (fi >= I_CTRL && fi <= I_OPT);
    wire [8:0] fsc = sc(fi);
    always @(posedge clk) begin
        l_q <= l_a[1];
        if (rst) begin
            ps2_key <= 11'd0; have <= {NK{1'b0}}; gap <= GAP; cap_d <= 1'b0; nev <= 16'd0;
        end else begin
            if (l_a[1] != l_q) cap_d <= 1'b1;                       // an edge of the shift lock = one tap of Caps Lock
            if (have[I_CAPS] & cap_d) cap_d <= 1'b0;
            if (gap != 0) gap <= gap - 32'd1;
            else if (found) begin
                ps2_key <= {~ps2_key[10], fp, fsc};
                have[fi] <= fp;
                gap <= (fp | is_mod | pend_mod) ? MGAP : GAP;
                nev <= nev + 16'd1;
            end
        end
    end
endmodule
