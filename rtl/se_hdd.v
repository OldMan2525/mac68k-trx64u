// S9: SCSI hard disk sector server of the Mac SE core. Written for this project; role of cores/amiga1200/rtl/amiga_sdc.v's HDF half (the TRX
// platform's "sector mailbox" media kind, coreapp/src/sectors.cc), adapted to MacPlus_MiSTer's NCR5380 + scsi.v block interface.
//
// Machine side (clk = the gated machine clock clk_m; MiSTer hps_io conventions as scsi.v expects them, one target, SCSI ID 6):
//   hd_mounted/hd_size  one clk pulse + the size in 512-byte sectors (0 = medium gone) when the application announces a mount
//   hd_rd / hd_wr, hd_lba  the target wants sector `hd_lba` read from / written to the image; the request stays up until hd_ack
//   hd_ack              high for the whole transfer (the target qualifies hd_wstrobe with it)
//   read : 256 strobes hd_wstrobe with hd_addr = word 0..255 and hd_dout = the 16-bit word (disk byte 2k in [7:0]), then hd_ack falls
//   write: hd_addr = word 0..255 is put out, hd_din (scsi.v's buffer, one clock read) is the word; hd_ack falls when the sector is in the file
// Application side: a sector mailbox in se_regs (MBOX_STATUS 1A0, MBOX_LBA 1A4, MBOX_DONE 1A8) and a 512-byte staging sector in the DDR2 window
// (STAGE_W, word address). Read: post {read, lba} -> the app reads the file and writes the staging sector -> DONE -> this module reads the 32
// bursts of 16 bytes over the e_ port (client B of se_eport) and strobes them into scsi.v. Write: collect the 256 words into the staging sector
// (32 bursts), post {write, lba} -> the app copies the sector to the file -> DONE -> hd_ack falls.
// Byte order in DDR2: file byte i = bits [8i+:8] of the 128-bit line, word k of a burst = {byte 2k+1, byte 2k} (as the application's ddr_write).
// A machine reset (rst) drops the transfer and throws away what the e_ port still owes (drain, as amiga_sdc); a mailbox request that was posted
// before is answered by the app anyway (its DONE carries the tag of the request, se_regs ignores a stale one).
// S16 TWO TARGETS (SCSI ID 6 = unit 0, ID 5 = unit 1): the 5380's bus carries one command at a time, so ONE FSM serves both. The ports are per unit where the target's
// interface is (hd_rd/hd_wr/hd_ack/hd_mounted [1:0], hd_lba0/1, hd_din0/1; the buffer address / data / strobe are shared, scsi.v qualifies the strobe with its own hd_ack);
// S_IDLE picks the unit that asks (unit 0 first) and keeps it in `tgt` for the transfer. The ring entry's key is {tgt, lba[30:0]} (a sector of disk 2 never answers a read
// of disk 1), a drain run only joins entries of one unit, the mailbox post and the drain batch carry the unit (se_regs: MBOX_STATUS b2, DR_STATUS b1). Mount events are
// per unit (two register pairs); the size output is shared and valid with the pulse. A mount event of either unit empties the ring (the application drains it first).
// S9d WRITE-BEHIND RING: a WRITE no longer waits for the application. The sector the target hands over is stored in a ring of 256 sectors in the DDR2
// window (RING_W, 128 KB) and acknowledged at once; a second FSM (D) drains the ring in order: copy the oldest slot to the staging sector (32 bursts),
// post {write, lba} through the mailbox, wait for DONE, free the slot. The app is unchanged (it still reads the staging sector). A READ first looks the LBA
// up in the ring (newest entry wins, scanned back from the newest, a few clocks per entry) and streams a hit from its slot; a miss posts a read through
// the mailbox as before (it waits for a drain request in progress: the mailbox and the staging sector have ONE owner, mb_own). Ring full: the write
// waits as before (target hold-off). The ring survives machine resets (it is not part of the Mac); st_ring = {max, count} for the app / overlay.
// Two locks: xl = the cq/rq FIFO pair (F transfers), mb_own = mailbox + staging sector (F read miss).
// S9e: D no longer copies slots to the staging sector and no longer uses the mailbox. It finds the longest run of consecutive LBAs in the ring from the oldest slot
// (up to RUN_MAX sectors, not across the end of the ring) and announces {slot, count, first LBA} through its own register set (se_regs DR_*, toggle + tag, like the
// mailbox); the application reads the slots straight from the ring window, writes the file ONCE (count x 512 bytes) and answers DR_DONE; then the slots are freed. A
// read miss therefore never waits behind a drain request, and the file sees one write per run instead of one per sector.
// Clocks: everything up to the FIFOs is clk (gated, stops while the machine stalls: no handshake needs a machine cycle to be "seen" because every
// level is held until the other side answers); the FIFOs and the e_ client are ui_clk.
`timescale 1ns / 1ps
module se_hdd #(
    parameter [26:0] STAGE_W = 27'h0D00000,         // word address of the staging sector: window 0x01000000 + 0xA00000 bytes (word = byte / 2)
    parameter [26:0] RING_W  = 27'h0D40000,         // S9d: the write-behind ring, 256 x 512 bytes = word 0x0D40000 (window 0xA80000); a multiple of 64K words
    parameter [7:0]  RUN_MAX = 8'd64                // S9e: the most sectors one drain batch holds (the application's buffer: 32 KB)
) (
    input  wire         clk,                        // machine clock (clk_m)
    input  wire         rst,                        // machine reset
    // machine side
    output reg  [1:0]   hd_mounted = 2'b00,
    output reg  [31:0]  hd_size = 32'd0,
    input  wire [31:0]  hd_lba0,
    input  wire [31:0]  hd_lba1,
    input  wire [1:0]   hd_rd,
    input  wire [1:0]   hd_wr,
    output reg  [1:0]   hd_ack = 2'b00,
    output reg  [7:0]   hd_addr = 8'd0,
    output reg  [15:0]  hd_dout = 16'd0,
    output reg          hd_wstrobe = 1'b0,
    input  wire [15:0]  hd_din0,
    input  wire [15:0]  hd_din1,
    // the application's mount registers (se_regs, cpu_clk, quasi static; the size is written before the toggle)
    input  wire [1:0]   mnt_tgl,
    input  wire [1:0]   mnt_present,
    input  wire [31:0]  mnt_size0,
    input  wire [31:0]  mnt_size1,
    // the mailbox (towards se_regs: toggle crosses to cpu_clk there; away from it: the application's answer toggle)
    output reg          mb_req_tgl = 1'b0,
    output reg          mb_req_we = 1'b0,
    output reg  [31:0]  mb_req_lba = 32'd0,
    output reg          mb_req_unit = 1'b0,
    input  wire         mb_done_tgl,
    // S9e: the drain batch (towards se_regs: toggle; the values are held until the answer toggle comes back)
    output reg          dr_tgl = 1'b0,
    output reg  [31:0]  dr_lba = 32'd0,
    output reg          dr_unit = 1'b0,
    output reg  [7:0]   dr_slot = 8'd0,
    output reg  [7:0]   dr_run = 8'd0,
    input  wire         dr_done_tgl,
    // counters (machine clock, read by the register block through two-sample agreement)
    output reg  [15:0]  st_rd = 16'd0,
    output reg  [15:0]  st_wr = 16'd0,
    output reg  [31:0]  st_lba = 32'd0,             // the last requested sector
    output wire         busy_o,
    output wire [31:0]  st_ring,                    // S9d: {count[15:0] pending sectors in the ring, max[15:0] since power-up} in the low half / high half: [15:0] count, [31:16] max
    output reg  [15:0]  st_post = 16'd0,            // S9c diagnostics: mailbox requests posted / answered, longest wait for an answer (machine clocks)
    output reg  [15:0]  st_done = 16'd0,
    output reg  [31:0]  st_latmax = 32'd0,
    // ui_clk: client B of se_eport
    input  wire         ui_clk,
    input  wire         ui_rst,
    output wire         b_valid,
    output wire         b_we,
    output wire [26:0]  b_addr,
    output wire [127:0] b_data,
    input  wire         b_ready,
    input  wire [127:0] b_rdata
);
    // ---- clk -> ui: commands {we, addr, data}; ui -> clk: read data
    reg          cq_wr = 1'b0;
    reg  [155:0] cq_wdata = 156'd0;
    wire         cq_full, cq_empty;
    wire [155:0] cq_rdata;
    reg          cq_rd = 1'b0;
    se_afifo_rr #(.W(156), .AW(2)) cq (.wclk(clk), .wrst(rst), .wr(cq_wr), .wdata(cq_wdata), .full(cq_full),
        .rclk(ui_clk), .rrst(ui_rst), .rd(cq_rd), .rdata(cq_rdata), .empty(cq_empty));
    reg          rq_rd = 1'b0;
    wire         rq_full, rq_empty;
    wire [127:0] rq_rdata;
    reg          rq_wr = 1'b0;
    reg  [127:0] rq_wdata = 128'd0;
    se_afifo_rr #(.W(128), .AW(2)) rq (.wclk(ui_clk), .wrst(ui_rst), .wr(rq_wr), .wdata(rq_wdata), .full(rq_full),
        .rclk(clk), .rrst(rst), .rd(rq_rd), .rdata(rq_rdata), .empty(rq_empty));

    // ui side: pop a command, run it through the e_ client, push the read data
    reg  [1:0]   us = 2'd0;
    reg          u_we = 1'b0;
    reg  [26:0]  u_addr = 27'd0;
    reg  [127:0] u_data = 128'd0;
    assign b_valid = (us == 2'd1);
    assign b_we = u_we;
    assign b_addr = u_addr;
    assign b_data = u_data;
    reg          ui_idle = 1'b1;
    always @(posedge ui_clk) begin
        cq_rd <= 1'b0; rq_wr <= 1'b0;
        if (ui_rst) us <= 2'd0;
        else case (us)
        2'd0: if (!cq_empty && !cq_rd) begin
            {u_we, u_addr, u_data} <= cq_rdata; cq_rd <= 1'b1; us <= 2'd1; ui_idle <= 1'b0;
        end else ui_idle <= cq_empty;
        2'd1: if (b_ready) begin
            if (!u_we) begin rq_wdata <= b_rdata; rq_wr <= 1'b1; end
            us <= 2'd0;
        end
        default: us <= 2'd0;
        endcase
    end
    (* ASYNC_REG = "TRUE" *) reg [1:0] idle_s = 2'b11;
    always @(posedge clk) idle_s <= {idle_s[0], ui_idle};

    // ---- the application's events, synchronised into clk (levels / toggles held until seen)
    (* ASYNC_REG = "TRUE" *) reg [2:0] md_s = 3'b000, mt_s0 = 3'b000, mt_s1 = 3'b000;
    always @(posedge clk) begin md_s <= {md_s[1:0], mb_done_tgl}; mt_s0 <= {mt_s0[1:0], mnt_tgl[0]}; mt_s1 <= {mt_s1[1:0], mnt_tgl[1]}; end
    wire md_ev = md_s[2] ^ md_s[1];
    wire mt_ev0 = mt_s0[2] ^ mt_s0[1];
    wire mt_ev1 = mt_s1[2] ^ mt_s1[1];
    wire mt_ev = mt_ev0 | mt_ev1;
    reg md_seen = 1'b0, md_clear = 1'b0;
    always @(posedge clk) if (md_ev) md_seen <= 1'b1; else if (md_clear) md_seen <= 1'b0;

    (* ASYNC_REG = "TRUE" *) reg [2:0] dd_s = 3'b000;
    always @(posedge clk) dd_s <= {dd_s[1:0], dr_done_tgl};
    wire dd_ev = dd_s[2] ^ dd_s[1];
    reg dd_seen = 1'b0, dd_clear = 1'b0;
    always @(posedge clk) if (dd_ev) dd_seen <= 1'b1; else if (dd_clear) dd_seen <= 1'b0;

    localparam S_IDLE = 5'd0, S_REQ = 5'd1, S_MBWAIT = 5'd2, S_RD_ISSUE = 5'd3, S_RD_WORD = 5'd4, S_WR_ADDR = 5'd5, S_WR_WAIT = 5'd6,
               S_WR_PUSH = 5'd7, S_WR_DRAIN = 5'd8, S_FIN = 5'd9, S_GAP = 5'd10, S_LKW = 5'd11, S_LKR = 5'd12, S_SCAN1 = 5'd13, S_SCAN2 = 5'd14,
               S_MBW = 5'd15, S_COMMIT = 5'd16, S_ZW = 5'd17;
    reg [4:0]   s = S_IDLE;
    // ---- S9d ring state
    localparam [10:0] RW_HI = RING_W[26:16];
    reg [7:0]   wp = 8'd0, rp = 8'd0;                // next slot to write / oldest pending slot
    reg [8:0]   cnt = 9'd0, rmax = 9'd0;
    reg         inc_p = 1'b0;
    reg [7:0]   dec_n = 8'd0;
    assign st_ring = {7'd0, rmax, 7'd0, cnt};
    (* ram_style = "block" *) reg [31:0] tabA [0:255];     // slot -> lba (F's lookup port)
    (* ram_style = "block" *) reg [31:0] tabB [0:255];     // the same (D's port)
    reg [31:0]  ra_q = 32'd0, rb_q = 32'd0;
    reg [7:0]   sidx = 8'd0;
    reg [8:0]   srem = 9'd0;
    reg         rd_ring = 1'b0;
    reg [7:0]   rd_slot = 8'd0;
    reg [1:0]   xl = 2'd0, mb_own = 2'd0;            // 0 free, 1 F, 2 D
    localparam D_IDLE = 4'd0, D_T0 = 4'd1, D_T1 = 4'd2, D_POST = 4'd7, D_WAIT = 4'd8, D_GAP = 4'd9;
    reg [3:0]   ds = D_IDLE;
    reg         rst_d = 1'b1;                         // S15: reset release detector
    reg  [1:0]  m_seen = 2'b00;                       // S15/S16: a mount was announced for the unit since power-up
    reg  [31:0] sz0 = 32'd0, sz1 = 32'd0;             // S16: the last announced size per unit (re-announced at every reset release)
    reg  [1:0]  mp = 2'b00;                           // S17: mount events waiting to be announced (one unit per clock)
    wire [1:0]  mp_new = mp | {mt_ev1, mt_ev0};
    reg  [1:0]  ra = 2'd0;                            // S16: re-announce sequencer (unit 0, then unit 1)
    reg         tgt = 1'b0;                           // S16: the unit of the transfer in progress
    reg         dskip = 1'b0;                         // S14: the announced batch was cancelled by a mount event
    reg [31:0]  dlba = 32'd0;
    reg [7:0]   didx = 8'd0;                         // the ring slot whose LBA is looked at next
    reg [7:0]   drun = 8'd0, dcap = 8'd0;            // sectors found in this run / the most this run may take
    reg [3:0]   wait_d = 4'd0;
    reg         is_wr = 1'b0;
    reg [31:0]  lba = 32'd0;
    reg [5:0]   issued = 6'd0, got = 6'd0;           // read: bursts asked for / streamed into scsi.v
    reg [127:0] word = 128'd0;
    reg [2:0]   widx = 3'd0;
    reg [4:0]   burst = 5'd0;                        // write: burst being collected
    reg [3:0]   wait_c = 4'd0;
    reg [127:0] wacc = 128'd0;
    reg  [31:0] lat_c = 32'd0, dlat_c = 32'd0;
    reg         drn = 1'b0;                          // draining after a reset
    reg [5:0]   drc = 6'd0;
    assign busy_o = (s != S_IDLE);
    wire        commit = (s == S_COMMIT);
    always @(posedge clk) begin
        if (commit) begin tabA[wp] <= lkey; tabB[wp] <= lkey; end
        ra_q <= tabA[sidx]; rb_q <= tabB[didx];
    end
    wire [31:0] lkey = {tgt, lba[30:0]};               // S16: ring key = unit + sector
    wire [15:0] hd_din = tgt ? hd_din1 : hd_din0;
    wire        any_rd = |hd_rd, any_wr = |hd_wr;
    wire        pick1 = ~(hd_rd[0] | hd_wr[0]);        // unit 0 first
    wire        sel_rd = pick1 ? hd_rd[1] : hd_rd[0], sel_wr = pick1 ? hd_wr[1] : hd_wr[0];
    wire [31:0] sel_lba = pick1 ? hd_lba1 : hd_lba0;
    wire f_lk = (s == S_LKW) || (s == S_LKR);
    wire grant_f = f_lk && (xl == 2'd0);
    wire [26:0] rd_a = rd_ring ? {RW_HI, rd_slot, issued[4:0], 3'd0} : (STAGE_W + {19'd0, issued[4:0], 3'd0});

    always @(posedge clk) begin
        cq_wr <= 1'b0; rq_rd <= 1'b0; md_clear <= 1'b0; dd_clear <= 1'b0; inc_p <= 1'b0; dec_n <= 8'd0;
        hd_mounted <= 2'b00; hd_wstrobe <= 1'b0;
        cnt <= cnt + {8'd0, inc_p} - {1'b0, dec_n};
        if (cnt > rmax) rmax <= cnt;
        rst_d <= rst;
        // S17: the two units' mount events can arrive at the SAME clock (the application announces both back to back while the machine clock is stopped: cold start with two
        // disks, the clock only runs again at the reset release): the old else-if dropped unit 1's event (HD 2 never seen). Pending flags, one unit announced per clock.
        mp <= mp_new;
        if (mp_new[0]) begin hd_mounted <= 2'b01; sz0 <= mnt_present[0] ? mnt_size0 : 32'd0; hd_size <= mnt_present[0] ? mnt_size0 : 32'd0; m_seen[0] <= 1'b1; mp <= mp_new & 2'b10; end
        else if (mp_new[1]) begin hd_mounted <= 2'b10; sz1 <= mnt_present[1] ? mnt_size1 : 32'd0; hd_size <= mnt_present[1] ? mnt_size1 : 32'd0; m_seen[1] <= 1'b1; mp <= 2'b00; end
        else if (rst_d && !rst && (m_seen != 2'b00 || mnt_present != 2'b00)) ra <= 2'd1;   // S15: the disks are announced to the SCSI targets AGAIN when the machine's reset ends: a cold boot whose
                                                                       // mount pulse the target did not keep is seen by the ROM's first scan (S16: unit 0, then unit 1 a clock later)
        // S17: the re-announcement reads the application's registers (levels), not the sizes of the last event: two toggles of one unit inside a stopped-clock interval cancel
        // in the toggle synchroniser (no event at all), the levels are still right
        else if (ra == 2'd1) begin ra <= 2'd2; if (m_seen[0] || mnt_present[0]) begin hd_mounted <= 2'b01; hd_size <= mnt_present[0] ? mnt_size0 : 32'd0; sz0 <= mnt_present[0] ? mnt_size0 : 32'd0; m_seen[0] <= 1'b1; end end
        else if (ra == 2'd2) begin ra <= 2'd0; if (m_seen[1] || mnt_present[1]) begin hd_mounted <= 2'b10; hd_size <= mnt_present[1] ? mnt_size1 : 32'd0; sz1 <= mnt_present[1] ? mnt_size1 : 32'd0; m_seen[1] <= 1'b1; end end
        if (lat_c != 32'hFFFFFFFF) lat_c <= lat_c + 32'd1;
        if (dlat_c != 32'hFFFFFFFF) dlat_c <= dlat_c + 32'd1;
        if (rst) begin
            hd_ack <= 2'b00; hd_wstrobe <= 1'b0; xl <= 2'd0;
            // a read request already posted stays owned until the application has answered it (S_ZW): its answer writes the staging sector, which a
            // drain copy must not overwrite meanwhile. Anything else the machine side owned is let go.
            if (s == S_MBWAIT) s <= S_ZW;
            else if (s != S_ZW) begin s <= S_IDLE; if (mb_own == 2'd1) mb_own <= 2'd0; end
            else if (md_seen && !md_clear) begin md_clear <= 1'b1; mb_own <= 2'd0; s <= S_IDLE; end
            else if (lat_c[28]) begin mb_own <= 2'd0; s <= S_IDLE; end
        end else case (s)
        S_IDLE: if ((any_rd || any_wr) && !drn) begin
            tgt <= pick1; is_wr <= sel_wr & ~sel_rd; lba <= sel_lba; st_lba <= sel_lba;
            if (sel_wr & ~sel_rd) begin
                if (cnt < 9'd256) begin st_wr <= st_wr + 16'd1; s <= S_LKW; end      // ring full: the target waits (hold-off)
            end else begin st_rd <= st_rd + 16'd1; srem <= cnt; sidx <= wp - 8'd1; s <= S_SCAN1; end
        end
        S_LKW: if (grant_f) begin xl <= 2'd1; hd_ack <= tgt ? 2'b10 : 2'b01; burst <= 5'd0; widx <= 3'd0; s <= S_WR_ADDR; end
        S_LKR: if (grant_f) begin xl <= 2'd1; hd_ack <= tgt ? 2'b10 : 2'b01; issued <= 6'd0; got <= 6'd0; s <= S_RD_ISSUE; end
        S_SCAN1: if (srem == 9'd0) begin rd_ring <= 1'b0; s <= S_MBW; end else s <= S_SCAN2;       // a miss: ask the application
        S_SCAN2: if (ra_q == lkey) begin rd_ring <= 1'b1; rd_slot <= sidx; s <= S_LKR; end          // newest entry first = newest data wins
                 else begin sidx <= sidx - 8'd1; srem <= srem - 9'd1; s <= S_SCAN1; end
        S_MBW: if (mb_own == 2'd0) begin mb_own <= 2'd1; s <= S_REQ; end
        S_REQ: begin                                 // post the read request
            mb_req_we <= 1'b0; mb_req_lba <= {1'b0, lba[30:0]}; mb_req_unit <= tgt; mb_req_tgl <= ~mb_req_tgl; md_clear <= 1'b1; s <= S_MBWAIT; st_post <= st_post + 16'd1; lat_c <= 32'd0;
        end
        S_MBWAIT: if (md_seen && !md_clear) begin
            md_clear <= 1'b1; st_done <= st_done + 16'd1; if (lat_c > st_latmax) st_latmax <= lat_c;
            s <= S_LKR;
        end
        S_RD_ISSUE, S_RD_WORD: begin
            // up to 32 bursts of 16 bytes; at most 4 issued but not streamed (the answer FIFO holds 4)
            if (issued != 6'd32 && (issued - got) < 6'd4 && !cq_full && !cq_wr) begin
                cq_wr <= 1'b1; cq_wdata <= {1'b0, rd_a, 128'd0};
                issued <= issued + 6'd1;
            end
            if (s == S_RD_ISSUE) begin
                if (!rq_empty && !rq_rd) begin word <= rq_rdata; rq_rd <= 1'b1; widx <= 3'd0; s <= S_RD_WORD; end
            end else begin
                hd_wstrobe <= 1'b1; hd_addr <= {got[4:0], widx}; hd_dout <= word[16 * widx +: 16];
                widx <= widx + 3'd1;
                if (widx == 3'd7) begin
                    got <= got + 6'd1;
                    s <= (got == 6'd31) ? S_FIN : S_RD_ISSUE;
                end
            end
        end
        S_WR_ADDR: begin                             // the word address now, scsi.v's buffer answers a clock later
            hd_addr <= {burst, widx}; wait_c <= 4'd0; s <= S_WR_WAIT;
        end
        S_WR_WAIT: begin
            wait_c <= wait_c + 4'd1;
            if (wait_c == 4'd3) begin
                wacc[16 * widx +: 16] <= hd_din;
                widx <= widx + 3'd1;
                s <= (widx == 3'd7) ? S_WR_PUSH : S_WR_ADDR;
            end
        end
        S_WR_PUSH: if (!cq_full && !cq_wr) begin
            cq_wr <= 1'b1; cq_wdata <= {1'b1, RW_HI, wp, burst, 3'd0, wacc};
            burst <= burst + 5'd1;
            if (burst == 5'd31) begin wait_c <= 4'd0; s <= S_WR_DRAIN; end else s <= S_WR_ADDR;
        end
        S_WR_DRAIN: begin                            // the ui side has issued everything (it needs a few clocks to see the queue)
            if (wait_c != 4'd15) wait_c <= wait_c + 4'd1;
            else if (idle_s[1] && !cq_wr) s <= S_COMMIT;
        end
        S_ZW: if (md_seen && !md_clear) begin md_clear <= 1'b1; mb_own <= 2'd0; s <= S_IDLE; end
              else if (lat_c[28]) begin mb_own <= 2'd0; s <= S_IDLE; end                      // the application never answered: give up after 8.5 s
        S_COMMIT: begin wp <= wp + 8'd1; inc_p <= 1'b1; s <= S_FIN; end        // tabA / tabB written (commit); the sector is in the ring
        S_FIN: begin hd_ack <= 2'b00; if (xl == 2'd1) xl <= 2'd0; if (mb_own == 2'd1) mb_own <= 2'd0; wait_c <= 4'd0; s <= S_GAP; end
        S_GAP: begin wait_c <= wait_c + 4'd1; if (wait_c == 4'd3) s <= S_IDLE; end
        default: s <= S_IDLE;
        endcase
        // ---- D: announce the oldest run of consecutive LBAs to the application (it reads the slots from the ring window, writes the file once, answers DR_DONE)
        case (ds)
        D_IDLE: if (cnt != 9'd0) begin
            dcap <= (cnt > {1'b0, RUN_MAX}) ? RUN_MAX : cnt[7:0]; drun <= 8'd0; didx <= rp; ds <= D_T0;
        end
        D_T0: ds <= D_T1;                                                           // tabB[didx] is read
        D_T1: begin
            if (drun == 8'd0) begin dlba <= rb_q; drun <= 8'd1; didx <= didx + 8'd1; ds <= (dcap == 8'd1 || didx == 8'd255) ? D_POST : D_T0; end
            else if (rb_q == dlba + {24'd0, drun}) begin drun <= drun + 8'd1; didx <= didx + 8'd1; ds <= (drun + 8'd1 == dcap || didx == 8'd255) ? D_POST : D_T0; end
            else ds <= D_POST;                                                      // the run ends here (a different LBA, the end of the ring, the cap)
        end
        D_POST: begin dr_lba <= {1'b0, dlba[30:0]}; dr_unit <= dlba[31]; dr_slot <= rp; dr_run <= drun; dr_tgl <= ~dr_tgl; dd_clear <= 1'b1; st_post <= st_post + 16'd1; dlat_c <= 32'd0; ds <= D_WAIT; end
        D_WAIT: if (dd_seen && !dd_clear) begin
            dd_clear <= 1'b1; st_done <= st_done + 16'd1; if (dlat_c > st_latmax) st_latmax <= dlat_c;
            if (!dskip) begin rp <= rp + drun; dec_n <= drun; end          // S14: a ring cleared by a mount event has nothing left to free
            dskip <= 1'b0; wait_d <= 4'd0; ds <= D_GAP;
        end
        D_GAP: begin wait_d <= wait_d + 4'd1; if (wait_d == 4'd5) ds <= D_IDLE; end      // cnt catches up with rp
        default: ds <= D_IDLE;
        endcase
        // S14: a mount event (the application mounted another image, or none): the write-behind ring holds sectors of the OLD image, which must not reach the new
        // file. The ring is emptied (the application has drained it before the mount; this only catches what the Mac wrote in between) and the batch announced
        // but not yet answered is dropped (D waits for its answer, which the application gives without writing: macse.cc drain_discard).
        if (mt_ev) begin
            cnt <= 9'd0; inc_p <= 1'b0; dec_n <= 8'd0;
            rp <= wp + ((s == S_COMMIT && !rst) ? 8'd1 : 8'd0);
            if (ds == D_WAIT) begin if (!(dd_seen && !dd_clear)) dskip <= 1'b1; end else ds <= D_IDLE;
        end
        // a reset in the middle of a sector leaves read commands in the queue and burst answers in the answer FIFO: the next sector would be
        // assembled from them. Wait until the ui side is idle and throw the answers away.
        if (rst) begin drn <= 1'b1; drc <= 6'd0; end
        else if (drn) begin
            if (!rq_empty && !rq_rd) begin rq_rd <= 1'b1; drc <= 6'd0; end
            else if (drc != 6'd40) drc <= drc + 6'd1;
            else if (idle_s[1] && rq_empty) drn <= 1'b0;
            else drc <= 6'd0;
        end
    end
endmodule
