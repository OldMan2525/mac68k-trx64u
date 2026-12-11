// S11a: Verilator top of the REAL rtl/macse_core.v (se_regs, se_fdd, se_mem, se_ce, se_pixw, BUFG/BUFGCE models) with a model of the host:
//   - the register window (cw_*, cpu_clk) driven by the C++ (sim_main11.cpp) as the app's c->io->rd/wr
//   - the DDR2 (mig_ui_model) behind an arbiter c_ (se_mem) > e_ (se_pixw) > h_ (the app's ddr_write: 32-bit stores with byte masks)
// Clocks (all from the C++): clk = base (34.482759 MHz), ui_clk (75 MHz), cpu_clk (= sys_clk, 50 MHz).
module s11_top (
	input         clk, ui_clk, cpu_clk,
	input         reset_req, pause_req,
	// host register window
	input         cw_we, cw_re, input [16:0] cw_addr, input [7:0] cw_wdata, output [7:0] cw_rdata, output cw_ack,
	// host DDR2 store (byte address in the core's 16 MB window; h_ack = accepted at the next ui_clk edge)
	input         h_req, input [23:0] h_addr, input [31:0] h_data, input [3:0] h_mask, output h_ack,
	// observation
	output        ce_o, pix, de, vsync, ce_pix, running,
	output [1:0]  ins, motor, ejectp,
	output        mon_ack, output [21:0] mon_addr, output [7:0] mon_data,
	output [23:1] cpu_addr, output cpu_as_n, output [2:0] cpu_fc,
	// S9: the SCSI disk's block interface as the machine sees it (observation for the harness)
	output        hd_u_o, hd_ack_o, hd_rd_o, hd_wr_o, hd_str_o, hd_mnt_o, output [7:0] hd_a_o, output [15:0] hd_d_o, output [31:0] hd_lba_o, hd_size_o
);
	reg [7:0] cr = 0; wire cpu_rst = cr < 8'd16; always @(posedge cpu_clk) if (cpu_rst) cr <= cr + 1'd1;
	reg [10:0] ac = 0; reg a_en = 0;
	always @(posedge ui_clk) begin if (ac == 11'd1561) begin ac <= 0; a_en <= 1; end else begin ac <= ac + 1'd1; a_en <= 0; end end

	wire ui_rst, calib;
	wire [26:0] c_addr, e_addr; wire [2:0] c_cmd, e_cmd; wire c_en, e_en, c_wdf_wren, e_wdf_wren;
	wire [127:0] c_wdf_data, e_wdf_data, app_rd_data; wire [15:0] c_wdf_mask, e_wdf_mask;
	wire app_rdy, app_wdf_rdy, app_rd_valid;
	wire c_rdy, c_wdf_rdy_a, c_rd_valid, e_rdy, e_rd_valid;
`ifdef REAL
	// S11e: the REAL host arbiter (host/ddr2_port.v mig_arb, copied unchanged as mig_arb.v) in front of the DDR2 model, with the
	// host's window writes as client 0 (toggle handshake from cpu_clk, as cpu_mem_bridge), a video-like client v_ (bursts of reads) and
	// the DDR2 model with a longer, jittery read latency (parameters below, +REALDDR defines).
	reg [2:0] req_tgl = 0; wire [2:0] done_tgl; reg [25:0] a0; reg [31:0] wd0; reg [3:0] be0; reg we0 = 0;
	(* ASYNC_REG = "TRUE" *) reg [1:0] dn_s = 0; reg busy = 0;
	assign h_ack = h_req & ~busy;
	always @(posedge cpu_clk) begin
		dn_s <= {dn_s[0], done_tgl[0]};
		if (h_ack) begin a0 <= 26'h800000 + {3'd0, h_addr[23:1]}; wd0 <= h_data; be0 <= h_mask; we0 <= 1; req_tgl[0] <= ~req_tgl[0]; busy <= 1; end
		else if (busy && dn_s[1] == req_tgl[0]) busy <= 0;
	end
	// video client: a burst of VB reads every VP ui clocks (the 1080p scaler's line fetch), v_urgent after 600 clocks of waiting
	wire v_rdy; reg [26:0] v_addr = 27'h400000; reg v_en = 0; reg [31:0] vcnt = 0; reg [8:0] vleft = 0; reg [15:0] vwait = 0;
	always @(posedge ui_clk) begin
		vcnt <= vcnt + 1;
		if (vcnt >= `VP) begin vcnt <= 0; vleft <= `VB; end
		v_en <= (vleft != 0);
		if (vleft != 0) begin
			vwait <= vwait + 1;
			if (v_en && v_rdy) begin vleft <= vleft - 1; v_addr <= (v_addr + 27'd8 >= 27'h600000) ? 27'h400000 : v_addr + 27'd8; vwait <= 0; end
		end else vwait <= 0;
	end
	wire v_urgent = vwait > 16'd600;
	wire [127:0] arb_c_rd; wire e_rd_dv; wire [63:0] a_rdata; wire [127:0] a_rl, a_rl0; wire ew_tgl;
	wire [26:0] app_addr; wire [2:0] app_cmd; wire app_en; wire [127:0] app_wdf_data; wire [15:0] app_wdf_mask; wire app_wdf_wren;
	mig_arb arb (.ui_clk(ui_clk), .ui_rst(ui_rst), .calib_done(calib),
		.req_tgl(req_tgl), .addr({52'd0, a0}), .we({2'b00, we0}), .wdata({64'd0, wd0}), .be({8'd0, be0}), .done_tgl(done_tgl), .rdata(a_rdata), .rdata_line(a_rl), .rline0(a_rl0),
		.c_addr(c_addr), .c_cmd(c_cmd), .c_en(c_en), .c_rdy(c_rdy), .c_wdf_data(c_wdf_data), .c_wdf_mask(c_wdf_mask), .c_wdf_wren(c_wdf_wren),
		.c_wdf_rdy(c_wdf_rdy_a), .c_rd_data(arb_c_rd), .c_rd_data_valid(c_rd_valid),
		.v_addr(v_addr), .v_cmd(3'b001), .v_en(v_en), .v_rdy(v_rdy), .v_wdf_data(128'd0), .v_wdf_mask(16'd0), .v_wdf_wren(1'b0), .v_wdf_rdy(),
		.v_rd_data_valid(), .v_urgent(v_urgent),
		.e_addr(e_addr), .e_cmd(e_cmd), .e_en(e_en), .e_rdy(e_rdy), .e_wdf_data(e_wdf_data), .e_wdf_mask(e_wdf_mask), .e_wdf_wren(e_wdf_wren), .e_rd_data_valid(e_rd_dv),
		.ext_wr_tgl(ew_tgl),
		.app_addr(app_addr), .app_cmd(app_cmd), .app_en(app_en), .app_rdy(app_rdy), .app_wdf_data(app_wdf_data), .app_wdf_mask(app_wdf_mask),
		.app_wdf_wren(app_wdf_wren), .app_wdf_rdy(app_wdf_rdy), .app_rd_data(app_rd_data), .app_rd_data_valid(app_rd_valid));
	mig_ui_model #(.MEM_WORDS(1 << 21), .RD_LAT(`RDLAT), .MISS(`RDMISS), .STALL_PCT(`STALLP), .CALIB(100), .REFI(585), .REF_BUSY(`REFB)) ddr (
		.ui_clk(ui_clk), .ui_rst(ui_rst), .calib_done(calib),
		.app_addr(app_addr), .app_cmd(app_cmd), .app_en(app_en), .app_rdy(app_rdy),
		.app_wdf_data(app_wdf_data), .app_wdf_mask(app_wdf_mask), .app_wdf_wren(app_wdf_wren),
		.app_wdf_rdy(app_wdf_rdy), .app_rd_data(app_rd_data), .app_rd_data_valid(app_rd_valid));
	assign arb_c_rd = app_rd_data;
	wire c_wdf_rdy = c_wdf_rdy_a;
	assign e_rd_valid = e_rd_dv;
`else
	wire sel_c = c_en | c_wdf_wren;
	wire sel_e = ~sel_c & (e_en | e_wdf_wren);
	wire sel_h = ~sel_c & ~sel_e & h_req;
	assign e_rdy = ~sel_c & app_rdy & app_wdf_rdy;
	assign h_ack = sel_h & app_rdy & app_wdf_rdy;
	wire [26:0] h_waddr = 27'h0800000 + {4'd0, h_addr[23:1]};
	wire [127:0] h_wd = {96'd0, h_data} << {h_addr[3:2], 5'd0};
	wire [15:0]  h_wm = ~({12'd0, h_mask} << {h_addr[3:2], 2'd0});
	mig_ui_model #(.MEM_WORDS(1 << 21), .RD_LAT(8), .MISS(4), .STALL_PCT(3), .CALIB(100)) ddr (
		.ui_clk(ui_clk), .ui_rst(ui_rst), .calib_done(calib),
		.app_addr(sel_c ? c_addr : sel_e ? e_addr : h_waddr), .app_cmd(sel_c ? c_cmd : sel_e ? e_cmd : 3'b000),
		.app_en(sel_c ? (c_en & (c_cmd == 3'b001 | app_wdf_rdy)) : sel_e ? (e_en & e_rdy) : h_ack),
		.app_rdy(app_rdy),
		.app_wdf_data(sel_c ? c_wdf_data : sel_e ? e_wdf_data : h_wd), .app_wdf_mask(sel_c ? c_wdf_mask : sel_e ? e_wdf_mask : h_wm),
		.app_wdf_wren(sel_c ? (c_wdf_wren & app_rdy) : sel_e ? (e_wdf_wren & e_rdy) : h_ack),
		.app_wdf_rdy(app_wdf_rdy), .app_rd_data(app_rd_data), .app_rd_data_valid(app_rd_valid));
	assign c_rdy = app_rdy & (c_cmd == 3'b001 | app_wdf_rdy);
	// S9: e_ reads exist now (se_hdd): the answers come in order, a small queue of "was it e_" tells them apart
	reg [31:0] rtag = 0; reg [4:0] rtn = 0;
	wire rd_issue = sel_c ? (c_en & c_cmd == 3'b001 & app_rdy) : sel_e ? (e_en & e_rdy & e_cmd == 3'b001) : 1'b0;
	wire rd_tag_e = rtag[0];
	always @(posedge ui_clk) begin
		if (ui_rst) begin rtn <= 0; end
		else case ({rd_issue, app_rd_valid})
		2'b10: begin rtag[rtn] <= sel_e; rtn <= rtn + 1'd1; end
		2'b01: begin rtag <= {1'b0, rtag[31:1]}; rtn <= rtn - 1'd1; end
		2'b11: begin rtag <= {1'b0, rtag[31:1]}; rtag[rtn - 1'd1] <= sel_e; end
		default: ;
		endcase
	end
	assign c_rd_valid = app_rd_valid & ~rd_tag_e;
	assign e_rd_valid = app_rd_valid & rd_tag_e;
	wire c_wdf_rdy = app_wdf_rdy;
`endif

	wire paused, drv_led, px_we, px_re, cw_irq;
	wire [3:0] pc; wire [9:0] px; wire [8:0] py; wire signed [23:0] al, ar;
	macse_core dut (
		.sys_clk(cpu_clk), .sys_rst(cpu_rst), .cpu_clk(cpu_clk), .cpu_rst(cpu_rst), .mclk(ui_clk), .ui_clk(ui_clk), .ui_rst(ui_rst | ~calib),
		.base_raw(clk), .reset_req(reset_req), .pause_req(pause_req), .paused(paused), .running(running),
		.keys(64'd0), .joy1(5'd0), .joy2(5'd0), .restore(1'b0),
		.c_addr(c_addr), .c_cmd(c_cmd), .c_en(c_en), .c_rdy(c_rdy), .c_wdf_data(c_wdf_data), .c_wdf_mask(c_wdf_mask), .c_wdf_wren(c_wdf_wren),
		.c_wdf_rdy(c_wdf_rdy), .c_rd_data(app_rd_data), .c_rd_valid(c_rd_valid),
		.e_addr(e_addr), .e_cmd(e_cmd), .e_en(e_en), .e_rdy(e_rdy), .e_wdf_data(e_wdf_data), .e_wdf_mask(e_wdf_mask), .e_wdf_wren(e_wdf_wren),
		.e_rd_valid(e_rd_valid), .pix_color(pc), .pix_x(px), .pix_y(py), .audio_sample_en(a_en), .audio_l(al), .audio_r(ar),
		.cw_we(cw_we), .cw_re(cw_re), .cw_addr(cw_addr), .cw_wdata(cw_wdata), .cw_rdata(cw_rdata), .cw_ack(cw_ack), .cw_irq(cw_irq),
		.px_we(px_we), .px_re(px_re), .px_rdata(8'd0), .px_ev_vsync(1'b0), .px_ev_flip(1'b0), .build(32'd0), .ddr_cal(64'd0), .drv_led(drv_led));

	assign ce_o = dut.ce; assign pix = dut.pix_ov; assign de = dut.de_ov; assign vsync = dut.vsync; assign ce_pix = dut.ce_pix;
	assign ins = dut.insertDisk; assign motor = dut.diskMotor; assign ejectp = dut.diskEject;
	assign hd_u_o = dut.hd_rd[1] | dut.hd_wr[1] | dut.hd_ack[1]; assign hd_ack_o = |dut.hd_ack; assign hd_rd_o = |dut.hd_rd; assign hd_wr_o = |dut.hd_wr; assign hd_str_o = dut.hd_wstrobe; assign hd_mnt_o = |dut.hd_mounted;   // S17: both units
	assign hd_a_o = dut.hd_addr; assign hd_d_o = dut.hd_dout; assign hd_lba_o = (dut.hd_rd[1] | dut.hd_wr[1] | dut.hd_ack[1]) ? dut.hd_lba1 : dut.hd_lba0; assign hd_size_o = dut.hd_size;
	assign cpu_addr = dut.cpu_a; assign cpu_as_n = dut.cpu_as_n; assign cpu_fc = dut.cpu_fc;
	assign mon_ack  = dut.machine.dc0.i.floppyInt.cep && dut.machine.dc0.i.floppyInt.dskReadAckD;
	assign mon_addr = dut.machine.dc0.i.floppyInt.dskReadAddr;
	assign mon_data = dut.machine.dc0.i.floppyInt.dskReadData;
endmodule
