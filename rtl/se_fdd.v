// S7/S14: floppy "inserter" of the Mac SE port. Written for this project (role of atarist-trx64u st_fdd.v, but much thinner: MacPlus_MiSTer does NOT
// get its disk from an sd_* interface at run time. Its floppy_loader copies the image into the "disk staging" region of the machine's memory bus
// once, at mount (image at byte offset 0x100000 of the region, `DSK_INT_BYTE_OFF`, big endian words = the file's bytes in order), and the IWM
// side (floppy.v + floppy_track_encoder.v, UNCHANGED, GCR-encoding a track on the fly from those bytes) reads it back through the same bus,
// dskReadAddrInt / dskReadAckInt. In this port the staging region is se_mem's DISK_BASE (DDR2): the HOST (app) writes the .dsk file into the
// window slot that is DISK_BASE + 1 MB (byte 0x100000 of the region = machine word 0x280000 = se_mem DISK_BASE + 0x80000 words) in file order, and
// this module only does what floppy_loader's `done` + MacPlus.sv's dsk_int_ds/ss logic do: the insert / size / sidedness / write-protect LEVELS.
//   mode[1:0]   quasi static (register): 0 = no disk, 1 = 409,600 byte (400K, single sided) image, 2 = 819,200 byte (800K, double sided) image
//   mode[2]     (S14) the image may be written (the file is writable). With it 0 writeProtect = 11 (the Mac sees a locked disk).
//   wp_set      (S14, register, live) the "write protect" setting: 1 = locked whatever the file says (a flipped tab: no event, takes effect at once)
//   mount_tgl   toggles when the host has (re)written the image: eject, flush the cache, insert again (a change of `mode` alone also counts as an event)
//   eject_m     diskEject[1:0] of the machine (a LEVEL for ~1 s after the Mac ejected: see S9b below); the disk stays out until the next mount event
//   m_edge      (S14) one pulse per MACHINE clock edge (se_ce.ce): the time the disk has been out is counted in machine time, so a Freeze (the menu is open, no
//               machine edge) can not make the removal invisible to the Mac.
//   flush_o     high while the disk is out after an event (>= FLUSH base clocks): OR it into se_mem.flush, so the cache does not hold stale lines of
//               the old image (the host wrote DDR2 behind the cache). The machine is paused while flush is high (se_ce pause).
//   Writes (S14): MacPlus' write path is in the machine (floppy.v: IWM bytes -> floppy_track_decoder -> floppy_write_committer writes the decoded sector into the
//   disk staging region through the memory bus, i.e. into the DDR2 slot, and pulses dskCommitDone); only the write-protect level was missing here (it was 11).
//   S9b (remount after an eject by the Mac): floppy.v's diskEject is NOT a pulse but a LEVEL: a timer of 0xFFFFFF cep clocks (about 0.5-1 s) that
//   counts down only while insertDisk is low, and that FREEZES (diskEject stays 1) while insertDisk is high. A mount while that level was still up
//   inserted the disk, and the eject test below saw the level with insertDisk = 1 and took it out again at once (the user had to mount twice).
//   The insert waits until diskEject has fallen.
//   S14 (the "bomb after a floppy switch"): the Mac must SEE the old disk go before it is given another one. The old gap (DELAY = 65536 base clocks = 1.9 ms,
//   counted in base time) is shorter than the Mac's disk-in-drive poll (a VBL, 16.7 ms, and the .Sony driver looks even less often) and, with the menu open
//   (Freeze: the machine does not run, the base clock does), the whole out-and-in passes without the machine seeing it: the Mac keeps the old volume's
//   catalog / bitmap in memory while the sectors under it changed = garbage, bombs ("stack collision with heap", address errors). Now the disk stays out for
//   GAP MACHINE edges (default 12.5 M = 0.4 s of Mac time; it counts only while the machine runs) from the moment it was taken out (an event or the Mac's
//   own eject), counted in `outc`. At reset it starts again from 0 (the ROM's drive probe comes seconds after a start). The insert needs: the event's flush
//   done (FLUSH base clocks), outc >= GAP, diskEject low, and (S17) the other drive neither pending nor inserted less than STAG machine edges ago. A second event while one is pending restarts the flush only (the removal time stays).
// S17 (two drives): two mounts made back to back with the menu open (machine stopped) both waited out their GAP in machine time and then inserted in the SAME machine
//   edge: the Mac saw two disks arrive at once (the user's "stack collision with heap"). The inserters now take turns: drive 1 (peer_pend tied 0) waits only while drive 2 was
//   inserted less than STAG ago; drive 2 waits while drive 1 is pending or was inserted less than STAG ago. No deadlock: recent_o only follows an insert.
// clk = the ungated base clock; the outputs are levels that change a few times per minute and are read in the machine clock domain (same
// clock source, synchronous: no CDC logic; the 1-machine-clock eject pulse is seen by at least one base edge).
`timescale 1ns / 1ps
module se_fdd #(
    parameter integer GAP   = 12500000,      // machine edges the disk stays out before it is inserted again (0.4 s at 31.3344 MHz)
    parameter integer FLUSH = 4096,          // base clocks of flush_o after an event
    parameter integer STAG  = 8000000        // S17: machine edges (0.25 s) during which this drive counts as "just inserted" for the other drive
) (
    input  wire        clk,
    input  wire        rst,
    input  wire [2:0]  mode,
    input  wire        wp_set,
    input  wire        mount_tgl,
    input  wire [1:0]  eject_m,
    input  wire        m_edge,
    input  wire        peer_recent,           // S17: the other drive was inserted less than STAG machine edges ago
    input  wire        peer_pend,             // S17: the other drive has an insert pending (tie 0 on the drive that goes first)
    output wire        recent_o,
    output wire        pend_o,
    output reg  [1:0]  insertDisk = 2'b00,
    output reg  [1:0]  img800k = 2'b00,
    output reg  [1:0]  mediaSides = 2'b00,
    output wire [1:0]  writeProtect,
    output wire        flush_o,
    output reg  [15:0] st_inserts = 16'd0,
    output reg  [15:0] st_ejects = 16'd0
);
    (* ASYNC_REG = "TRUE" *) reg [2:0] t_s = 3'b000;
    (* ASYNC_REG = "TRUE" *) reg [2:0] m_a = 3'd0, m_b = 3'd0;
    (* ASYNC_REG = "TRUE" *) reg [1:0] w_s = 2'b11;
    reg [2:0] m_q = 3'd0;
    reg [15:0] fcnt = 16'd0;                  // base clocks since the event (flush time)
    reg [24:0] outc = 25'd0;                  // machine edges the disk has been out (saturates at GAP)
    reg        pend = 1'b1;                   // an insert is due (at reset: yes)
    reg [23:0] stc = STAG;                    // S17: machine edges since this drive's last insert (saturates at STAG)
    assign recent_o = (stc < STAG);
    assign pend_o = pend;
    reg        wren = 1'b0;                   // latched at the insert: the image may be written
    assign writeProtect = (wren && !w_s[1]) ? 2'b00 : 2'b11;
    assign flush_o = pend && (fcnt < FLUSH);
    wire ev = (t_s[2] ^ t_s[1]) || (m_b != m_q);
    wire gap_ok = (outc >= GAP);
    always @(posedge clk) begin
        t_s <= {t_s[1:0], mount_tgl};
        m_a <= mode; m_b <= m_a; m_q <= m_b;
        w_s <= {w_s[0], wp_set};
        if (rst) begin
            insertDisk <= 2'b00; img800k <= 2'b00; mediaSides <= 2'b00; pend <= 1'b1; fcnt <= 16'd0; outc <= 25'd0; wren <= 1'b0; stc <= STAG;
            st_inserts <= 16'd0; st_ejects <= 16'd0;
        end else begin
            if (!insertDisk[0] && m_edge && !gap_ok) outc <= outc + 25'd1;
            if (m_edge && stc < STAG) stc <= stc + 24'd1;
            if (ev) begin                                              // a mount event: out now, in again after GAP machine edges
                if (insertDisk[0]) outc <= 25'd0;
                insertDisk[0] <= 1'b0; pend <= 1'b1; fcnt <= 16'd0;
            end else if (pend) begin
                if (fcnt < FLUSH) fcnt <= fcnt + 16'd1;
                else if (gap_ok && !eject_m[0] && !peer_recent && !peer_pend) begin   // flushed, out long enough, the Mac's eject level fallen, the other drive not mid-insert (S17)
                    pend <= 1'b0;
                    if (m_b[1:0] != 2'd0) begin
                        insertDisk[0] <= 1'b1; img800k[0] <= (m_b[1:0] == 2'd2); mediaSides[0] <= (m_b[1:0] == 2'd2);
                        wren <= m_b[2];
                        st_inserts <= st_inserts + 16'd1;
                        if (m_b[1:0] != 2'd0) stc <= 24'd0;
                    end
                end
            end
            if (eject_m[0] && insertDisk[0]) begin insertDisk[0] <= 1'b0; outc <= 25'd0; st_ejects <= st_ejects + 16'd1; end   // the Mac took it out
        end
    end
endmodule
