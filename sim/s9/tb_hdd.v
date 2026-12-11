// S9 bench: the REAL scsi.v target (MacPlus_MiSTer, ID 6, disk) + se_hdd + se_regs (mailbox, tags) + se_eport + a DDR2 model on the e_ port, with a SCSI initiator
// model (what the 5380 does on the bus) and the application model (polls MBOX_STATUS through the register port, serves the request through the staging sector
// by backdoor into the DDR2 model, answers DONE with the tag). The machine clock is gated at random (stalls like se_mem's).
// Checks: INQUIRY answers and READ CAPACITY gives the announced size; READ(6) of several blocks returns the image's bytes; WRITE(6) of several blocks lands in the
// image (and nothing else changes); READ-back of the written blocks; a mid-transfer machine reset drops the transfer, the next command works; mount to size 0 and back.
// S9b: INQUIRY bytes 8-31 must be exactly "SEAGATE " + "ST225N" + blanks (the bench is built with the patched scsi.v, scripts/macse_patch.py). -DSTRESS adds 80 random
// commands (WRITE(6)/(10) and READ(6)/(10) of 1-8 blocks) while the application answers slowly at random (up to 8 ms = a sync / SD write behind a request, scaled
// down by the same factor as the watchdog: IOWD = log2 of the target's I/O-stall watchdog in machine clocks, 21 = 67 ms, the real one is 29 = 17 s instead of 24 =
// 535 ms); every command must end GOOD, reads must return the reference, the image must equal the reference byte for byte. With IOWD=17 (4 ms: shorter than the
// slow answers, as the real 535 ms was shorter than a slow write) the same run must FAIL (control: the watchdog is what aborts the command).
`timescale 1ns / 1ps
module tb_hdd;
`ifdef BIG
    localparam NSEC = 4096;                     // S9c: image sectors for the large-transfer / end-of-disk cases
`elsif SPEED
    localparam NSEC = 2048;                     // S9e: drain speed
`elsif LONG
    localparam NSEC = 2048;                     // S9e: long randomized model-vs-reference test
`elsif MNT
    localparam NSEC = 512;                      // S14: mount while the ring is loaded
`elsif TWO
    localparam NSEC = 512;                      // S16: two targets
`elsif WB
    localparam NSEC = 4096;                     // S9d: write-behind ring cases
`else
    localparam NSEC = 64;                       // image sectors
`endif
    reg base = 0, ui_clk = 0, cpu_clk = 0;
    always #14.5 base = ~base;                  // 34.48 MHz
    always #6.667 ui_clk = ~ui_clk;             // 75 MHz
    always #10 cpu_clk = ~cpu_clk;              // 50 MHz
    reg en_l = 1; integer gate_on = 1;
    reg stop_m = 1'b0;                          // S17: the machine clock stopped (menu open / HOLD flush)
    always @(negedge base) en_l <= stop_m ? 1'b0 : gate_on ? (($random & 15) != 0) : 1'b1;
    wire clk = base & en_l;                     // the gated machine clock
    reg rst = 1; reg ui_rst = 1;
    initial begin repeat (20) @(posedge cpu_clk); ui_rst = 0; end

    // ---- DUT: scsi target + se_hdd
    wire [31:0] hd_lba, hd_lba1, hd_size; wire hd_wstrobe; wire [1:0] hd_rd, hd_wr, hd_ack, hd_mounted; wire [7:0] hd_addr; wire [15:0] hd_dout, hd_din, hd_din1;
    reg  sel = 0, atn = 0, ack = 0, srst = 0; reg [7:0] din = 0; wire bsy0, msg0, cd0, io0, req0, bsy1, msg1, cd1, io1, req1; wire [7:0] dout0, dout1;
    wire bsy = bsy0 | bsy1, msg = msg0 | msg1, cd = cd0 | cd1, io = io0 | io1, req = req0 | req1; wire [7:0] dout = dout0 | dout1;     // the shared bus (S16: two targets, ID 6 and ID 5)
    wire holdoff, holdoff1; wire signed [15:0] sl, sr, sl1, sr1; wire [255:0] dbgw, dbgw1; wire [127:0] trcw, trcw1;
`ifndef PERSEC
`define PERSEC 0
`endif
`ifndef CALL_US
`define CALL_US 8000
`endif
`ifndef SEC_US
`define SEC_US 300
`endif
`ifndef SLOWP
`define SLOWP 24
`endif
`ifndef IOWD
`define IOWD 29
`endif
    scsi #(.ID(3'd6), .CDROM(0), .WDOG_LOG(24), .IOWDOG_LOG(`IOWD)) tgt (.clk(clk), .rst(srst), .sys_rst(rst), .bus_busy(bsy0 | bsy1), .cd_enable(1'b0), .sel(sel), .atn(atn), .bsy(bsy0), .msg(msg0), .cd(cd0), .io(io0),
        .req(req0), .ack(ack), .din(din), .dout(dout0), .img_mounted(hd_mounted[0]), .img_blocks(hd_size), .io_lba(hd_lba), .io_rd(hd_rd[0]), .io_wr(hd_wr[0]), .io_ack(hd_ack[0] & bsy0),
        .sd_buff_addr(hd_addr), .sd_buff_addr_hi(5'd0), .sd_buff_dout(hd_dout), .sd_buff_din(hd_din), .sd_buff_wr(hd_wstrobe & hd_ack[0]), .data_holdoff(holdoff), .cd_snd_l(sl), .cd_snd_r(sr), .dbg(dbgw), .trc(trcw));
    scsi #(.ID(3'd5), .CDROM(0), .WDOG_LOG(24), .IOWDOG_LOG(`IOWD)) tgt1 (.clk(clk), .rst(srst), .sys_rst(rst), .bus_busy(bsy0 | bsy1), .cd_enable(1'b0), .sel(sel), .atn(atn), .bsy(bsy1), .msg(msg1), .cd(cd1), .io(io1),
        .req(req1), .ack(ack), .din(din), .dout(dout1), .img_mounted(hd_mounted[1]), .img_blocks(hd_size), .io_lba(hd_lba1), .io_rd(hd_rd[1]), .io_wr(hd_wr[1]), .io_ack(hd_ack[1] & bsy1),
        .sd_buff_addr(hd_addr), .sd_buff_addr_hi(5'd0), .sd_buff_dout(hd_dout), .sd_buff_din(hd_din1), .sd_buff_wr(hd_wstrobe & hd_ack[1]), .data_holdoff(holdoff1), .cd_snd_l(sl1), .cd_snd_r(sr1), .dbg(dbgw1), .trc(trcw1));
    wire dr_tgl, dr_done_tgl, dr_unit, mb_req_unit; wire [31:0] dr_lba; wire [7:0] dr_slot, dr_run;
    wire mb_req_tgl, mb_req_we; wire [31:0] mb_req_lba; wire mb_done_tgl; wire r_hdp, r_hdt, r_hdp1, r_hdt1; wire [31:0] r_hds, r_hds1;
    wire hb_valid, hb_we, hb_ready; wire [26:0] hb_addr; wire [127:0] hb_data, hb_rdata;
    wire [15:0] st_rd, st_wr; wire [31:0] st_lba, st_ring;
    se_hdd #(.STAGE_W(27'h0D00000)) hdd (.clk(clk), .rst(rst), .hd_mounted(hd_mounted), .hd_size(hd_size), .hd_lba0(hd_lba), .hd_lba1(hd_lba1), .hd_rd(hd_rd), .hd_wr(hd_wr), .hd_ack(hd_ack),
        .hd_addr(hd_addr), .hd_dout(hd_dout), .hd_wstrobe(hd_wstrobe), .hd_din0(hd_din), .hd_din1(hd_din1), .mnt_tgl({r_hdt1, r_hdt}), .mnt_present({r_hdp1, r_hdp}), .mnt_size0(r_hds), .mnt_size1(r_hds1),
        .mb_req_tgl(mb_req_tgl), .mb_req_we(mb_req_we), .mb_req_lba(mb_req_lba), .mb_req_unit(mb_req_unit), .mb_done_tgl(mb_done_tgl), .dr_tgl(dr_tgl), .dr_lba(dr_lba), .dr_unit(dr_unit), .dr_slot(dr_slot), .dr_run(dr_run), .dr_done_tgl(dr_done_tgl), .st_rd(st_rd), .st_wr(st_wr), .st_lba(st_lba), .busy_o(), .st_ring(st_ring),
        .ui_clk(ui_clk), .ui_rst(ui_rst), .b_valid(hb_valid), .b_we(hb_we), .b_addr(hb_addr), .b_data(hb_data), .b_ready(hb_ready), .b_rdata(hb_rdata));
    // ---- e_ port + DDR2 model (accepts every command, reads answer 7 ui clocks later, in order)
    wire [26:0] e_addr; wire [2:0] e_cmd; wire e_en, e_rdy, e_wdf_wren, e_rd_valid; wire [127:0] e_wdf_data; wire [15:0] e_wdf_mask;
    reg  [127:0] ddr [0:40959];                 // staging sector at word STAGE_W (ddr[0..31]), the S9d ring at STAGE_W + 0x40000 (ddr[32768 + slot * 32 + burst])
    reg  [127:0] rd_data = 0; reg [6:0] rv_sh = 0; reg [127:0] rd_q [0:7]; integer rq_w = 0, rq_r = 0;
    reg  rdy_r = 1;
    always @(posedge ui_clk) rdy_r <= (($random & 7) != 0);          // back pressure
    assign e_rdy = rdy_r;
    reg [127:0] rdata_pipe [0:7]; reg [7:0] vpipe = 0; integer k;
    wire [26:0] ei = (e_addr - 27'h0D00000) >> 3;
    always @(posedge ui_clk) begin
        vpipe <= {vpipe[6:0], 1'b0};
        for (k = 7; k > 0; k = k - 1) rdata_pipe[k] <= rdata_pipe[k - 1];
        if (e_en && e_rdy) begin
            if (e_cmd == 3'b000) ddr[ei[15:0]] <= e_wdf_data;
            else begin rdata_pipe[0] <= ddr[ei[15:0]]; vpipe[0] <= 1'b1; end
        end
    end
    reg [127:0] rdv; always @* rdv = rdata_pipe[6];
    assign e_rd_valid = vpipe[6];
    wire [127:0] rd_bus = rdv;
    se_eport eport (.ui_clk(ui_clk), .ui_rst(ui_rst), .a_addr(27'd0), .a_cmd(3'd0), .a_en(1'b0), .a_data(128'd0), .a_rdy(),
        .b_valid(hb_valid), .b_we(hb_we), .b_addr(hb_addr), .b_data(hb_data), .b_ready(hb_ready), .b_rdata(hb_rdata),
        .e_addr(e_addr), .e_cmd(e_cmd), .e_en(e_en), .e_rdy(e_rdy), .e_wdf_data(e_wdf_data), .e_wdf_mask(e_wdf_mask), .e_wdf_wren(e_wdf_wren), .e_rd_valid(e_rd_valid), .rd_data(rd_bus));
    // ---- register block
    reg cw_we = 0, cw_re = 0; reg [16:0] cw_addr = 0; reg [7:0] cw_wdata = 0; wire [7:0] cw_rdata; wire cw_ack;
    se_regs regs (.clk(cpu_clk), .we(cw_we), .re(cw_re), .addr(cw_addr), .wdata(cw_wdata), .rdata(cw_rdata), .ack(cw_ack), .irq(), .build(32'd0), .ddr_cal(64'd0),
        .px_we(), .px_re(), .px_rdata(8'd0), .ev_vsync(1'b0), .ev_flip(1'b0), .ctrl(), .flp_mode(), .mount_tgl(), .flp2_mode(), .mount2_tgl(), .st2(8'd0), .fd2_stat(32'd0), .dl_drive(1'b0), .key_cfg(), .dbg_ov(), .mouse_dx(), .mouse_dy(), .mouse_btn(),
        .mouse_tgl(), .fb_base(), .fb_stride(), .stat_sel(), .hd_present(r_hdp), .hd_mnt_tgl(r_hdt), .hd_size(r_hds), .hd1_present(r_hdp1), .hd1_mnt_tgl(r_hdt1), .hd1_size(r_hds1), .mb_req_unit(mb_req_unit), .dr_unit(dr_unit), .mb_done_tgl(mb_done_tgl), .dr_done_tgl(dr_done_tgl), .dr_tgl(dr_tgl), .dr_lba(dr_lba), .dr_slot(dr_slot), .dr_run(dr_run),
        .mb_req_tgl(mb_req_tgl), .mb_req_we(mb_req_we), .mb_req_lba(mb_req_lba), .hd_stat({st_wr, st_rd}), .hd_ring(st_ring),
        .status(8'd0), .frame_tgl(1'b0), .latest(8'd0), .seq(8'd0), .overruns(16'd0), .bad_lines(16'd0), .stat_val(32'd0), .mon(128'd0));
    task rwr(input [16:0] a, input [7:0] v); begin
        @(posedge cpu_clk); cw_addr <= a; cw_wdata <= v; cw_we <= 1; @(posedge cpu_clk); cw_we <= 0; repeat (4) @(posedge cpu_clk); end endtask
    reg [7:0] rv;
    task rrd(input [16:0] a); begin
        @(posedge cpu_clk); cw_addr <= a; cw_re <= 1; @(posedge cpu_clk); cw_re <= 0; repeat (4) @(posedge cpu_clk); rv = cw_rdata; end endtask

    // ---- the image (the application's file) and the application model
    reg [7:0] img [0:NSEC * 512 - 1]; reg [7:0] ref_img [0:NSEC * 512 - 1];
    reg [7:0] img1 [0:NSEC * 512 - 1]; reg [7:0] ref1 [0:NSEC * 512 - 1];            // S16: unit 1's file (the application model serves by the unit bit of the mailbox / drain status)
    integer svc_rd1 = 0, svc_wr1 = 0;
    integer n_disc = 0;
    integer i, j, svc_rd = 0, svc_wr = 0, svc_on = 1, stale = 0, svc_runs = 0, run_max = 0; reg [7:0] dslot_q, drun_q;
    reg [7:0] stt; reg [31:0] lba_q; reg [7:0] sec [0:511];
    integer b, dly, r8; reg stress_on = 0; reg discard = 0;       // S14: discard = the application answers a drain batch without writing (macse.cc drain_discard)
    initial begin : app
        wait (!ui_rst);
        forever begin
            repeat (200) @(posedge cpu_clk);
            if (svc_on) begin
                rrd(12'h1A0); stt = rv;
                if (stt[0]) begin
                    lba_q = 0; for (b = 3; b >= 0; b = b - 1) begin rrd(12'h1A4 + b); lba_q = (lba_q << 8) | rv; end
                    if (stt[1]) begin                                           // write: ddr_read of the staging sector, into the file
                        for (b = 0; b < 512; b = b + 1) if (lba_q < NSEC) begin if (stt[2]) img1[lba_q * 512 + b] = ddr[b / 16][8 * (b % 16) +: 8]; else img[lba_q * 512 + b] = ddr[b / 16][8 * (b % 16) +: 8]; end
                        svc_wr = svc_wr + 1;
                    end else begin                                              // read: ddr_write of the sector to the staging sector
                        for (b = 0; b < 512; b = b + 1) ddr[b / 16][8 * (b % 16) +: 8] = (lba_q < NSEC) ? (stt[2] ? img1[lba_q * 512 + b] : img[lba_q * 512 + b]) : 8'd0;
                        if (stt[2]) svc_rd1 = svc_rd1 + 1;
`ifdef CTRL
                        ddr[4][7:0] = ddr[4][7:0] ^ 8'h01;          // negative control: one wrong byte in a sector the target is given
`endif
                        svc_rd = svc_rd + 1;
                    end
                    dly = 30;
                    if (stress_on) begin r8 = $random & 255;
`ifdef LONG
                        if (!stt[1]) begin if (r8 < 8) dly = 20000 + (($random & 32'h7fffffff) % 380000); else if (r8 < 60) dly = 100 + (($random & 32'h7fffffff) % 2000); end else
`endif
                        if (r8 < `SLOWP) dly = 20000 + (($random & 32'h7fffffff) % 380000); else if (r8 < 70) dly = 100 + (($random & 32'h7fffffff) % 20000); end
                    repeat (dly) @(posedge cpu_clk);                            // the app takes a while
                    rwr(12'h1A8, stt & 8'hF0);
                end
                // S9e: the drain batch (DR_*): read the run straight from the ring window, one file write for all of it, DR_DONE
                rrd(12'h1B0); stt = rv;
                if (stt[0]) begin
                    lba_q = 0; for (b = 3; b >= 0; b = b - 1) begin rrd(12'h1B4 + b); lba_q = (lba_q << 8) | rv; end
                    rrd(12'h1B8); dslot_q = rv; rrd(12'h1B9); drun_q = rv;
                    if (drun_q == 0 || drun_q > 64 || dslot_q + drun_q > 256) begin errs = errs + 1; $display("FAIL: bad drain batch slot %0d run %0d", dslot_q, drun_q); end
                    if (!discard) for (b = 0; b < drun_q * 512; b = b + 1) if (lba_q * 512 + b < NSEC * 512) begin
                        if (stt[1]) img1[lba_q * 512 + b] = ddr[32768 + dslot_q * 32 + b / 16][8 * (b % 16) +: 8]; else img[lba_q * 512 + b] = ddr[32768 + dslot_q * 32 + b / 16][8 * (b % 16) +: 8]; end
                    if (!discard) begin svc_wr = svc_wr + drun_q; if (stt[1]) svc_wr1 = svc_wr1 + drun_q; end else n_disc = n_disc + 1; svc_runs = svc_runs + 1; if (drun_q > run_max) run_max = drun_q;
                    dly = 30;
`ifdef SPEED
                    dly = (`CALL_US * 50) + drun_q * (`SEC_US * 50);                // 50 cpu clocks per us
`else
                    if (stress_on) begin r8 = $random & 255; if (r8 < `SLOWP) dly = 20000 + (($random & 32'h7fffffff) % 380000); else if (r8 < 70) dly = 100 + (($random & 32'h7fffffff) % 20000); end
`endif
                    dly = dly + drun_q * `PERSEC;                                // the application's time per sector of the run (file write + ddr_read)
                    repeat (dly) @(posedge cpu_clk);
                    rwr(12'h1BC, stt & 8'hF0);
                end
            end
        end
    end
    // ---- the SCSI initiator
    integer tid = 6;                                       // S16: the SCSI ID the initiator selects (6 = unit 0, 5 = unit 1)
    reg [7:0] cmdb [0:15]; reg [7:0] rxb [0:524287]; integer rxn, txn; reg [7:0] txb [0:524287]; reg [7:0] stat_b, msg_b; integer timeout;
    task bus_wait_req; begin timeout = 0; while (!req && bsy && timeout < 4000000) begin @(posedge base); timeout = timeout + 1; end end endtask
    task run_cmd(input integer clen); integer n, ok; begin
        rxn = 0; txn = 0; din = (8'h01 << tid) | 8'h80; sel = 1; ok = 0;
        timeout = 0; while (!bsy && timeout < 2000) begin @(posedge base); timeout = timeout + 1; end
        if (!bsy) begin $display("FAIL: target did not answer selection"); $finish; end
        sel = 0; n = 0; stat_b = 8'hEE; msg_b = 8'hEE;
        while (bsy) begin
            bus_wait_req;
            if (!bsy) n = n;
            else if (timeout >= 4000000) begin $display("FAIL: bus timeout in phase msg=%b cd=%b io=%b", msg, cd, io); $finish; end
            else begin
                if (!io && cd && !msg) begin din = cmdb[n]; n = n + 1; end                 // COMMAND
                else if (!io && !cd) begin din = txb[txn]; txn = txn + 1; end              // DATA OUT (to the target)
                else if (io && !cd) begin rxb[rxn] = dout; rxn = rxn + 1; end            // DATA IN
                else if (io && cd && !msg) stat_b = dout;                                  // STATUS
                else if (io && cd && msg) msg_b = dout;                                    // MESSAGE IN
                ack = 1; repeat (3) @(posedge clk);                       // ACK is held over machine clocks (the 5380 holds it until its CPU has seen REQ drop)
                timeout = 0; while (req && bsy && timeout < 4000000) begin @(posedge base); timeout = timeout + 1; end
                ack = 0; repeat (3) @(posedge clk);
            end
        end
        repeat (20) @(posedge base);
    end endtask
    integer errs = 0;
    task check(input cond, input [511:0] what); begin if (!cond) begin errs = errs + 1; $display("FAIL: %0s", what); end end endtask
    task scsi_rw(input wr, input integer lba, input integer nblk); begin
        cmdb[0] = wr ? 8'h0A : 8'h08; cmdb[1] = 0; cmdb[2] = lba >> 8; cmdb[3] = lba; cmdb[4] = nblk; cmdb[5] = 0;
        run_cmd(6);
    end endtask
    task rw_cmd(input wr, input is10, input integer lba, input integer nb); begin
`ifdef BIG
        $display("S9 big: t=%0t wr %0d is10 %0d lba %0d x%0d", $time, wr, is10, lba, nb);
`endif
        if (is10) begin cmdb[0] = wr ? 8'h2A : 8'h28; cmdb[1] = 0; cmdb[2] = lba >> 24; cmdb[3] = lba >> 16; cmdb[4] = lba >> 8; cmdb[5] = lba; cmdb[6] = 0; cmdb[7] = nb >> 8; cmdb[8] = nb; cmdb[9] = 0; run_cmd(10); end
        else scsi_rw(wr, lba, nb);
    end endtask
    task sense_cmd(output [7:0] key, output [7:0] asc); begin
        cmdb[0] = 8'h03; cmdb[1] = 0; cmdb[2] = 0; cmdb[3] = 0; cmdb[4] = 18; cmdb[5] = 0; run_cmd(6); key = rxb[2] & 8'h0F; asc = rxb[12];
    end endtask
    task announce(input integer nsec); begin
        rwr(12'h184, nsec); rwr(12'h185, nsec >> 8); rwr(12'h186, 0); rwr(12'h187, 0); rwr(12'h180, nsec != 0);
        repeat (400) @(posedge base);
    end endtask
    task announce1(input integer nsec); begin
        rwr(12'h18C, nsec); rwr(12'h18D, nsec >> 8); rwr(12'h18E, 0); rwr(12'h18F, 0); rwr(12'h188, nsec != 0);
        repeat (400) @(posedge base);
    end endtask
    task msense(input [7:0] pc, input [7:0] alloc); begin
        cmdb[0] = 8'h1A; cmdb[1] = 0; cmdb[2] = pc; cmdb[3] = 0; cmdb[4] = alloc; cmdb[5] = 0; run_cmd(6);
    end endtask
    // S9d: wait until the ring is empty (every written sector is in the application's file)
    integer dt_;
    task drain; begin dt_ = 0; while (st_ring[8:0] != 0 && dt_ < 100000000) begin @(posedge cpu_clk); dt_ = dt_ + 1; end
        if (st_ring[8:0] != 0) begin errs = errs + 1; $display("FAIL: ring did not drain"); end repeat (50) @(posedge cpu_clk); end endtask
    // S9d: longest target hold-off (data_holdoff) during a write data phase, in base clocks, while the ring has room
    integer ho_run = 0, ho_max = 0; reg wr_ph = 0;
    always @(posedge base) begin
        if (wr_ph && holdoff && st_ring[8:0] < 9'd250) begin ho_run = ho_run + 1; if (ho_run > ho_max) ho_max = ho_run; end else ho_run = 0;
    end
    integer tag_before, w0, r0;
    integer npulse = 0;                                  // S15: img_mounted pulses seen by scsi.v
    always @(posedge clk) if (hd_mounted[0]) npulse = npulse + 1;
    initial begin
        for (i = 0; i < NSEC * 512; i = i + 1) begin img[i] = (i * 7 + (i >> 9) * 13 + 5) & 8'hFF; ref_img[i] = img[i]; end
        rst = 1; repeat (60) @(posedge base); rst = 0; repeat (100) @(posedge base);
        wait (!ui_rst);
        check(npulse == 0, "S15: no mount announced yet: no pulse at the first reset release");
        announce(NSEC);
        check(npulse == 1, "S15: one pulse for the app's announcement");
        // INQUIRY
        cmdb[0] = 8'h12; cmdb[1] = 0; cmdb[2] = 0; cmdb[3] = 0; cmdb[4] = 36; cmdb[5] = 0; run_cmd(6);
        check(stat_b == 0 && rxn >= 36, "inquiry status/length"); $display("S9 tb: INQUIRY %0d bytes: vendor [%0s] product [%0s]", rxn, {rxb[8], rxb[9], rxb[10], rxb[11], rxb[12], rxb[13], rxb[14], rxb[15]}, {rxb[16], rxb[17], rxb[18], rxb[19], rxb[20], rxb[21], rxb[22], rxb[23]});
        begin : inqchk reg [191:0] want; integer q; want = "SEAGATE ST225N          "; for (q = 0; q < 24; q = q + 1) if (rxb[8 + q] !== want[8 * (23 - q) +: 8]) begin errs = errs + 1; $display("FAIL: INQUIRY byte %0d is %02x, expected %02x", 8 + q, rxb[8 + q], want[8 * (23 - q) +: 8]); end end
        // READ CAPACITY
        cmdb[0] = 8'h25; for (i = 1; i < 10; i = i + 1) cmdb[i] = 0; run_cmd(10);
        check(stat_b == 0 && rxn == 8 && {rxb[0], rxb[1], rxb[2], rxb[3]} == NSEC - 1, "read capacity = last lba");
        // S16 MODE SENSE(6) / READ DEFECT DATA of the patched scsi.v (scripts/macse_patch.py MS_NEW): header, descriptor with the REAL block count, pages 3 / 4 / 3F / 30 / 0
        begin : msense_chk
            integer q, bad; reg [175:0] apl; reg [23:0] cyl; bad = 0; apl = "APPLE COMPUTER, INC   "; cyl = (NSEC + 127) / 128;
            msense(8'h3F, 8'd255); check(stat_b == 0 && rxn == 255, "mode sense 3F status/length");
            if (rxb[0] !== 8'd95 || rxb[1] !== 8'd0 || rxb[2] !== 8'd0 || rxb[3] !== 8'd8) begin bad = bad + 1; $display("FAIL: MODE SENSE 3F header %02x %02x %02x %02x", rxb[0], rxb[1], rxb[2], rxb[3]); end
            if ({rxb[5], rxb[6], rxb[7]} !== NSEC || rxb[4] !== 0 || rxb[8] !== 0 || {rxb[9], rxb[10], rxb[11]} !== 24'h000200) begin bad = bad + 1; $display("FAIL: MODE SENSE descriptor: density %02x blocks %02x%02x%02x len %02x%02x%02x", rxb[4], rxb[5], rxb[6], rxb[7], rxb[9], rxb[10], rxb[11]); end
            if (rxb[12] !== 8'h03 || rxb[13] !== 8'h16 || rxb[15] !== 8'd4 || rxb[23] !== 8'd32 || rxb[24] !== 8'h02 || rxb[25] !== 8'h00 || rxb[27] !== 8'd1 || rxb[32] !== 8'h40) begin bad = bad + 1; $display("FAIL: page 3 bytes"); end
            if (rxb[36] !== 8'h04 || rxb[37] !== 8'h16 || {rxb[38], rxb[39], rxb[40]} !== cyl || rxb[41] !== 8'd4 || rxb[56] !== 8'h0E || rxb[57] !== 8'h10) begin bad = bad + 1; $display("FAIL: page 4 bytes: cyl %02x%02x%02x heads %02x", rxb[38], rxb[39], rxb[40], rxb[41]); end
            // S17: the all-pages answer carries the Apple page 0x30 behind pages 3 and 4 (offset 60, string at +8)
            if (rxb[60] !== 8'h30 || rxb[61] !== 8'h22) begin bad = bad + 1; $display("FAIL: page 30 inside 3F: %02x %02x", rxb[60], rxb[61]); end
            for (q = 0; q < 22; q = q + 1) if (rxb[68 + q] !== apl[8 * (21 - q) +: 8]) begin bad = bad + 1; if (bad < 6) $display("FAIL: 3F Apple page string byte %0d is %02x", q, rxb[68 + q]); end
            for (q = 96; q < 255; q = q + 1) if (rxb[q] !== 8'h00) bad = bad + 1;
            msense(8'h04, 8'd36); check(stat_b == 0 && rxn == 36, "mode sense 04");
            if (rxb[0] !== 8'd35 || rxb[12] !== 8'h04 || rxb[13] !== 8'h16 || {rxb[14], rxb[15], rxb[16]} !== cyl || rxb[17] !== 8'd4) begin bad = bad + 1; $display("FAIL: MODE SENSE 04 alone: len %02x page %02x %02x", rxb[0], rxb[12], rxb[13]); end
            msense(8'h03, 8'd36); check(stat_b == 0 && rxn == 36, "mode sense 03");
            if (rxb[0] !== 8'd35 || rxb[12] !== 8'h03 || rxb[13] !== 8'h16 || rxb[23] !== 8'd32) begin bad = bad + 1; $display("FAIL: MODE SENSE 03 alone"); end
            msense(8'h30, 8'd48); check(stat_b == 0 && rxn == 48, "mode sense 30");
            if (rxb[0] !== 8'd47 || rxb[12] !== 8'h30 || rxb[13] !== 8'h22) begin bad = bad + 1; $display("FAIL: Apple page header"); end
            for (q = 0; q < 22; q = q + 1) if (rxb[20 + q] !== apl[8 * (21 - q) +: 8]) begin bad = bad + 1; if (bad < 6) $display("FAIL: Apple page string byte %0d is %02x", q, rxb[20 + q]); end
            msense(8'h00, 8'd16); check(stat_b == 0 && rxn == 16, "mode sense 00");
            if (rxb[0] !== 8'd15 || rxb[12] !== 8'h00 || rxb[13] !== 8'h02) begin bad = bad + 1; $display("FAIL: vendor page 0"); end
            msense(8'h3F, 8'd4); check(stat_b == 0 && rxn == 4 && rxb[3] == 8'd8, "mode sense, allocation 4");
            msense(8'h08, 8'd12); check(stat_b == 0 && rxn == 12 && rxb[0] == 8'd11, "mode sense, unknown page: header + descriptor only");
            cmdb[0] = 8'h37; cmdb[1] = 0; cmdb[2] = 8'h05; for (q = 3; q < 10; q = q + 1) cmdb[q] = 0; cmdb[8] = 4; run_cmd(10);
            check(stat_b == 0 && rxn == 4 && rxb[0] == 0 && rxb[1] == 0 && rxb[2] == 0 && rxb[3] == 0, "read defect data: empty list, GOOD");
            // S17: the command trace (newest first {opcode, CDB[2], allocation, {sense key, status}}): READ DEFECT DATA, MODE SENSE 08 / 12, 3F / 4, 00 / 16
            if (trcw !== {32'h1A00_1000, 32'h1A3F_0400, 32'h1A08_0C00, 32'h3705_0400}) begin bad = bad + 1; $display("FAIL: trace %h", trcw); end
            else $display("S17 trace: last four commands %h %h %h %h", trcw[31:0], trcw[63:32], trcw[95:64], trcw[127:96]);
            errs = errs + bad; $display("S16 mode sense: header, block count %0d, cylinders %0d, pages 3 / 4 / 3F / 30 / 0, allocation lengths, read defect data: bad %0d", NSEC, cyl, bad);
        end
        // READ(6) 3 blocks at 5, 1 block at 0, the last block, 8 blocks (several mailbox round trips)
        r0 = svc_rd;
        scsi_rw(0, 5, 3); check(stat_b == 0 && rxn == 1536, "read 3 blocks status/length");
        for (i = 0; i < 1536; i = i + 1) if (rxb[i] !== img[5 * 512 + i]) begin errs = errs + 1; if (errs < 5) $display("FAIL: read byte %0d got %02x want %02x", i, rxb[i], img[5 * 512 + i]); end
        $display("S9 tb: read 3 blocks: errors %0d", errs);
        scsi_rw(0, 0, 1); check(stat_b == 0 && rxn == 512, "read 1 block");
        for (i = 0; i < 512; i = i + 1) if (rxb[i] !== img[i]) errs = errs + 1;
        $display("S9 tb: read block 0: errors %0d", errs);
        scsi_rw(0, NSEC - 1, 1); check(stat_b == 0 && rxn == 512, "read the last block");
        for (i = 0; i < 512; i = i + 1) if (rxb[i] !== img[(NSEC - 1) * 512 + i]) errs = errs + 1;
        $display("S9 tb: read last block: errors %0d", errs);
        scsi_rw(0, 20, 8); check(stat_b == 0 && rxn == 4096, "read 8 blocks");
        for (i = 0; i < 4096; i = i + 1) if (rxb[i] !== img[20 * 512 + i]) errs = errs + 1;
        $display("S9 tb: read 8 blocks: errors %0d", errs);
        $display("S9 tb: reads done, mailbox reads served %0d (incl. read ahead), errors so far %0d", svc_rd - r0, errs);
        // WRITE(6) 2 blocks at 10, 1 block at 33
        for (i = 0; i < 1024; i = i + 1) txb[i] = (i * 3 + 100) & 8'hFF;
        for (i = 0; i < 1024; i = i + 1) ref_img[10 * 512 + i] = txb[i];
        w0 = svc_wr; scsi_rw(1, 10, 2); check(stat_b == 0 && txn == 1024, "write 2 blocks status/length");
        for (i = 0; i < 512; i = i + 1) txb[i] = (i * 5 + 1) & 8'hFF;
        for (i = 0; i < 512; i = i + 1) ref_img[33 * 512 + i] = txb[i];
        scsi_rw(1, 33, 1); check(stat_b == 0 && txn == 512, "write 1 block status/length");
        drain; check(svc_wr - w0 == 3, "three sectors drained to the file");
        begin : cmpall integer bad; bad = 0; for (i = 0; i < NSEC * 512; i = i + 1) if (img[i] !== ref_img[i]) begin bad = bad + 1; if (bad < 4) $display("FAIL: image byte %0d is %02x, expected %02x", i, img[i], ref_img[i]); end
            check(bad == 0, "image after the writes = reference (writes landed, nothing else changed)"); $display("S9 tb: after 3 block writes %0d image bytes differ from the reference", bad); end
        scsi_rw(0, 10, 2); for (i = 0; i < 1024; i = i + 1) if (rxb[i] !== ref_img[10 * 512 + i]) errs = errs + 1;
        scsi_rw(0, 33, 1); for (i = 0; i < 512; i = i + 1) if (rxb[i] !== ref_img[33 * 512 + i]) errs = errs + 1;
        // machine reset in the middle of a read (the app is slow), then the next command must work
        svc_on = 0; cmdb[0] = 8'h08; cmdb[1] = 0; cmdb[2] = 0; cmdb[3] = 40; cmdb[4] = 2; cmdb[5] = 0;
        fork run_cmd(6); begin repeat (3000) @(posedge base); rst = 1; srst = 0; repeat (30) @(posedge base); rst = 0; repeat (400) @(posedge base); svc_on = 1; end join
        repeat (2000) @(posedge base);
        tag_before = npulse;
        rst = 1; repeat (30) @(posedge base); rst = 0; repeat (200) @(posedge base);
        check(npulse == tag_before + 1, "S15: the disk is announced to the target again when the machine's reset ends");
        $display("S9 tb: S15 re-announce at reset release: pulses %0d -> %0d", tag_before, npulse);
        tag_before = 0;
        scsi_rw(0, 7, 2); check(stat_b == 0 && rxn == 1024, "read after the reset");
        for (i = 0; i < 1024; i = i + 1) if (rxb[i] !== ref_img[7 * 512 + i]) errs = errs + 1;
        // unmount (size 0): selection must not be answered; mount again
        announce(0); din = 8'hC0; sel = 1; repeat (200) @(posedge base); check(!bsy, "unmounted: selection not answered"); sel = 0; repeat (20) @(posedge base);
        announce(NSEC); scsi_rw(0, 2, 1); check(stat_b == 0 && rxn == 512, "read after remount");
        for (i = 0; i < 512; i = i + 1) if (rxb[i] !== ref_img[2 * 512 + i]) errs = errs + 1;
`ifdef STRESS
        begin : stress
            integer n, kind, nb, lb, bad_st, bad_rd, bad_img, nw, nr, k, lbn; reg is10;
            stress_on = 1; bad_st = 0; bad_rd = 0; nw = 0; nr = 0; w0 = svc_wr; r0 = svc_rd;
            for (n = 0; n < 80; n = n + 1) begin
                kind = $random & 15; nb = 1 + (($random & 32'h7fffffff) % 8); lb = ($random & 32'h7fffffff) % (NSEC - nb + 1); is10 = $random & 1;
                if (kind < 8) begin                                         // write
                    for (k = 0; k < nb * 512; k = k + 1) begin txb[k] = $random; ref_img[lb * 512 + k] = txb[k]; end
                    if (is10) begin cmdb[0] = 8'h2A; cmdb[1] = 0; cmdb[2] = 0; cmdb[3] = 0; cmdb[4] = lb >> 8; cmdb[5] = lb; cmdb[6] = 0; cmdb[7] = 0; cmdb[8] = nb; cmdb[9] = 0; run_cmd(10); end
                    else scsi_rw(1, lb, nb);
                    nw = nw + 1;
                    if (stat_b != 0 || txn != nb * 512) begin bad_st = bad_st + 1; if (bad_st < 4) $display("FAIL: stress write %0d lba %0d x%0d status %02x sent %0d", n, lb, nb, stat_b, txn); end
                end else begin                                                // read
                    if (is10) begin cmdb[0] = 8'h28; cmdb[1] = 0; cmdb[2] = 0; cmdb[3] = 0; cmdb[4] = lb >> 8; cmdb[5] = lb; cmdb[6] = 0; cmdb[7] = 0; cmdb[8] = nb; cmdb[9] = 0; run_cmd(10); end
                    else scsi_rw(0, lb, nb);
                    nr = nr + 1;
                    if (stat_b != 0 || rxn != nb * 512) begin bad_st = bad_st + 1; if (bad_st < 4) $display("FAIL: stress read %0d lba %0d x%0d status %02x got %0d", n, lb, nb, stat_b, rxn); end
                    else for (k = 0; k < nb * 512; k = k + 1) if (rxb[k] !== ref_img[lb * 512 + k]) bad_rd = bad_rd + 1;
                end
                // the application's file is the reference after every command (its writes land before the command's status)
                drain; bad_img = 0; for (k = 0; k < NSEC * 512; k = k + 1) if (img[k] !== ref_img[k]) bad_img = bad_img + 1;
                if (bad_img != 0) begin $display("FAIL: stress cmd %0d: image differs from the reference in %0d bytes", n, bad_img); errs = errs + 1; n = 1000; end
            end
            stress_on = 0;
            $display("S9 stress: %0d writes + %0d reads, mailbox writes %0d reads %0d, bad status %0d, bad read bytes %0d, image differs %0d", nw, nr, svc_wr - w0, svc_rd - r0, bad_st, bad_rd, bad_img);
            errs = errs + bad_st + bad_rd;
        end
`endif
`ifdef MNT
        // S14: a mount event (another image, or none) while the write-behind ring is loaded and a drain batch is announced but not answered: the ring is emptied, the
        // batch dropped (the application answers it without writing: discard), nothing of the old image reaches the new file, and the ring / D FSM work afterwards.
        begin : mnt
            integer k, bad_img, bad_st, bad_rd, nb, lb, pass, c0; reg [7:0] old_b;
            bad_img = 0; bad_st = 0; bad_rd = 0;
            for (pass = 0; pass < 3; pass = pass + 1) begin
                svc_on = 0; drain;
                nb = 100 + pass * 40; lb = 100 + pass * 7;
                for (k = 0; k < nb * 512; k = k + 1) begin txb[k] = $random; end
                rw_cmd(1, 1, lb, nb); if (stat_b != 0 || txn != nb * 512) begin bad_st = bad_st + 1; $display("FAIL: MNT write status %02x", stat_b); end
                repeat (3000) @(posedge cpu_clk);                           // D announces a batch; the application is not answering
                $display("S9 mnt pass %0d: ring count %0d with a batch announced", pass, st_ring[8:0]);
                check(st_ring[8:0] == nb, "MNT: the writes sit in the ring");
                // the application mounts another file: new image (different pattern), mount event; pass 2 unmounts (size 0) and mounts again
                for (k = 0; k < NSEC * 512; k = k + 1) begin img[k] = (k * 11 + pass * 31 + 3) & 8'hFF; ref_img[k] = img[k]; end
                if (pass == 2) begin announce(0); repeat (200) @(posedge cpu_clk); end
                announce(NSEC);
                repeat (500) @(posedge cpu_clk);
                $display("S9 mnt pass %0d: after the mount event ring count %0d", pass, st_ring[8:0]);
                check(st_ring[8:0] == 0, "MNT: the ring is empty after the mount event");
                discard = 1; svc_on = 1; repeat (60000) @(posedge cpu_clk); discard = 0;      // the application answers the announced batch without writing it
                for (k = 0; k < NSEC * 512; k = k + 1) if (img[k] !== ref_img[k]) bad_img = bad_img + 1;
                // the new image reads back; a new write goes through the ring and the drain again
                rw_cmd(0, 0, 20, 4); if (stat_b != 0 || rxn != 2048) bad_st = bad_st + 1;
                else for (k = 0; k < 2048; k = k + 1) if (rxb[k] !== ref_img[20 * 512 + k]) bad_rd = bad_rd + 1;
                for (k = 0; k < 3 * 512; k = k + 1) begin txb[k] = $random; ref_img[lb * 512 + k] = txb[k]; end
                rw_cmd(1, 0, lb, 3); if (stat_b != 0) bad_st = bad_st + 1;
                drain;
                for (k = 0; k < NSEC * 512; k = k + 1) if (img[k] !== ref_img[k]) bad_img = bad_img + 1;
                check(st_ring[8:0] == 0, "MNT: ring empty after the new write drained");
            end
            // a mount event with the ring loaded and NO batch pending answer ever needed: write, mount at once while D is still looking (no wait)
            svc_on = 0; for (k = 0; k < 3 * 512; k = k + 1) txb[k] = $random;
            rw_cmd(1, 0, 50, 3); announce(NSEC); repeat (500) @(posedge cpu_clk);
            check(st_ring[8:0] == 0, "MNT: immediate mount empties the ring");
            discard = 1; svc_on = 1; repeat (60000) @(posedge cpu_clk); discard = 0;
            for (k = 0; k < NSEC * 512; k = k + 1) if (img[k] !== ref_img[k]) bad_img = bad_img + 1;
            $display("S9 mnt: batches discarded by the application %0d, bad status %0d, bad read bytes %0d, image differs %0d, ring count %0d", n_disc, bad_st, bad_rd, bad_img, st_ring[8:0]);
            errs = errs + bad_st + bad_rd + bad_img;
        end
`endif
`ifdef WB
        // S9d: write-behind. The application answers slowly at random (0.4-8 ms: scaled SD / sync stalls); a model Mac writes long transfers without pausing.
        begin : wb
            integer n, nb, lb, k, bad_st, bad_rd, bad_img, rcnt0, pass; reg is10; time tw;
            bad_st = 0; bad_rd = 0; bad_img = 0; stress_on = 1; ho_max = 0;
            // 1. the hardware's case: WRITE(10) of 213 blocks; the data phase must never hold REQ for long; the ring is still loaded at the status
            nb = 213; lb = 813;
            for (k = 0; k < nb * 512; k = k + 1) begin txb[k] = $random; ref_img[lb * 512 + k] = txb[k]; end
            wr_ph = 1; tw = $time; rw_cmd(1, 1, lb, nb); wr_ph = 0; tw = $time - tw;
            if (stat_b != 0 || txn != nb * 512) begin bad_st = bad_st + 1; $display("FAIL: WB write status %02x sent %0d", stat_b, txn); end
            $display("S9 wb: WRITE(10) 213 blocks done in %0d us, ring count at the status %0d (max %0d), longest data-phase hold-off %0d base clocks (%0d us)", tw / 1000, st_ring[8:0], st_ring[24:16], ho_max, ho_max * 29 / 1000);
            check(ho_max < 34000, "write hold-off under 1 ms while the ring has room");
            check(st_ring[8:0] > 9'd20, "write-behind: ring still loaded at the status");
            // 2. read-after-write of the same blocks while they are still in the ring: the last 40 blocks (certainly pending), then all 213
            rcnt0 = st_ring[8:0]; r0 = svc_rd;
            rw_cmd(0, 1, lb + nb - 40, 40);
            if (stat_b != 0 || rxn != 40 * 512) begin bad_st = bad_st + 1; $display("FAIL: WB read-back status %02x got %0d", stat_b, rxn); end
            else for (k = 0; k < 40 * 512; k = k + 1) if (rxb[k] !== ref_img[(lb + nb - 40) * 512 + k]) begin bad_rd = bad_rd + 1; if (bad_rd < 4) $display("FAIL: WB read-back byte %0d got %02x want %02x", k, rxb[k], ref_img[(lb + nb - 40) * 512 + k]); end
            $display("S9 wb: read-back of the last 40 blocks while %0d were pending: bad bytes %0d, mailbox reads %0d (the rest came from the ring)", rcnt0, bad_rd, svc_rd - r0);
            check(svc_rd - r0 < 8, "read-after-write: pending sectors come from the ring");
            rw_cmd(0, 1, lb, nb);
            if (stat_b != 0 || rxn != nb * 512) begin bad_st = bad_st + 1; $display("FAIL: WB read-back status %02x got %0d", stat_b, rxn); end
            else for (k = 0; k < nb * 512; k = k + 1) if (rxb[k] !== ref_img[lb * 512 + k]) begin bad_rd = bad_rd + 1; if (bad_rd < 4) $display("FAIL: WB read-back byte %0d got %02x want %02x", k, rxb[k], ref_img[lb * 512 + k]); end
            drain; for (k = 0; k < nb * 512; k = k + 1) if (img[lb * 512 + k] !== ref_img[lb * 512 + k]) bad_img = bad_img + 1;
            // 3. the same LBAs written three times in a row, newest wins (in the ring and in the file); reads in between
            for (pass = 0; pass < 3; pass = pass + 1) begin
                for (k = 0; k < 4 * 512; k = k + 1) begin txb[k] = $random; ref_img[2000 * 512 + k] = txb[k]; end
                rw_cmd(1, 0, 2000, 4);
                if (stat_b != 0) bad_st = bad_st + 1;
                rw_cmd(0, 0, 2001, 2);
                for (k = 0; k < 1024; k = k + 1) if (rxb[k] !== ref_img[2001 * 512 + k]) bad_rd = bad_rd + 1;
            end
            drain; for (k = 0; k < 2048; k = k + 1) if (img[2000 * 512 + k] !== ref_img[2000 * 512 + k]) bad_img = bad_img + 1;
            // 4. a read of a sector that is NOT in the ring while it holds sectors (a mailbox read behind the drain), then a ring-full write: 400 blocks
            nb = 400; lb = 1100;
            for (k = 0; k < nb * 512; k = k + 1) begin txb[k] = $random; ref_img[lb * 512 + k] = txb[k]; end
            rw_cmd(1, 1, lb, nb); if (stat_b != 0 || txn != nb * 512) begin bad_st = bad_st + 1; $display("FAIL: WB 400-block write status %02x sent %0d", stat_b, txn); end
            $display("S9 wb: 400-block write (more than the ring) done, ring count %0d max %0d", st_ring[8:0], st_ring[24:16]);
            check(st_ring[24:16] == 9'd256, "ring filled up completely (hold-off only when full)");
            rw_cmd(0, 0, 3000, 2); for (k = 0; k < 1024; k = k + 1) if (rxb[k] !== ref_img[3000 * 512 + k]) bad_rd = bad_rd + 1;
            if (stat_b != 0) bad_st = bad_st + 1;
            rw_cmd(0, 1, lb, nb); if (stat_b != 0 || rxn != nb * 512) bad_st = bad_st + 1;
            else for (k = 0; k < nb * 512; k = k + 1) if (rxb[k] !== ref_img[lb * 512 + k]) bad_rd = bad_rd + 1;
            drain; for (k = 0; k < nb * 512; k = k + 1) if (img[lb * 512 + k] !== ref_img[lb * 512 + k]) bad_img = bad_img + 1;
            // 5. a machine reset while the ring is loaded: the ring survives, drains, the next commands work
            nb = 60; lb = 2500;
            for (k = 0; k < nb * 512; k = k + 1) begin txb[k] = $random; ref_img[lb * 512 + k] = txb[k]; end
            rw_cmd(1, 1, lb, nb);
            rcnt0 = st_ring[8:0];
            rst = 1; srst = 0; repeat (40) @(posedge base); rst = 0; repeat (200) @(posedge base);
            $display("S9 wb: machine reset with %0d sectors pending", rcnt0);
            rw_cmd(0, 1, lb, nb); if (stat_b != 0 || rxn != nb * 512) bad_st = bad_st + 1;
            else for (k = 0; k < nb * 512; k = k + 1) if (rxb[k] !== ref_img[lb * 512 + k]) bad_rd = bad_rd + 1;
            drain; for (k = 0; k < nb * 512; k = k + 1) if (img[lb * 512 + k] !== ref_img[lb * 512 + k]) bad_img = bad_img + 1;
            // 6. whole image against the reference (everything the bench wrote), ring empty
            for (k = 0; k < NSEC * 512; k = k + 1) if (img[k] !== ref_img[k]) bad_img = bad_img + 1;
            stress_on = 0;
            $display("S9 wb: bad status %0d, bad read bytes %0d, image differs %0d, ring count %0d", bad_st, bad_rd, bad_img, st_ring[8:0]);
            errs = errs + bad_st + bad_rd + bad_img;
        end
`endif
`ifdef BIG
        // S9c: what the S9b stress did not cover. Image = 4096 sectors; app fast (pass 0) then slow at random (pass 1).
        begin : big
            integer n, nb, lb, k, bad_st, bad_rd, bad_img, nc, pass, op, cc_n; reg is10; reg [7:0] sk, asc; integer sizes [0:11]; integer ops [0:17]; reg [31:0] f_a, f_l, f_t;
            bad_st = 0; bad_rd = 0; bad_img = 0; nc = 0; w0 = svc_wr; r0 = svc_rd;
            sizes[0] = 31; sizes[1] = 32; sizes[2] = 33; sizes[3] = 64; sizes[4] = 100; sizes[5] = 128; sizes[6] = 255; sizes[7] = 256; sizes[8] = 300; sizes[9] = 512; sizes[10] = 700; sizes[11] = 1000;
            for (pass = 0; pass < 2; pass = pass + 1) begin
                stress_on = (pass == 1);
                for (n = 0; n < (pass ? 8 : 12); n = n + 1) begin
                    nb = sizes[n]; is10 = (nb > 256) || (n & 1);
                    lb = (n * 301 + pass * 77) % (NSEC - nb);
                    for (k = 0; k < nb * 512; k = k + 1) begin txb[k] = $random; ref_img[lb * 512 + k] = txb[k]; end
                    rw_cmd(1, is10, lb, nb); nc = nc + 1;
                    if (stat_b != 0 || txn != nb * 512) begin bad_st = bad_st + 1; $display("FAIL: big write lba %0d x%0d is10 %0d status %02x sent %0d", lb, nb, is10, stat_b, txn); end
                    rw_cmd(0, is10, lb, nb); nc = nc + 1;
                    if (stat_b != 0 || rxn != nb * 512) begin bad_st = bad_st + 1; $display("FAIL: big read lba %0d x%0d is10 %0d status %02x got %0d", lb, nb, is10, stat_b, rxn); end
                    else for (k = 0; k < nb * 512; k = k + 1) if (rxb[k] !== ref_img[lb * 512 + k]) begin bad_rd = bad_rd + 1; if (bad_rd < 4) $display("FAIL: big read lba %0d x%0d byte %0d got %02x want %02x", lb, nb, k, rxb[k], ref_img[lb * 512 + k]); end
                    drain; for (k = 0; k < nb * 512; k = k + 1) if (img[lb * 512 + k] !== ref_img[lb * 512 + k]) bad_img = bad_img + 1;
                end
                for (n = 0; n < 4; n = n + 1) begin
                    nb = (n == 0) ? 1 : (n == 1) ? 2 : (n == 2) ? 40 : 256; lb = NSEC - nb; is10 = n & 1;
                    for (k = 0; k < nb * 512; k = k + 1) begin txb[k] = $random; ref_img[lb * 512 + k] = txb[k]; end
                    rw_cmd(1, is10, lb, nb); if (stat_b != 0 || txn != nb * 512) begin bad_st = bad_st + 1; $display("FAIL: end write lba %0d x%0d status %02x", lb, nb, stat_b); end
                    rw_cmd(0, is10, lb, nb); if (stat_b != 0 || rxn != nb * 512) begin bad_st = bad_st + 1; $display("FAIL: end read lba %0d x%0d status %02x", lb, nb, stat_b); end
                    else for (k = 0; k < nb * 512; k = k + 1) if (rxb[k] !== ref_img[lb * 512 + k]) bad_rd = bad_rd + 1;
                    drain; for (k = 0; k < nb * 512; k = k + 1) if (img[lb * 512 + k] !== ref_img[lb * 512 + k]) bad_img = bad_img + 1;
                end
                drain; w0 = svc_wr; rw_cmd(1, 1, NSEC - 1, 2); check(stat_b == 2, "write past the end -> CHECK CONDITION"); sense_cmd(sk, asc); check(sk == 5 && asc == 8'h21, "past the end: sense 5/21");
                rw_cmd(0, 1, NSEC, 1); check(stat_b == 2, "read at lba = size -> CHECK CONDITION"); sense_cmd(sk, asc); check(sk == 5 && asc == 8'h21, "read at size: sense 5/21");
                check(svc_wr == w0, "past the end: no sector written");
                rw_cmd(0, 0, 3, 1); check(stat_b == 0 && rxn == 512, "read after the rejected commands");
            end
            stress_on = 0;
            ops[0] = 8'h01; ops[1] = 8'h07; ops[2] = 8'h0B; ops[3] = 8'h13; ops[4] = 8'h16; ops[5] = 8'h17; ops[6] = 8'h1B; ops[7] = 8'h1D; ops[8] = 8'h1E; ops[9] = 8'h2E; ops[10] = 8'h2F;
            ops[11] = 8'h35; ops[12] = 8'h3B; ops[13] = 8'h3C; ops[14] = 8'h04; ops[15] = 8'h5A; ops[16] = 8'h2B; ops[17] = 8'h2E;
            cc_n = 0;
            for (n = 0; n < 17; n = n + 1) begin
                op = ops[n]; for (k = 0; k < 16; k = k + 1) cmdb[k] = 0; cmdb[0] = op;
                if (op == 8'h3B || op == 8'h3C) cmdb[8] = 4;
                run_cmd((op[7:5] == 0) ? 6 : (op[7:5] == 1 || op[7:5] == 2) ? 10 : 12);
                $display("S9 op %02x: status %02x (bytes in %0d, out %0d)", op, stat_b, rxn, txn);
                // S9c: the harmless no-data commands must be GOOD (REZERO, SEEK 6/10, RESERVE, RELEASE, START STOP, SEND DIAGNOSTIC, PREVENT, SYNC CACHE, VERIFY)
                if (op == 8'h01 || op == 8'h0B || op == 8'h16 || op == 8'h17 || op == 8'h1B || op == 8'h1D || op == 8'h1E || op == 8'h2B || op == 8'h35 || op == 8'h13 || op == 8'h2F)
                    check(stat_b == 0, "harmless opcode answers GOOD");
                if (stat_b == 2) begin cc_n = cc_n + 1; sense_cmd(sk, asc); $display("S9 op %02x: sense key %0d asc %02x", op, sk, asc); end
                rw_cmd(0, 0, 9, 1); check(stat_b == 0 && rxn == 512, "read after an opcode probe");
            end
            // WRITE AND VERIFY (2E) of 3 blocks = a WRITE(10)
            for (k = 0; k < 3 * 512; k = k + 1) begin txb[k] = $random; ref_img[1500 * 512 + k] = txb[k]; end
            cmdb[0] = 8'h2E; cmdb[1] = 0; cmdb[2] = 0; cmdb[3] = 0; cmdb[4] = 1500 >> 8; cmdb[5] = 1500; cmdb[6] = 0; cmdb[7] = 0; cmdb[8] = 3; cmdb[9] = 0; run_cmd(10);
            check(stat_b == 0 && txn == 1536, "write and verify (2E) status/length");
            drain; for (k = 0; k < 3 * 512; k = k + 1) if (img[1500 * 512 + k] !== ref_img[1500 * 512 + k]) bad_img = bad_img + 1;
            // diagnostics: first error = the first out-of-range command (WRITE(10) lba NSEC-1 x2); last = the 5A probe (unsupported, code 1)
            f_a = dbgw[31:0]; f_l = dbgw[63:32]; f_t = dbgw[95:64];
            $display("S9 diag: first err %08x lba %0d tlen/prog %08x, last err %08x, cmds %0d unsup %0d oor %0d", f_a, f_l, f_t, dbgw[159:128], dbgw[127:112], dbgw[111:104], dbgw[103:96]);
            check(f_a[31:24] == 2 && f_a[23:16] == 8'h2A && f_l == NSEC - 1 && f_t[31:16] == 2, "diag: first error record = out of range WRITE(10) lba NSEC-1 x2");
            check(dbgw[159:152] == 1 && dbgw[151:144] == 8'h5A, "diag: last error record = unsupported opcode 5A");
            check(dbgw[103:96] == 4 && dbgw[111:104] == 2, "diag: oor 4 unsup 2");
            $display("S9 big: %0d commands, %0d CHECK CONDITION from opcode probes, bad status %0d, bad read bytes %0d, image differs %0d", nc, cc_n, bad_st, bad_rd, bad_img);
            errs = errs + bad_st + bad_rd + bad_img;
        end
`endif
`ifdef SPEED
        // S9e: drain speed with an application model of realistic per-call overhead: every file write costs CALL_US plus SEC_US per sector (the bench runs the time scale
        // 1:10: the real SD / FatFs numbers are 10 x these). The Mac writes 1024 sectors in 8 WRITE(10) of 128 blocks, then the ring drains; the rate is
        // sectors / time from the first command to an empty ring. "per sector" = the same model with one call for every sector (what the S9d drain did).
        begin : spd
            integer n, k, nsec_w; time t0, t1; real kbs, kbs_old;
            nsec_w = 1024; stress_on = 0; t0 = $time; w0 = svc_wr;
            for (n = 0; n < 8; n = n + 1) begin
                for (k = 0; k < 128 * 512; k = k + 1) begin txb[k] = $random; ref_img[(n * 128) * 512 + k] = txb[k]; end
                rw_cmd(1, 1, n * 128, 128); check(stat_b == 0, "speed: write status");
            end
            drain; t1 = $time;
            kbs = (nsec_w * 0.5) / ((t1 - t0) / 1.0e9);
            kbs_old = (nsec_w * 0.5) / (nsec_w * (`CALL_US + `SEC_US) * 1.0e-6);
            $display("S9 speed: %0d sectors in %0d drain calls (largest run %0d, avg %0d.%0d), %0d ms of simulated time (model: call %0d us + %0d us a sector, scale 1:10): %0d KB/s here = %0d KB/s real; one call a sector would be %0d KB/s here = %0d KB/s real",
                svc_wr - w0, svc_runs, run_max, nsec_w / svc_runs, (nsec_w * 10 / svc_runs) % 10, (t1 - t0) / 1000000, `CALL_US, `SEC_US, $rtoi(kbs), $rtoi(kbs / 10), $rtoi(kbs_old), $rtoi(kbs_old / 10));
            for (k = 0; k < NSEC * 512; k = k + 1) if (img[k] !== ref_img[k]) errs = errs + 1;
            check(kbs / 10 >= 100.0, "drain speed >= 100 KB/s (real-time equivalent)");
        end
`endif
`ifdef LONG
        // S9e: long randomized test against a reference model. READ/WRITE (6)/(10), 1..256 blocks, LBAs clustered around the recently written range so that reads
        // overlap sectors still pending in the ring (some in the ring, some not, in the same command), the same LBAs rewritten while earlier copies are pending,
        // reads of sectors being drained, ring full stalls mid-command, ring wrap (thousands of sectors), a slow application (random answers), machine resets between
        // commands (ring loaded) and in the middle of reads. Every READ byte is compared with the reference at the time of the read; the image after the drain.
        begin : lng
            integer n, nb, lb, k, bad_st, bad_rd, bad_img, kind, ctr, tot_w, tot_r, nrst, nrst_mid, rmax_seen, rnd, hist_lb [0:7], hist_nb [0:7], hp, pick, nrd_cmds, mr0, follow, flb, fnb; reg is10; reg [31:0] seed;
            bad_st = 0; bad_rd = 0; bad_img = 0; stress_on = 1; tot_w = 0; tot_r = 0; nrst = 0; nrst_mid = 0; rmax_seen = 0; hp = 0; ctr = 1000; nrd_cmds = 0; follow = 0; flb = 0; fnb = 0; mr0 = svc_rd;
            for (k = 0; k < 8; k = k + 1) begin hist_lb[k] = 100 + k * 40; hist_nb[k] = 8; end
            for (n = 0; n < `LONGN; n = n + 1) begin
                rnd = $random & 255; kind = (rnd < 150) ? 1 : 0;             // 1 = write
                // length: mostly short, sometimes long (up to a full ring and beyond)
                rnd = $random & 255;
                if (rnd < 110) nb = 1 + (($random & 32'h7fffffff) % 4); else if (rnd < 190) nb = 1 + (($random & 32'h7fffffff) % 32);
                else if (rnd < 240) nb = 1 + (($random & 32'h7fffffff) % 130); else nb = 129 + (($random & 32'h7fffffff) % 128);
                // place: 70 % overlapping a recently written range (shifted so it partially overlaps), 30 % anywhere
                rnd = $random & 255;
                if (rnd < 180) begin
                    pick = $random & 7; lb = hist_lb[pick] + (($random & 32'h7fffffff) % 21) - 10 - ((($random & 3) == 0) ? hist_nb[pick] / 2 : 0);
                    if (lb < 0) lb = 0;
                end else lb = ($random & 32'h7fffffff) % NSEC;
                if (!kind && nb > 40 && ($random & 7) != 0) nb = 1 + (($random & 32'h7fffffff) % 40);      // reads are mostly shorter (a miss costs a mailbox round trip each)
                if (lb + nb > NSEC) lb = NSEC - nb;
                if (follow) begin                               // the read right after a write: a window that overlaps the just-written range only partly
                    follow = 0; kind = 0; nb = 1 + (($random & 32'h7fffffff) % (fnb + 8)); lb = flb + (($random & 32'h7fffffff) % (fnb + 4)) - fnb / 3 - 2;
                    if (lb < 0) lb = 0; if (nb > 256) nb = 256; if (lb + nb > NSEC) lb = NSEC - nb;
                end
                is10 = (nb > 255) ? 1'b1 : ($random & 1);
                if (kind) begin
                    for (k = 0; k < nb * 512; k = k + 1) begin txb[k] = $random; ref_img[lb * 512 + k] = txb[k]; end
                    rw_cmd(1, is10, lb, nb); tot_w = tot_w + nb;
                    if (stat_b != 0 || txn != nb * 512) begin bad_st = bad_st + 1; if (bad_st < 5) $display("FAIL: long cmd %0d write lba %0d x%0d status %02x sent %0d", n, lb, nb, stat_b, txn); end
                    hist_lb[hp] = lb; hist_nb[hp] = nb; hp = (hp + 1) & 7; if ($random & 1) begin follow = 1; flb = lb; fnb = nb; end
                end else if ((($random & 31) == 0)) begin
                    // reset in the middle of a read (nothing is checked about that command), the ring must survive
                    fork rw_cmd(0, is10, lb, nb); begin repeat (2000 + (($random & 32'h7fffffff) % 20000)) @(posedge base); rst = 1; srst = 0; repeat (30) @(posedge base); rst = 0; end join
                    nrst_mid = nrst_mid + 1; repeat (300) @(posedge base);
                end else begin
                    rw_cmd(0, is10, lb, nb); tot_r = tot_r + nb; nrd_cmds = nrd_cmds + 1;
                    if (stat_b != 0 || rxn != nb * 512) begin bad_st = bad_st + 1; if (bad_st < 5) $display("FAIL: long cmd %0d read lba %0d x%0d status %02x got %0d", n, lb, nb, stat_b, rxn); end
                    else for (k = 0; k < nb * 512; k = k + 1) if (rxb[k] !== ref_img[lb * 512 + k]) begin
                        bad_rd = bad_rd + 1; if (bad_rd < 5) $display("FAIL: long cmd %0d read lba %0d x%0d: sector %0d byte %0d got %02x want %02x (ring %0d)", n, lb, nb, k / 512, k % 512, rxb[k], ref_img[lb * 512 + k], st_ring[8:0]);
                    end
                end
                if (st_ring[24:16] > rmax_seen) rmax_seen = st_ring[24:16];
                if (st_ring[8:0] > 9'd256) begin errs = errs + 1; $display("FAIL: ring count %0d > 256", st_ring[8:0]); end
                // a machine reset between commands, the ring usually loaded
                if ((($random & 15) == 0)) begin rst = 1; srst = 0; repeat (20 + ($random & 31)) @(posedge base); rst = 0; repeat (100 + ($random & 255)) @(posedge base); nrst = nrst + 1; end
                // sometimes let the application catch up (an idle moment of the Mac)
                if ((($random & 15) == 1)) begin ctr = 0; while (st_ring[8:0] > 9'd30 && ctr < 2000000) begin @(posedge cpu_clk); ctr = ctr + 1; end end
                if (bad_st > 20 || bad_rd > 200) n = `LONGN;
            end
            drain;
            for (k = 0; k < NSEC * 512; k = k + 1) if (img[k] !== ref_img[k]) bad_img = bad_img + 1;
            stress_on = 0;
            $display("S9 long: %0d cmds, %0d sectors written, %0d read (%0d read cmds), mailbox reads %0d writes %0d, resets %0d + %0d mid-read, ring max %0d, bad status %0d, bad read bytes %0d, image differs %0d, ring count %0d, t %0t",
                     `LONGN, tot_w, tot_r, nrd_cmds, svc_rd - mr0, svc_wr, nrst, nrst_mid, rmax_seen, bad_st, bad_rd, bad_img, st_ring[8:0], $time);
            errs = errs + bad_st + bad_rd + bad_img;
        end
`endif
`ifdef TWO
        // S16: two targets (ID 6 = unit 0, ID 5 = unit 1) with different images on one se_hdd: reads and writes interleaved, the write-behind ring holds sectors of both (the same LBA on
        // both disks must not be confused), a drain run never mixes units, per-unit mount / size, re-announce at the reset release, random interleaving.
        begin : two
            integer k, u, bad_st, bad_rd, bad_img, n, nb, lb, kind, np0; reg is10;
            bad_st = 0; bad_rd = 0; bad_img = 0;
            for (k = 0; k < NSEC * 512; k = k + 1) begin img1[k] = (k * 11 + (k >> 9) * 5 + 9) & 8'hFF; ref1[k] = img1[k]; end
            announce1(NSEC);
            // 1. INQUIRY / READ CAPACITY / MODE SENSE of the second target
            tid = 5; cmdb[0] = 8'h12; cmdb[1] = 0; cmdb[2] = 0; cmdb[3] = 0; cmdb[4] = 36; cmdb[5] = 0; run_cmd(6);
            check(stat_b == 0 && rxn >= 36, "unit 1: inquiry status/length");
            begin : i1 reg [191:0] want; integer q; want = "SEAGATE ST225N          "; for (q = 0; q < 24; q = q + 1) if (rxb[8 + q] !== want[8 * (23 - q) +: 8]) begin bad_st = bad_st + 1; end end
            cmdb[0] = 8'h25; for (k = 1; k < 10; k = k + 1) cmdb[k] = 0; run_cmd(10);
            check(stat_b == 0 && rxn == 8 && {rxb[0], rxb[1], rxb[2], rxb[3]} == NSEC - 1, "unit 1: read capacity = last lba");
            msense(8'h3F, 8'd60); check(stat_b == 0 && {rxb[5], rxb[6], rxb[7]} == NSEC, "unit 1: mode sense block count");
            // 2. interleaved reads: each unit returns its own data
            for (n = 0; n < 6; n = n + 1) begin
                u = n & 1; tid = 6 - u; lb = 5 + n * 3;
                rw_cmd(0, n >= 3, lb, 3);
                if (stat_b != 0 || rxn != 1536) bad_st = bad_st + 1;
                else for (k = 0; k < 1536; k = k + 1) if (rxb[k] !== (u ? ref1[lb * 512 + k] : ref_img[lb * 512 + k])) bad_rd = bad_rd + 1;
            end
            $display("S16 two: interleaved reads: bad status %0d, bad bytes %0d (mailbox reads unit 0 %0d unit 1 %0d)", bad_st, bad_rd, svc_rd - svc_rd1, svc_rd1);
            check(svc_rd1 > 0 && svc_rd - svc_rd1 > 0, "both units were read through the mailbox");
            // 3. interleaved writes, the SAME lba on both disks with different data, then reads while the sectors sit in the ring
            svc_on = 0; np0 = svc_wr;
            for (n = 0; n < 4; n = n + 1) begin
                u = n & 1; tid = 6 - u; lb = 10 + (n >> 1) * 2;               // lba 10 (units 0, 1), lba 12 (units 0, 1): same on both
                nb = 2;
                for (k = 0; k < nb * 512; k = k + 1) begin txb[k] = $random; if (u) ref1[lb * 512 + k] = txb[k]; else ref_img[lb * 512 + k] = txb[k]; end
                rw_cmd(1, n >= 2, lb, nb); if (stat_b != 0 || txn != nb * 512) bad_st = bad_st + 1;
            end
            check(st_ring[8:0] == 8, "two: the ring holds the 8 sectors of both disks");
            for (n = 0; n < 4; n = n + 1) begin
                u = n & 1; tid = 6 - u; lb = 10 + (n >> 1) * 2; r0 = svc_rd;
                rw_cmd(0, 0, lb, 2); if (stat_b != 0 || rxn != 1024) bad_st = bad_st + 1;
                else for (k = 0; k < 1024; k = k + 1) if (rxb[k] !== (u ? ref1[lb * 512 + k] : ref_img[lb * 512 + k])) bad_rd = bad_rd + 1;
                check(svc_rd == r0, "two: pending sectors of the right disk come from the ring (no mailbox read)");
            end
            svc_on = 1; drain;
            for (k = 0; k < NSEC * 512; k = k + 1) begin if (img[k] !== ref_img[k]) bad_img = bad_img + 1; if (img1[k] !== ref1[k]) bad_img = bad_img + 1; end
            $display("S16 two: interleaved writes (same lba on both): bad status %0d, read-back bad %0d, images differ %0d, file sectors written unit 0 %0d unit 1 %0d", bad_st, bad_rd, bad_img, (svc_wr - np0) - svc_wr1, svc_wr1);
            check(svc_wr1 == 4, "two: unit 1 received exactly its 4 sectors");
            // 4. per-unit mount: unit 1 removed (selection not answered, unit 0 keeps working), then a smaller image
            announce1(0); tid = 5; din = 8'hA0; sel = 1; repeat (200) @(posedge base); check(!bsy, "unit 1 unmounted: selection not answered"); sel = 0; repeat (20) @(posedge base);
            tid = 6; rw_cmd(0, 0, 3, 1); check(stat_b == 0 && rxn == 512, "unit 0 still works with unit 1 gone");
            announce1(NSEC / 2); tid = 5;
            cmdb[0] = 8'h25; for (k = 1; k < 10; k = k + 1) cmdb[k] = 0; run_cmd(10);
            check(stat_b == 0 && {rxb[0], rxb[1], rxb[2], rxb[3]} == NSEC / 2 - 1, "unit 1 remounted smaller: its capacity");
            tid = 6; cmdb[0] = 8'h25; run_cmd(10); check(stat_b == 0 && {rxb[0], rxb[1], rxb[2], rxb[3]} == NSEC - 1, "unit 0 capacity unchanged");
            tid = 5; rw_cmd(0, 0, NSEC / 2, 1); check(stat_b != 0, "unit 1: read past its end = CHECK CONDITION");
            // 5. machine reset: both announced again at the release
            announce1(NSEC); tid = 6; rw_cmd(0, 0, 1, 1);
            rst = 1; repeat (30) @(posedge base); rst = 0; repeat (200) @(posedge base);
            tid = 5; rw_cmd(0, 0, 9, 2); if (stat_b != 0 || rxn != 1024) bad_st = bad_st + 1; else for (k = 0; k < 1024; k = k + 1) if (rxb[k] !== ref1[9 * 512 + k]) bad_rd = bad_rd + 1;
            tid = 6; rw_cmd(0, 0, 9, 2); if (stat_b != 0 || rxn != 1024) bad_st = bad_st + 1; else for (k = 0; k < 1024; k = k + 1) if (rxb[k] !== ref_img[9 * 512 + k]) bad_rd = bad_rd + 1;
            $display("S16 two: after the machine reset both targets answer: bad status %0d bad bytes %0d", bad_st, bad_rd);
            // 6. random interleaved reads / writes of both units with a slow application at random
            stress_on = 1;
            for (n = 0; n < 60; n = n + 1) begin
                u = $random & 1; tid = 6 - u; kind = $random & 15; nb = 1 + (($random & 32'h7fffffff) % 6); lb = ($random & 32'h7fffffff) % (NSEC - nb + 1); is10 = $random & 1;
                if (kind < 8) begin
                    for (k = 0; k < nb * 512; k = k + 1) begin txb[k] = $random; if (u) ref1[lb * 512 + k] = txb[k]; else ref_img[lb * 512 + k] = txb[k]; end
                    rw_cmd(1, is10, lb, nb); if (stat_b != 0 || txn != nb * 512) begin bad_st = bad_st + 1; if (bad_st < 4) $display("FAIL: two stress write %0d unit %0d lba %0d x%0d status %02x", n, u, lb, nb, stat_b); end
                end else begin
                    rw_cmd(0, is10, lb, nb); if (stat_b != 0 || rxn != nb * 512) begin bad_st = bad_st + 1; if (bad_st < 4) $display("FAIL: two stress read %0d unit %0d lba %0d x%0d status %02x", n, u, lb, nb, stat_b); end
                    else for (k = 0; k < nb * 512; k = k + 1) if (rxb[k] !== (u ? ref1[lb * 512 + k] : ref_img[lb * 512 + k])) bad_rd = bad_rd + 1;
                end
            end
            drain; stress_on = 0;
            // 7. S17: both units announced back to back while the machine clock is STOPPED (a cold start with two disks: the application announces both while the core is held, the clock
            //    only runs again at the release): both toggles reach the machine side at the same clock. Both targets must be mounted afterwards (the old else-if lost unit 1's event: HD 2 never seen).
            announce(0); announce1(0); tid = 5; din = 8'hA0; sel = 1; repeat (200) @(posedge base); check(!bsy, "S17: unit 1 gone before the test"); sel = 0; repeat (20) @(posedge base);
            stop_m = 1; repeat (20) @(posedge base);
            rwr(12'h184, NSEC); rwr(12'h185, NSEC >> 8); rwr(12'h186, 0); rwr(12'h187, 0); rwr(12'h180, 1);
            rwr(12'h18C, NSEC / 2); rwr(12'h18D, (NSEC / 2) >> 8); rwr(12'h18E, 0); rwr(12'h18F, 0); rwr(12'h188, 1);
            repeat (100) @(posedge base); stop_m = 0; repeat (400) @(posedge base);
            tid = 6; cmdb[0] = 8'h25; for (k = 1; k < 10; k = k + 1) cmdb[k] = 0; run_cmd(10);
            if (stat_b != 0 || {rxb[0], rxb[1], rxb[2], rxb[3]} != NSEC - 1) begin bad_st = bad_st + 1; $display("FAIL: S17 unit 0 not mounted after the simultaneous events"); end
            tid = 5; cmdb[0] = 8'h25; run_cmd(10);
            if (stat_b != 0 || {rxb[0], rxb[1], rxb[2], rxb[3]} != NSEC / 2 - 1) begin bad_st = bad_st + 1; $display("FAIL: S17 unit 1 not mounted after the simultaneous events"); end
            else $display("S17 two: simultaneous mount events of both units (machine clock stopped): both targets mounted, capacities %0d and %0d", NSEC - 1, NSEC / 2 - 1);
            $display("S16 two: 60 random commands on both targets: bad status %0d, bad read bytes %0d, image differs %0d (unit 1 mailbox: %0d reads %0d sectors written)", bad_st, bad_rd, bad_img, svc_rd1, svc_wr1);
            errs = errs + bad_st + bad_rd + bad_img;
        end
`endif
        $display("S9 tb: requests counted by the core: %0d reads, %0d writes; app served %0d reads, %0d writes", st_rd, st_wr, svc_rd, svc_wr);
        if (errs == 0) $display("S9 tb: PASS"); else $display("S9 tb: FAIL (%0d errors)", errs);
        $finish;
    end
    initial begin repeat (10) #4000000000; $display("S9 tb: FAIL (global timeout)"); $finish; end
endmodule
