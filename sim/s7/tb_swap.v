// S15: floppy swap race, gateware side. A model of the IWM's write path (a sector = 8 words written into the disk region, then a commit pulse) is run against se_fdd +
// se_dskgate while the application swaps disks. The cases:
//  1. disk in: a sector is written and committed (passes).
//  2. a sector is half written (4 words) when the old disk is taken out (mount event); the application writes the NEW image into the slot (modelled by `slot` words);
//     the machine then finishes the old sector: the late words must NOT change the slot and the commit must not be logged.
//  3. after the new disk is inserted a sector written is accepted again.
// With the gate off (parameter EN = 0, `control`) case 2 corrupts the slot and logs a commit: the bench must then FAIL.
`timescale 1ns / 1ps
module tb_swap;
    parameter EN = 1;
    reg clk = 0; always #15 clk = ~clk;
    reg rst = 1, tgl = 0; reg [2:0] mode = 3'd6;
    wire [1:0] ins, i8, ms, wp; wire fl; wire [15:0] ni, ne;
    reg we = 0, commit = 0; reg [1:0] reg_hi = 2'b01; reg [15:0] wdat = 0;
    wire we_g, commit_g, commit_xg;
    reg sel_ext = 0, commit_x = 0; reg [1:0] insx = 2'b00;      // S16: external drive
    se_fdd #(.GAP(300), .FLUSH(50)) d (.clk(clk), .rst(rst), .mode(mode), .wp_set(1'b0), .mount_tgl(tgl), .eject_m(2'b00), .m_edge(1'b1), .peer_recent(1'b0), .peer_pend(1'b0), .recent_o(), .pend_o(), .insertDisk(ins), .img800k(i8), .mediaSides(ms),
                                        .writeProtect(wp), .flush_o(fl), .st_inserts(ni), .st_ejects(ne));
    se_dskgate #(.EN(EN)) g (.reg_hi(reg_hi), .we(we), .commit(commit), .ins(ins[0]), .sel_ext(sel_ext), .ins_x(insx[1]), .commit_x(commit_x), .we_g(we_g), .commit_g(commit_g), .commit_xg(commit_xg));
    reg [15:0] slot [0:15]; integer k, commits = 0, xcommits = 0, errs = 0;
    always @(posedge clk) begin
        if (we_g && reg_hi == 2'b01) slot[k] <= wdat;
        if (commit_g) commits <= commits + 1;
        if (commit_xg) xcommits <= xcommits + 1;
    end
    task word(input integer idx, input [15:0] v);
        begin k = idx; wdat = v; we = 1; @(posedge clk); we = 0; @(posedge clk); end
    endtask
    task pulse; begin commit = 1; @(posedge clk); commit = 0; @(posedge clk); end endtask
    integer i, c0;
    initial begin
        for (i = 0; i < 16; i = i + 1) slot[i] = 16'h0000;
        repeat (5) @(posedge clk); rst = 0;
        i = 0; while (ins[0] !== 1'b1 && i < 3000) begin @(posedge clk); i = i + 1; end
        if (ins[0] !== 1'b1) begin errs = errs + 1; $display("FAIL setup: disk not inserted"); end
        // 1. a whole sector with the disk in
        for (i = 0; i < 8; i = i + 1) word(i, 16'hA000 + i);
        pulse;
        if (slot[7] !== 16'hA007 || commits !== 1) begin errs = errs + 1; $display("FAIL case 1: slot[7] %h commits %0d", slot[7], commits); end
        // 2. half a sector of the OLD disk, then the mount event (disk out), the app writes the NEW image into the slot, the machine finishes the old sector
        for (i = 0; i < 4; i = i + 1) word(i, 16'hB000 + i);
        tgl = ~tgl; repeat (6) @(posedge clk);
        if (ins[0] !== 1'b0) begin errs = errs + 1; $display("FAIL case 2: disk did not go out"); end
        for (i = 0; i < 8; i = i + 1) slot[i] = 16'hC000 + i;                       // the application's new image (backdoor write)
        c0 = commits;
        for (i = 4; i < 8; i = i + 1) word(i, 16'hB000 + i);                         // the late words of the old sector
        pulse;
        if (slot[4] !== 16'hC004 || slot[7] !== 16'hC007) begin errs = errs + 1; $display("FAIL case 2: the old sector's late words reached the new image (slot[4] %h slot[7] %h)", slot[4], slot[7]); end
        else $display("S15 swap: late words of the old disk's sector dropped (slot[4] %h slot[7] %h)", slot[4], slot[7]);
        if (commits !== c0) begin errs = errs + 1; $display("FAIL case 2: the old sector's commit was logged against the new image"); end
        else $display("S15 swap: its commit was not logged");
        // 3. the new disk is in: a write goes through again
        i = 0; while (ins[0] !== 1'b1 && i < 3000) begin @(posedge clk); i = i + 1; end
        if (ins[0] !== 1'b1) begin errs = errs + 1; $display("FAIL case 3: the new disk did not come in"); end
        word(3, 16'hD003); pulse;
        if (slot[3] !== 16'hD003 || commits !== c0 + 1) begin errs = errs + 1; $display("FAIL case 3: a write with the new disk in was dropped (slot[3] %h commits %0d)", slot[3], commits); end
        else $display("S15 swap: write with the new disk in accepted");
        // 4. S16, the external drive: internal disk IN, external drive empty: a write / commit that belongs to the external drive (sel_ext) must be dropped; with the external
        //    disk in it passes; the internal drive's writes are not affected by the external drive's state
        sel_ext = 1; insx = 2'b00; c0 = xcommits;
        word(9, 16'hE009); commit_x = 1; @(posedge clk); commit_x = 0; @(posedge clk);
        if (slot[9] === 16'hE009 || xcommits !== c0) begin errs = errs + 1; $display("FAIL case 4: external drive empty, but its write / commit went through (slot[9] %h x %0d)", slot[9], xcommits); end
        else $display("S16 swap: external drive empty: write and commit dropped");
        insx = 2'b10;
        word(9, 16'hE109); commit_x = 1; @(posedge clk); commit_x = 0; @(posedge clk);
        if (slot[9] !== 16'hE109 || xcommits !== c0 + 1) begin errs = errs + 1; $display("FAIL case 4: external disk in, write dropped (slot[9] %h x %0d)", slot[9], xcommits); end
        else $display("S16 swap: external disk in: write and commit accepted");
        sel_ext = 0; insx = 2'b00; word(10, 16'hF00A);                              // internal drive's write is unaffected
        if (slot[10] !== 16'hF00A) begin errs = errs + 1; $display("FAIL case 4: internal write dropped because the external drive is empty"); end
        $display("S15 swap EN=%0d: %0s", EN, errs == 0 ? "PASS" : "FAIL");
        $finish;
    end
endmodule
