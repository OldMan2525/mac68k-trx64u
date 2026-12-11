#!/usr/bin/env python3
# S9b: the two documented patches to vendored MacPlus_MiSTer files (pin 47c7ecf). Usage: macse_patch.py <scsi.v|ncr5380.sv|dataController_top.sv|rtc.v> <in> <out>
# S16 (scsi.v, hard disk MODE SENSE / READ DEFECT DATA): see MS_NEW below.
# S17 (rtc.v, dataController_top.sv): the PRAM of the Mac's RTC (20 bytes, `ram`) gets a load port and a read port so the application can keep it in a file across power-ups:
#  rtc.v       pram_ld (1 clk pulse) loads `ram` from pram_i[159:0] (byte i = [8i+:8]; also while the machine is in reset); pram_o = the 20 bytes; pram_wcnt counts the Mac's
#              PRAM data writes (wraps at 256): the application saves the PRAM when it changed. Nothing else changes (the clock `secs`, the protocol, the reset behaviour).
#  dataController_top.sv  the four ports passed up from the rtc instance.
# Each patch checks the pristine sha256 of its input and matches its anchor exactly once; anything else is a FATAL (nothing written).
#  scsi.v      INQUIRY of the hard disk: vendor "SEAGATE " at bytes 8-15 and product "ST225N" at 16-31 (upstream: " SEAGATE" at 8-15, product
#              "ST225"+("N"+ID) at 26-31 = "ST225T" for ID 6, which Apple HD SC Setup does not take for a drive).
#  ncr5380.sv  IOWDOG_LOG 24 -> 29: scsi.v's I/O-stall watchdog (while the target waits for the application's sector) 2^24 clk = 535 ms -> 2^29 = 17 s.
#              The app's sector write can take longer than 535 ms (SD write / sync behind a request): the target aborted the command with
#              CHECK CONDITION and the Mac reported -36 (ioErr) in the middle of a System install.
import hashlib, re, sys

PRISTINE = {
    "scsi.v":     "ca1db9e2f82e43faaa2c386598e67bed28af4cae73926a8c84efa32353ecc65e",
    "ncr5380.sv": "66fcb7ceab5e2a3f70c3b5f8a1d9001b764c9f5c3c1e3ed6469a5f8c44b5ff95",
    "dataController_top.sv": "fe199a6e81cc8a0aaccf2b07a6657ef73b64a2024e3f60a2f98af989640efdf5",
    "rtc.v":      "d93fe0982ab04799fb4a1462293282fd6d62d750f61f8a7f933695f7ea02fc23",
}

# S9d: ncr5380.sv bus watchdog WDOG_LOG 22 -> 24 (134 ms -> 535 ms; the scsi.v instance gets it from ncr5380 parameter): second safety net behind the write-behind ring (hardware: a WRITE failed with the bus watchdog
# after the app stalled ~190 ms; the ring is the fix, the longer watchdog only gives the Mac's SCSI Manager more margin). The I/O watchdog stays at 17 s.
# S9c: scsi.v gets (a) harmless commands answered GOOD instead of CHECK CONDITION 5/20 (REZERO 01, SEEK 0B / 2B, RESERVE 16, RELEASE 17, START STOP 1B,
# SEND DIAGNOSTIC 1D, PREVENT/ALLOW 1E, SYNCHRONIZE CACHE 35) and WRITE AND VERIFY 2E served as WRITE(10); (b) a diagnostics block: sticky record of the first
# and the last SCSI error and counters, output `dbg` [255:0] = {h7..h0} (decoded in PLAN.md S9c), carried up through ncr5380.sv (`scsi_dbg`, target 0) and
# dataController_top.sv (`scsi_dbg`) to the machine.
DIAG = r'''
// ---- MACSE S9c diagnostics: sticky first / last SCSI error and counters, for the overlay (no effect on the bus)
reg [15:0] dg_cmds = 16'd0;
reg [7:0]  dg_unsup = 8'd0, dg_oor = 8'd0, dg_wbus = 8'd0, dg_wio = 8'd0, dg_front = 8'd0, dg_errs = 8'd0, dg_lastop = 8'd0;
reg        dg_have = 1'b0;
reg [31:0] dg_f_a = 32'd0, dg_f_l = 32'd0, dg_f_t = 32'd0, dg_l_a = 32'd0, dg_l_l = 32'd0, dg_l_t = 32'd0, dg_lba0 = 32'd0;
reg [15:0] dg_tlen0 = 16'd0;
wire dg_ev_unsup = new_cmd && !cmd_ok;
wire dg_ev_oor   = new_cmd && cmd_ok && lba_out_of_range;
wire dg_ev_wio   = iostall_abort && (phase != PHASE_IDLE);
wire dg_ev_wbus  = wdog_expired && (phase != PHASE_IDLE) && !iostall_abort;
wire dg_ev_front = frontier_breach && !frontier_violated;
wire dg_ev = dg_ev_unsup || dg_ev_oor || dg_ev_wio || dg_ev_wbus || dg_ev_front;
// code: 1 unsupported opcode, 2 LBA out of range, 3 bus watchdog (134 ms without an ACK), 4 I/O-stall watchdog (the application did not answer), 5 fetch-frontier breach
wire [7:0]  dg_code = dg_ev_unsup ? 8'd1 : dg_ev_oor ? 8'd2 : dg_ev_wbus ? 8'd3 : dg_ev_wio ? 8'd4 : 8'd5;
wire [31:0] dg_a = {dg_code, op_code, 1'b0, phase, io_rd_d, io_wr, wr_pending, io_ack, dg_errs + 8'd1};
wire [31:0] dg_l = new_cmd ? cdb_lba : dg_lba0;
wire [31:0] dg_t = {new_cmd ? cdb_blks[15:0] : dg_tlen0, new_cmd ? 16'd0 : data_cnt[24:9]};
always @(posedge clk) begin
	if (new_cmd) begin dg_cmds <= dg_cmds + 16'd1; dg_lastop <= op_code; dg_lba0 <= cdb_lba; dg_tlen0 <= cdb_blks[15:0]; end
	if (dg_ev) begin
		dg_errs <= dg_errs + 8'd1; dg_have <= 1'b1;
		if (dg_ev_unsup) dg_unsup <= dg_unsup + 8'd1;
		if (dg_ev_oor)   dg_oor   <= dg_oor + 8'd1;
		if (dg_ev_wbus)  dg_wbus  <= dg_wbus + 8'd1;
		if (dg_ev_wio)   dg_wio   <= dg_wio + 8'd1;
		if (dg_ev_front) dg_front <= dg_front + 8'd1;
		if (!dg_have) begin dg_f_a <= dg_a; dg_f_l <= dg_l; dg_f_t <= dg_t; end
		dg_l_a <= dg_a; dg_l_l <= dg_l; dg_l_t <= dg_t;
	end
end
// ---- MACSE S17: trace of the last four commands, newest first: {opcode, CDB[2] (page code / flags), allocation length (CDB[4] of a 6-byte CDB, CDB[8] of a 10-byte one),
// {sense key, status[3:0]}}; the last byte is 0xFF until the command's status has been put on the bus. Shown by the overlay (the "SCSI hard disk" mode), four words.
reg [31:0] tr0 = 32'd0, tr1 = 32'd0, tr2 = 32'd0, tr3 = 32'd0;
reg        tr_sd = 1'b0;
wire [7:0] tr_alloc = (op_code[7:5] == 3'd0) ? cmd[4] : cmd[8];
always @(posedge clk) begin
	tr_sd <= (phase == PHASE_STATUS_OUT);
	if (new_cmd) begin tr3 <= tr2; tr2 <= tr1; tr1 <= tr0; tr0 <= {op_code, cmd[2], tr_alloc, 8'hFF}; end
	else if ((phase == PHASE_STATUS_OUT) && !tr_sd) tr0[7:0] <= {sense_key, status[3:0]};
end
assign trc = {tr3, tr2, tr1, tr0};
assign dbg = {dg_wbus, dg_wio, dg_front, dg_lastop, dg_l_t, dg_l_l, dg_l_a, dg_cmds, dg_unsup, dg_oor, dg_f_t, dg_f_l, dg_f_a}; // {h7, h6, h5, h4, h3, h2, h1, h0}
'''


INQ_NEW = '''// MACSE patch: standard layout, vendor "SEAGATE " (8-15) + product "ST225N" (16-31); the ID is not part of the product string
localparam [191:0] INQ_ID = "SEAGATE ST225N          ";
wire [4:0] inq_i = data_cnt[4:0] - 5'd8;
wire [7:0] hd_inquiry_dout = (data_cnt == 32'd4) ? 8'd32 :  // length
		(data_cnt >= 32'd8 && data_cnt <= 32'd31) ? INQ_ID[(5'd23 - inq_i) * 8 +: 8] :
		8'h00;'''

MS_NEW = r'''// MACSE S16: MODE SENSE(6) of the hard disk. Upstream answers header byte 0 = 0 ("no more data"), a block descriptor whose block count is the LAST LBA (not the
// count) and zeros for every page. A formatting tool (Apple HD SC Setup) asks for page 3 (format parameters) and page 4 (rigid disk geometry) to learn / fix the
// geometry; a zero page 4 (0 cylinders, 0 heads) makes it refuse the drive. Now: header (length, medium 0, WP 0, descriptor length 8), the descriptor with the real
// block count (24 bit, 0xFFFFFF above 8 GB) and block length 512, then by CDB[2] page code (cd_page_r, latched for every target): 0x03 format (4 heads x 32 sectors/track),
// 0x04 geometry (cylinders = blocks / 128 rounded up, 4 heads, 3600 rpm), 0x3F both, 0x30 the Apple vendor page ("APPLE COMPUTER, INC   " at offset 8: the signature
// a Mac looks for in an Apple drive), 0x00 the 2-byte vendor page. Other codes: header + descriptor only. The allocation length decides how much of it is sent
// (zero padded, as before), so a driver that asks for 4, 12, 24 or 255 bytes is served exactly.
reg [31:0] hd_blocks_r = 32'd0, hd_cyl_r = 32'd0;
always @(posedge clk) begin hd_blocks_r <= capacity + 32'd1; hd_cyl_r <= (capacity + 32'd128) >> 7; end    // static values, registered: no carry chain on the data path
wire [23:0] hd_blk24 = (hd_blocks_r[31:24] != 8'd0) ? 24'hFFFFFF : hd_blocks_r[23:0];
wire [23:0] hd_cyl24 = (hd_cyl_r[31:24] != 8'd0) ? 24'hFFFFFF : hd_cyl_r[23:0];
localparam [175:0] HD_APPLE = "APPLE COMPUTER, INC   ";
wire        hd_pall = (cd_page_r == 6'h3F);
wire        hd_p3   = (cd_page_r == 6'd3) || hd_pall;
wire        hd_p4   = (cd_page_r == 6'd4) || hd_pall;
wire        hd_p30  = (cd_page_r == 6'h30) || hd_pall;      // S17: also in the all-pages answer (the SCSI2SD / BlueSCSI "Apple" quirk does the same)
wire        hd_p0   = (cd_page_r == 6'd0);
wire [7:0]  hd_ms_len = 8'd11 + (hd_p3 ? 8'd24 : 8'd0) + (hd_p4 ? 8'd24 : 8'd0) + (hd_p30 ? 8'd36 : 8'd0) + (hd_p0 ? 8'd4 : 8'd0);   // mode data length = bytes after byte 0
wire [7:0]  hd_n   = data_cnt[7:0];
wire        hd_big = |data_cnt[31:8];
wire [7:0]  hd_j   = hd_n - 8'd12;                                  // offset behind the descriptor
wire [7:0]  hd_k   = hd_pall ? (hd_n - 8'd36) : hd_j;               // offset inside page 4 (behind page 3 when both)
wire [7:0]  hd_j30 = hd_pall ? (hd_n - 8'd60) : hd_j;              // offset inside page 0x30 (behind pages 3 and 4 in the all-pages answer)
reg  [7:0]  hd_ms_q;
always @(*) begin
	hd_ms_q = 8'h00;
	if (!hd_big) begin
		if (hd_n < 8'd12) begin
			case (hd_n[3:0])
			4'd0: hd_ms_q = hd_ms_len;
			4'd3: hd_ms_q = 8'd8;
			4'd5: hd_ms_q = hd_blk24[23:16];
			4'd6: hd_ms_q = hd_blk24[15:8];
			4'd7: hd_ms_q = hd_blk24[7:0];
			4'd10: hd_ms_q = 8'd2;
			default: ;
			endcase
		end else begin
			if (hd_p3 && hd_j < 8'd24) begin                        // page 3: format parameters
				case (hd_j[4:0])
				5'd0: hd_ms_q = 8'h03;  5'd1: hd_ms_q = 8'h16;  5'd3: hd_ms_q = 8'd4;           // tracks per zone = heads
				5'd11: hd_ms_q = 8'd32;                                                          // sectors per track
				5'd12: hd_ms_q = 8'h02;                                                          // 512 data bytes per sector
				5'd15: hd_ms_q = 8'd1;                                                           // interleave 1
				5'd20: hd_ms_q = 8'h40;                                                          // hard sectored
				default: ;
				endcase
			end
			if (hd_p4 && hd_k < 8'd24 && (hd_pall ? (hd_n >= 8'd36) : 1'b1)) begin    // page 4: rigid disk geometry
				case (hd_k[4:0])
				5'd0: hd_ms_q = 8'h04;  5'd1: hd_ms_q = 8'h16;
				5'd2: hd_ms_q = hd_cyl24[23:16];  5'd3: hd_ms_q = hd_cyl24[15:8];  5'd4: hd_ms_q = hd_cyl24[7:0];
				5'd5: hd_ms_q = 8'd4;                                                            // heads
				5'd20: hd_ms_q = 8'h0E;  5'd21: hd_ms_q = 8'h10;                                 // 3600 rpm
				default: ;
				endcase
			end
			if (hd_p30 && hd_j30 < 8'd36 && (hd_pall ? (hd_n >= 8'd60) : 1'b1)) begin       // Apple vendor page
				if (hd_j30 == 8'd0) hd_ms_q = 8'h30;
				else if (hd_j30 == 8'd1) hd_ms_q = 8'h22;
				else if (hd_j30 >= 8'd8 && hd_j30 < 8'd30) hd_ms_q = HD_APPLE[(8'd29 - hd_j30) * 8 +: 8];
			end
			if (hd_p0 && hd_j < 8'd4) begin                         // vendor page 0: 2 bytes
				if (hd_j == 8'd1) hd_ms_q = 8'h02;
			end
		end
	end
end
wire [7:0] hd_mode_sense_dout = hd_ms_q;'''

def fatal(m):
    print("FATAL: " + m); sys.exit(1)

def once(t, a, b, what):
    pat = re.compile(re.escape(a).replace("\\\n", "\r?\n"))     # the pristine files have mixed CRLF / LF line ends
    if len(pat.findall(t)) != 1:
        fatal("%s: anchor not found exactly once (%s)" % (what, a.strip()[:40]))
    return pat.sub(lambda m: b, t, count=1)

def main():
    if len(sys.argv) != 4 or sys.argv[1] not in PRISTINE:
        fatal("usage: macse_patch.py scsi.v|ncr5380.sv|dataController_top.sv|rtc.v <in> <out>")
    name, src, dst = sys.argv[1:]
    data = open(src, "rb").read()
    if hashlib.sha256(data).hexdigest() != PRISTINE[name]:
        fatal("%s is not the pristine pin-47c7ecf file" % src)
    t = data.decode("utf-8")
    if name == "scsi.v":
        pat = re.compile(r"wire \[7:0\] hd_inquiry_dout =.*?8'h00;", re.S)
        if len(pat.findall(t)) != 1:
            fatal("scsi.v: hd_inquiry_dout block not found exactly once")
        t = pat.sub(lambda m: INQ_NEW, t, count=1)
        pat2 = re.compile(r"wire \[7:0\] hd_mode_sense_dout =.*?8'h00;", re.S)
        if len(pat2.findall(t)) != 1:
            fatal("scsi.v: hd_mode_sense_dout block not found exactly once")
        t = pat2.sub(lambda m: MS_NEW, t, count=1)
        t = once(t, "cmd_cd_toc || cmd_cd_toc43 || cmd_cd_subq || cmd_cd_subq43 || cmd_cd_astat || cmd_cd_hdr) phase <= PHASE_DATA_OUT;",
                 "cmd_cd_toc || cmd_cd_toc43 || cmd_cd_subq || cmd_cd_subq43 || cmd_cd_astat || cmd_cd_hdr || (cmd_rdefect_hd && CDROM == 0)) phase <= PHASE_DATA_OUT;   // MACSE S16: 37 READ DEFECT DATA", "scsi.v defect phase")
        t = once(t, "output signed [15:0] cd_snd_r\n);", "output signed [15:0] cd_snd_r,\n\n\t// MACSE S9c: diagnostics words {h7..h0} (see macse_patch.py); S17: the last four commands\n\toutput [255:0] dbg,\n\toutput [127:0] trc\n);", "scsi.v port")
        t = once(t, "wire       cmd_write10 = (op_code == 8'h2a);", "wire       cmd_write10 = (op_code == 8'h2a) || (op_code == 8'h2e);  // MACSE S9c: 2E WRITE AND VERIFY served as WRITE(10)", "scsi.v write10")
        t = once(t, "\t\t  cmd_read_buffer || cmd_write_buffer || cmd_verify6 || cmd_verify10 ||\n\t\t  cmd_request_sense;",
                 "\t\t  cmd_read_buffer || cmd_write_buffer || cmd_verify6 || cmd_verify10 ||\n\t\t  cmd_request_sense || cmd_noop_hd || cmd_rdefect_hd;\n"
                 "// MACSE S9c: commands with no data that a host may send; GOOD status instead of CHECK CONDITION 5/20\n"
                 "wire  cmd_noop_hd = (op_code == 8'h01) || (op_code == 8'h0b) || (op_code == 8'h16) || (op_code == 8'h17) || (op_code == 8'h1b) ||\n"
                 "\t\t  (op_code == 8'h1d) || (op_code == 8'h1e) || (op_code == 8'h2b) || (op_code == 8'h35);\n"
                 "// MACSE S16: 37 READ DEFECT DATA(10): an empty defect list (the 4 header bytes are zeros)\n"
                 "wire  cmd_rdefect_hd = (op_code == 8'h37);", "scsi.v cmd_ok_hd")
        t = once(t, "endgenerate\n\nendmodule\n\nmodule scsi_dpram", "endgenerate\n" + DIAG + "\nendmodule\n\nmodule scsi_dpram", "scsi.v end")
    elif name == "ncr5380.sv":
        a = "parameter IOWDOG_LOG = 24;"
        if t.count(a) != 1:
            fatal("ncr5380.sv: IOWDOG_LOG default not found exactly once")
        t = t.replace(a, "parameter IOWDOG_LOG = 29;   // MACSE patch (was 24): 17 s, see scripts/macse_patch.py")
        b = "parameter WDOG_LOG = 22;"
        if t.count(b) != 1:
            fatal("ncr5380.sv: WDOG_LOG default not found exactly once")
        t = t.replace(b, "parameter WDOG_LOG = 24;   // MACSE S9d patch (was 22): bus watchdog 535 ms instead of 134 ms, see scripts/macse_patch.py")
        t = once(t, "\t,output            bus_hold\n);", "\t,output            bus_hold\n\t,output [255:0]      scsi_dbg   // MACSE S9c: diagnostics of target 0\n\t,output [255:0]      scsi_trc   // MACSE S17: command trace {target 1, target 0}\n);", "ncr5380 port")
        t = once(t, "\twire [DEVS-1:0] target_holdoff;", "\twire [DEVS-1:0] target_holdoff;\n\twire [255:0] target_dbg[DEVS];\n\tassign scsi_dbg = target_dbg[0];\n\twire [127:0] target_trc[DEVS];\n\tassign scsi_trc = {target_trc[1], target_trc[0]};   // needs DEVS >= 2 (the core has 2)", "ncr5380 wire")
        t = once(t, "\t\t\t\t.cd_snd_r( target_snd_r[i] )\n", "\t\t\t\t.cd_snd_r( target_snd_r[i] ),\n\t\t\t\t.dbg( target_dbg[i] ),\n\t\t\t\t.trc( target_trc[i] )\n", "ncr5380 inst")
    elif name == "rtc.v":
        t = once(t, "\toutput reg    dat_o", "\toutput reg    dat_o,\n\n\t// MACSE S17: PRAM load / read ports\n\tinput         pram_ld,\n\tinput  [159:0] pram_i,\n\toutput [159:0] pram_o,\n\toutput reg [7:0] pram_wcnt = 8'd0", "rtc port")
        ld = "\n".join("\t\tram[5'd%d] <= pram_i[%d +: 8];" % (i, 8 * i) for i in range(20))
        t = once(t, "always @(posedge clk) begin", "always @(posedge clk) begin\n\t// MACSE S17: the application restores the PRAM (also while the machine is in reset)\n\tif (pram_ld) begin\n" + ld + "\n\tend", "rtc always")
        t = once(t, "7'b010??01: ram[{3'b100, cmd[3:2]}] <= {din[6:0], dat_i};", "7'b010??01: begin ram[{3'b100, cmd[3:2]}] <= {din[6:0], dat_i}; pram_wcnt <= pram_wcnt + 8'd1; end", "rtc wr ext")
        t = once(t, "7'b1????01: ram[cmd[5:2]] <= {din[6:0], dat_i};", "7'b1????01: begin ram[cmd[5:2]] <= {din[6:0], dat_i}; pram_wcnt <= pram_wcnt + 8'd1; end", "rtc wr")
        t = once(t, "endmodule", "assign pram_o = {" + ", ".join("ram[5'd%d]" % i for i in range(19, -1, -1)) + "};\n\nendmodule", "rtc end")
    else:
        t = once(t, "\tinput [32:0] timestamp,\n", "\tinput [32:0] timestamp,\n\tinput         pram_ld,       // MACSE S17: PRAM ports of the rtc\n\tinput  [159:0] pram_i,\n\toutput [159:0] pram_o,\n\toutput [7:0]  pram_wcnt,\n", "dc pram ports")
        t = once(t, "\t\t.timestamp  (timestamp),\n", "\t\t.timestamp  (timestamp),\n\t\t.pram_ld    (pram_ld),\n\t\t.pram_i     (pram_i),\n\t\t.pram_o     (pram_o),\n\t\t.pram_wcnt  (pram_wcnt),\n", "dc rtc inst")
        t = once(t, "\toutput        scsi_bus_hold,\n", "\toutput        scsi_bus_hold,\n\toutput [255:0] scsi_dbg,   // MACSE S9c\n\toutput [255:0] scsi_trc,   // MACSE S17\n", "dc port")
        t = once(t, "\t\t.bus_hold(scsi_bus_hold),\n", "\t\t.bus_hold(scsi_bus_hold),\n\t\t.scsi_dbg(scsi_dbg),\n\t\t.scsi_trc(scsi_trc),\n", "dc inst")
    open(dst, "wb").write(t.encode("utf-8"))
    print("macse_patch: %s -> %s" % (name, dst))

main()
