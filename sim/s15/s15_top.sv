// S15 sound / RAM-size bench top: the SE machine (s2_machine, RAM size strap as a port) + the behavioural memory of S2 (s2_mem, ROM preloaded) + se_audio (the
// real S6 module; m_edge = 1 because this machine has no clock gate). Inputs: clk (31.3344 MHz), mclk (12.288 MHz), sample_en (one mclk cycle in 256 = 48 kHz).
module s15_top
(
	input         clk,
	input         mclk,
	input         sample_en,
	input         mem_big,
	output        vsync,
	output [10:0] audio,
	output signed [23:0] audio_l,
	output [15:0] st_under,
	output [15:0] st_over,
	output [15:0] st_pairs
);
	reg [4:0] lcnt = 0;
	wire locked = &lcnt;
	always @(posedge clk) if (!locked) lcnt <= lcnt + 1'd1;

	wire [24:0] mem_addr; wire [15:0] mem_din, mem_dout; wire [1:0] mem_ds;
	wire mem_we, mem_oe, mem_latch;
	wire hsync_w, de_w, pix_w, cep_w;

	s2_machine m (
		.clk(clk), .locked(locked),
		.mem_addr(mem_addr), .mem_din(mem_din), .mem_ds(mem_ds), .mem_we(mem_we), .mem_oe(mem_oe),
		.mem_dout(mem_dout), .mem_latch(mem_latch),
		.pixelOut(pix_w), .vid_de(de_w), .hsync(hsync_w), .vsync(vsync), .ce_pix(cep_w), .audio(audio),
		.ps2_key(11'd0), .ps2_mouse(25'd0), .insertDisk(2'b00), .img800k(2'b00), .mediaSides(2'b00), .writeProtect(2'b11), .diskEject(), .diskMotor(), .diskAct(), .dsk_rd_ack(),
		.dbg_cpu_addr(), .dbg_cpu_as_n(), .dbg_cpu_fc(), .mem_big(mem_big), .timestamp(32'd0), .pram_ld(1'b0), .pram_i(160'd0), .pram_o(), .pram_wcnt(),
		.hd_mounted(2'b00), .hd_size(32'd0), .hd_lba0(), .hd_lba1(), .hd_rd(), .hd_wr(), .hd_ack(2'b00), .hd_buff_addr(8'd0), .hd_buff_dout(16'd0), .hd_buff_wr(1'b0), .hd_buff_din0(), .hd_buff_din1(), .dsk_commit_x(), .dsk_commit_addr_x(), .dsk_wr_ext()
	);
	s2_mem mem (.clk(clk), .latch(mem_latch), .addr(mem_addr), .din(mem_din), .ds(mem_ds),
	            .we(mem_we), .oe(mem_oe), .dout(mem_dout));
	se_audio au (.clk(clk), .m_edge(1'b1), .audio($signed(audio)), .mclk(mclk), .sample_en(sample_en), .mute(1'b0), .clr(1'b0),
	             .audio_l(audio_l), .audio_r(), .st_under(st_under), .st_over(st_over), .st_fill(), .st_fmin(), .st_fmax(), .st_pairs(st_pairs));
endmodule
