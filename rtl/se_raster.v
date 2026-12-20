// S19: the idle raster the host's scaler and the A/V port lock to (layer 2 pix_x / pix_y, and the line / frame syncs av_hs / av_vs = layer2_extra).
// rix-multicore-management notes/large-core-60hz-menu-recipe.md: the raster follows the register bit VMODE (the app's "Video system"), NOT the System Mode
// (picture_set_system does not move vmode_sys, and a C64_VIDEOFORMAT write would move sys_clk, the HDMI synthesizer's reference).
// One dot = 4 sys_clk. v60 = 1: 501 x 263 dots (2004 x 263 sys_clk = 59.82 Hz, the line av_rgb makes for 60 Hz); v60 = 0: 504 x 312 (2016 x 312 = 50.12 Hz).
// 10 bit x counter (9 bits truncate 518 .. 520). The host (mono/host/top.v) counts av_hs rises between two av_vs rises: fewer than 288 = 60 Hz = NTSC for the A/V port.
module se_raster (
    input  wire        sys_clk,
    input  wire        v60,                     // from the register block's clock domain: quasi static, synchronised here
    output reg  [3:0]  pix_color = 4'd0,
    output wire [9:0]  pix_x,
    output wire [8:0]  pix_y,
    output wire        av_hs,
    output wire        av_vs
);
    (* ASYNC_REG = "TRUE" *) reg [1:0] v60_s = 2'b11;
    always @(posedge sys_clk) v60_s <= {v60_s[0], v60};
    reg [1:0] dph = 2'd0;
    reg [9:0] dx = 10'd0;
    reg [8:0] dy = 9'd0;
    wire [9:0] x_last = v60_s[1] ? 10'd500 : 10'd503;
    wire [8:0] y_last = v60_s[1] ? 9'd262 : 9'd311;
    always @(posedge sys_clk) begin
        dph <= dph + 2'd1;
        if (dph == 2'd3) begin
            if (dx >= x_last) begin dx <= 10'd0; dy <= (dy >= y_last) ? 9'd0 : dy + 9'd1; end
            else dx <= dx + 10'd1;
        end
        pix_color <= 4'd0;
    end
    assign pix_x = dx;
    assign pix_y = dy;
    assign av_hs = dx < 10'd16;
    assign av_vs = dy == 9'd0;
endmodule
