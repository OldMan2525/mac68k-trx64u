// S5: the Mac SE picture (512 x 342, 1 bit per pixel, 1 = white) into a frame buffer in the DDR2 for the host's pixel layer: RGB565
// (white = 0xFFFF, black = 0x0000), 512 x 342 source pixels (1024 bytes a row, 350,208 bytes a buffer), four buffers in a ring (the layer
// shows one, the app flips on the frame-done report, the writer fills the next one). Same shape as atarist-trx64u rtl/st_pixw.v (line
// buffer in the pixel domain, a line handed to ui_clk by a toggle, one e_ write at a time, quasi static registers taken when two samples
// agree), simplified: one geometry, no colour, no window offsets (the SE's de is the window), no overlay.
//
// Source = the machine's video OUTPUTS (pixelOut / vid_de / vsync / ce_pix of MacPlus' videoTimer/videoShifter), not the RAM: nothing of the
// memory path is touched and the picture is exactly what the Mac displays, buffer select (PA6) and all. A pixel = `ce` (= clk16_en_p,
// the 15.6672 MHz dot enable) while `de`. 512 pixels in a row of `de` = one line; vsync FALLING = the start of a frame (the active lines of
// a frame follow it in the machine's timing, the sim of S2 hashes the 512 x 342 collected up to the next fall).
//
// Display: the host layer shows this at scale 2 on 1080p = 1024 x 684 centred (a descriptor setting, not RTL: the layer is 512 x 342
// RGB565, stride 1024 bytes, 4 buffers at fb_base + n * fb_stride).
//
// Clocking: `clk` is the GATED machine clock (stalls stop it, and with it the whole pixel side); `ce` is an enable on it. A finished line
// crosses to ui_clk by a toggle; the ui side reads it from the line buffer (two lines of 64 words x 128 bit) and writes it through the e_
// port (one 128-bit write at a time). NO back pressure on the machine: a line handed over before the previous one is written is lost and
// counted (`overruns`); the next frame is right.
`timescale 1ns / 1ps
module se_pixw #(
    parameter [31:0] FB_BASE   = 32'h00C00000,        // DDR2 byte address of buffer 0 (after se_mem's 10 MB: RAM 4 + disk 4 + ROM 2)
    parameter [31:0] FB_STRIDE = 32'h00080000         // bytes between buffers (>= 350,208; 512 KiB)
) (
    input  wire         clk,                          // the gated machine clock
    input  wire         rst,                          // synchronous to clk (the clock has to run while it is high)
    input  wire         ce,                           // dot enable on clk (clk16_en_p)
    input  wire         pix,                          // pixelOut, 1 = white
    input  wire         de,
    input  wire         vsync,                        // active low pulse; the falling edge starts a frame
    output wire         quiet,                        // clk: no line is on its way to the DDR2
    output reg          frame_tgl = 1'b0,             // toggles with every frame whose last line is written
    output reg  [7:0]   latest = 8'd0,                // b7 valid, b1:0 the buffer of the newest complete frame
    output reg  [7:0]   seq = 8'd0,                   // frames reported
    output reg  [15:0]  overruns = 16'd0,             // lines lost: handed over before the previous one was written
    output reg  [15:0]  bad_lines = 16'd0,            // frames that ended with a row count other than 342
    // quasi static, from the app (cpu_clk)
    input  wire [31:0]  fb_base,
    input  wire [31:0]  fb_stride,
    // ui_clk: the host's e_ port
    input  wire         ui_clk,
    input  wire         ui_rst,
    output reg  [26:0]  e_addr = 27'd0,               // 16-bit units
    output reg  [2:0]   e_cmd = 3'd0,
    output reg          e_en = 1'b0,
    input  wire         e_rdy,
    output reg  [127:0] e_wdf_data = 128'd0,
    output wire [15:0]  e_wdf_mask,
    output wire         e_wdf_wren
);
    localparam integer ROWS = 342;
    localparam integer WORDS = 64;                    // 128-bit words a row (8 pixels each)
    // ------------------------------------------------------------------ clk side
    reg         de_d = 1'b0, vs_d = 1'b1;
    reg         in_frame = 1'b0;
    reg [8:0]   cnt = 9'd0;                           // pixel in the line
    reg [9:0]   row = 10'd0;                          // line index of the frame
    reg [127:0] acc = 128'd0;
    reg         half = 1'b0;
    reg [1:0]   fcnt = 2'd0, fwb = 2'd0;
    reg         waiting_last = 1'b0;
    reg [127:0] lb [0:127];
    reg         ln_tgl = 1'b0;
    reg [8:0]   ln_row = 9'd0;
    reg [1:0]   ln_wb = 2'd0;
    reg         ln_half = 1'b0;
    wire        ack_tgl;
    (* ASYNC_REG = "TRUE" *) reg [1:0] ack_s = 2'b00;
    assign quiet = (ack_s[1] == ln_tgl);

    wire        fs = vs_d & ~vsync;                   // frame start (every machine clock, vsync is not tied to ce)
    wire        ls = ce & de & ~de_d;                 // first pixel of a line
    wire [8:0]  cn = ls ? 9'd0 : cnt;
    wire        take = ce & de & in_frame & (row < ROWS);
    wire [15:0] px = pix ? 16'hFFFF : 16'h0000;
    wire        last = take & (cn == 9'd511);

    always @(posedge clk) begin
        ack_s <= {ack_s[0], ack_tgl};
        vs_d <= vsync;
        if (fs) begin
            if (in_frame && row != ROWS) bad_lines <= bad_lines + 16'd1;
            in_frame <= 1'b1; row <= 10'd0; waiting_last <= 1'b0;
            fwb <= fcnt; fcnt <= fcnt + 2'd1;
        end
        if (ce) begin
            de_d <= de;
            if (de) cnt <= cn + 9'd1;
            if (take) begin
                acc <= {px, acc[127:16]};
                if (cn[2:0] == 3'd7) lb[{half, cn[8:3]}] <= {px, acc[127:16]};
            end
            if (last) begin                          // the line is complete: hand it to the ui side
                if (ack_s[1] != ln_tgl) overruns <= overruns + 16'd1;
                ln_tgl <= ~ln_tgl;
                ln_row <= row[8:0]; ln_wb <= fwb; ln_half <= half;
                half <= ~half;
                row <= row + 10'd1;
                if (row == ROWS - 1) waiting_last <= 1'b1;
            end
        end
        // frame done: the last line is written (acknowledged by the ui side)
        if (waiting_last && ack_s[1] == ln_tgl) begin
            waiting_last <= 1'b0;
            frame_tgl <= ~frame_tgl;
            latest <= {1'b1, 5'd0, fwb};
            seq <= seq + 8'd1;
        end
        if (rst) begin in_frame <= 1'b0; waiting_last <= 1'b0; de_d <= 1'b0; vs_d <= 1'b1; cnt <= 9'd0; end
    end

    // ------------------------------------------------------------------ ui_clk side
    (* ASYNC_REG = "TRUE" *) reg [2:0] ln_s = 3'b000;
    reg         ack_r = 1'b0;
    assign ack_tgl = ack_r;
    reg [127:0] lb_q = 128'd0;
    reg [6:0]   rd_a = 7'd0;
    reg [3:0]   us = 4'd0;
    reg [6:0]   ug = 7'd0;
    reg [8:0]   u_row = 9'd0;
    reg [1:0]   u_wb = 2'd0;
    reg         u_half = 1'b0;
    reg [31:0]  b_a = 32'd0, b_b = 32'd0, b_q = FB_BASE;
    reg [31:0]  s_a = 32'd0, s_b = 32'd0, s_q = FB_STRIDE;
    reg [26:0]  buf_w = 27'd0;
    localparam U_IDLE = 4'd0, U_BASE = 4'd1, U_RD = 4'd2, U_W1 = 4'd3, U_W2 = 4'd4, U_PUT = 4'd5, U_NEXT = 4'd6;
    wire [26:0] row_w = {9'd0, u_row, 9'd0};           // 512 16-bit units a row
    wire [26:0] base_w = b_q[27:1];
    wire [26:0] stride_w = s_q[27:1];
    assign e_wdf_mask = 16'h0000;
    assign e_wdf_wren = e_en & (e_cmd == 3'b000);

    always @(posedge ui_clk) begin
        ln_s <= {ln_s[1:0], ln_tgl};
        lb_q <= lb[rd_a];
        b_a <= fb_base;   b_b <= b_a;   if (b_a == b_b) b_q <= b_b;
        s_a <= fb_stride; s_b <= s_a;   if (s_a == s_b) s_q <= s_b;
        if (ui_rst) begin
            us <= U_IDLE; e_en <= 1'b0;
        end else case (us)
        U_IDLE: if (ln_s[2] != ln_s[1]) begin
            u_row <= ln_row; u_wb <= ln_wb; u_half <= ln_half; ug <= 7'd0;
            us <= U_BASE;
        end
        U_BASE: begin
            buf_w <= base_w + (u_wb == 2'd0 ? 27'd0 : u_wb == 2'd1 ? stride_w : u_wb == 2'd2 ? {stride_w[25:0], 1'b0} : {stride_w[25:0], 1'b0} + stride_w);
            us <= U_RD;
        end
        U_RD: begin rd_a <= {u_half, ug[5:0]}; us <= U_W1; end
        U_W1: us <= U_W2;
        U_W2: begin
            e_wdf_data <= lb_q;
            e_addr <= buf_w + row_w + {17'd0, ug[5:0], 3'd0};
            e_cmd <= 3'b000;
            e_en <= 1'b1;
            us <= U_PUT;
        end
        U_PUT: if (e_rdy) begin e_en <= 1'b0; us <= U_NEXT; end
        U_NEXT: begin
            if (ug == WORDS - 1) begin ack_r <= ln_s[2]; us <= U_IDLE; end
            else begin ug <= ug + 7'd1; us <= U_RD; end
        end
        default: us <= U_IDLE;
        endcase
    end
endmodule
