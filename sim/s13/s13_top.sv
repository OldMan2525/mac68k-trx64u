// S13 sim top = s5_top (gated machine clock + se_ce + se_mem + se_pixw) plus CPU-rate counters (hierarchical probes into s2_machine; no RTL change).
// S5 sim top = s3_top + se_pixw (frame writer, e_ port) on the same DDR2 model behind a c_/e_ arbiter (c_ first, as the TRX arbiter) + a readback port (dbg_a/dbg_d).
// S3 sim top (S4: the clock enable is rtl/se_ce.v, the NCO stand-in of the C++ is gone): s2_machine on the GATED clock mclk (what the BUFGCE gives it) + se_mem + mig_ui_model (the host's DDR2 UI model) on the
// ungated base clock clk (34 MHz) / ui_clk (75 MHz). sim_main3.cpp drives the three clocks; se_ce (NCO + catch-up, hold = stall, pause = flush) makes `ce`;
// ce is read by the C++ before the edge and mclk is pulsed with clk iff ce (what the BUFGCE does).
// The ROM (+rom_hex, +rom_slot as in s2_mem) is preloaded into the model's DDR2 at ROM_BASE + slot * 0x40000 words.
module s13_top
(
	input         clk,          // base clock
	input         mclk,         // gated machine clock (= clk when ce)
	input         ui_clk,
	output        ce,
	output        pix,
	output        de,
	output        hsync,
	output        vsync,
	output        ce_pix,
	output [10:0] audio,
	output [23:1] cpu_addr,
	output        cpu_as_n,
	output  [2:0] cpu_fc,
	output        stall,
	output [31:0] st_blocked, st_lost,
	output [17:0] st_lag_max,
	output  [7:0] pw_seq, pw_latest,
	output [15:0] pw_overruns, pw_bad,
	input  [26:0] dbg_a,
	output [15:0] dbg_d,
	output [31:0] k_mclk, k_phi1, k_phi2, k_efall, k_as, k_delayed, k_hold_clk, k_disp_phi1,
	output [2047:0] k_hist,
	output [31:0] st_cycles, st_miss, st_stalled, st_hold_clk, st_viol, st_pf, st_reads, st_writes, st_age_max
);
	localparam [26:0] RAM_BASE = 27'h0000000, DISK_BASE = 27'h0200000, ROM_BASE = 27'h0400000;

	reg [4:0] lcnt = 0;                       // as s2_top, on the machine clock
	wire locked = &lcnt;
	always @(posedge mclk) if (!locked) lcnt <= lcnt + 1'd1;

	reg [11:0] fcnt = 0;                      // cache flush / DDR2 calibration time, on the base clock
	wire flush = ~&fcnt;
	always @(posedge clk) if (flush) fcnt <= fcnt + 1'd1;
	se_ce #(.FTW(`ifdef BOARD 32'd3902826474 `else 32'd3958241860 `endif)) u_ce (.clk(clk), .rst(1'b0), .hold(stall), .pause(flush), .ce(ce), .st_edges(), .st_blocked(st_blocked),
	                                   .st_lost(st_lost), .st_lag_max(st_lag_max), .lag());   // FTW = 2^32 * 31.3344 / 34.000 (the harness base clock)

	wire [24:0] mem_addr; wire [15:0] mem_din, mem_dout; wire [1:0] mem_ds;
	wire mem_we, mem_oe, mem_latch;
	s2_machine m (
		.mem_big(1'b0), .timestamp(32'd0), .pram_ld(1'b0), .pram_i(160'd0), .pram_o(), .pram_wcnt(),
		.clk(mclk), .locked(locked),
		.mem_addr(mem_addr), .mem_din(mem_din), .mem_ds(mem_ds), .mem_we(mem_we), .mem_oe(mem_oe),
		.mem_dout(mem_dout), .mem_latch(mem_latch),
		.pixelOut(pix), .vid_de(de), .hsync(hsync), .vsync(vsync), .ce_pix(ce_pix), .audio(audio),
		.ps2_key(11'd0), .ps2_mouse(25'd0), .insertDisk(2'b00), .img800k(2'b00), .mediaSides(2'b00), .writeProtect(2'b11), .diskEject(), .diskMotor(), .diskAct(), .dsk_rd_ack(),
		.dbg_cpu_addr(cpu_addr), .dbg_cpu_as_n(cpu_as_n), .dbg_cpu_fc(cpu_fc), .hd_mounted(2'b00), .hd_size(32'd0), .hd_lba0(), .hd_lba1(), .hd_rd(), .hd_wr(), .hd_ack(2'b00), .hd_buff_addr(8'd0), .hd_buff_dout(16'd0), .hd_buff_wr(1'b0), .hd_buff_din0(), .hd_buff_din1(), .dsk_commit_x(), .dsk_commit_addr_x(), .dsk_wr_ext()
	);


	// ---- S13 counters on the machine clock (every mclk edge = one machine clock, 31.3344 MHz on average) ----
	// phi1 = fx68k enPhi1 = CPU clock (7.8336 MHz). A bus cycle = AS low; its length d in phi1 clocks; hist[cat*16 + min(d,15)],
	// cat 0 ROM, 1 RAM in blanking, 2 RAM during display, 3 everything else (VIA/VPA, IWM, SCC, SCSI, unmapped).
	reg [31:0] c_mclk = 0, c_phi1 = 0, c_phi2 = 0, c_efall = 0, c_as = 0, c_delayed = 0, c_hold = 0, c_dphi1 = 0;
	reg        as_d = 1'b1, held = 1'b0, started = 1'b0;
	reg  [4:0] dur = 0;
	reg  [1:0] cat = 0;
	reg [31:0] hist [0:63];
	integer hi;
	initial for (hi = 0; hi < 64; hi = hi + 1) hist[hi] = 0;
	wire as_n = m._cpuAS;
	always @(posedge mclk) begin
		c_mclk <= c_mclk + 1;
		if (m.clk8_en_p) begin c_phi1 <= c_phi1 + 1; if (m.cpu_wait.display) c_dphi1 <= c_dphi1 + 1; end
		if (m.clk8_en_n) c_phi2 <= c_phi2 + 1;
		if (m.E_falling) c_efall <= c_efall + 1;
		if (m.cpu_wait_hold) c_hold <= c_hold + 1;
		as_d <= as_n;
		if (as_d && !as_n) begin
			c_as <= c_as + 1; dur <= 0; held <= 0;
			cat <= m.selectROM ? 2'd0 : m.selectRAM ? (m.cpu_wait.display ? 2'd2 : 2'd1) : 2'd3;
		end else if (!as_n) begin
			if (m.clk8_en_p && dur != 5'd31) dur <= dur + 1;
			if (m.cpu_wait_hold) held <= 1;
		end
		if (!as_d && as_n) begin
			hist[{cat, (dur > 5'd15) ? 4'd15 : dur[3:0]}] <= hist[{cat, (dur > 5'd15) ? 4'd15 : dur[3:0]}] + 1;
			if (held) c_delayed <= c_delayed + 1;
		end
	end
	assign k_mclk = c_mclk; assign k_phi1 = c_phi1; assign k_phi2 = c_phi2; assign k_efall = c_efall; assign k_as = c_as;
	assign k_delayed = c_delayed; assign k_hold_clk = c_hold; assign k_disp_phi1 = c_dphi1;
	genvar gi;
	generate for (gi = 0; gi < 64; gi = gi + 1) begin : hh assign k_hist[gi*32 +: 32] = hist[gi]; end endgenerate

	wire ui_rst, calib;
	wire [26:0] c_addr; wire [2:0] c_cmd; wire c_en; wire [127:0] c_wdf_data, app_rd_data; wire [15:0] c_wdf_mask;
	wire c_wdf_wren, app_rd_valid, app_rdy, app_wdf_rdy;
	wire [26:0] e_addr; wire [2:0] e_cmd; wire e_en, e_wdf_wren; wire [127:0] e_wdf_data; wire [15:0] e_wdf_mask;
	wire sel_c = c_en | c_wdf_wren;
	wire e_rdy = ~sel_c & app_rdy & app_wdf_rdy;
	mig_ui_model #(.MEM_WORDS(1 << 20), .RD_LAT(8), .MISS(4), .STALL_PCT(3), .CALIB(100)) ddr (
		.ui_clk(ui_clk), .ui_rst(ui_rst), .calib_done(calib),
		.app_addr(sel_c ? c_addr : e_addr), .app_cmd(sel_c ? c_cmd : e_cmd),
		.app_en(sel_c ? (c_en & (c_cmd == 3'b001 | app_wdf_rdy)) : (e_en & e_rdy)), .app_rdy(app_rdy),
		.app_wdf_data(sel_c ? c_wdf_data : e_wdf_data), .app_wdf_mask(sel_c ? c_wdf_mask : e_wdf_mask),
		.app_wdf_wren(sel_c ? (c_wdf_wren & app_rdy) : (e_wdf_wren & e_rdy)),
		.app_wdf_rdy(app_wdf_rdy), .app_rd_data(app_rd_data), .app_rd_data_valid(app_rd_valid));
	assign dbg_d = ddr.mem[dbg_a >> 3] >> {dbg_a[2:0], 4'd0};

	se_pixw pw (
		.clk(mclk), .rst(1'b0), .ce(ce_pix), .pix(pix), .de(de), .vsync(vsync), .quiet(), .frame_tgl(), .latest(pw_latest), .seq(pw_seq),
		.overruns(pw_overruns), .bad_lines(pw_bad), .fb_base(32'h00C00000), .fb_stride(32'h00080000),
		.ui_clk(ui_clk), .ui_rst(ui_rst | ~calib), .e_addr(e_addr), .e_cmd(e_cmd), .e_en(e_en), .e_rdy(e_rdy), .e_wdf_data(e_wdf_data),
		.e_wdf_mask(e_wdf_mask), .e_wdf_wren(e_wdf_wren));
	wire c_rdy = app_rdy & (c_cmd == 3'b001 | app_wdf_rdy);

	se_mem #(.RAM_BASE(RAM_BASE), .DISK_BASE(DISK_BASE), .ROM_BASE(ROM_BASE)) mem (
		.clk(clk), .rst(1'b0), .flush(flush), .m_edge(ce), .stall(stall),
		.latch(mem_latch), .oe(mem_oe), .we(mem_we), .ds(mem_ds), .addr(mem_addr), .din(mem_din), .dout(mem_dout),
		.take_o(), .quiet(), .ui_idle(),
		.ui_clk(ui_clk), .ui_rst(ui_rst | ~calib), .c_addr(c_addr), .c_cmd(c_cmd), .c_en(c_en), .c_rdy(c_rdy),
		.c_wdf_data(c_wdf_data), .c_wdf_mask(c_wdf_mask), .c_wdf_wren(c_wdf_wren), .c_wdf_rdy(app_wdf_rdy),
		.c_rd_data(app_rd_data), .c_rd_valid(app_rd_valid),
		.st_cycles(st_cycles), .st_reads(st_reads), .st_miss(st_miss), .st_writes(st_writes), .st_pf(st_pf), .st_rowr(),
		.st_stalled(st_stalled), .st_hold_clk(st_hold_clk), .st_viol(st_viol), .st_age_max(st_age_max));

	// ROM preload into the DDR2 model (big-endian words, like the file)
	reg [15:0] romw [0:131071];
	reg [31:0] slot;
	reg [1023:0] fname;
	integer i;
	initial begin
		slot = 1;
		if ($value$plusargs("rom_slot=%d", slot)) ;
		if ($value$plusargs("rom_hex=%s", fname)) begin
			$display("s3_top: loading %0s at ROM_BASE + slot %0d", fname, slot);
			$readmemh(fname, romw);
			for (i = 0; i < 131072; i = i + 1)
				ddr.mem[(ROM_BASE + slot * 32'h40000 + i) >> 3][16 * ((ROM_BASE + slot * 32'h40000 + i) & 7) +: 16] = {romw[i][7:0], romw[i][15:8]};
		end else
			$display("s3_top: WARNING no +rom_hex given");
	end
endmodule
