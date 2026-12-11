// S3: the Mac SE's memory (RAM, floppy staging, ROM) in the DDR2 through the host's real-time port c_*, behind a line cache in block
// RAM and a whole-machine stall (`stall`). Adapted from atarist-trx64u rtl/st_mem.v (same cache, fill/prefetch machinery, command
// FIFO and DDR2 side) for the bus of MacPlus_MiSTer's sdram.v / sim/s2/s2_mem.sv.
//
// ---- The machine bus (what s2_machine.sv calls mem_*; MacPlus.sv gives it to sdram.v)
// addrController_top counts busPhase 0..3 on clk (31.3344 MHz); memoryLatch = busPhase 3. Every control signal (addr, we, oe, ds,
// din) is valid for the whole 4-phase bus cycle from the edge A that ends phase 3 (latch = 1 before it). sdram.v / s2_mem.sv take
// it at A+1, read at A+2: the data in `dout` is therefore new from machine edge A+2 on (flops see it at A+3) and is consumed at
// A+4 (dataController `cpu_data <= memoryDataIn` and videoShifter load, both with memoryLatch = 1). This module changes `dout` at
// exactly machine edge A+2, like s2_mem (so the equivalence with S2 is exact, not only "in time"), and so the clock enable must
// drop BEFORE edge A+2 when the answer is not there.
// The machine has no global clock enable and everything in it is posedge clk (only async resets use negedge), so it is stalled by
// GATING ITS CLOCK (BUFGCE, as the Atari ST port), no patch: machine clk = BUFGCE(base, CE = m_edge), m_edge = tick & ~stall (&
// ~flush). This module runs on the ungated base clock `clk` (same MMCM, one clock for Vivado). Default behaviour of upstream is
// unchanged: this is purely a clock wrapper around it. (A hold input inside MacPlus would have to reach fx68k, VIA, SCC, IWM,
// SCSI, RTC, video and sound: far more than a clock gate.)
//      base edge a      machine edge A      the machine presents the request (latch = 1 before this edge)
//      base edge a+1    take                request registered, BRAMs read with the raw address
//      clock (a+1, a+2) lookup              hit? comes from the BRAM output; it decides about the machine edge A+2
//      machine edge A+2 release             dout <= data, as s2_mem does
// Hit: BRAM output after base edge a+1, release at a+2 at the earliest, never stalls (if each base clock were a machine edge).
//
// ---- The hard rule (assertion `st_viol`, and in sim/s3/tb_se_mem.v)
//   dout changes only at the base edge that IS machine edge A+2; machine edge A+2 is never granted before the data are there:
//   on a miss `stall` is raised (combinational from the BRAM output) in the clock in which the clock enable decides about A+2.
//
// ---- Memory map: mem_addr = word address (byte/2) incl. region base (rtl/sdram_map.vh); DDR2 word address = BASE + offset
//   RAM   4 MB  word 0x000000-0x1FFFFF -> RAM_BASE        (Mac RAM 128K..4M, the machine mirrors it itself)
//   disk  4 MB  word 0x200000-0x3FFFFF -> DISK_BASE       (floppy staging, read/write; S7)
//   ROM   2 MB  word 0x400000-0x4FFFFF -> ROM_BASE        four 512 KB slots; the SE ROM (256 KB) is slot 1 = ROM_BASE + 0x40000
//                                                          words (byte 0x80000): the loader puts the ROM file there. Writes dropped.
//   anything else: reads give $FFFF, writes dropped (as sdram.v would not).
// Words are stored big endian in the DDR2 (byte 2w = high byte): a ROM file copied verbatim is what the machine sees.
// Cache: 2048 lines of 8 words (16 bytes) = 32 KB, direct mapped, write-through, hashed index, prefetch of the next line when a
// stream passes the middle of a line (the video fetch is sequential), critical word first on a miss.
`timescale 1ns / 1ps

// a small asynchronous FIFO (gray-coded pointers, registers as storage); a copy of the Amiga core's trx_afifo under another name,
// because one flat design has one module namespace (the host has its own trx_afifo)
module se_afifo #(
    parameter W  = 8,
    parameter AW = 3
) (
    input  wire         wclk,
    input  wire         wrst,
    input  wire         wr,
    input  wire [W-1:0] wdata,
    output wire         full,
    input  wire         rclk,
    input  wire         rrst,
    input  wire         rd,
    output wire [W-1:0] rdata,
    output wire         empty
);
    reg [W-1:0] mem [0:(1<<AW)-1];
    reg [AW:0] wptr = 0, rptr = 0;
    reg [AW:0] wg = 0, rg = 0;
    (* ASYNC_REG = "TRUE" *) reg [AW:0] rg_w0 = 0, rg_w1 = 0;
    (* ASYNC_REG = "TRUE" *) reg [AW:0] wg_r0 = 0, wg_r1 = 0;
    wire [AW:0] wnext = wptr + 1'b1;
    wire [AW:0] rnext = rptr + 1'b1;
    wire [AW:0] wnext_g = wnext ^ (wnext >> 1);
    wire [AW:0] rnext_g = rnext ^ (rnext >> 1);
    assign full  = (wg == {~rg_w1[AW:AW-1], rg_w1[AW-2:0]});
    assign empty = (rg == wg_r1);
    assign rdata = mem[rptr[AW-1:0]];
    always @(posedge wclk) begin
        rg_w0 <= rg; rg_w1 <= rg_w0;
        if (wrst) begin wptr <= 0; wg <= 0; end
        else if (wr && !full) begin
            mem[wptr[AW-1:0]] <= wdata;
            wptr <= wnext; wg <= wnext_g;
        end
    end
    always @(posedge rclk) begin
        wg_r0 <= wg; wg_r1 <= wg_r0;
        if (rrst) begin rptr <= 0; rg <= 0; end
        else if (rd && !empty) begin
            rptr <= rnext; rg <= rnext_g;
        end
    end
endmodule

module se_mem #(
    parameter [26:0] RAM_BASE  = 27'h0800000,     // DDR2 word address of RAM word 0 (byte 0x1000000: the core's window starts there)
    parameter [26:0] DISK_BASE = 27'h0C00000,     // + 8 MB
    parameter [26:0] ROM_BASE  = 27'h0E00000,     // + 4 MB: ROM region (2 MB); the SE ROM goes to ROM_BASE + 0x40000 words
    parameter        ROM_WR    = 0,               // 1: writes to the ROM region are stored
    parameter        DISK_NOCACHE = 0             // S11i: 1 = every read of the disk region goes to the DDR2 (no hit, no prefetch; the answer is the
                                                  // fill's critical word): takes the cache out of the floppy path (experiment)
) (
    input  wire        clk,                       // the ungated base clock
    input  wire        rst,
    input  wire        flush,                     // keep the cache empty (hold the machine off, ce = 0, while it is set)
    input  wire        m_edge,                    // this base edge is a machine edge (the BUFGCE's CE)
    output wire        stall,                     // do not grant the next machine edge (combinational)
    // the machine's memory bus (mem_* of s2_machine), values as seen by a flop on the machine clock
    input  wire        latch,                     // memoryLatch (busPhase 3)
    input  wire        oe,
    input  wire        we,
    input  wire [1:0]  ds,                        // {high byte, low byte}, active high
    input  wire [24:0] addr,
    input  wire [15:0] din,
    output reg  [15:0] dout = 16'hFFFF,
    output wire        take_o,                    // a request is taken at this base edge (for benches)
    output wire        quiet,                     // nothing under way (Freeze)
    output wire        ui_idle,                   // ui_clk: the DDR2 side is idle 
    // DDR2 real-time port (ui_clk)
    input  wire        ui_clk,
    input  wire        ui_rst,
    output reg  [26:0] c_addr = 27'd0,
    output reg  [2:0]  c_cmd = 3'd0,
    output reg         c_en = 1'b0,
    input  wire        c_rdy,
    output reg  [127:0] c_wdf_data = 128'd0,
    output reg  [15:0] c_wdf_mask = 16'hFFFF,
    output reg         c_wdf_wren = 1'b0,
    input  wire        c_wdf_rdy,
    input  wire [127:0] c_rd_data,
    input  wire        c_rd_valid,
    // statistics (clk)
    output reg  [31:0] st_cycles = 32'd0,         // accesses taken
    output reg  [31:0] st_reads = 32'd0,
    output reg  [31:0] st_miss = 32'd0,
    output reg  [31:0] st_writes = 32'd0,
    output reg  [31:0] st_pf = 32'd0,
    output reg  [31:0] st_rowr = 32'd0,           // writes to the ROM region (dropped unless ROM_WR)
    output reg  [31:0] st_stalled = 32'd0,        // accesses that raised hold at least once
    output reg  [31:0] st_hold_clk = 32'd0,       // base clocks with stall raised
    output reg  [31:0] st_viol = 32'd0,           // machine edge A+2 granted without the data (must stay 0)
    output reg  [31:0] st_age_max = 32'd0,        // the longest time (base clocks) from take to answer
    // S11a drive-data monitor: the machine's reads of the disk region (the floppy staging): count of 16-bit answers and their XOR, cleared by mon_clr
    input  wire        mon_clr,
    output reg  [31:0] st_dn = 32'd0,
    output reg  [15:0] st_dx = 16'd0,
    output reg  [31:0] st_dsum = 32'd0,           // sum of the answers
    // S11c overlay probes (clk, cleared by mon_clr): disk-region misses, the first two disk answers, the first disk request {region, offset}
    output reg  [31:0] st_dmiss = 32'd0,
    output reg  [15:0] st_d0 = 16'd0,
    output reg  [15:0] st_d1 = 16'd0,
    output reg  [31:0] st_da = 32'd0,
    // S11c: DDR2 read latency in ui_clk clocks (c_en raised .. c_rd_valid): the longest, and how many reads took more than 40
    output reg  [15:0] ui_lat_max = 16'd0,
    output reg  [15:0] ui_lat_gt = 16'd0
);
    localparam IW = 11;                           // 2048 lines of 16 bytes = 32 KB
    localparam TW = 1 + 20 - IW;                  // valid + the line bits above the index (line = 20 bits: region 2 + word offset 18)

    // ------------------------------------------------------------------ the bus cycle: A and take
    // A = the machine edge before which latch is 1 (busPhase 3 -> 0). a_d is high in the base clock after it.
    wire      isA  = m_edge & latch;
    reg       a_d = 1'b0;
    always @(posedge clk) a_d <= isA;

    function [23:0] dec(input [24:0] a);          // {none, region(2), offset(21)}: region 0 RAM, 1 disk, 2 ROM
        begin
            if (a[24:21] == 4'b0000)         dec = {1'b0, 2'b00, a[20:0]};
            else if (a[24:21] == 4'b0001)    dec = {1'b0, 2'b01, a[20:0]};
            else if (a[24:20] == 5'b00100)   dec = {1'b0, 2'b10, 1'b0, a[19:0]};
            else                             dec = {1'b1, 23'd0};
        end
    endfunction
    // the line index is hashed with the bits above it, so bitplanes at power-of-two distances do not collide
    function [IW-1:0] hidx(input [19:0] line);
        reg [19:0] h, f;
        begin
            h = line >> IW;
            f = (h << 3) ^ (h >> (IW - 3));
            hidx = line[IW-1:0] ^ f[IW-1:0];
        end
    endfunction

    wire       req      = we | oe;                // writes win if both are set
    wire       take     = a_d & req & ~flush & ~rst;
    assign take_o = take;
    wire [23:0] ta_dec  = dec(addr);
    wire        sel_new = a_d;                    // the BRAMs are read with the raw address at the take edge

    // ------------------------------------------------------------------ the request
    localparam S_IDLE = 2'd0, S_LOOK = 2'd1, S_RELOOK = 2'd2;
    reg [1:0]  st = S_IDLE;
    reg        act = 1'b0;                        // a request is taken and machine edge A+2 has not happened yet
    reg        ec = 1'b0;                         // machine edge A+1 has happened
    reg        rdy_r = 1'b0;                      // the answer is in stg (or the write is in the command FIFO)
    reg        r_we = 1'b0, r_none = 1'b0;
    reg [22:0] r_lin = 23'd0;                     // {region(2), offset(21)}
    reg  [1:0] r_be = 2'b00;
    reg [15:0] r_din = 16'd0;
    reg [15:0] stg = 16'd0;                       // the answer, released into dout at machine edge A+2
    reg        pf_chk = 1'b0;                     // look at the next line (prefetch) in the clock after a hit
    reg        held_seen = 1'b0;

    wire       r_ro = (r_lin[22:21] == 2'b10);   // ROM
    wire [19:0] r_line = r_lin[22:3];
    wire [2:0]  r_w    = r_lin[2:0];

    // cache lookup: the BRAMs are read with the raw address at the take edge, with r_lin afterwards (the same line)
    wire [22:0]   idx_lin = sel_new ? ta_dec[22:0] : r_lin;
    wire [IW-1:0] idx     = hidx(idx_lin[22:3]);
    wire [19:0]   nxt_line = r_line + 20'd1;
    wire [IW-1:0] nxt_idx  = hidx(nxt_line);
    reg [TW-1:0] tag_a [0:(1<<IW)-1];
    reg [TW-1:0] tag_b [0:(1<<IW)-1];
    reg [TW-1:0] tag_q = 0, tag_nq = 0;
    wire [15:0] bank_q [0:7];
    reg  [7:0]  a_we_hi = 8'd0, a_we_lo = 8'd0;
    reg  [15:0] a_din = 16'd0;
    reg         b_we = 1'b0;
    reg [IW-1:0] b_idx = 0;
    reg [127:0] b_line = 128'd0;

    wire        hit = tag_q[TW-1] & (tag_q[TW-2:0] == r_line[19:IW]) & ~(DISK_NOCACHE && r_line[19:18] == 2'b01);
    wire [15:0] hit_word = bank_q[r_w];
    wire        nxt_cached = tag_nq[TW-1] & (tag_nq[TW-2:0] == nxt_line[19:IW]);
    // the line after the last one of a region is none
    wire        nxt_valid_addr = (r_lin[22:21] == 2'b10) ? (r_lin[19:3] != 17'h1FFFF) : (r_lin[20:3] != 18'h3FFFF);
    // fill bookkeeping
    reg        fill_inflight = 1'b0;
    reg [19:0] fill_line = 20'd0;
    reg        fill_dirty = 1'b0;
    wire       dirty_now = fill_dirty | ((st == S_LOOK) & r_we & (fill_line == r_line));
    reg        ins1 = 1'b0, ins2 = 1'b0;
    reg [19:0] ins_line = 20'd0;
    reg        fill_pf = 1'b0;
    reg [15:0] crit = 16'd0;
    reg        crit_valid = 1'b0;
    reg [15:0] crit_q = 16'd0;
    wire       fill_done_tgl;
    (* ASYNC_REG = "TRUE" *) reg [2:0] fd_s = 3'b000;
    wire       fill_done = fd_s[2] ^ fd_s[1];
    // S11d: a fill still waiting for the DDR2 when a flush starts (a mount, a reset) completes after it. Its done toggle must not be taken
    // for the next fill (that line would get a valid tag over the old fill's data: stale words, the hardware's X disk). fl_discard marks
    // that one completion as not ours; no new fill is issued until it has come.
    reg        fl_discard = 1'b0;
    reg        bw_en = 1'b0;                      // S11h: the fill's line into the data RAM (clk), with the tag install
    reg [IW-1:0] bw_idx = 0;
    reg        tw_en = 1'b0;
    reg [IW-1:0] tw_idx = 0;
    reg [TW-1:0] tw_val = 0;
    reg [IW:0]   fl_cnt = 0;

    // command FIFO clk -> ui_clk
    reg         cf_wr = 1'b0;
    reg  [42:0] cf_wdata = 43'd0;
    wire        cf_full;
    wire [42:0] cf_rdata;
    wire        cf_empty;
    reg         cf_rd = 1'b0;
    se_afifo #(.W(43), .AW(3)) cmdf (
        .wclk(clk), .wrst(rst), .wr(cf_wr), .wdata(cf_wdata), .full(cf_full),
        .rclk(ui_clk), .rrst(ui_rst), .rd(cf_rd), .rdata(cf_rdata), .empty(cf_empty));

    wire        u_idle;
    (* ASYNC_REG = "TRUE" *) reg [1:0] ui_idle_s = 2'b00;
    always @(posedge clk) ui_idle_s <= {ui_idle_s[0], u_idle};
    assign quiet = (st == S_IDLE) & ~act & ~pf_chk & ~fill_inflight & ~cf_wr & ui_idle_s[1];

    // ---- stall: the decision about machine edge A+2 (ec: A+1 has happened) is taken while the request is not answered.
    // ready_now: the answer is in stg, or it comes out of the BRAM / the fill in this very clock (cur_data), so a machine edge granted
    // now (A+2 if ec) can hand it over at once.
    wire ok_look   = r_none | (r_we ? ((r_ro & (ROM_WR == 0)) | ~cf_full) : hit);
    wire will_set  = ((st == S_LOOK) & ok_look) | ((st == S_RELOOK) & crit_valid);
    wire ready_now = rdy_r | will_set;
    wire [15:0] cur_data = r_none ? 16'hFFFF : (st == S_RELOOK) ? crit_q : hit_word;
    wire [15:0] rel_data = rdy_r ? stg : cur_data;
    wire        rel_now  = act & m_edge & ec;      // this base edge is machine edge A+2
    assign stall = act & ec & ~ready_now & ~flush & ~rst;

    // ---- BRAMs
    integer k;
    initial begin
        for (k = 0; k < (1<<IW); k = k + 1) begin tag_a[k] = 0; tag_b[k] = 0; end
    end
    always @(posedge clk) begin
        if (tw_en) begin tag_a[tw_idx] <= tw_val; tag_b[tw_idx] <= tw_val; end
        tag_q  <= tag_a[idx];
        tag_nq <= tag_b[nxt_idx];
    end
    genvar gi;
    generate for (gi = 0; gi < 8; gi = gi + 1) begin : bk
        reg [7:0] hi [0:(1<<IW)-1];
        reg [7:0] lo [0:(1<<IW)-1];
        reg [7:0] hq = 8'd0, lq = 8'd0;
        always @(posedge clk) begin
            // one address for read and write on this port: the write comes in the clock after LOOK, when idx is still r_lin's
            // S11f: WRITE_FIRST on this port. Port B (the fill) runs on ui_clk, asynchronous to clk; while a miss waits (S_RELOOK) this port
            // reads the very line the fill writes. A READ_FIRST port colliding with a write from the other clock can corrupt the RAM content
            // (UG473, 7-series BRAM, asynchronous clocks): the rest of the line after the critical word (crit_q, a register) was garbage on the
            // hardware. Nothing reads hq/lq in the clock after a write hit, so write-first changes no answer.
            if (a_we_hi[gi]) begin hi[idx] <= a_din[15:8]; hq <= a_din[15:8]; end else hq <= hi[idx];
            if (a_we_lo[gi]) begin lo[idx] <= a_din[7:0];  lq <= a_din[7:0];  end else lq <= lo[idx];
        end
        assign bank_q[gi] = {hq, lq};
        // port B: the fill. S11h: written on clk, not ui_clk: a block RAM with ports on two asynchronous clocks corrupted bits on the
        // hardware (the drive got BE7F for BAFF). b_line (ui_clk) is stable from its fill's done toggle until the next fill is issued,
        // which is after this write; bw_en is set in the same clock as the tag install (tw_en), so tag and data land on the same edge.
        always @(posedge clk) if (bw_en) begin
            hi[bw_idx] <= b_line[16*gi + 8 +: 8];
            lo[bw_idx] <= b_line[16*gi +: 8];
        end
    end endgenerate

    // ---- watchdog / statistics
    reg [31:0] age = 32'd0;
    always @(posedge clk) begin
        if (act & ~rdy_r) begin
            age <= age + 32'd1;
            if (age + 32'd1 > st_age_max) st_age_max <= age + 32'd1;
        end else age <= 32'd0;
        if (stall) st_hold_clk <= st_hold_clk + 32'd1;
    end

    // ---- the request machine
    always @(posedge clk) begin
        fd_s <= {fd_s[1:0], fill_done_tgl};
        ins1 <= 1'b0; ins2 <= ins1;
        tw_en <= 1'b0; bw_en <= 1'b0;
        a_we_hi <= 8'd0; a_we_lo <= 8'd0;
        cf_wr <= 1'b0;
        if (take) st_cycles <= st_cycles + 32'd1;

        // fill install (tag), also for a prefetch
        if (fill_done && fl_discard) fl_discard <= 1'b0;
        if (fill_done && fill_inflight && !fl_discard) begin
            fill_inflight <= 1'b0;
            tw_en <= 1'b1; tw_idx <= hidx(fill_line);
            bw_en <= 1'b1; bw_idx <= hidx(fill_line);
            ins1 <= 1'b1; ins_line <= fill_line;
            tw_val <= dirty_now ? {TW{1'b0}} : {1'b1, fill_line[19:IW]};
            crit_q <= crit; crit_valid <= ~fill_pf & ~dirty_now;
        end

        if (flush || rst) begin
            // clear the tags one entry per clock
            st <= S_IDLE; act <= 1'b0; rdy_r <= 1'b0; pf_chk <= 1'b0; held_seen <= 1'b0;
            fill_inflight <= 1'b0;
            if (fill_inflight && !fill_done) fl_discard <= 1'b1;
            if (fl_cnt != (1<<IW)) begin
                fl_cnt <= fl_cnt + 1'b1;
                tw_en <= 1'b1; tw_idx <= fl_cnt[IW-1:0]; tw_val <= 0;
            end
        end else begin
            fl_cnt <= 0;
            if (stall) held_seen <= 1'b1;

            // machine edge A+1 of the request in hand (the release at A+2 is after the case below, it must win)
            if (act && m_edge && !ec) ec <= 1'b1;

            if (take) begin
                act <= 1'b1; ec <= m_edge; rdy_r <= 1'b0; st <= S_LOOK; held_seen <= 1'b0;   // the take edge itself can be machine edge A+1
                r_we <= we; r_none <= ta_dec[23]; r_lin <= ta_dec[22:0];
                r_be <= ds; r_din <= din;
                pf_chk <= 1'b0;
            end

            // prefetch the next line when a stream passes the middle of the line a hit just answered
            if (pf_chk && st == S_IDLE) begin
                pf_chk <= 1'b0;
                if (r_w[2] && !fill_inflight && !fl_discard && !(DISK_NOCACHE && nxt_line[19:18] == 2'b01) && !nxt_cached && nxt_valid_addr && !cf_full) begin
                    cf_wr <= 1'b1;
                    cf_wdata <= {2'b01, nxt_line, 3'd0, 16'd0, 2'b00};
                    fill_inflight <= 1'b1; fill_line <= nxt_line; fill_dirty <= 1'b0; fill_pf <= 1'b1;
                    tw_en <= 1'b1; tw_idx <= nxt_idx; tw_val <= 0;
                    st_pf <= st_pf + 32'd1;
                end
            end

            case (st)
            S_LOOK: begin
                if (r_none) begin
                    stg <= 16'hFFFF; rdy_r <= 1'b1; st <= S_IDLE;
                end else if (r_we) begin
                    if (r_ro && ROM_WR == 0) begin
                        rdy_r <= 1'b1; st <= S_IDLE; st_rowr <= st_rowr + 32'd1;
                    end else if (!cf_full) begin
                        // write-through: the command goes to the DDR2, the cached copy is updated on a hit
                        cf_wr <= 1'b1;
                        cf_wdata <= {2'b00, r_line, r_w, r_din, r_be};
                        st_writes <= st_writes + 32'd1;
                        if (hit) begin
                            a_din <= r_din;
                            a_we_hi[r_w] <= r_be[1]; a_we_lo[r_w] <= r_be[0];
                        end
                        if (fill_inflight && fill_line == r_line) fill_dirty <= 1'b1;
                        // the install of a line takes three clocks to show in the lookup: a write that looks the line up in the
                        // clocks after the fill finds no tag, so it does not update the cached copy, and its DDR2 command comes
                        // after the fill's read, so the copy that gets installed is the old one. That write invalidates the line.
                        if ((ins1 || ins2) && ins_line == r_line) begin
                            tw_en <= 1'b1; tw_idx <= hidx(r_line); tw_val <= 0;
                        end
                        rdy_r <= 1'b1; st <= S_IDLE;
                    end
                end else begin
                    if (hit) begin
                        stg <= hit_word; rdy_r <= 1'b1; st <= S_IDLE; pf_chk <= 1'b1;
                        st_reads <= st_reads + 32'd1;
                    end else if (!fill_inflight && !fl_discard && !cf_full) begin
                        // miss: fetch the line, wait for it
                        cf_wr <= 1'b1;
                        cf_wdata <= {2'b01, r_line, r_w, 16'd0, 2'b00};
                        fill_inflight <= 1'b1; fill_line <= r_line; fill_dirty <= 1'b0; fill_pf <= 1'b0; crit_valid <= 1'b0;
                        tw_en <= 1'b1; tw_idx <= hidx(r_line); tw_val <= 0;
                        st_miss <= st_miss + 32'd1;
                        if (r_lin[22:21] == 2'b01) st_dmiss <= st_dmiss + 32'd1;
                        st <= S_RELOOK;
                    end
                    // else a fill (a prefetch) is in flight: look again next clock
                end
            end
            S_RELOOK: begin
                // the fill came in: answer with its wanted word at once; or, if a write hit the line meanwhile or a prefetch
                // was what came, look again
                if (crit_valid) begin
                    crit_valid <= 1'b0;
                    stg <= crit_q; rdy_r <= 1'b1; st <= S_IDLE;
                    st_reads <= st_reads + 32'd1;
                end else if (!fill_inflight && !tw_en) st <= S_LOOK;
            end
            default: ;                             // S_IDLE: a take (above) starts the request
            endcase

            // machine edge A+2: hand the data over (after the case: rdy_r / act must end up 0)
            if (rel_now) begin
                if (!ready_now) st_viol <= st_viol + 32'd1;
                if (!r_we) begin
                    dout <= rel_data;
                    if (!r_none && r_line[19:18] == 2'b01) begin
                        st_dn <= st_dn + 32'd1; st_dx <= st_dx ^ rel_data; st_dsum <= st_dsum + {16'd0, rel_data};
                        if (st_dn == 32'd0) begin st_d0 <= rel_data; st_da <= {9'd0, r_lin}; end
                        if (st_dn == 32'd1) st_d1 <= rel_data;
                    end
                end
                act <= 1'b0; rdy_r <= 1'b0;
                if (held_seen) st_stalled <= st_stalled + 32'd1;
                held_seen <= 1'b0;
            end
        end
        // S11c fix: this was inside the else branch above, where flush (= mon_clr in macse_core) is 0, so it never fired
        if (mon_clr) begin st_dn <= 32'd0; st_dx <= 16'd0; st_dsum <= 32'd0; st_dmiss <= 32'd0; st_d0 <= 16'd0; st_d1 <= 16'd0; st_da <= 32'd0; end
    end

    // ------------------------------------------------------------------ ui_clk side
    reg  [2:0]  us = 3'd0;
    localparam U_IDLE = 3'd0, U_ISSUE = 3'd1, U_WAITR = 3'd2;
    reg  [42:0] u_cmd = 43'd0;
    reg         fill_tgl = 1'b0;
    assign fill_done_tgl = fill_tgl;
    assign u_idle = (us == U_IDLE) & cf_empty & ~c_en & ~c_wdf_wren & ~cf_rd;
    assign ui_idle = u_idle;

    // DDR2 line -> machine words: word w = {byte 2w, byte 2w+1}
    function [127:0] swap_line(input [127:0] x);
        integer j;
        begin for (j = 0; j < 8; j = j + 1) swap_line[16*j +: 16] = {x[16*j +: 8], x[16*j + 8 +: 8]}; end
    endfunction

    wire [1:0]  u_kind = u_cmd[42:41];
    wire [19:0] u_line = u_cmd[40:21];
    wire [2:0]  u_w    = u_cmd[20:18];
    wire [15:0] u_data = u_cmd[17:2];
    wire [1:0]  u_be   = u_cmd[1:0];

    reg [15:0] u_lat = 16'd0;
    always @(posedge ui_clk) begin
        cf_rd <= 1'b0;
        b_we <= 1'b0;
        if (us == U_ISSUE || us == U_WAITR) begin if (u_lat != 16'hFFFF) u_lat <= u_lat + 16'd1; end else u_lat <= 16'd0;
        if (ui_rst) begin
            us <= U_IDLE; c_en <= 1'b0; c_wdf_wren <= 1'b0;
        end else case (us)
        U_IDLE: if (!cf_empty && !cf_rd) begin
            u_cmd <= cf_rdata; cf_rd <= 1'b1; us <= U_ISSUE;
        end
        U_ISSUE: begin
            c_en <= 1'b1;
            c_addr <= (u_line[19:18] == 2'b00) ? (RAM_BASE  + {6'd0, u_line[17:0], 3'd0}) :
                      (u_line[19:18] == 2'b01) ? (DISK_BASE + {6'd0, u_line[17:0], 3'd0}) :
                                                 (ROM_BASE  + {7'd0, u_line[16:0], 3'd0});
            if (u_kind == 2'b00) begin
                c_cmd <= 3'b000;
                c_wdf_wren <= 1'b1;
                c_wdf_data <= {8{u_data[7:0], u_data[15:8]}};
                c_wdf_mask <= 16'hFFFF & ~(({14'd0, u_be[0], u_be[1]}) << {u_w, 1'b0});
            end else begin
                c_cmd <= 3'b001;
                c_wdf_wren <= 1'b0;
            end
            if (c_en && c_rdy) begin
                c_en <= 1'b0; c_wdf_wren <= 1'b0;
                if (u_kind == 2'b00) us <= U_IDLE;
                else begin b_idx <= hidx(u_line); us <= U_WAITR; end
            end
        end
        U_WAITR: if (c_rd_valid) begin
            if (u_lat > ui_lat_max) ui_lat_max <= u_lat;
            if (u_lat > 16'd40 && ui_lat_gt != 16'hFFFF) ui_lat_gt <= ui_lat_gt + 16'd1;
            b_line <= swap_line(c_rd_data);
            crit <= swap_line(c_rd_data) >> (16 * u_w);
            b_we <= 1'b1;
            fill_tgl <= ~fill_tgl;
            us <= U_IDLE;
        end
        default: us <= U_IDLE;
        endcase
    end
endmodule
