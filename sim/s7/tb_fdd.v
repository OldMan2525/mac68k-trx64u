// S7/S14 check 1: se_fdd levels. Insert after FLUSH + GAP machine edges (800K: img800k = mediaSides = 1), a mount event (toggle) = out at once, back in only after the
// disk has been OUT for GAP machine edges (S14: counted in machine time: a Freeze, m_edge = 0, must not shorten it), mode 1 (400K), a machine eject = out and stays
// out, mode 0 = nothing inserted, writeProtect (S14): mode[2] (file writable) and the live wp_set level, diskEject level (S9b), flush_o length.
`timescale 1ns / 1ps
module tb_fdd;
    reg clk = 0; always #15 clk = ~clk;
    reg rst = 1; reg [2:0] mode = 3'd6; reg tgl = 0; reg [1:0] ej = 0; reg wps = 0;
    reg frozen = 0;                                    // the machine does not run: no m_edge
    wire me = ~frozen;
    wire [1:0] ins, i8, ms, wp; wire fl; wire [15:0] ni, ne;
    parameter GAP = 400; localparam FLUSH = 100;
    se_fdd #(.GAP(GAP), .FLUSH(FLUSH)) d (.clk(clk), .rst(rst), .mode(mode), .wp_set(wps), .mount_tgl(tgl), .eject_m(ej), .m_edge(me), .peer_recent(1'b0), .peer_pend(1'b0), .recent_o(), .pend_o(), .insertDisk(ins), .img800k(i8), .mediaSides(ms),
                                           .writeProtect(wp), .flush_o(fl), .st_inserts(ni), .st_ejects(ne));
    integer errs = 0, flc = 0;
    always @(posedge clk) if (fl) flc = flc + 1;
    // expect: insert level, size/sides bit, write-protect (11 locked / 00 writable)
    task expect_(input [255:0] n, input [1:0] i, input [1:0] a8, input [1:0] w);
        begin
            if (ins !== i || (i[0] && (i8[0] !== a8[0] || ms[0] !== a8[0] || wp !== w)) || ins[1] !== 1'b0) begin errs = errs + 1; $display("FAIL %0s: ins %b img800k %b sides %b wp %b", n, ins, i8, ms, wp); end
            else $display("S7 fdd %0s: ins %b img800k %b sides %b wp %b ok", n, ins, i8, ms, wp);
        end
    endtask
    task wait_ins(input [1:0] want, input integer maxclk, output integer n);
        begin n = 0; while (ins !== want && n < maxclk) begin @(posedge clk); n = n + 1; end end
    endtask
    integer n1, t0, tr;
    initial begin
        repeat (5) @(posedge clk); rst = 0;
        repeat (400) @(posedge clk); expect_("before FLUSH + GAP", 2'b00, 2'b00, 2'b11);
        repeat (400) @(posedge clk); expect_("800K inserted, file writable", 2'b01, 2'b01, 2'b00);
        if (flc < FLUSH || flc > FLUSH + 10) begin errs = errs + 1; $display("FAIL flush length %0d", flc); end
        // write protect: the live setting and the file's flag
        wps = 1; repeat (10) @(posedge clk); expect_("wp_set = locked, no event", 2'b01, 2'b01, 2'b11);
        wps = 0; repeat (10) @(posedge clk); expect_("wp_set = off", 2'b01, 2'b01, 2'b00);
        // a mount event with the disk in: out at once, the Mac must see it out for GAP machine edges
        tgl = ~tgl; repeat (10) @(posedge clk); expect_("mount event: out", 2'b00, 2'b00, 2'b11);
        repeat (GAP - 80) @(posedge clk); expect_("mount event: still out inside the gap", 2'b00, 2'b00, 2'b11);
        wait_ins(2'b01, 2000, n1); expect_("mount event: in", 2'b01, 2'b01, 2'b00);
        if (n1 > 200) begin errs = errs + 1; $display("FAIL insert came %0d clocks late", n1); end
        // the same with the machine frozen (the menu is open) for 5000 base clocks: the disk must stay out until GAP machine edges have passed
        tgl = ~tgl; repeat (5) @(posedge clk); frozen = 1; repeat (5000) @(posedge clk); expect_("frozen: out, no machine edge seen", 2'b00, 2'b00, 2'b11);
        frozen = 0; repeat (GAP - 150) @(posedge clk); expect_("resumed: still out (gap counts machine edges)", 2'b00, 2'b00, 2'b11);
        wait_ins(2'b01, 2000, n1); expect_("resumed: in after the gap", 2'b01, 2'b01, 2'b00);
        // out -> in event pair of the app (eject event, a long file write, mount event): the second event does not shorten the gap, and an out time that is long
        // enough gives the insert right after the flush
        mode = 3'd0; repeat (5) @(posedge clk); expect_("app eject (mode 0): out", 2'b00, 2'b00, 2'b11);
        repeat (3000) @(posedge clk); mode = 3'd6; repeat (5) @(posedge clk);
        t0 = 0; wait_ins(2'b01, 2000, n1);
        if (n1 < FLUSH || n1 > FLUSH + 20) begin errs = errs + 1; $display("FAIL disk out long enough: insert after %0d clocks, expected about FLUSH", n1); end
        expect_("long out, then mode: in after the flush", 2'b01, 2'b01, 2'b00);
        // eject immediately followed by a mount event (the file write was short): the insert must wait for the removal time, not restart it
        mode = 3'd0; repeat (50) @(posedge clk); mode = 3'd6; repeat (5) @(posedge clk); wait_ins(2'b01, 4000, n1);
        if (n1 < GAP - 100) begin errs = errs + 1; $display("FAIL quick eject + mount: in after %0d clocks (gap %0d)", n1, GAP); end
        expect_("quick eject + mount: in after the gap", 2'b01, 2'b01, 2'b00);
        // mode 1 (400K), file read only (mode[2] = 0)
        mode = 3'd1; repeat (20) @(posedge clk); expect_("mode 400K: out", 2'b00, 2'b00, 2'b11);
        wait_ins(2'b01, 4000, n1); expect_("400K inserted, read only file", 2'b01, 2'b00, 2'b11);
        // the Mac ejects: out and stays out
        ej = 2'b01; repeat (3) @(posedge clk); ej = 0; repeat (1000) @(posedge clk); expect_("Mac ejected", 2'b00, 2'b00, 2'b11);
        tgl = ~tgl; wait_ins(2'b01, 4000, n1); expect_("remount after eject", 2'b01, 2'b00, 2'b11);
        // S9b: diskEject is a LEVEL that stays up while the drive is empty; a mount event inside it must insert once the level has fallen and the disk must stay in
        mode = 3'd6; repeat (5) @(posedge clk); wait_ins(2'b01, 4000, n1); repeat (200) @(posedge clk); expect_("setup: 800K in", 2'b01, 2'b01, 2'b00);
        ej = 2'b01; repeat (20) @(posedge clk); expect_("Mac eject (level): out", 2'b00, 2'b00, 2'b11);
        tgl = ~tgl; repeat (3000) @(posedge clk); expect_("mount inside the eject level: still out", 2'b00, 2'b00, 2'b11);
        ej = 2'b00; wait_ins(2'b01, 4000, n1); expect_("eject level fell: in on the first try", 2'b01, 2'b01, 2'b00);
        repeat (3000) @(posedge clk); expect_("... and stays in", 2'b01, 2'b01, 2'b00);
        if (ne != 16'd2) begin errs = errs + 1; $display("FAIL ejects %0d, expected 2", ne); end
        ej = 2'b01; repeat (3) @(posedge clk); expect_("a second Mac eject is seen", 2'b00, 2'b00, 2'b11); ej = 2'b00;
        // reset (HOLD): out, flush asserted for the whole reset, gap restarts
        rst = 1; repeat (200) @(posedge clk); if (!fl) begin errs = errs + 1; $display("FAIL flush_o not high in reset"); end
        rst = 0; repeat (300) @(posedge clk); expect_("after reset: out inside the gap", 2'b00, 2'b00, 2'b11);
        wait_ins(2'b01, 4000, n1); expect_("after reset: in", 2'b01, 2'b01, 2'b00);
        mode = 3'd0; repeat (700) @(posedge clk); expect_("mode 0", 2'b00, 2'b00, 2'b11);
        $display("S7 fdd: %0d inserts, %0d ejects, %0s", ni, ne, errs == 0 ? "PASS" : "FAIL");
        $finish;
    end
endmodule
