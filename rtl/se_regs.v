// S8: the Mac SE core's register block at the application's core window (cw_*, cpu_clk). Shape and conventions of the Atari ST's st_regs.v
// (itself cores/amiga1200/rtl/amiga_regs.v's): byte registers, a 32-bit word chosen by off[11:2] and registered, the byte by off[1:0] one
// clock later, ack two clocks after the request, two-samples-agree for multi-bit values from other clocks, a commit toggle for the machine
// configuration, page 6 forwarded to the host's pixel layer. Written for this project.
//
// Page 0 (cw_addr[16] = 0, cw_addr[15:12] = 0); A = the Amiga/ST block has the same register at the same address:
//   000-003 ID "MCSE" (S10: the descriptor's ID, check_core_id.py PAIRS)   004 CAPS 0xC0 A   005 CAPS2 0x02 A   006 CORE_VER 0x01 A
//   008-00B BUILD (USR_ACCESS) A   00C FEATURES 0x33: b0 floppy, b1 audio KPIs (STAT_SEL 8, 9), b4 frame writer registers, b5 the hard disk size register is in
//                                  512-byte SECTORS (S9; the base's sector-media engine reads this bit)
//   010 IRQ_EN A   014 IRQ_CAUSE (write 1 clears) A: b0 a frame is complete, b6 output frame start (host), b7 page flip done (host)
//   020-027 DDR_CAL A
//   0A0 CTRL     b0 HOLD (machine in reset, cache flushed; 1 after power-up: put the ROM (and a disk) into the DDR2 window, then write 0) A
//   0A4 FLOPPY   b1:0 mode (0 none, 1 = 409,600 byte image, 2 = 819,200 byte image); every write is a mount event (eject, flush, insert)
//        S14: b2 = the image may be written (the file is writable); with it 0 the Mac sees a write-protected disk (writeProtect 11)
//   0C8 VMODE (RW) b0 = 1: the idle raster the host's scaler / A/V port locks to is 60 Hz (501 x 263 dots), 0 = 50 Hz (504 x 312); reset 1 (S19)
//   0A7 FLOPPY_WP (RW) b0 = 1: the disk is write protected whatever the file says (the "Floppy write protect" setting; live, no mount event)
//   0A5 KEY_CFG  b0 Caps Lock: every change of the bit is one Caps Lock tap (se_keys `shiftlock`)
//   0A6 DBG_OV b0 debug overlay on the picture (S11c; default 0 since S12a; the app setting "Debug overlay" writes it), b1 = the SCSI hard disk words (S9c)
//   S15: 0C0-0C3 TIME (RW, 32 bit little endian): unix seconds of the C64U's clock (local time as if UTC), written by the application while the core is held; the
//        Mac's RTC loads it ONCE (rtc.v, first release after power-up); 0 = no time (1/1/1970 as before)   0C4 RAM_CFG (RW) b0 = 1: 4 MB, 0: 1 MB; read by the machine
//        only while it is in reset (HOLD / reset request), so it takes effect at the next reset. Gateware default 0 (1 MB, as before); the app writes its setting at every start.
//   S17 PRAM: 200..213 (R) the live PRAM bytes of the Mac's RTC (two-sample agreement), (W) the staging bytes; 220 (W b0 = 1) loads the staging bytes into the RTC (also while the machine is
//        held); 224 (R) PRAM_CNT = count of the Mac's PRAM data writes (wraps at 256): the application saves the PRAM when it changes
//   0A8 STATUS (R) b0 hold, b1 running (machine out of reset), b2 paused (Freeze: held and every DDR2 access it began is done),
//                  b3 disk inserted (drive 0), b4 drive motor (drive 0)
//   0AA-0AB FRAMES (R) A   0AC FB_LATEST (R) b7 valid, b1:0 buffer A   0AF FRAME_SEQ (R) A   0B0-0B1 FB_OVERRUNS (R) A   0B2-0B3 BAD_LINES (R)
//   0B8 STAT_SEL (RW) A   0BC-0BF STAT_VAL (R, 32 bit) A:
//       16 disk-region word reads by the machine since the last mount / hold (se_mem), 17 XOR of those 16-bit words, 18 their sum, 19 {inserts[7:0], ejects[7:0]}
//       0 accesses, 1 misses, 2 writes, 3 prefetches, 4 stall clocks, 5 stalled accesses, 6 longest wait, 7 st_viol (must stay 0),
//       8 audio {over[15:0], under[15:0]}, 9 audio fill {5'd0, max[10:0], 5'd0, min[10:0]}, 10 machine edges granted (wraps after 137 s),
//       11 {lost ticks[15:0], deepest debt[15:0]}, 12 floppy {ejects[15:0], inserts[15:0]},
//       13 {key events[15:0], mouse events[15:0]}, 14 proof of life: {fc[2:0], 6 zero bits, CPU bus address[23:1] at the last address strobe},
//       15 {blocked[15:0], mouse saturations[15:0]}
//   0E0-0E3 DISK_N (R) words the machine read from the disk region since the last mount/hold   0E4-0E7 DISK_X (R) XOR of those words (b15:0)
//   0E8-0EB DISK_SUM (R) their sum   0EC-0EF FD_STAT (R) {ejects[15:0], inserts[15:0]} of the drive (se_fdd)
//   0D0-0D3 FB_BASE (W/R, 32 bit byte address of buffer 0; default 0x01C00000)   0D4-0D7 FB_STRIDE (default 0x00080000)
//   S9 SCSI hard disk (target ID 6), the base's sector mailbox (coreapp/src/sectors.cc; amiga_regs.v 180/1A0 layout):
//   180 HD_MOUNT (RW) b0 present; EVERY write is a mount event (the machine sees img_mounted + size)   184-187 HD_SIZE (W, R) 32 bit, 512-byte sectors, write BEFORE 180
//   S16: second hard disk (SCSI ID 5 = unit 1): 188 HD1_MOUNT (RW) b0 present, every write = mount event   18C-18F HD1_SIZE (W, R): the same pair as 180 / 184 (the base's
//   sector-media engine addresses unit u at 180 + 8 u). The mailbox request carries the unit in MBOX_STATUS b2, a drain batch in DR_STATUS b1.
//   S16: second floppy drive (the IWM's external drive; its image slot is window offset 0x600000 = DISK_BASE + 2 MB): 0F0 FLOPPY2 (RW) the same bits as 0A4 (every write = mount event of
//   drive 2), 0F1 STATUS2 (R) b0 disk inserted, b1 drive motor (drive 2), 0F4-0F7 FD2_STAT (R) {ejects[15:0], inserts[15:0]} of drive 2. The write protect setting 0A7 serves both drives.
//   Dirty log 1F2 DLOG_DRIVE = 0 / 1 (the drive the head slab belongs to).
//   1A0 MBOX_STATUS (R) b0 pending, b1 write, b2 unit (S16), b7:4 tag (counts the requests)   1A4-1A7 MBOX_LBA (R) the sector (little endian)
//   1A8 MBOX_DONE (W) the answer: write {tag, 4'b0} of the status the request was read with; an answer with another tag, or none pending, is ignored.
//   Protocol: read = the app reads the sector from the file and ddr_writes it to the staging sector (window offset 0xA00000, 512 bytes), then DONE; write =
//   the core has put the sector into the staging sector, the app ddr_reads it, writes the file, then DONE. 1D4-1D7 HD_STAT (R) {writes[15:0], reads[15:0]}.
//   S9e: the write-behind ring is drained in batches, not through the mailbox: 1B0 DR_STATUS (R) b0 pending, b1 unit (S16), b7:4 tag   1B4-1B7 DR_LBA (R) first LBA of the run
//   1B8 DR_SLOT (R) first ring slot   1B9 DR_RUN (R) sectors in the run (1..64, consecutive LBAs, consecutive slots)   1BC DR_DONE (W) {tag, 4'b0}: the run is in the file.
//   The application ddr_reads DR_RUN x 512 bytes from window offset 0xA80000 + slot x 512 and writes the file once.
//   S9d: 1D8-1DB HD_RING (R) {max[31:16], count[15:0]}: sectors in the write-behind ring not yet in the application's file (0 = everything is in the file), max since power-up.
//   1C0 MOUSE_DX (W) A   1C1 MOUSE_DY (W: sends the pair) A   1C2 MOUSE_BTN (RW b2:0) A   1C4 MOUSE_SPEED (RW b2:0) S14: the host counts are multiplied by 1..4 (default 3)
//   S14 floppy dirty log (the base's window-slot log, coreapp/src/winslot.cc; the slab = 5120 bytes = 10 sectors of the image): 1F0 DLOG_STATUS (R b0 not empty, b1 overflow;
//   W b1 clears the overflow) 1F1 DLOG_TRACK (R head slab, valid while b0) 1F2 DLOG_DRIVE (R 0 / 1, S16) 1F3 DLOG_POP (W any: drop the head; wait ~10 us before reading again)
// Page 6 (0x6000-0x6FFF): forwarded to the host's pixel layer (PX_*) A. Everything else reads 0 and is acknowledged.
`timescale 1ns / 1ps
module se_regs #(
    parameter [31:0] FB_BASE_INIT   = 32'h01C00000,
    parameter [31:0] FB_STRIDE_INIT = 32'h00080000
) (
    input  wire        clk,                          // cpu_clk
    input  wire        we,
    input  wire        re,
    input  wire [16:0] addr,
    input  wire [7:0]  wdata,
    output wire [7:0]  rdata,
    output wire        ack,
    output wire        irq,
    input  wire [31:0] build,
    input  wire [63:0] ddr_cal,
    output wire        px_we,
    output wire        px_re,
    input  wire [7:0]  px_rdata,
    input  wire        ev_vsync,
    input  wire        ev_flip,
    output reg  [7:0]  ctrl = 8'h01,
    output reg  [7:0]  flp_mode = 8'h00,
    output reg         mount_tgl = 1'b0,
    output reg  [7:0]  flp2_mode = 8'h00,            // S16: drive 2
    output reg         mount2_tgl = 1'b0,
    input  wire [7:0]  st2,                          // S16: drive 2 status {.., motor, inserted} (machine / base clock, two-sample agreement)
    input  wire [31:0] fd2_stat,
    input  wire        dl_drive,                     // S16: the drive of the dirty log's head slab
    output reg  [7:0]  key_cfg = 8'h00,
    output reg         vmode60 = 1'b1,              // S19: 0C8 b0 = 60 Hz idle raster (NTSC / PAL-60 of the app's Video system), reset 1 = NTSC; its own register, no setting binds it
    output reg  [7:0]  fd_wp = 8'h00,                // S14: b0 floppy write protect (the setting)
    output reg  [2:0]  mouse_speed = 3'd3,          // S14: host counts x 1..4
    output reg  [31:0] rtc_time = 32'd0,             // S15: unix seconds for the Mac's RTC (quasi static; the machine takes it once)
    output reg  [7:0]  ram_cfg = 8'd0,               // S15: b0 = 4 MB (taken while the machine is in reset)
    input  wire        dl_empty,                    // S14: floppy dirty log (se_wlog, read side on this clock)
    input  wire [7:0]  dl_track,
    input  wire        dl_ovf,
    output reg         dl_pop = 1'b0,
    output reg         dl_ovf_tgl = 1'b0,
    output reg  [7:0]  dbg_ov = 8'h00,              // S11c: b0 = the debug overlay on the picture (S12a: default OFF; the app can set it)
    output reg  [7:0]  mouse_dx = 8'd0,
    output reg  [7:0]  mouse_dy = 8'd0,
    output reg  [2:0]  mouse_btn = 3'd0,
    output reg         mouse_tgl = 1'b0,
    output reg  [31:0] fb_base = FB_BASE_INIT,
    output reg  [31:0] fb_stride = FB_STRIDE_INIT,
    output reg  [4:0]  stat_sel = 5'd0,
    output reg         hd_present = 1'b0,            // S9: the hard disk mount registers (quasi static; the toggle is the event)
    output reg         hd_mnt_tgl = 1'b0,
    output reg  [31:0] hd_size = 32'd0,
    output reg         hd1_present = 1'b0,           // S16: unit 1 (SCSI ID 5)
    output reg         hd1_mnt_tgl = 1'b0,
    output reg  [31:0] hd1_size = 32'd0,
    output reg         mb_done_tgl = 1'b0,
    input  wire        mb_req_unit,
    input  wire        dr_unit,
    input  wire        mb_req_tgl,                   // S9: from se_hdd (machine clock): a request was posted
    input  wire        mb_req_we,
    input  wire [31:0] mb_req_lba,
    output reg         dr_done_tgl = 1'b0,           // S9e: the drain batch (se_hdd announces it, the application answers DR_DONE)
    input  wire        dr_tgl,
    input  wire [31:0] dr_lba,
    input  wire [7:0]  dr_slot,
    input  wire [7:0]  dr_run,
    input  wire [31:0] hd_stat,
    input  wire [31:0] hd_ring,                   // S9d: {max[31:16], count[15:0]} of the write-behind ring (machine clock; two-sample agreement)
    // from the core (other clocks; synchronised here)
    input  wire [7:0]  status,
    input  wire        frame_tgl,
    input  wire [7:0]  latest,
    input  wire [7:0]  seq,
    input  wire [15:0] overruns,
    input  wire [15:0] bad_lines,
    input  wire [31:0] stat_val,
    input  wire [127:0] mon,                         // S11a: drive monitor {fd inserts/ejects, disk-region sum, XOR, word count}, read at 0E0..0EF
    // S17: the Mac's PRAM (20 bytes of the RTC): live bytes + write counter from the machine clock (two-sample agreement), the application's staging bytes and load toggle
    input  wire [159:0] pram_live,
    input  wire [7:0]   pram_cnt,
    output reg  [159:0] pram_st = 160'd0,
    output reg          pram_ld_tgl = 1'b0
);
    wire win  = addr[16];
    wire [3:0]  page = addr[15:12];
    wire [11:0] off  = addr[11:0];
    wire p0 = ~win & (page == 4'd0);
    assign px_we = we & ~win & (page == 4'd6);
    assign px_re = re & ~win & (page == 4'd6);

    (* ASYNC_REG = "TRUE" *) reg [2:0] fd_s = 3'b000;
    always @(posedge clk) fd_s <= {fd_s[1:0], frame_tgl};
    wire fd_ev = fd_s[2] ^ fd_s[1];
    // multi-bit values: accepted when two samples in a row agree
    reg [7:0]  st_a = 8'd0, st_b = 8'd0, st_q = 8'd0, la_a = 8'd0, la_b = 8'd0, la_q = 8'd0, sq_a = 8'd0, sq_b = 8'd0, sq_q = 8'd0;
    reg [15:0] ov_a = 16'd0, ov_b = 16'd0, ov_q = 16'd0, bl_a = 16'd0, bl_b = 16'd0, bl_q = 16'd0;
    reg [31:0] sv_a = 32'd0, sv_b = 32'd0, sv_q = 32'd0;
    reg [127:0] mn_a = 128'd0, mn_b = 128'd0, mn_q = 128'd0;
    always @(posedge clk) begin
        mn_a <= mon; mn_b <= mn_a; if (mn_a == mn_b) mn_q <= mn_b;
        st_a <= status;      st_b <= st_a;  if (st_a == st_b) st_q <= st_b;
        la_a <= latest;      la_b <= la_a;  if (la_a == la_b) la_q <= la_b;
        sq_a <= seq;         sq_b <= sq_a;  if (sq_a == sq_b) sq_q <= sq_b;
        ov_a <= overruns;    ov_b <= ov_a;  if (ov_a == ov_b) ov_q <= ov_b;
        bl_a <= bad_lines;   bl_b <= bl_a;  if (bl_a == bl_b) bl_q <= bl_b;
        sv_a <= stat_val;    sv_b <= sv_a;  if (sv_a == sv_b) sv_q <= sv_b;
    end

    // S9 mailbox: a request is pending from its post until the application writes MBOX_DONE with its tag
    (* ASYNC_REG = "TRUE" *) reg [2:0] mq_s = 3'b000;
    always @(posedge clk) mq_s <= {mq_s[1:0], mb_req_tgl};
    wire mb_ev = mq_s[2] ^ mq_s[1];
    reg        mb_pend = 1'b0, mb_we_q = 1'b0, mb_unit_q = 1'b0;
    reg [3:0]  mb_tag = 4'd0;
    reg [31:0] mb_lba_q = 32'd0, hs_a = 32'd0, hs_b = 32'd0, hs_q = 32'd0;
    // S9e drain batch: pending from its announcement until DR_DONE with its tag
    (* ASYNC_REG = "TRUE" *) reg [2:0] dq_s = 3'b000;
    always @(posedge clk) dq_s <= {dq_s[1:0], dr_tgl};
    wire dr_ev = dq_s[2] ^ dq_s[1];
    reg        dr_pend = 1'b0, dr_unit_q = 1'b0;
    reg [3:0]  dr_tag = 4'd0;
    reg [31:0] dr_lba_q = 32'd0;
    reg [7:0]  dr_slot_q = 8'd0, dr_run_q = 8'd0;
    always @(posedge clk) begin hs_a <= hd_stat; hs_b <= hs_a; if (hs_a == hs_b) hs_q <= hs_b; end
    reg [31:0] hr_a = 32'd0, hr_b = 32'd0, hr_q = 32'd0;
    always @(posedge clk) begin hr_a <= hd_ring; hr_b <= hr_a; if (hr_a == hr_b) hr_q <= hr_b; end
    reg [7:0]  s2_a = 8'd0, s2_b = 8'd0, s2_q = 8'd0;                    // S16: drive 2 status / counters
    reg [31:0] f2_a = 32'd0, f2_b = 32'd0, f2_q = 32'd0;
    always @(posedge clk) begin
        s2_a <= st2; s2_b <= s2_a; if (s2_a == s2_b) s2_q <= s2_b;
        f2_a <= fd2_stat; f2_b <= f2_a; if (f2_a == f2_b) f2_q <= f2_b;
    end

    reg [159:0] pr_a = 160'd0, pr_b = 160'd0, pr_q = 160'd0;             // S17
    reg [7:0]   pc_a = 8'd0, pc_b = 8'd0, pc_q = 8'd0;
    always @(posedge clk) begin
        pr_a <= pram_live; pr_b <= pr_a; if (pr_a == pr_b) pr_q <= pr_b;
        pc_a <= pram_cnt;  pc_b <= pc_a; if (pc_a == pc_b) pc_q <= pc_b;
    end
    wire [31:0] id = 32'h4553434D;                                  // "MCSE", byte 0 first (tools/check_core_id.py reads this line against macse.cc)
    reg [15:0] frames = 16'd0;
    reg mb_wr_seen = 1'b0, dr_wr_seen = 1'b0;                     // S19: toggles on every write of MBOX_DONE / DR_DONE (unused: the tools/rtl_check.py proof of 'write' needs an unconditional assignment)
    reg [7:0]  irq_en = 8'd0, cause = 8'd0;
    reg [7:0]  q = 8'd0;
    reg [31:0] wq = 32'd0;
    reg [1:0]  wsel = 2'd0;
    reg        q_p6 = 1'b0, ack_r = 1'b0, ack1 = 1'b0;
    assign irq = |(irq_en & cause);
    assign rdata = q_p6 ? px_rdata : q;
    assign ack = ack_r;

    always @(posedge clk) begin
        dl_pop <= 1'b0;
        cause <= cause | {ev_flip, ev_vsync, 5'b00000, fd_ev};
        if (fd_ev) frames <= frames + 16'd1;
        if (dr_ev) begin dr_pend <= 1'b1; dr_lba_q <= dr_lba; dr_unit_q <= dr_unit; dr_slot_q <= dr_slot; dr_run_q <= dr_run; dr_tag <= dr_tag + 4'd1; end
        if (mb_ev) begin mb_pend <= 1'b1; mb_we_q <= mb_req_we; mb_unit_q <= mb_req_unit; mb_lba_q <= mb_req_lba; mb_tag <= mb_tag + 4'd1; end
        if (we && p0 && off >= 12'h200 && off < 12'h214) pram_st[8*off[4:0] +: 8] <= wdata;     // S17: 200..213 PRAM staging bytes
        if (we && p0) begin
            case (off)
            12'h220: if (wdata[0]) pram_ld_tgl <= ~pram_ld_tgl;                                            // S17: load the staging bytes into the RTC
            12'h010: irq_en <= wdata;
            12'h014: cause <= (cause & ~wdata) | {ev_flip, ev_vsync, 5'b00000, fd_ev};
            12'h0A0: ctrl <= wdata;
            12'h0A4: begin flp_mode <= wdata; mount_tgl <= ~mount_tgl; end
            12'h0F0: begin flp2_mode <= wdata; mount2_tgl <= ~mount2_tgl; end
            12'h0A5: key_cfg <= wdata;
            12'h0C8: vmode60 <= wdata[0];
            12'h0A6: dbg_ov <= wdata;
            12'h0A7: fd_wp <= wdata;
            12'h0C0: rtc_time[7:0] <= wdata;   12'h0C1: rtc_time[15:8] <= wdata;
            12'h0C2: rtc_time[23:16] <= wdata; 12'h0C3: rtc_time[31:24] <= wdata;
            12'h0C4: ram_cfg <= wdata;
            12'h0B8: stat_sel <= wdata[4:0];
            12'h0D0: fb_base[7:0] <= wdata;    12'h0D1: fb_base[15:8] <= wdata;
            12'h0D2: fb_base[23:16] <= wdata;  12'h0D3: fb_base[31:24] <= wdata;
            12'h0D4: fb_stride[7:0] <= wdata;  12'h0D5: fb_stride[15:8] <= wdata;
            12'h0D6: fb_stride[23:16] <= wdata; 12'h0D7: fb_stride[31:24] <= wdata;
            12'h180: begin hd_present <= wdata[0]; hd_mnt_tgl <= ~hd_mnt_tgl; end
            12'h188: begin hd1_present <= wdata[0]; hd1_mnt_tgl <= ~hd1_mnt_tgl; end
            12'h18C: hd1_size[7:0] <= wdata;   12'h18D: hd1_size[15:8] <= wdata;
            12'h18E: hd1_size[23:16] <= wdata; 12'h18F: hd1_size[31:24] <= wdata;
            12'h184: hd_size[7:0] <= wdata;    12'h185: hd_size[15:8] <= wdata;
            12'h186: hd_size[23:16] <= wdata;  12'h187: hd_size[31:24] <= wdata;
            12'h1A8: begin mb_wr_seen <= ~mb_wr_seen; if (wdata[7:4] == mb_tag && mb_pend && !mb_ev) begin mb_pend <= 1'b0; mb_done_tgl <= ~mb_done_tgl; end end   // S19: the write is seen (tools/rtl_check.py) whatever the tag says
            12'h1BC: begin dr_wr_seen <= ~dr_wr_seen; if (wdata[7:4] == dr_tag && dr_pend && !dr_ev) begin dr_pend <= 1'b0; dr_done_tgl <= ~dr_done_tgl; end end
            12'h1C0: mouse_dx <= wdata;
            12'h1C1: begin mouse_dy <= wdata; mouse_tgl <= ~mouse_tgl; end
            12'h1C2: mouse_btn <= wdata[2:0];
            12'h1C4: mouse_speed <= (wdata[2:0] == 3'd0) ? 3'd1 : wdata[2:0];
            12'h1F0: if (wdata[1]) dl_ovf_tgl <= ~dl_ovf_tgl;
            12'h1F3: dl_pop <= 1'b1;
            default: ;
            endcase
        end
        if (re) begin
            q_p6 <= (~win && page == 4'd6);
            wsel <= off[1:0];
            wq <= 32'h0;
            if (p0) begin
                case (off[11:2])
                10'h000: wq <= id;
                10'h001: wq <= {8'h00, 8'h01, 8'h02, 8'hC0};
                10'h002: wq <= build;
                10'h003: wq <= 32'h00000033;
                10'h004: wq <= {24'd0, irq_en};
                10'h005: wq <= {24'd0, cause};
                10'h008: wq <= ddr_cal[31:0];
                10'h009: wq <= ddr_cal[63:32];
                10'h028: wq <= {24'd0, ctrl};
                10'h029: wq <= {fd_wp, dbg_ov, key_cfg, flp_mode};
                10'h02A: wq <= {frames[15:8], frames[7:0], 8'h00, st_q};
                10'h02B: wq <= {sq_q, 16'd0, la_q};
                10'h02C: wq <= {bl_q, ov_q};
                10'h02E: wq <= {27'd0, stat_sel};
                10'h02F: wq <= sv_q;
                10'h038: wq <= mn_q[31:0];
                10'h039: wq <= mn_q[63:32];
                10'h03A: wq <= mn_q[95:64];
                10'h03B: wq <= mn_q[127:96];
                10'h030: wq <= rtc_time;
                10'h031: wq <= {24'd0, ram_cfg};
                10'h032: wq <= {31'd0, vmode60};
                10'h034: wq <= fb_base;
                10'h035: wq <= fb_stride;
                10'h060: wq <= {31'd0, hd_present};
                10'h061: wq <= hd_size;
                10'h062: wq <= {31'd0, hd1_present};
                10'h063: wq <= hd1_size;
                10'h03C: wq <= {16'd0, s2_q, flp2_mode};
                10'h03D: wq <= f2_q;
                10'h068: wq <= {24'd0, mb_tag, 1'b0, mb_unit_q, mb_we_q, mb_pend};
                10'h069: wq <= mb_lba_q;
                10'h06C: wq <= {24'd0, dr_tag, 2'b00, dr_unit_q, dr_pend};
                10'h06D: wq <= dr_lba_q;
                10'h06E: wq <= {16'd0, dr_run_q, dr_slot_q};
                10'h075: wq <= hs_q;
                10'h076: wq <= hr_q;
                10'h070: wq <= {8'd0, 5'd0, mouse_btn, 16'd0};
                10'h071: wq <= {29'd0, mouse_speed};
                10'h080: wq <= pr_q[31:0];                         // S17: the live PRAM bytes 0..19 at 200..213
                10'h081: wq <= pr_q[63:32];
                10'h082: wq <= pr_q[95:64];
                10'h083: wq <= pr_q[127:96];
                10'h084: wq <= pr_q[159:128];
                10'h089: wq <= {24'd0, pc_q};                      // S17: 224 PRAM_CNT: the Mac's PRAM data writes (wraps)
                10'h07C: wq <= {7'd0, dl_drive, dl_track, 6'd0, dl_ovf, ~dl_empty};
                default: ;
                endcase
            end
        end
        q <= wq[8*wsel +: 8];
        ack1 <= re | we;
        ack_r <= ack1;
    end
endmodule
