// S7 sim top = s5_top + se_fdd (the floppy inserter; the .dsk image is preloaded into the DDR2 model at the disk staging offset, +dsk_hex) + se_keys / se_mouse (idle matrix, instantiated to prove the
// wiring) + se_audio (counts pairs from the real audioOut). S5 sim top = s3_top + se_pixw (frame writer, e_ port) on the same DDR2 model behind a c_/e_ arbiter (c_ first, as the TRX arbiter) + a readback port (dbg_a/dbg_d).
// S3 sim top (S4: the clock enable is rtl/se_ce.v, the NCO stand-in of the C++ is gone): s2_machine on the GATED clock mclk (what the BUFGCE gives it) + se_mem + mig_ui_model (the host's DDR2 UI model) on the
// ungated base clock clk (34 MHz) / ui_clk (75 MHz). sim_main3.cpp drives the three clocks; se_ce (NCO + catch-up, hold = stall, pause = flush) makes `ce`;
// ce is read by the C++ before the edge and mclk is pulsed with clk iff ce (what the BUFGCE does).
// The ROM (+rom_hex, +rom_slot as in s2_mem) is preloaded into the model's DDR2 at ROM_BASE + slot * 0x40000 words.
module s7_top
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
	output  [1:0] dsk_ins, dsk_motor, dsk_act,
	output        dsk_rd_ack,
	output [15:0] fd_inserts, fd_ejects, au_pairs, au_under, au_over, kb_events, ms_events,
	output [15:0] pw_overruns, pw_bad,
	input  [26:0] dbg_a,
	output [15:0] dbg_d,
	output [31:0] mon_addr_cur, output reg [31:0] mon_addr_max = 0,
	output reg [31:0] mon_n = 0, mon_bad = 0, mon_first_addr = 0, mon_first_got = 0, mon_first_exp = 0,
	output [31:0] st_cycles, st_miss, st_stalled, st_hold_clk, st_viol, st_pf, st_reads, st_writes, st_age_max
);
	localparam [26:0] RAM_BASE = 27'h0000000, DISK_BASE = 27'h0200000, ROM_BASE = 27'h0400000;

	reg [4:0] lcnt = 0;                       // as s2_top, on the machine clock
	wire locked = &lcnt;
	always @(posedge mclk) if (!locked) lcnt <= lcnt + 1'd1;

	wire fd_flush;
	reg [11:0] fcnt = 0;                      // cache flush / DDR2 calibration time, on the base clock
	wire flush0 = ~&fcnt;
	wire flush = flush0 | fd_flush;
	always @(posedge clk) if (flush0) fcnt <= fcnt + 1'd1;
	se_ce #(.FTW(32'd3958241860)) u_ce (.clk(clk), .rst(1'b0), .hold(stall), .pause(flush), .ce(ce), .st_edges(), .st_blocked(st_blocked),
	                                   .st_lost(st_lost), .st_lag_max(st_lag_max), .lag());   // FTW = 2^32 * 31.3344 / 34.000 (the harness base clock)

	wire [10:0] ps2_key; wire [24:0] ps2_mouse;
	wire [1:0] img800k, media_sides, wprot, dsk_eject;
	wire [24:0] mem_addr; wire [15:0] mem_din, mem_dout; wire [1:0] mem_ds;
	wire mem_we, mem_oe, mem_latch;
	s2_machine m (
		.mem_big(1'b0), .timestamp(32'd0), .pram_ld(1'b0), .pram_i(160'd0), .pram_o(), .pram_wcnt(),
		.clk(mclk), .locked(locked),
		.mem_addr(mem_addr), .mem_din(mem_din), .mem_ds(mem_ds), .mem_we(mem_we), .mem_oe(mem_oe),
		.mem_dout(mem_dout), .mem_latch(mem_latch),
		.pixelOut(pix), .vid_de(de), .hsync(hsync), .vsync(vsync), .ce_pix(ce_pix), .audio(audio),
		.ps2_key(ps2_key), .ps2_mouse(ps2_mouse), .insertDisk(dsk_ins), .img800k(img800k), .mediaSides(media_sides), .writeProtect(wprot), .diskEject(dsk_eject), .diskMotor(dsk_motor), .diskAct(dsk_act), .dsk_rd_ack(dsk_rd_ack),
		.dbg_cpu_addr(cpu_addr), .dbg_cpu_as_n(cpu_as_n), .dbg_cpu_fc(cpu_fc), .hd_mounted(2'b00), .hd_size(32'd0), .hd_lba0(), .hd_lba1(), .hd_rd(), .hd_wr(), .hd_ack(2'b00), .hd_buff_addr(8'd0), .hd_buff_dout(16'd0), .hd_buff_wr(1'b0), .hd_buff_din0(), .hd_buff_din1(), .dsk_commit_x(), .dsk_commit_addr_x(), .dsk_wr_ext()
	);

	// S7: floppy inserter (base clock), insert 800K from reset on (mode 2 = 819,200 byte image; +dsk_mode=0 / 1 to change)
	// S16: +dsk_ext=1 puts the image into the SECOND (external) drive instead: the internal drive stays empty, the image is preloaded at DISK_BASE + 2 MB (DSK_EXT_BYTE_OFF) and
	// the ROM must boot from the external drive. dsk_ins / img800k / ... are {external, internal}.
	reg [1:0] fd_mode, ext_on;
	initial begin fd_mode = 2'd2; ext_on = 2'd0; if ($value$plusargs("dsk_mode=%d", fd_mode)) ; if ($value$plusargs("dsk_ext=%d", ext_on)) ; end
	wire use_ext = ext_on[0];
	wire [1:0] ins1, i81, ms1, wp1, ins2, i82, ms2, wp2; wire fd_flush1, fd_flush2; wire [15:0] fd_inserts2, fd_ejects2;
	se_fdd #(.GAP(65536), .FLUSH(4096)) fdd (.clk(clk), .rst(flush0), .mode(use_ext ? 3'd0 : {1'b0, fd_mode}), .wp_set(1'b0), .mount_tgl(1'b0), .eject_m(dsk_eject), .m_edge(ce), .peer_recent(1'b0), .peer_pend(1'b0), .recent_o(), .pend_o(), .insertDisk(ins1), .img800k(i81),
		.mediaSides(ms1), .writeProtect(wp1), .flush_o(fd_flush1), .st_inserts(fd_inserts), .st_ejects(fd_ejects));
	se_fdd #(.GAP(65536), .FLUSH(4096)) fdd2 (.clk(clk), .rst(flush0), .mode(use_ext ? {1'b0, fd_mode} : 3'd0), .wp_set(1'b0), .mount_tgl(1'b0), .eject_m({1'b0, dsk_eject[1]}), .m_edge(ce), .peer_recent(1'b0), .peer_pend(1'b0), .recent_o(), .pend_o(), .insertDisk(ins2), .img800k(i82),
		.mediaSides(ms2), .writeProtect(wp2), .flush_o(fd_flush2), .st_inserts(fd_inserts2), .st_ejects(fd_ejects2));
	assign dsk_ins = {ins2[0], ins1[0]}; assign img800k = {i82[0], i81[0]}; assign media_sides = {ms2[0], ms1[0]}; assign wprot = {wp2[0], wp1[0]};
	assign fd_flush = fd_flush1 | fd_flush2;
	// S6: keyboard / mouse with idle inputs (the benches of S6 test them), audio pairs
	se_keys #(.GAP(16384)) kb (.clk(mclk), .rst(~locked), .keys(64'd0), .shiftlock(1'b0), .ps2_key(ps2_key), .st_events(kb_events));
	se_mouse ms (.clk(mclk), .rst(~locked), .mouse_dx(8'd0), .mouse_dy(8'd0), .mouse_btn(3'd0), .mouse_tgl(1'b0), .ps2_mouse(ps2_mouse), .st_events(ms_events), .st_sat());
	reg [10:0] ac = 0; reg a_en = 0;
	always @(posedge ui_clk) begin if (ac == 11'd1561) begin ac <= 0; a_en <= 1; end else begin ac <= ac + 1'd1; a_en <= 0; end end
	se_audio au (.clk(clk), .m_edge(ce), .audio(audio), .mclk(ui_clk), .sample_en(a_en), .mute(1'b0), .clr(1'b0), .audio_l(), .audio_r(), .st_under(au_under), .st_over(au_over),
		.st_fill(), .st_fmin(), .st_fmax(), .st_pairs(au_pairs));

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
	reg [15:0] dskw [0:409599];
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
		if ($value$plusargs("dsk_hex=%s", fname)) begin       // image at byte 0x100000 of the disk region = word DISK_BASE + 0x80000; file order, as the ROM (S16 +dsk_ext=1: byte 0x200000 = word + 0x100000)
			$display("s7_top: loading %0s at DISK_BASE + %0s words", fname, ext_on[0] ? "0x100000 (external drive)" : "0x80000");
			$readmemh(fname, dskw);
			for (i = 0; i < 409600; i = i + 1)
				ddr.mem[(DISK_BASE + (ext_on[0] ? 27'h100000 : 27'h80000) + i) >> 3][16 * ((DISK_BASE + (ext_on[0] ? 27'h100000 : 27'h80000) + i) & 7) +: 16] = {dskw[i][7:0], dskw[i][15:8]};
		end else
			$display("s7_top: no +dsk_hex given (no disk image)");
	end

	// S7 monitor: every byte the internal drive's floppy.v latches from the memory bus (cep && dskReadAckD) against the image byte at its address (the preload array dskw)
	// (S16: with +dsk_ext=1 the monitor follows the external drive's floppy.v)
	wire [21:0] mon_addr = use_ext ? m.dc0.i.floppyExt.dskReadAddr : m.dc0.i.floppyInt.dskReadAddr;
	wire        mon_ack  = use_ext ? m.dc0.i.floppyExt.dskReadAckD : m.dc0.i.floppyInt.dskReadAckD;
	wire        mon_cep  = use_ext ? m.dc0.i.floppyExt.cep : m.dc0.i.floppyInt.cep;
	wire  [7:0] mon_dat  = use_ext ? m.dc0.i.floppyExt.dskReadData : m.dc0.i.floppyInt.dskReadData;
	assign mon_addr_cur = {10'd0, mon_addr};
	always @(posedge mclk) if (mon_ack && mon_addr > mon_addr_max) mon_addr_max <= mon_addr;
	wire  [7:0] mon_exp  = mon_addr[0] ? dskw[mon_addr[21:1]][7:0] : dskw[mon_addr[21:1]][15:8];
	always @(posedge mclk) if (mon_cep && mon_ack) begin
		mon_n <= mon_n + 1'd1;
		if (mon_dat !== mon_exp) begin
			mon_bad <= mon_bad + 1'd1;
			if (mon_bad == 0) begin mon_first_addr <= mon_addr; mon_first_got <= mon_dat; mon_first_exp <= mon_exp; end
		end
	end
endmodule
