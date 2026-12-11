// S2 sim top: s2_machine + s2_mem, one clock (clk_sys 31.3344 MHz; addrController derives the 8/16 MHz enables).
module s2_top
(
	input         clk,
	output        pix,          // 1 = white
	output        de,
	output        hsync,
	output        vsync,
	output        ce_pix,
	output [10:0] audio,
	output [23:1] cpu_addr,
	output        cpu_as_n,
	output  [2:0] cpu_fc
);
	reg [4:0] lcnt = 0;
	wire locked = &lcnt;
	always @(posedge clk) if (!locked) lcnt <= lcnt + 1'd1;

	wire [24:0] mem_addr; wire [15:0] mem_din, mem_dout; wire [1:0] mem_ds;
	wire mem_we, mem_oe, mem_latch;

	s2_machine m (
		.clk(clk), .locked(locked),
		.mem_addr(mem_addr), .mem_din(mem_din), .mem_ds(mem_ds), .mem_we(mem_we), .mem_oe(mem_oe),
		.mem_dout(mem_dout), .mem_latch(mem_latch),
		.pixelOut(pix), .vid_de(de), .hsync(hsync), .vsync(vsync), .ce_pix(ce_pix), .audio(audio),
		.ps2_key(11'd0), .ps2_mouse(25'd0), .insertDisk(2'b00), .img800k(2'b00), .mediaSides(2'b00), .writeProtect(2'b11), .diskEject(), .diskMotor(), .diskAct(), .dsk_rd_ack(),
		.dbg_cpu_addr(cpu_addr), .dbg_cpu_as_n(cpu_as_n), .dbg_cpu_fc(cpu_fc), .mem_big(1'b0), .timestamp(32'd0), .pram_ld(1'b0), .pram_i(160'd0), .pram_o(), .pram_wcnt(), .hd_mounted(2'b00), .hd_size(32'd0), .hd_lba0(), .hd_lba1(), .hd_rd(), .hd_wr(), .hd_ack(2'b00), .hd_buff_addr(8'd0), .hd_buff_dout(16'd0), .hd_buff_wr(1'b0), .hd_buff_din0(), .hd_buff_din1(), .dsk_commit_x(), .dsk_commit_addr_x(), .dsk_wr_ext()
	);
	s2_mem mem (.clk(clk), .latch(mem_latch), .addr(mem_addr), .din(mem_din), .ds(mem_ds),
	            .we(mem_we), .oe(mem_oe), .dout(mem_dout));
endmodule
