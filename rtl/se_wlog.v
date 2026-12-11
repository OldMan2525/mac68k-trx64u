// S14: dirty log of the floppy write-back. MacPlus' write path (floppy.v: IWM bytes -> floppy_track_decoder -> floppy_write_committer) writes each decoded
// sector into the disk staging region of the memory bus (= the DDR2 slot, through se_mem) and pulses dskCommitDone with `dskCommitAddr` = the image byte
// offset of the sector. This module turns that pulse into the base application's window-slot dirty log (coreapp/src/winslot.cc: a FIFO of {track, drive}
// the application pops, then writes the logged track's bytes from the slot to the file): the "track" is a 5120-byte slab of the image = 10 sectors
// (sector / 10; the 800K image is 160 slabs, the base's WIN_TRACKS_MAX), the drive is always 0.
//   clk (machine clock): commit, caddr[21:9] = sector. A 64 deep asynchronous FIFO carries the slab numbers to rclk (cpu_clk), where se_regs reads
//   the head (rtrack, valid while !rempty; after `rd` wait two rclk) and pops it. A full FIFO sets a sticky overflow bit: the application then treats every
//   slab as dirty (winslot.cc mark_all_dirty); it is cleared by a toggle from rclk (ovf_clr_tgl), seen in the machine domain when the machine runs.
//   S16: two drives share the log: `drv` (0 = internal, 1 = external, valid with `commit`) travels with the slab number; `rdrive` is the head's drive (DLOG_DRIVE).
//   st_commits counts sectors the Mac wrote (machine clock, for the overlay / STAT_SEL).
`timescale 1ns / 1ps
module se_wlog (
    input  wire        clk,
    input  wire        rst,
    input  wire        commit,
    input  wire        drv,
    input  wire [21:9] caddr,
    output reg  [15:0] st_commits = 16'd0,
    // rclk side (cpu_clk)
    input  wire        rclk,
    input  wire        rrst,
    input  wire        rd,
    output wire        rempty,
    output wire [7:0]  rtrack,
    output wire        rdrive,
    output wire        rovf,
    input  wire        ovf_clr_tgl
);
    // sector / 10 for sectors 0..1599 (x 6554 >> 16 is exact below 16384 sectors / 10 granularity)
    wire [23:0] prod = {13'd0, caddr[19:9]} * 24'd6554;
    wire [7:0]  trk  = prod[23:16];
    reg         c_q = 1'b0;
    reg  [7:0]  t_q = 8'd0;
    reg         d_q = 1'b0;
    reg         ovf = 1'b0;
    (* ASYNC_REG = "TRUE" *) reg [2:0] oc_s = 3'b000;
    (* ASYNC_REG = "TRUE" *) reg [1:0] ov_s = 2'b00;
    wire full;
    always @(posedge clk) begin
        c_q <= commit && !rst; t_q <= trk; d_q <= drv;
        oc_s <= {oc_s[1:0], ovf_clr_tgl};
        if (oc_s[2] ^ oc_s[1]) ovf <= 1'b0;
        if (c_q) begin
            st_commits <= st_commits + 16'd1;
            if (full) ovf <= 1'b1;
        end
        if (rst) begin ovf <= 1'b0; st_commits <= 16'd0; end
    end
    always @(posedge rclk) ov_s <= {ov_s[0], ovf};
    assign rovf = ov_s[1];
    wire [8:0] q_rd;
    assign rtrack = q_rd[7:0];
    assign rdrive = q_rd[8];
    se_afifo_rr #(.W(9), .AW(6)) q (.wclk(clk), .wrst(1'b0), .wr(c_q), .wdata({d_q, t_q}), .full(full), .rclk(rclk), .rrst(rrst), .rd(rd), .rdata(q_rd), .empty(rempty));
endmodule
