// S17: two floppy drives, two mounts back to back with no machine time between them (the menu open: the user's "stack collision with heap" after mounting two floppies
// in a row). Two se_fdd wired as in macse_core (drive 1 peer_pend 0, drive 2 waits for drive 1's pend and its recent window). Both mount events land on the same base clock
// while the machine is stopped (m_edge = 0); then the machine runs. Required: the two inserts are at least STAG machine edges apart, both disks do come in, in order
// (drive 1 first), and a later single mount of drive 2 alone is not delayed. Control (STAG=0 = the old behaviour, no peer wait): both insert on the same edge -> FAIL.
`timescale 1ns / 1ps
module tb_stag;
    parameter STAG = 400, MINSEP = 400;
    reg clk = 0; always #15 clk = ~clk;
    reg rst = 1, t1 = 0, t2 = 0, me = 0; reg [2:0] md1 = 3'd6, md2 = 3'd6;
    wire [1:0] i1, i2, a1, a2, s1, s2, w1, w2; wire f1, f2; wire [15:0] n1, e1, n2, e2; wire rc1, rc2, pe1, pe2;
    se_fdd #(.GAP(300), .FLUSH(50), .STAG(STAG)) d1 (.clk(clk), .rst(rst), .mode(md1), .wp_set(1'b0), .mount_tgl(t1), .eject_m(2'b00), .m_edge(me), .peer_recent(rc2), .peer_pend(1'b0),
        .recent_o(rc1), .pend_o(pe1), .insertDisk(i1), .img800k(a1), .mediaSides(s1), .writeProtect(w1), .flush_o(f1), .st_inserts(n1), .st_ejects(e1));
    se_fdd #(.GAP(300), .FLUSH(50), .STAG(STAG)) d2 (.clk(clk), .rst(rst), .mode(md2), .wp_set(1'b0), .mount_tgl(t2), .eject_m(2'b00), .m_edge(me), .peer_recent(rc1), .peer_pend(pe1),
        .recent_o(rc2), .pend_o(pe2), .insertDisk(i2), .img800k(a2), .mediaSides(s2), .writeProtect(w2), .flush_o(f2), .st_inserts(n2), .st_ejects(e2));
    integer errs = 0, medges = 0, m1 = -1, m2 = -1, k;
    always @(posedge clk) if (me) medges <= medges + 1;
    reg p1 = 0, p2 = 0;
    always @(posedge clk) begin
        if (i1[0] && !p1) m1 <= medges; if (i2[0] && !p2) m2 <= medges;
        p1 <= i1[0]; p2 <= i2[0];
    end
    task run(input integer n); begin repeat (n) @(posedge clk); end endtask
    initial begin
        repeat (5) @(posedge clk); rst = 0; me = 1; run(3000);
        if (!(i1[0] && i2[0])) begin errs = errs + 1; $display("FAIL setup: both disks should be in (%b %b)", i1[0], i2[0]); end
        // 1. the menu is open: the machine is stopped, both mount events at once
        me = 0; t1 = ~t1; t2 = ~t2; run(400);
        if (i1[0] || i2[0]) begin errs = errs + 1; $display("FAIL case 1: disks still in after the events"); end
        m1 = -1; m2 = -1; p1 = 0; p2 = 0; me = 1; run(6000);
        if (!(i1[0] && i2[0])) begin errs = errs + 1; $display("FAIL case 1: a disk did not come in (%b %b)", i1[0], i2[0]); end
        else if (m2 - m1 < MINSEP || m1 > m2) begin errs = errs + 1; $display("FAIL case 1: inserts %0d and %0d machine edges: only %0d apart (need >= %0d, drive 1 first)", m1, m2, m2 - m1, MINSEP); end
        else $display("S17 stag: back-to-back mounts: drive 1 in at machine edge %0d, drive 2 at %0d (%0d apart, >= %0d)", m1, m2, m2 - m1, MINSEP);
        // 2. drive 2 alone, long after: no extra wait beyond GAP
        t2 = ~t2; run(120); m1 = -1; m2 = -1; p2 = 0; k = medges; run(2000);
        if (!i2[0]) begin errs = errs + 1; $display("FAIL case 2: drive 2 alone did not come in"); end
        else if (m2 - k > 300 + 50 + 20) begin errs = errs + 1; $display("FAIL case 2: drive 2 alone was delayed (%0d edges)", m2 - k); end
        else $display("S17 stag: single mount of drive 2 not delayed (%0d edges)", m2 - k);
        // 3. drive 2 comes in, drive 1 is mounted while drive 2 is still "recent": drive 1 waits
        run(2000); m1 = -1; m2 = -1; t2 = ~t2; k = 0;
        while (m2 < 0 && k < 3000) begin @(posedge clk); k = k + 1; end
        run(5); t1 = ~t1; run(6000);
        if (!(i1[0] && i2[0])) begin errs = errs + 1; $display("FAIL case 3: a disk did not come in"); end
        else if (m1 - m2 < MINSEP) begin errs = errs + 1; $display("FAIL case 3: drive 2 in at %0d, drive 1 at %0d: too close", m2, m1); end
        else $display("S17 stag: drive 2 then drive 1: inserts at %0d and %0d", m2, m1);
        $display("S17 stag STAG=%0d: %0s", STAG, errs == 0 ? "PASS" : "FAIL");
        $finish;
    end
endmodule
