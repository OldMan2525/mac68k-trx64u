// S19: the idle raster (rtl/se_raster.v) against the recipe: frames of 2004 x 263 sys_clk (60 Hz) and 2016 x 312 (50 Hz), counters of 10 bits,
// and the host's rule (mono/host/top.v: av_hs rises counted between two av_vs rises, fewer than 288 = 60 Hz) gives 60 Hz for the 60 Hz raster and 50 Hz for the other.
// Run: iverilog -g2012 -o /tmp/tb_raster sim/s19/tb_raster.v rtl/se_raster.v && vvp /tmp/tb_raster
`timescale 1ns/1ps
module tb_raster;
    reg sys_clk = 0, v60 = 1;
    wire [3:0] pc; wire [9:0] px; wire [8:0] py; wire hs, vs;
    se_raster dut (.sys_clk(sys_clk), .v60(v60), .pix_color(pc), .pix_x(px), .pix_y(py), .av_hs(hs), .av_vs(vs));
    always #5 sys_clk = ~sys_clk;
    // the host's A/V standard counter, as mono/host/top.v has it
    reg hs_d = 0, vs_d = 0, av_v60 = 0; reg [9:0] lines = 0;
    always @(posedge sys_clk) begin
        hs_d <= hs; vs_d <= vs;
        if (vs && !vs_d) begin av_v60 <= lines < 10'd288; lines <= 10'd0; end
        else if (hs && !hs_d && lines != 10'h3FF) lines <= lines + 10'd1;
    end
    integer errors = 0, t0 = 0, t1 = 0, n = 0, maxx = 0, maxy = 0, cyc = 0;
    reg vs_p = 0;
    always @(posedge sys_clk) begin
        cyc <= cyc + 1; vs_p <= vs;
        if (px > maxx) maxx = px;
        if (py > maxy) maxy = py;
        if (vs && !vs_p) begin t0 <= t1; t1 <= cyc; n <= n + 1; end
    end
    task frame(input integer want, input integer wx, input integer wy, input want60, input [8*6:1] name);
        begin
            maxx = 0; maxy = 0;
            repeat (3) begin @(posedge vs); end
            repeat (2) begin @(posedge vs); end
            @(posedge sys_clk); @(posedge sys_clk);
            if (t1 - t0 !== want) begin errors = errors + 1; $display("TB_RASTER FAIL %0s: frame %0d sys_clk, want %0d", name, t1 - t0, want); end
            if (maxx !== wx || maxy !== wy) begin errors = errors + 1; $display("TB_RASTER FAIL %0s: max x %0d y %0d, want %0d %0d", name, maxx, maxy, wx, wy); end
            if (av_v60 !== want60) begin errors = errors + 1; $display("TB_RASTER FAIL %0s: the host's av_v60 is %0d", name, av_v60); end
            else $display("TB_RASTER %0s: %0d sys_clk a frame, x 0..%0d, y 0..%0d, A/V standard %0s", name, t1 - t0, maxx, maxy, av_v60 ? "60 Hz" : "50 Hz");
        end
    endtask
    initial begin
        v60 = 1; frame(2004 * 263, 500, 262, 1'b1, "60 Hz");
        v60 = 0; repeat (3) @(posedge vs); frame(2016 * 312, 503, 311, 1'b0, "50 Hz");
        v60 = 1; repeat (3) @(posedge vs); frame(2004 * 263, 500, 262, 1'b1, "back  ");
        if (errors == 0) $display("TB_RASTER PASS"); else $display("TB_RASTER FAIL (%0d)", errors);
        $finish;
    end
endmodule
