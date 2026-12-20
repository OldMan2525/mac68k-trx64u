// S8: the Mac SE core behind the host's layer-2 socket (what rtl/layer2_macse.v wraps). Written for this project, structure of the Atari ST's
// st_core.v. The machine is MacPlus_MiSTer's (model SE, 68000/fx68k) as rtl/se_machine.sv (= sim/s2/s2_machine.sv, module renamed); around it
// S3-S7's modules: se_mem (RAM, disk staging and ROM in the DDR2 behind a cache + whole-machine stall), se_ce (NCO clock enable), se_pixw
// (frame writer), se_keys, se_mouse, se_audio, se_fdd. See PLAN.md S2-S7 for the design of each; this file only wires them. No upstream source
// is patched: the stall is a gated clock.
//
// Clocks:
//   clk     = BUFG(base_raw): mmcm_ddr CLKOUT3 /29 = 34.482759 MHz (cores/macse/mono/host/top.v, tools/mk_host_se.py). se_ce, se_mem (cache side),
//             se_fdd, se_audio (write side), resets, the configuration copies. Never gated.
//   clk_m   = BUFGCE(base_raw, CE = se_ce.ce): the machine (clk_sys 31.3344 MHz on average; addrController_top derives the 8 / 16 MHz enables
//             inside), se_pixw, se_keys, se_mouse, se_hdd (machine side). Stops while se_mem waits for the DDR2, in Freeze and during a floppy mount flush. It does NOT
//             stop while the machine is held in reset (`init_r`): the reset counter of the machine runs on its edges.
//   ui_clk  = the DDR2 ports (c_*: se_mem; e_*: se_pixw and se_hdd through se_eport). cpu_clk = the register block. mclk = audio out. sys_clk = host inputs, dummy raster.
// All of these meet only in synchronisers, quasi static values and the async FIFOs inside the modules; the base clock is one clock group in
// mono/macse_timing.xdc (asynchronous to every other clock).
//
// DDR2 window map (bytes; the core's window is 0x01000000-0x01FFFFFF, word = byte / 2; PLAN.md S8):
//   0x01000000-0x013FFFFF  RAM 4 MB            (se_mem RAM_BASE  = word 0x0800000)
//   0x01400000-0x017FFFFF  disk staging 4 MB   (DISK_BASE = word 0x0A00000); the .dsk file goes to + 1 MB = 0x01500000, file order
//   0x01800000-0x019FFFFF  ROM 2 MB            (ROM_BASE  = word 0x0C00000); the 256 KB SE ROM goes to slot 1 = + 0x80000 = 0x01880000, file order
//   0x01C00000-0x01DFFFFF  frame buffers       4 x 512 KB ring, FB_BASE / FB_STRIDE registers (se_pixw: 512 x 342 RGB565, 1024 B a row)
//   0x01A00000-0x01A001FF  hard disk staging sector, 512 bytes (S9: se_hdd STAGE_W = word 0x0D00000; the app serves the SCSI disk image through it)
//   0x01A80000-0x01A9FFFF  hard disk write-behind ring, 256 x 512 bytes (S9d: se_hdd RING_W = word 0x0D40000)
//   0x01A00200-0x01BFFFFF and 0x01E00000-0x01FFFFFF free
// Start order (CTRL b0 HOLD = 1 after power-up): the app puts the ROM (and a disk) into the window, sets FLOPPY mode, writes HOLD = 0. The
// machine is in reset while HOLD = 1 and the cache is flushed, so nothing stale survives a reload.
`timescale 1ns / 1ps
module macse_core #(
    parameter [31:0] CE_FTW   = 32'd3902826474,   // se_ce: 2^32 * 31.3344 / 34.482759 (base = 1000 / 29 MHz)
    parameter [26:0] RAM_BASE  = 27'h0800000,
    parameter [26:0] DISK_BASE = 27'h0A00000,
    parameter [26:0] ROM_BASE  = 27'h0C00000,
    parameter [26:0] STAGE_W   = 27'h0D00000,     // S9: the hard disk's staging sector (512 bytes): window 0x01000000 + 0xA00000
    parameter [31:0] FB_BASE_INIT = 32'h01C00000
) (
    input  wire         sys_clk,
    input  wire         sys_rst,
    input  wire         cpu_clk,
    input  wire         cpu_rst,
    input  wire         mclk,
    input  wire         ui_clk,
    input  wire         ui_rst,
    input  wire         base_raw,                 // the MMCM output, unbuffered (top.v)
    input  wire         reset_req,                // the application's machine reset (sys_clk)
    input  wire         pause_req,                // Freeze (sys_clk)
    output wire         paused,                   // sys_clk
    output wire         running,
    // host inputs (sys_clk, quasi static)
    input  wire [63:0]  keys,
    input  wire [4:0]   joy1,                     // not used: the Mac SE has no joystick
    input  wire [4:0]   joy2,
    input  wire         restore,
    // the DDR2 ports (ui_clk): c_* real time (se_mem), e_* general (se_pixw)
    output wire [26:0]  c_addr,
    output wire [2:0]   c_cmd,
    output wire         c_en,
    input  wire         c_rdy,
    output wire [127:0] c_wdf_data,
    output wire [15:0]  c_wdf_mask,
    output wire         c_wdf_wren,
    input  wire         c_wdf_rdy,
    input  wire [127:0] c_rd_data,
    input  wire         c_rd_valid,
    output wire [26:0]  e_addr,
    output wire [2:0]   e_cmd,
    output wire         e_en,
    input  wire         e_rdy,
    output wire [127:0] e_wdf_data,
    output wire [15:0]  e_wdf_mask,
    output wire         e_wdf_wren,
    input  wire         e_rd_valid,
    // the dummy raster the host's scaler locks to
    output wire [3:0]   pix_color,
    output wire [9:0]   pix_x,
    output wire [8:0]   pix_y,
    output wire         av_hs,                      // S19: the idle raster's line / frame syncs (layer2_extra av_hs, av_vs): the host counts lines per frame for the A/V port's standard
    output wire         av_vs,
    // audio
    input  wire         audio_sample_en,          // mclk, once per host audio frame (48 kHz)
    output wire signed [23:0] audio_l,
    output wire signed [23:0] audio_r,
    // register window (cpu_clk)
    input  wire         cw_we,
    input  wire         cw_re,
    input  wire [16:0]  cw_addr,
    input  wire [7:0]   cw_wdata,
    output wire [7:0]   cw_rdata,
    output wire         cw_ack,
    output wire         cw_irq,
    output wire         px_we,
    output wire         px_re,
    input  wire [7:0]   px_rdata,
    input  wire         px_ev_vsync,
    input  wire         px_ev_flip,
    input  wire [31:0]  build,
    input  wire [63:0]  ddr_cal,
    output wire         drv_led                   // the floppy drive is active (sys_clk)
);
    // ------------------------------------------------------------------------------------------------ clocks
    wire clk, clk_m, ce, mem_stall;
    BUFG   bg_base (.I(base_raw), .O(clk));
    BUFGCE bg_m    (.I(base_raw), .CE(ce), .O(clk_m));

    // ------------------------------------------------------------------------------------------------ resets, pause (base clock)
    (* ASYNC_REG = "TRUE" *) reg [2:0] rb_s = 3'b111;
    always @(posedge clk) rb_s <= {rb_s[1:0], cpu_rst};
    wire rst_b = rb_s[2];
    (* ASYNC_REG = "TRUE" *) reg [1:0] rq_s = 2'b00, pz_s = 2'b00;
    always @(posedge clk) begin rq_s <= {rq_s[0], reset_req}; pz_s <= {pz_s[0], pause_req}; end

    wire [7:0] r_ctrl, r_flp, r_flp2, r_key, r_dbg, r_fdwp;
    wire r_v60;
    wire       r_mount2;
    wire [2:0] r_mspd;
    wire       r_mount, r_mtgl;
    wire [7:0] r_mdx, r_mdy; wire [2:0] r_mbtn;
    wire [31:0] r_fbb, r_fbs, r_time; wire [7:0] r_ram;
    wire [4:0] r_statsel;
    wire       r_hdp, r_hdt, r_mbd, r_drd, dr_tgl; wire [31:0] r_hds, dr_lba; wire [7:0] dr_slot, dr_run;
    wire       r_hdp1, r_hdt1, mb_req_unit, dr_unit; wire [31:0] r_hds1;                      // S16: second hard disk

    // HOLD (cpu_clk) -> init_r: the machine is in reset and the cache is flushed (a base-clock register, the gated clock sees it as a level)
    (* ASYNC_REG = "TRUE" *) reg [1:0] hd_s = 2'b11;
    reg init_r = 1'b1, pause_eff = 1'b0, mrst_r = 1'b1;
    always @(posedge clk) begin
        hd_s <= {hd_s[0], r_ctrl[0]};
        init_r <= rst_b | hd_s[1];
        mrst_r <= rst_b | hd_s[1] | rq_s[1];             // the machine's reset: HOLD or the app's reset request
        pause_eff <= pz_s[1] & ~init_r;
    end
    assign running = ~mrst_r;
    // S15: RAM size (RAM_CFG b0, cpu_clk, quasi static) is taken while the machine is in reset only: the strap never moves under a running Mac. The RTC's start
    // time (TIME, unix seconds) is accepted when two base-clock samples agree; the machine's rtc.v reads it once, at the first release after power-up.
    (* ASYNC_REG = "TRUE" *) reg [1:0] ram_s = 2'b00;
    reg        ram_big = 1'b0;
    reg [31:0] ts_a = 32'd0, ts_b = 32'd0, ts_q = 32'd0;
    always @(posedge clk) begin
        ram_s <= {ram_s[0], r_ram[0]};
        if (mrst_r) ram_big <= ram_s[1];
        ts_a <= r_time; ts_b <= ts_a; if (ts_a == ts_b) ts_q <= ts_b;
    end

    // ------------------------------------------------------------------------------------------------ the machine
    wire [24:0] mem_addr; wire [15:0] mem_din, mem_dout; wire [1:0] mem_ds;
    wire        mem_we, mem_oe, mem_latch;
    wire        pixel, vid_de, hsync, vsync, ce_pix;
    wire [10:0] m_audio;
    wire [10:0] ps2_key; wire [24:0] ps2_mouse;
    wire [1:0]  insertDisk, img800k, mediaSides, writeProtect, diskEject, diskMotor, diskAct;   // [0] internal drive, [1] external (second) drive
    wire [23:1] cpu_a; wire cpu_as_n; wire [2:0] cpu_fc;
    wire        dsk_commit; wire [21:0] dsk_caddr;                  // S14: the Mac wrote a floppy sector (image byte offset)
    wire        dsk_commit_x, dsk_wr_ext; wire [21:0] dsk_caddr_x;  // S16: the same for the external drive (second floppy)
    wire [1:0]  hd_mounted, hd_rd, hd_wr, hd_ack; wire hd_wstrobe; wire [31:0] hd_size, hd_lba0, hd_lba1; wire [7:0] hd_addr; wire [15:0] hd_dout, hd_din0, hd_din1;
    wire [159:0] pram_live, r_pram; wire [7:0] pram_cnt; wire r_pld; reg pram_ld = 1'b0;               // S17: the RTC's PRAM
    wire [255:0] scsi_dbg, scsi_trc;                              // S9c: the SCSI target's error record / counters (words h0..h7)
    se_machine machine (
        .clk(clk_m), .locked(~mrst_r),
        .mem_addr(mem_addr), .mem_din(mem_din), .mem_ds(mem_ds), .mem_we(mem_we), .mem_oe(mem_oe), .mem_dout(mem_dout), .mem_latch(mem_latch),
        .pixelOut(pixel), .vid_de(vid_de), .hsync(hsync), .vsync(vsync), .ce_pix(ce_pix), .audio(m_audio),
        .ps2_key(ps2_key), .ps2_mouse(ps2_mouse), .insertDisk(insertDisk), .img800k(img800k), .mediaSides(mediaSides),
        .writeProtect(writeProtect), .diskEject(diskEject), .diskMotor(diskMotor), .diskAct(diskAct), .dsk_rd_ack(),
        .dsk_commit(dsk_commit), .dsk_commit_addr(dsk_caddr), .dsk_commit_x(dsk_commit_x), .dsk_commit_addr_x(dsk_caddr_x), .dsk_wr_ext(dsk_wr_ext),
        .dbg_cpu_addr(cpu_a), .dbg_cpu_as_n(cpu_as_n), .dbg_cpu_fc(cpu_fc),
        .hd_mounted(hd_mounted), .hd_size(hd_size), .hd_lba0(hd_lba0), .hd_lba1(hd_lba1), .hd_rd(hd_rd), .hd_wr(hd_wr), .hd_ack(hd_ack),
        .hd_buff_addr(hd_addr), .hd_buff_dout(hd_dout), .hd_buff_wr(hd_wstrobe), .hd_buff_din0(hd_din0), .hd_buff_din1(hd_din1),
        .scsi_dbg(scsi_dbg), .scsi_trc(scsi_trc), .mem_big(ram_big), .timestamp(ts_q),
        .pram_ld(pram_ld), .pram_i(r_pram), .pram_o(pram_live), .pram_wcnt(pram_cnt));
    // S17: the application's load toggle (cpu_clk) -> one pulse on the machine clock; the staging bytes (r_pram) are quasi static, written long before the toggle
    (* ASYNC_REG = "TRUE" *) reg [2:0] pl_s = 3'b000;
    always @(posedge clk_m) begin pl_s <= {pl_s[1:0], r_pld}; pram_ld <= pl_s[2] ^ pl_s[1]; end

    // ------------------------------------------------------------------------------------------------ clock enable, memory, floppy
    wire fd_flush, fd_flush1, fd_flush2; wire [15:0] fd_ins, fd_ejs, fd2_ins, fd2_ejs;
    assign fd_flush = fd_flush1 | fd_flush2;                                                    // S16: either drive's mount event flushes the cache and pauses the machine
    wire [31:0] st_edges, st_blocked, st_lost; wire [17:0] st_lag_max;
    se_ce #(.FTW(CE_FTW)) u_ce (.clk(clk), .rst(rst_b), .hold(mem_stall), .pause(pause_eff | fd_flush), .ce(ce),
        .st_edges(st_edges), .st_blocked(st_blocked), .st_lost(st_lost), .st_lag_max(st_lag_max), .lag());

    // S15: with NO disk in the drive the floppy write path has nothing legitimate to write. A sector the IWM's committer was in the middle of when the old disk was
    // taken out (the machine can be stopped at any edge, a mount event reaches it later) must not land in the slot of the NEW image, nor be logged as its dirty slab.
    wire mem_we_g, dsk_commit_g, dsk_commit_xg;
    se_dskgate u_dskgate (.reg_hi(mem_addr[22:21]), .we(mem_we), .commit(dsk_commit), .ins(insertDisk[0]), .sel_ext(dsk_wr_ext), .ins_x(insertDisk[1]), .commit_x(dsk_commit_x),
        .we_g(mem_we_g), .commit_g(dsk_commit_g), .commit_xg(dsk_commit_xg));   // sdram_map.vh: RAM 00, disk 01, ROM 10
    wire mem_quiet; wire [31:0] st_dn, st_dsum; wire [15:0] st_dx;
    wire [31:0] st_cycles, st_reads, st_miss, st_writes, st_pf, st_rowr, st_stalled, st_hold_clk, st_viol, st_age_max;
    wire [31:0] st_dmiss, st_da; wire [15:0] st_d0, st_d1, ui_lat_max, ui_lat_gt;
    se_mem #(.RAM_BASE(RAM_BASE), .DISK_BASE(DISK_BASE), .ROM_BASE(ROM_BASE), .ROM_WR(0)) u_mem (
        .clk(clk), .rst(rst_b), .flush(init_r | fd_flush), .m_edge(ce), .stall(mem_stall),
        .latch(mem_latch), .oe(mem_oe), .we(mem_we_g), .ds(mem_ds), .addr(mem_addr), .din(mem_din), .dout(mem_dout),
        .take_o(), .quiet(mem_quiet), .ui_idle(),
        .ui_clk(ui_clk), .ui_rst(ui_rst), .c_addr(c_addr), .c_cmd(c_cmd), .c_en(c_en), .c_rdy(c_rdy),
        .c_wdf_data(c_wdf_data), .c_wdf_mask(c_wdf_mask), .c_wdf_wren(c_wdf_wren), .c_wdf_rdy(c_wdf_rdy),
        .c_rd_data(c_rd_data), .c_rd_valid(c_rd_valid),
        .st_cycles(st_cycles), .st_reads(st_reads), .st_miss(st_miss), .st_writes(st_writes), .st_pf(st_pf), .st_rowr(st_rowr),
        .st_stalled(st_stalled), .st_hold_clk(st_hold_clk), .st_viol(st_viol), .st_age_max(st_age_max),
        .mon_clr(init_r | fd_flush), .st_dn(st_dn), .st_dx(st_dx), .st_dsum(st_dsum),
        .st_dmiss(st_dmiss), .st_d0(st_d0), .st_d1(st_d1), .st_da(st_da), .ui_lat_max(ui_lat_max), .ui_lat_gt(ui_lat_gt));

    // the app's mode / mount event (cpu_clk) crosses inside se_fdd (3-flop toggle, two-sample level); the mode register is quasi static
    wire rec1, rec2, pend1;                                                                      // S17: the two inserters take turns
    wire [1:0] ins1, img1, sid1, wp1, ins2, img2, sid2, wp2;                                     // each inserter's [0] bits are its drive's
    se_fdd u_fdd (.clk(clk), .rst(init_r), .mode(r_flp[2:0]), .wp_set(r_fdwp[0]), .mount_tgl(r_mount), .eject_m(diskEject), .m_edge(ce), .peer_recent(rec2), .peer_pend(1'b0), .recent_o(rec1), .pend_o(pend1), .insertDisk(ins1),
        .img800k(img1), .mediaSides(sid1), .writeProtect(wp1), .flush_o(fd_flush1), .st_inserts(fd_ins), .st_ejects(fd_ejs));
    // S16: the second floppy = the IWM's external drive: its own inserter, the same write protect setting, its image slot at DISK_BASE + 2 MB (the machine adds DSK_EXT_BYTE_OFF)
    se_fdd u_fdd2 (.clk(clk), .rst(init_r), .mode(r_flp2[2:0]), .wp_set(r_fdwp[0]), .mount_tgl(r_mount2), .eject_m({1'b0, diskEject[1]}), .m_edge(ce), .peer_recent(rec1), .peer_pend(pend1), .recent_o(rec2), .pend_o(), .insertDisk(ins2),
        .img800k(img2), .mediaSides(sid2), .writeProtect(wp2), .flush_o(fd_flush2), .st_inserts(fd2_ins), .st_ejects(fd2_ejs));
    assign insertDisk   = {ins2[0], ins1[0]};
    assign img800k      = {img2[0], img1[0]};
    assign mediaSides   = {sid2[0], sid1[0]};
    assign writeProtect = {wp2[0], wp1[0]};
    // S14: the floppy's dirty log (the Mac's sector writes, as the base's window-slot log): machine clock in, cpu_clk out. S16: both drives, the drive bit travels with the slab
    wire        dl_empty, dl_ovf, dl_pop, dl_ovf_tgl, dl_drive; wire [7:0] dl_track; wire [15:0] st_commits;
    wire        wl_commit = dsk_commit_g | dsk_commit_xg;                                       // the IWM writes one drive at a time
    wire [21:9] wl_caddr  = dsk_commit_xg ? dsk_caddr_x[21:9] : dsk_caddr[21:9];
    se_wlog u_wlog (.clk(clk_m), .rst(mrst_r), .commit(wl_commit), .drv(dsk_commit_xg), .caddr(wl_caddr), .st_commits(st_commits),
        .rclk(cpu_clk), .rrst(1'b0), .rd(dl_pop), .rempty(dl_empty), .rtrack(dl_track), .rdrive(dl_drive), .rovf(dl_ovf), .ovf_clr_tgl(dl_ovf_tgl));
    (* ASYNC_REG = "TRUE" *) reg [1:0] dl_s = 2'b00;
    always @(posedge sys_clk) dl_s <= {dl_s[0], |diskAct};
    assign drv_led = dl_s[1];

    // ------------------------------------------------------------------------------------------------ picture
    wire [26:0] a_addr; wire [2:0] a_cmd; wire a_en, a_rdy; wire [127:0] a_data;
    reg pw_rst = 1'b1;
    always @(posedge clk_m) pw_rst <= init_r;
    wire        pw_frame_tgl; wire [7:0] pw_latest, pw_seq; wire [15:0] pw_over, pw_bad;
    // S11c debug overlay (probe words in `ov_words`, see se_dbgov.v / PLAN.md S11c); the app's DBG_OV register switches it
    (* ASYNC_REG = "TRUE" *) reg [1:0] ov_s = 2'b11;
    (* ASYNC_REG = "TRUE" *) reg [1:0] ovm_s = 2'b00, ovu_s = 2'b00;
    always @(posedge clk) begin ov_s <= {ov_s[0], r_dbg[0]}; ovm_s <= {ovm_s[0], r_dbg[1]}; ovu_s <= {ovu_s[0], r_dbg[2]}; end
    wire pix_ov, de_ov;
    wire [383:0] ov_words; wire [511:0] ov_hd;
    se_dbgov u_dbgov (.clk(clk_m), .en(ov_s[1]), .four(ovm_s[1]), .words(ovm_s[1] ? ov_hd : {128'd0, ov_words}), .ce(ce_pix), .pix_i(pixel), .de_i(vid_de), .vsync_i(vsync), .pix_o(pix_ov), .de_o(de_ov));
    se_pixw u_pixw (
        .clk(clk_m), .rst(pw_rst), .ce(ce_pix), .pix(pix_ov), .de(de_ov), .vsync(vsync), .quiet(),
        .frame_tgl(pw_frame_tgl), .latest(pw_latest), .seq(pw_seq), .overruns(pw_over), .bad_lines(pw_bad),
        .fb_base(r_fbb), .fb_stride(r_fbs),
        .ui_clk(ui_clk), .ui_rst(ui_rst), .e_addr(a_addr), .e_cmd(a_cmd), .e_en(a_en), .e_rdy(a_rdy), .e_wdf_data(a_data),
        .e_wdf_mask(), .e_wdf_wren());

    // ------------------------------------------------------------------------------------------------ SCSI hard disk (S9) and the shared e_ port
    // se_hdd: machine side on the machine clock (the target's block interface), mailbox to the register block, 512-byte staging sector in the DDR2
    // window through client B of se_eport (client A = the frame writer). Two SCSI targets (S16: ID 6 = unit 0, ID 5 = unit 1).
    wire        mb_req_tgl, mb_req_we; wire [31:0] mb_req_lba;
    wire        hb_valid, hb_we, hb_ready; wire [26:0] hb_addr; wire [127:0] hb_data, hb_rdata;
    wire [15:0] hd_str, hd_stw, hd_post, hd_dne; wire [31:0] hd_stl, hd_latmax, hd_ring; wire hd_busy;
    se_hdd #(.STAGE_W(STAGE_W)) u_hdd (
        .clk(clk_m), .rst(mrst_r),
        .hd_mounted(hd_mounted), .hd_size(hd_size), .hd_lba0(hd_lba0), .hd_lba1(hd_lba1), .hd_rd(hd_rd), .hd_wr(hd_wr), .hd_ack(hd_ack),
        .hd_addr(hd_addr), .hd_dout(hd_dout), .hd_wstrobe(hd_wstrobe), .hd_din0(hd_din0), .hd_din1(hd_din1),
        .mnt_tgl({r_hdt1, r_hdt}), .mnt_present({r_hdp1, r_hdp}), .mnt_size0(r_hds), .mnt_size1(r_hds1),
        .mb_req_tgl(mb_req_tgl), .mb_req_we(mb_req_we), .mb_req_lba(mb_req_lba), .mb_req_unit(mb_req_unit), .mb_done_tgl(r_mbd),
        .dr_tgl(dr_tgl), .dr_lba(dr_lba), .dr_unit(dr_unit), .dr_slot(dr_slot), .dr_run(dr_run), .dr_done_tgl(r_drd),
        .st_rd(hd_str), .st_wr(hd_stw), .st_lba(hd_stl), .busy_o(hd_busy), .st_ring(hd_ring), .st_post(hd_post), .st_done(hd_dne), .st_latmax(hd_latmax),
        .ui_clk(ui_clk), .ui_rst(ui_rst), .b_valid(hb_valid), .b_we(hb_we), .b_addr(hb_addr), .b_data(hb_data), .b_ready(hb_ready), .b_rdata(hb_rdata));
    se_eport u_eport (
        .ui_clk(ui_clk), .ui_rst(ui_rst),
        .a_addr(a_addr), .a_cmd(a_cmd), .a_en(a_en), .a_data(a_data), .a_rdy(a_rdy),
        .b_valid(hb_valid), .b_we(hb_we), .b_addr(hb_addr), .b_data(hb_data), .b_ready(hb_ready), .b_rdata(hb_rdata),
        .e_addr(e_addr), .e_cmd(e_cmd), .e_en(e_en), .e_rdy(e_rdy), .e_wdf_data(e_wdf_data), .e_wdf_mask(e_wdf_mask),
        .e_wdf_wren(e_wdf_wren), .e_rd_valid(e_rd_valid), .rd_data(c_rd_data));

    // ------------------------------------------------------------------------------------------------ keys, mouse (machine clock; their inputs cross inside)
    wire [15:0] kb_events, ms_events, ms_sat;
    se_keys u_keys (.clk(clk_m), .rst(mrst_r), .keys(keys), .shiftlock(r_key[0]), .ps2_key(ps2_key), .st_events(kb_events));
    se_mouse u_mouse (.clk(clk_m), .rst(mrst_r), .mouse_dx(r_mdx), .mouse_dy(r_mdy), .mouse_btn(r_mbtn), .speed(r_mspd), .mouse_tgl(r_mtgl),
                      .ps2_mouse(ps2_mouse), .st_events(ms_events), .st_sat(ms_sat));

    // ------------------------------------------------------------------------------------------------ audio (mono: the SE's one channel on both)
    wire [15:0] au_under, au_over; wire [10:0] au_fmin, au_fmax;
    se_audio u_audio (
        .clk(clk), .m_edge(ce), .audio($signed(m_audio)), .mclk(mclk), .sample_en(audio_sample_en),
        .mute(pause_eff), .clr(init_r), .audio_l(audio_l), .audio_r(audio_r),
        .st_under(au_under), .st_over(au_over), .st_fill(), .st_fmin(au_fmin), .st_fmax(au_fmax), .st_pairs());

    // ------------------------------------------------------------------------------------------------ registers and counters
    // proof of life: the CPU's bus address at the last address strobe (machine clock), taken twice in the base clock and accepted when equal
    reg [25:0] pc_m = 26'd0;
    reg        as_d = 1'b1;
    always @(posedge clk_m) begin as_d <= cpu_as_n; if (as_d & ~cpu_as_n) pc_m <= {cpu_fc, cpu_a}; end
    reg [4:0] ss_s1 = 5'd0, ss_s2 = 5'd0;
    reg [31:0] av_a = 32'd0, av_b = 32'd0, av_c = 32'd0, pc_a = 32'd0, pc_b = 32'd0, pc_c = 32'd0, sv_r = 32'd0;
    always @(posedge clk) begin
        ss_s1 <= r_statsel; ss_s2 <= ss_s1;
        av_a <= (ss_s2 == 5'd8) ? {au_over, au_under} : {5'd0, au_fmax, 5'd0, au_fmin};
        av_b <= av_a; if (av_a == av_b) av_c <= av_b;
        pc_a <= {pc_m[25:23], 6'd0, pc_m[22:0]};
        pc_b <= pc_a; if (pc_a == pc_b) pc_c <= pc_b;
        case (ss_s2)
        5'd0:  sv_r <= st_cycles;
        5'd1:  sv_r <= st_miss;
        5'd2:  sv_r <= st_writes;
        5'd3:  sv_r <= st_pf;
        5'd4:  sv_r <= st_hold_clk;
        5'd5:  sv_r <= st_stalled;
        5'd6:  sv_r <= st_age_max;
        5'd7:  sv_r <= st_viol;
        5'd8:  sv_r <= av_c;
        5'd9:  sv_r <= av_c;
        5'd10: sv_r <= st_edges;
        5'd11: sv_r <= {st_lost[15:0], 2'd0, st_lag_max[17:4]};
        5'd12: sv_r <= {fd_ejs, fd_ins};
        5'd13: sv_r <= {kb_events, ms_events};
        5'd14: sv_r <= pc_c;
        5'd15: sv_r <= {st_blocked[15:0], ms_sat};
        5'd16: sv_r <= st_dn;
        5'd17: sv_r <= {16'd0, st_dx};
        5'd18: sv_r <= st_dsum;
        5'd19: sv_r <= {16'd0, fd_ejs[7:0], fd_ins[7:0]};
        5'd20: sv_r <= {hd_stw, hd_str};            // S9: SCSI disk requests {writes, reads} served
        5'd21: sv_r <= hd_stl;                      // the last sector requested
        5'd22: sv_r <= {16'd0, st_commits};         // S14: floppy sectors the Mac has written (machine clock, wraps at 65536)
        5'd23: sv_r <= {fd2_ejs, fd2_ins};          // S16: drive 2 {ejects, inserts}
        default: sv_r <= 32'd0;
        endcase
    end
    // Freeze: held and every DDR2 access the cache began is done (the frame writer finishes on its own)
    reg [4:0] qcnt = 5'd0;
    reg       paused_b = 1'b0;
    always @(posedge clk) begin
        if (!pause_eff || ce || !mem_quiet) qcnt <= 5'd0;
        else if (qcnt != 5'd31) qcnt <= qcnt + 5'd1;
        paused_b <= pause_eff && (qcnt == 5'd31);
    end
    wire [7:0] status = {3'd0, diskMotor[0], insertDisk[0], paused_b, ~mrst_r, init_r};
    // S11c overlay words (se_dbgov takes them at every frame start; all from the base / machine clock, one clock tree; the ui_clk latencies
    // cross with two-samples-agree). Layout and decoding: PLAN.md S11c.
    reg [31:0] lt_a = 32'd0, lt_b = 32'd0, lt_c = 32'd0;
    always @(posedge clk) begin lt_a <= {ui_lat_max, ui_lat_gt}; lt_b <= lt_a; if (lt_a == lt_b) lt_c <= lt_b; end
    assign ov_words = {
        {st_lost[15:0], 2'd0, st_lag_max[17:4]},                                    // w11
        {pw_over, 8'd0, pw_seq},                                                    // w10
        lt_c,                                                                       // w9  {ui lat max, reads > 40 ui clocks}
        {pc_m[25:23], 6'd0, pc_m[22:0]},                                            // w8  {fc, cpu address at the last AS}
        {status, 8'd0, writeProtect, mediaSides, img800k, insertDisk, diskMotor, diskAct, diskEject, 2'd0}, // w7
        st_da,                                                                      // w6  first disk request {region, offset}
        {st_d0, st_d1},                                                             // w5  first two disk words
        {st_dmiss[15:0], st_miss[15:0]},                                            // w4  disk misses, all misses
        {st_viol[15:0], st_age_max[15:0]},                                          // w3
        {fd_ejs, fd_ins},                                                           // w2
        st_dsum,                                                                    // w1
        st_dn};                                                                     // w0
    // S9c: DBG_OV b1 = the SCSI hard disk words instead (PLAN.md S9c): h0-h3 first error {code,opcode,phase,flags,errors}/LBA/{tlen,sector}/{commands,
    // unsupported,out of range}, h4-h7 the same for the last error + {bus wd, io wd, frontier, last opcode}, h8 {mailbox posts, answers}, h9 {writes, reads}
    // the core served, h10 longest mailbox wait (machine clocks), h11 the last sector requested
    // S17: four rows (the SCSI mode): w0-w7 h0..h7, w8 {mailbox posts, answers}, w9 {writes, reads} served, w10 longest mailbox wait, w11 ring {max, count},
    // w12-w15 the trace of the last four SCSI commands of target 0 (ID 6; DBG_OV b2 = 1: target 1, ID 5), newest first: {opcode, CDB[2], allocation, {sense key, status}}, status FF = not yet
    assign ov_hd = {ovu_s[1] ? scsi_trc[255:128] : scsi_trc[127:0], hd_ring, hd_latmax, {hd_stw, hd_str}, {hd_post, hd_dne}, scsi_dbg};
    (* ASYNC_REG = "TRUE" *) reg [1:0] pd_s = 2'b00;
    always @(posedge sys_clk) pd_s <= {pd_s[0], paused_b};
    assign paused = pd_s[1];

    se_regs #(.FB_BASE_INIT(FB_BASE_INIT)) u_regs (
        .clk(cpu_clk), .we(cw_we), .re(cw_re), .addr(cw_addr), .wdata(cw_wdata), .rdata(cw_rdata), .ack(cw_ack), .irq(cw_irq),
        .build(build), .ddr_cal(ddr_cal), .px_we(px_we), .px_re(px_re), .px_rdata(px_rdata), .ev_vsync(px_ev_vsync), .ev_flip(px_ev_flip),
        .ctrl(r_ctrl), .flp_mode(r_flp), .mount_tgl(r_mount), .flp2_mode(r_flp2), .mount2_tgl(r_mount2), .st2({6'd0, diskMotor[1], insertDisk[1]}), .fd2_stat({fd2_ejs, fd2_ins}), .dl_drive(dl_drive), .key_cfg(r_key), .vmode60(r_v60), .dbg_ov(r_dbg), .fd_wp(r_fdwp), .mouse_speed(r_mspd), .rtc_time(r_time), .ram_cfg(r_ram),
        .dl_empty(dl_empty), .dl_track(dl_track), .dl_ovf(dl_ovf), .dl_pop(dl_pop), .dl_ovf_tgl(dl_ovf_tgl),
        .mouse_dx(r_mdx), .mouse_dy(r_mdy), .mouse_btn(r_mbtn), .mouse_tgl(r_mtgl),
        .fb_base(r_fbb), .fb_stride(r_fbs), .stat_sel(r_statsel),
        .hd_present(r_hdp), .hd_mnt_tgl(r_hdt), .hd_size(r_hds), .hd1_present(r_hdp1), .hd1_mnt_tgl(r_hdt1), .hd1_size(r_hds1), .mb_req_unit(mb_req_unit), .dr_unit(dr_unit), .mb_done_tgl(r_mbd), .dr_done_tgl(r_drd), .dr_tgl(dr_tgl), .dr_lba(dr_lba), .dr_slot(dr_slot), .dr_run(dr_run),
        .mb_req_tgl(mb_req_tgl), .mb_req_we(mb_req_we), .mb_req_lba(mb_req_lba), .hd_stat({hd_stw, hd_str}), .hd_ring(hd_ring),
        .status(status), .frame_tgl(pw_frame_tgl), .latest(pw_latest), .seq(pw_seq), .overruns(pw_over), .bad_lines(pw_bad), .stat_val(sv_r),
        .mon({fd_ejs, fd_ins, st_dsum, 16'd0, st_dx, st_dn}),
        .pram_live(pram_live), .pram_cnt(pram_cnt), .pram_st(r_pram), .pram_ld_tgl(r_pld));

    // ------------------------------------------------------------------------------------------------ the idle raster the host's scaler / A/V port locks to (S19: se_raster.v, from VMODE)
    se_raster u_raster (.sys_clk(sys_clk), .v60(r_v60), .pix_color(pix_color), .pix_x(pix_x), .pix_y(pix_y), .av_hs(av_hs), .av_vs(av_vs));
endmodule
