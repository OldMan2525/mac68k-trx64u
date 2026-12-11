// S11c: debug overlay for the Mac SE core: twelve 32-bit probe words drawn as hex digits (white on black) over the bottom 48 lines of the
// machine's own picture, so a photo of the screen reads the core's counters (the app's report does not work on this platform). Sits between
// the machine's pixel stream and se_pixw; everything is on the gated machine clock `clk` with the dot enable `ce`.
// Layout: 3 rows x 4 words, 8 hex digits a word, MSB first; digit cell = 8 x 8 font cells doubled = 16 x 16 pixels (5x7 glyph), a word =
// 128 pixels, a row = 512 pixels (the whole picture width), rows at picture lines 294-309, 310-325, 326-341. A word starts with a thin
// white vertical bar (its left edge). Word order: row 0 = w[0..3], row 1 = w[4..7], row 2 = w[8..11], left to right.
// The words are taken at every frame start (vsync fall), so a digit never changes inside a frame. `en` off = picture untouched.
// The pixel path is delayed by three dots (pix / de), the overlay pipeline needs them; vsync and ce are not delayed.
`timescale 1ns / 1ps
module se_dbgov (
    input  wire         clk,
    input  wire         en,
    input  wire         four,        // S17: four rows (16 words) from line 278, else three rows (words w12..w15 unused) from line 294
    input  wire [511:0] words,       // {w15, ..., w1, w0}
    input  wire         ce,
    input  wire         pix_i,
    input  wire         de_i,
    input  wire         vsync_i,
    output wire         pix_o,
    output wire         de_o
);
    wire [8:0] Y0 = four ? 9'd278 : 9'd294;
    function [4:0] glyph(input [6:0] a);       // {nibble, row}: 5x7 font, MSB = left column
        case (a)
        {4'h0, 3'd0}: glyph = 5'b01110;
        {4'h0, 3'd1}: glyph = 5'b10001;
        {4'h0, 3'd2}: glyph = 5'b10011;
        {4'h0, 3'd3}: glyph = 5'b10101;
        {4'h0, 3'd4}: glyph = 5'b11001;
        {4'h0, 3'd5}: glyph = 5'b10001;
        {4'h0, 3'd6}: glyph = 5'b01110;
        {4'h1, 3'd0}: glyph = 5'b00100;
        {4'h1, 3'd1}: glyph = 5'b01100;
        {4'h1, 3'd2}: glyph = 5'b00100;
        {4'h1, 3'd3}: glyph = 5'b00100;
        {4'h1, 3'd4}: glyph = 5'b00100;
        {4'h1, 3'd5}: glyph = 5'b00100;
        {4'h1, 3'd6}: glyph = 5'b01110;
        {4'h2, 3'd0}: glyph = 5'b01110;
        {4'h2, 3'd1}: glyph = 5'b10001;
        {4'h2, 3'd2}: glyph = 5'b00001;
        {4'h2, 3'd3}: glyph = 5'b00010;
        {4'h2, 3'd4}: glyph = 5'b00100;
        {4'h2, 3'd5}: glyph = 5'b01000;
        {4'h2, 3'd6}: glyph = 5'b11111;
        {4'h3, 3'd0}: glyph = 5'b11110;
        {4'h3, 3'd1}: glyph = 5'b00001;
        {4'h3, 3'd2}: glyph = 5'b00001;
        {4'h3, 3'd3}: glyph = 5'b01110;
        {4'h3, 3'd4}: glyph = 5'b00001;
        {4'h3, 3'd5}: glyph = 5'b00001;
        {4'h3, 3'd6}: glyph = 5'b11110;
        {4'h4, 3'd0}: glyph = 5'b00010;
        {4'h4, 3'd1}: glyph = 5'b00110;
        {4'h4, 3'd2}: glyph = 5'b01010;
        {4'h4, 3'd3}: glyph = 5'b10010;
        {4'h4, 3'd4}: glyph = 5'b11111;
        {4'h4, 3'd5}: glyph = 5'b00010;
        {4'h4, 3'd6}: glyph = 5'b00010;
        {4'h5, 3'd0}: glyph = 5'b11111;
        {4'h5, 3'd1}: glyph = 5'b10000;
        {4'h5, 3'd2}: glyph = 5'b11110;
        {4'h5, 3'd3}: glyph = 5'b00001;
        {4'h5, 3'd4}: glyph = 5'b00001;
        {4'h5, 3'd5}: glyph = 5'b10001;
        {4'h5, 3'd6}: glyph = 5'b01110;
        {4'h6, 3'd0}: glyph = 5'b00110;
        {4'h6, 3'd1}: glyph = 5'b01000;
        {4'h6, 3'd2}: glyph = 5'b10000;
        {4'h6, 3'd3}: glyph = 5'b11110;
        {4'h6, 3'd4}: glyph = 5'b10001;
        {4'h6, 3'd5}: glyph = 5'b10001;
        {4'h6, 3'd6}: glyph = 5'b01110;
        {4'h7, 3'd0}: glyph = 5'b11111;
        {4'h7, 3'd1}: glyph = 5'b00001;
        {4'h7, 3'd2}: glyph = 5'b00010;
        {4'h7, 3'd3}: glyph = 5'b00100;
        {4'h7, 3'd4}: glyph = 5'b01000;
        {4'h7, 3'd5}: glyph = 5'b01000;
        {4'h7, 3'd6}: glyph = 5'b01000;
        {4'h8, 3'd0}: glyph = 5'b01110;
        {4'h8, 3'd1}: glyph = 5'b10001;
        {4'h8, 3'd2}: glyph = 5'b10001;
        {4'h8, 3'd3}: glyph = 5'b01110;
        {4'h8, 3'd4}: glyph = 5'b10001;
        {4'h8, 3'd5}: glyph = 5'b10001;
        {4'h8, 3'd6}: glyph = 5'b01110;
        {4'h9, 3'd0}: glyph = 5'b01110;
        {4'h9, 3'd1}: glyph = 5'b10001;
        {4'h9, 3'd2}: glyph = 5'b10001;
        {4'h9, 3'd3}: glyph = 5'b01111;
        {4'h9, 3'd4}: glyph = 5'b00001;
        {4'h9, 3'd5}: glyph = 5'b00010;
        {4'h9, 3'd6}: glyph = 5'b01100;
        {4'hA, 3'd0}: glyph = 5'b01110;
        {4'hA, 3'd1}: glyph = 5'b10001;
        {4'hA, 3'd2}: glyph = 5'b10001;
        {4'hA, 3'd3}: glyph = 5'b11111;
        {4'hA, 3'd4}: glyph = 5'b10001;
        {4'hA, 3'd5}: glyph = 5'b10001;
        {4'hA, 3'd6}: glyph = 5'b10001;
        {4'hB, 3'd0}: glyph = 5'b11110;
        {4'hB, 3'd1}: glyph = 5'b10001;
        {4'hB, 3'd2}: glyph = 5'b10001;
        {4'hB, 3'd3}: glyph = 5'b11110;
        {4'hB, 3'd4}: glyph = 5'b10001;
        {4'hB, 3'd5}: glyph = 5'b10001;
        {4'hB, 3'd6}: glyph = 5'b11110;
        {4'hC, 3'd0}: glyph = 5'b01110;
        {4'hC, 3'd1}: glyph = 5'b10001;
        {4'hC, 3'd2}: glyph = 5'b10000;
        {4'hC, 3'd3}: glyph = 5'b10000;
        {4'hC, 3'd4}: glyph = 5'b10000;
        {4'hC, 3'd5}: glyph = 5'b10001;
        {4'hC, 3'd6}: glyph = 5'b01110;
        {4'hD, 3'd0}: glyph = 5'b11100;
        {4'hD, 3'd1}: glyph = 5'b10010;
        {4'hD, 3'd2}: glyph = 5'b10001;
        {4'hD, 3'd3}: glyph = 5'b10001;
        {4'hD, 3'd4}: glyph = 5'b10001;
        {4'hD, 3'd5}: glyph = 5'b10010;
        {4'hD, 3'd6}: glyph = 5'b11100;
        {4'hE, 3'd0}: glyph = 5'b11111;
        {4'hE, 3'd1}: glyph = 5'b10000;
        {4'hE, 3'd2}: glyph = 5'b10000;
        {4'hE, 3'd3}: glyph = 5'b11110;
        {4'hE, 3'd4}: glyph = 5'b10000;
        {4'hE, 3'd5}: glyph = 5'b10000;
        {4'hE, 3'd6}: glyph = 5'b11111;
        {4'hF, 3'd0}: glyph = 5'b11111;
        {4'hF, 3'd1}: glyph = 5'b10000;
        {4'hF, 3'd2}: glyph = 5'b10000;
        {4'hF, 3'd3}: glyph = 5'b11110;
        {4'hF, 3'd4}: glyph = 5'b10000;
        {4'hF, 3'd5}: glyph = 5'b10000;
        {4'hF, 3'd6}: glyph = 5'b10000;
        default: glyph = 5'b00000;
        endcase
    endfunction

    reg [511:0] w = 512'd0;
    reg         vs_d = 1'b1, de_d = 1'b0;
    reg [8:0]   cnt = 9'd0;
    reg [9:0]   ry = 10'h3FF;
    wire        fs = vs_d & ~vsync_i;
    wire        ls = ce & de_i & ~de_d;
    wire [8:0]  cx = ls ? 9'd0 : cnt;
    wire [9:0]  cy = ls ? ry + 10'd1 : ry;
    always @(posedge clk) begin
        vs_d <= vsync_i;
        if (fs) begin w <= words; ry <= 10'h3FF; end
        if (ce) begin
            de_d <= de_i;
            if (de_i) cnt <= cx + 9'd1;
            if (ls) ry <= ry + 10'd1;
        end
    end

    // stage 1: which word / digit / font cell (dot rate)
    wire [9:0]  dy = cy - {1'b0, Y0};
    wire        in_y = (cy >= {1'b0, Y0}) && (cy < 10'd342);
    reg  [31:0] s1_w = 32'd0;
    reg  [2:0]  s1_dig = 3'd0, s1_fx = 3'd0, s1_fy = 3'd0;
    reg         s1_in = 1'b0, s1_sep = 1'b0;
    reg  [3:0]  s2_nib = 4'd0;
    reg  [2:0]  s2_fx = 3'd0, s2_fy = 3'd0;
    reg         s2_in = 1'b0, s2_sep = 1'b0;
    reg         s3_ov = 1'b0, s3_in = 1'b0;
    reg [2:0]   pd = 3'd0, dd = 3'd0;
    wire [3:0]  wsel = {dy[5:4], cx[8:7]};                       // row * 4 + column (0..15)
    wire [4:0]  gl = glyph({s2_nib, s2_fy});
    always @(posedge clk) if (ce) begin
        s1_w   <= w[32*wsel +: 32];
        s1_dig <= cx[6:4]; s1_fx <= cx[3:1]; s1_fy <= dy[3:1];
        s1_in  <= en & in_y & de_i;
        s1_sep <= (cx[6:4] == 3'd0) && (cx[3:1] == 3'd0);
        s2_nib <= s1_w[4*(3'd7 - s1_dig) +: 4];
        s2_fx <= s1_fx; s2_fy <= s1_fy; s2_in <= s1_in; s2_sep <= s1_sep;
        s3_in <= s2_in;
        s3_ov <= s2_sep | ((s2_fx >= 3'd1) && (s2_fx <= 3'd5) && (s2_fy <= 3'd6) && gl[3'd5 - s2_fx]);
        pd <= {pd[1:0], pix_i};
        dd <= {dd[1:0], de_i};
    end
    assign pix_o = s3_in ? s3_ov : pd[2];
    assign de_o  = dd[2];
endmodule
