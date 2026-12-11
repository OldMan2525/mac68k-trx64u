// S17: the Mac's PRAM (patched MacPlus rtc.v: load port, read port, write counter). The RTC's 3-wire serial protocol is driven as the ROM does (VIA PB0..2):
//  1. defaults: all 20 bytes read back through the protocol (0x10..0x1F and 0x08..0x0B) = the ROM's initial values (ram[0] = A8 = "PRAM valid")
//  2. the Mac writes a pattern (cmd 0x38.. style, 20 writes): pram_o shows it, pram_wcnt counts 20
//  3. a machine reset (warm restart): PRAM and write counter unchanged, the clock (secs) keeps counting
//  4. restore: pram_ld with a stored image (also while the machine is in reset): protocol reads give the image
//  5. zap: pram_ld with zeros: ram[0] != A8 (the ROM re-initialises), pram_o all zero
//  6. the clock from the C64U (timestamp, loaded once at the first release) is untouched by loads and by the PRAM writes
// Control (-DCTRL): the restore pulse is dropped -> step 4 must FAIL.
`timescale 1ns / 1ps
module tb_pram;
    reg clk = 0; always #16 clk = ~clk;
    reg reset = 1, cs = 1, ck = 0, di = 0, ld = 0; reg [32:0] ts = 33'd1000000000; reg [159:0] pi = 160'd0;
    wire dout; wire [159:0] po; wire [7:0] wc;
    rtc u (.clk(clk), .reset(reset), .timestamp(ts), ._cs(cs), .ck(ck), .dat_i(di), .dat_o(dout), .pram_ld(ld), .pram_i(pi), .pram_o(po), .pram_wcnt(wc));
    integer errs = 0, i, j; reg [7:0] v; reg [159:0] img, defs;
    task tick(input integer n); begin repeat (n) @(posedge clk); end endtask
    task sendbit(input b); begin di = b; tick(4); ck = 1; tick(4); ck = 0; tick(4); end endtask
    task sendbyte(input [7:0] x); integer k; begin for (k = 7; k >= 0; k = k - 1) sendbit(x[k]); end endtask
    task readbyte(output [7:0] x); integer k; begin x = 0; for (k = 7; k >= 0; k = k - 1) begin di = 0; tick(4); x[k] = dout; ck = 1; tick(4); ck = 0; tick(4); end end endtask
    // PRAM address a (0..19): 0..15 = 0x10 + a, 16..19 = 0x08 + (a - 16)
    function [4:0] pa(input integer a); pa = (a < 16) ? (5'h10 + a) : (5'h08 + a - 16); endfunction
    task wr_pram(input integer a, input [7:0] d); begin cs = 0; tick(4); sendbyte({1'b0, pa(a), 2'b01} ); sendbyte(d); cs = 1; tick(8); end endtask
    task rd_pram(input integer a, output [7:0] d); begin cs = 0; tick(4); sendbyte({1'b1, pa(a), 2'b01}); readbyte(d); cs = 1; tick(8); end endtask
    task check_all(input [159:0] want, input [255:0] what); begin
        for (j = 0; j < 20; j = j + 1) begin rd_pram(j, v); if (v !== want[8*j +: 8]) begin errs = errs + 1; $display("FAIL %0s: byte %0d protocol %02h want %02h", what, j, v, want[8*j +: 8]); end end
        if (po !== want) begin errs = errs + 1; $display("FAIL %0s: pram_o %h want %h", what, po, want); end
    end endtask
    task do_load(input [159:0] d); begin pi = d; tick(2);
`ifndef CTRL
        ld = 1; tick(1); ld = 0;
`endif
        tick(4); end endtask
    initial begin
        tick(4); reset = 0; tick(4);
        defs = {8'h6C, 8'h00, 8'h88, 8'h03, 8'h00, 8'h63, 8'h02, 8'h00, 8'h00, 8'h00, 8'h00, 8'h00, 8'h0A, 8'hCC, 8'h0A, 8'hCC, 8'h22, 8'h00, 8'h00, 8'hA8};
        // 1. defaults through the protocol
        check_all(defs, "defaults");
        if (wc !== 8'd0) begin errs = errs + 1; $display("FAIL: write counter %0d before any write", wc); end
        $display("S17 pram: defaults read back through the serial protocol (ram[0] = %02h)", po[7:0]);
        // 2. the Mac writes a pattern
        for (i = 0; i < 20; i = i + 1) begin img[8*i +: 8] = 8'h40 + 3 * i; wr_pram(i, img[8*i +: 8]); end
        check_all(img, "after Mac writes");
        if (wc !== 8'd20) begin errs = errs + 1; $display("FAIL: write counter %0d after 20 writes", wc); end else $display("S17 pram: 20 Mac writes: pram_o = the pattern, counter = %0d", wc);
        // 6a. the clock: first release loaded timestamp + 2082844800 (low byte); read secs byte 0 through the protocol
        cs = 0; tick(4); sendbyte(8'h81); readbyte(v); cs = 1; tick(8);
        if (v !== ((33'd1000000000 + 33'd2082844800) & 8'hFF)) begin errs = errs + 1; $display("FAIL: secs byte0 %02h", v); end
        // 3. warm restart: reset pulse
        reset = 1; tick(20); reset = 0; tick(20);
        check_all(img, "after reset");
        if (wc !== 8'd20) begin errs = errs + 1; $display("FAIL: counter changed by a reset (%0d)", wc); end else $display("S17 pram: machine reset: PRAM and counter kept");
        // 4. restore a stored image while the machine is in reset
        for (i = 0; i < 20; i = i + 1) begin img[8*i +: 8] = 8'hC0 ^ (8'h11 * i); end
        reset = 1; tick(4); do_load(img); reset = 0; tick(20);
        check_all(img, "after restore");
        $display("S17 pram: restore from the register image: protocol reads = the image");
        // 5. zap
        do_load(160'd0);
        check_all(160'd0, "after zap");
        if (po[7:0] === 8'hA8) begin errs = errs + 1; $display("FAIL: zap left the valid marker"); end else $display("S17 pram: zap: PRAM all zero, no A8 marker (the ROM re-initialises)");
        // 6b. the clock is still the one loaded at the start (low byte, within a second of machine time = unchanged here)
        cs = 0; tick(4); sendbyte(8'h81); readbyte(v); cs = 1; tick(8);
        if (v !== ((33'd1000000000 + 33'd2082844800) & 8'hFF)) begin errs = errs + 1; $display("FAIL: secs byte0 %02h after loads", v); end else $display("S17 pram: the clock from the C64U time is untouched by the loads (secs byte0 %02h)", v);
        $display("S17 pram: %0s", errs == 0 ? "PASS" : "FAIL");
        $finish;
    end
endmodule
