// S3 unit bench: se_mem + mig_ui_model (TRX tree host/sim) against a reference array. The "machine" is a model of the Mac bus cycle
// on the gated clock: busPhase p counts machine edges (ce = tick & ~stall & ~flush; tick random ~TICK_PCT % of base clocks, like an
// NCO that skips ticks), latch = (p == 3). At the machine edge A where p goes 3 -> 0 the machine presents a new request (or none) that
// it holds for the 4 edges of the bus cycle. Timing contract (sim/s2/s2_mem.sv): dout changes at machine edge A+2 and at no other base
// edge; flops see the old value at A+2, the new one at A+3 and A+4.
// Asserted, all must be 0: early (dout changed before A+2), data (read data wrong at A+3 / A+4), offedge (dout changed at a base
// edge that is not machine edge A+2), viol (se_mem's st_viol), cycles (st_cycles != requests issued).
// NOHOLD=1: negative control, the stall is ignored: the assertions MUST fire.
// Traffic: RAM uniform / hot set / video-like streams / write-heavy; disk region read+write; ROM reads, ROM writes (dropped);
// unmapped reads ($FFFF); byte-enable writes; idle cycles.
`timescale 1ns/1ps
module tb_se_mem;
    parameter NACC       = 1000000;
    parameter RD_LAT     = 8;
    parameter MISS_LAT   = 4;
    parameter STALL_PCT  = 3;
    parameter BURST_P10K = 30;
    parameter BURST_MAX  = 48;
    parameter TICK_PCT   = 92;        // 31.3344 / 34 MHz
    parameter SEED       = 1;
    parameter NOHOLD     = 0;

    localparam [26:0] RAM_BASE = 27'h0000000, DISK_BASE = 27'h0200000, ROM_BASE = 27'h0400000;

    reg clk = 0, ui_clk = 0;
    always #14.706 clk = ~clk;
    always #6.667 ui_clk = ~ui_clk;
    reg rst = 1, flush = 1;
    integer cyc = 0;
    always @(posedge clk) begin cyc <= cyc + 1; if (cyc == 10) rst <= 0; if (cyc == 2500) flush <= 0; end

    // random numbers (xorshift32, same in every simulator)
    reg [31:0] rs = 32'h2545F491 ^ SEED;
    task rnd(output [31:0] r);
        begin rs = rs ^ (rs << 13); rs = rs ^ (rs >> 17); rs = rs ^ (rs << 5); r = rs; end
    endtask

    wire        stall;
    reg         tick = 1;
    wire        ce = tick & ~(NOHOLD ? 1'b0 : stall) & ~flush;

    reg         m_latch = 1, m_oe = 0, m_we = 0;
    reg  [1:0]  m_ds = 0;
    reg [24:0]  m_addr = 0;
    reg [15:0]  m_din = 0;
    wire [15:0] dout;
    wire        take_o;

    wire ui_rst, calib;
    wire [26:0] c_addr; wire [2:0] c_cmd; wire c_en; wire [127:0] c_wdf_data; wire [15:0] c_wdf_mask; wire c_wdf_wren;
    wire [127:0] app_rd_data; wire app_rd_valid, app_rdy, app_wdf_rdy;
    wire [31:0] s_cycles, s_reads, s_miss, s_writes, s_pf, s_rowr, s_stalled, s_hold_clk, s_viol, s_age_max;

    reg [31:0] bs = 32'h1234567;
    reg        burst = 0; integer burst_n = 0;
    always @(posedge ui_clk) begin
        bs <= {bs[30:0], bs[31] ^ bs[21] ^ bs[1] ^ bs[0]};
        if (burst) begin if (burst_n <= 1) burst <= 0; burst_n <= burst_n - 1; end
        else if ((bs[13:0] % 10000) < BURST_P10K) begin burst <= 1; burst_n <= 1 + (bs[27:16] % BURST_MAX); end
    end
    wire c_is_rd = (c_cmd == 3'b001);
    mig_ui_model #(.MEM_WORDS(1 << 20), .RD_LAT(RD_LAT), .MISS(MISS_LAT), .STALL_PCT(STALL_PCT), .CALIB(100)) ddr (
        .ui_clk(ui_clk), .ui_rst(ui_rst), .calib_done(calib),
        .app_addr(c_addr), .app_cmd(c_cmd), .app_en(c_en & ~burst & (c_is_rd | app_wdf_rdy)), .app_rdy(app_rdy),
        .app_wdf_data(c_wdf_data), .app_wdf_mask(c_wdf_mask), .app_wdf_wren(c_wdf_wren & app_rdy & ~burst),
        .app_wdf_rdy(app_wdf_rdy), .app_rd_data(app_rd_data), .app_rd_data_valid(app_rd_valid));
    wire c_rdy = app_rdy & ~burst & (c_is_rd | app_wdf_rdy);

    se_mem #(.RAM_BASE(RAM_BASE), .DISK_BASE(DISK_BASE), .ROM_BASE(ROM_BASE)) dut (
        .clk(clk), .rst(rst), .flush(flush), .m_edge(ce), .stall(stall),
        .latch(m_latch), .oe(m_oe), .we(m_we), .ds(m_ds), .addr(m_addr), .din(m_din), .dout(dout),
        .take_o(take_o), .quiet(), .ui_idle(),
        .ui_clk(ui_clk), .ui_rst(ui_rst | ~calib), .c_addr(c_addr), .c_cmd(c_cmd), .c_en(c_en), .c_rdy(c_rdy),
        .c_wdf_data(c_wdf_data), .c_wdf_mask(c_wdf_mask), .c_wdf_wren(c_wdf_wren), .c_wdf_rdy(app_wdf_rdy),
        .c_rd_data(app_rd_data), .c_rd_valid(app_rd_valid),
        .st_cycles(s_cycles), .st_reads(s_reads), .st_miss(s_miss), .st_writes(s_writes), .st_pf(s_pf), .st_rowr(s_rowr),
        .st_stalled(s_stalled), .st_hold_clk(s_hold_clk), .st_viol(s_viol), .st_age_max(s_age_max));

    // reference memory
    reg [15:0] ref_ram  [0:2097151];
    reg [15:0] ref_disk [0:2097151];
    reg [15:0] ref_rom  [0:1048575];
    function [15:0] pat(input [1:0] rg, input [20:0] off);
        reg [31:0] x;
        begin
            x = ({11'd0, rg, off} + 32'd12345) * 32'h9E3779B1;
            pat = x[31:16] ^ x[15:0] ^ {off[7:0], off[15:8]};
        end
    endfunction
    integer i;
    reg [15:0] pv;
    initial begin
        for (i = 0; i < 2097152; i = i + 1) begin
            pv = pat(2'd0, i[20:0]); ref_ram[i] = pv;
            ddr.mem[(RAM_BASE + i) >> 3][16 * ((RAM_BASE + i) & 7) +: 16] = {pv[7:0], pv[15:8]};
            pv = pat(2'd1, i[20:0]); ref_disk[i] = pv;
            ddr.mem[(DISK_BASE + i) >> 3][16 * ((DISK_BASE + i) & 7) +: 16] = {pv[7:0], pv[15:8]};
        end
        for (i = 0; i < 1048576; i = i + 1) begin
            pv = pat(2'd2, i[20:0]); ref_rom[i] = pv;
            ddr.mem[(ROM_BASE + i) >> 3][16 * ((ROM_BASE + i) & 7) +: 16] = {pv[7:0], pv[15:8]};
        end
    end

    // the machine model
    reg [1:0]  ph = 3;            // busPhase after the last machine edge
    reg [1:0]  k = 0;
    reg [15:0] exp_d = 0;         // expected dout after the data arrived (reads), else the old value
    reg [15:0] old_d = 16'hFFFF;
    reg        is_rd = 0;
    reg [15:0] last_dout = 16'hFFFF;
    reg        last_ce = 0; reg [1:0] last_ph = 0;
    integer n_issued = 0, n_idle = 0;
    integer e_early = 0, e_data = 0, e_off = 0;
    reg [31:0] r1, r2, r3;
    integer mode = 0, mode_left = 0;
    reg [24:0] stream = 0;
    reg [24:0] na;
    reg [15:0] cur;
    reg        wr;
    reg [1:0]  nds;
    integer run = 0, run_max = 0, mach_edges = 0, base_clks = 0;

    always @(posedge clk) if (!flush) begin
        base_clks <= base_clks + 1;
        // offedge: dout changed at the previous base edge: it must have been machine edge A+2 (ph was 1 before that edge)
        if (dout !== last_dout && !(last_ce && last_ph == 2'd1)) e_off <= e_off + 1;
        last_dout <= dout; last_ce <= ce; last_ph <= ph;
        if (stall) begin run <= run + 1; if (run + 1 > run_max) run_max <= run + 1; end else run <= 0;
        rnd(r3); tick <= ((r3 >> 8) % 100) < TICK_PCT;
        if (ce) begin
            mach_edges <= mach_edges + 1;
            // checks at the pre-edge values the machine's flops see
            if (ph == 2'd1 && is_rd && dout !== old_d) e_early <= e_early + 1;          // pre-edge A+2: still the old data
            if ((ph == 2'd2 || ph == 2'd3) && is_rd && dout !== exp_d) e_data <= e_data + 1;   // pre-edge A+3, A+4
            ph <= ph + 2'd1;
            if (ph == 2'd3) begin
                // edge A: a new bus cycle
                m_latch <= 0;
                if (n_issued >= NACC) begin m_oe <= 0; m_we <= 0; is_rd <= 0; end
                else begin
                    rnd(r1); rnd(r2);
                    if (mode_left == 0) begin mode = (r1 >> 3) % 8; mode_left = 200 + (r2 % 2000); stream = r2[20:0]; end
                    mode_left = mode_left - 1;
                    wr = ((r1 >> 8) % 100) < 30;
                    case (mode)
                    0: na = {4'd0, r2[20:0]};                              // RAM uniform
                    1: na = {4'd0, 9'd0, r2[11:0]};                        // hot set
                    2: begin na = {4'd0, stream[20:0]}; stream = stream + 25'd1; wr = (r1[20:16] == 0); end   // video-like stream
                    3: begin na = {4'd0, 13'd0, r2[7:0]}; wr = ((r1 >> 8) % 100) < 70; end                     // write-heavy
                    4: na = 25'h200000 + {4'd0, r2[20:0]};                 // disk
                    5: begin na = 25'h400000 + {5'd0, r2[19:0]}; if (r1[20]) na = 25'h400000 + {5'd0, 20'd0} + (stream[19:0] & 20'hFFFFF); stream = stream + 25'd1; end  // ROM
                    6: begin                                                // unmapped / borders
                        case (r2[2:0])
                        0: na = 25'h500000 + {5'd0, r2[19:0]};
                        1: na = 25'h1000000 + {4'd0, r2[20:0]};
                        2: na = 25'h1FFFFFF - {20'd0, r2[4:0]};
                        3: na = 25'h1FFFF8 + {22'd0, r2[2:0]};             // end of RAM
                        4: na = 25'h3FFFF8 + {22'd0, r2[2:0]};             // end of disk
                        5: na = 25'h4FFFF8 + {22'd0, r2[2:0]};             // end of ROM
                        default: na = 25'h3FFFF8 - {22'd0, r2[2:0]};
                        endcase
                    end
                    default: na = (r2[0] ? 25'h200000 : 25'h0) + {4'd0, r2[20:0]};
                    endcase
                    nds = ((r1 >> 16) % 4 == 0) ? (1 + ((r1 >> 20) % 3)) : 2'b11;   // 3/4: both bytes, else a single byte or both
                    if (((r1 >> 24) % 100) < 15) begin                    // idle bus cycle
                        m_oe <= 0; m_we <= 0; is_rd <= 0; n_idle <= n_idle + 1;
                    end else begin
                        n_issued <= n_issued + 1;
                        m_addr <= na; m_ds <= nds; m_din <= r2[15:0] ^ r1[31:16];
                        // reference
                        if (na[24:21] == 4'd0) cur = ref_ram[na[20:0]];
                        else if (na[24:21] == 4'd1) cur = ref_disk[na[20:0]];
                        else if (na[24:20] == 5'b00100) cur = ref_rom[na[19:0]];
                        else cur = 16'hFFFF;
                        if (wr) begin
                            m_we <= 1; m_oe <= 0; is_rd <= 0;
                            if (na[24:21] == 4'd0) begin
                                if (nds[1]) ref_ram[na[20:0]][15:8] = r2[15:8] ^ r1[31:24];
                                if (nds[0]) ref_ram[na[20:0]][7:0]  = r2[7:0]  ^ r1[23:16];
                            end else if (na[24:21] == 4'd1) begin
                                if (nds[1]) ref_disk[na[20:0]][15:8] = r2[15:8] ^ r1[31:24];
                                if (nds[0]) ref_disk[na[20:0]][7:0]  = r2[7:0]  ^ r1[23:16];
                            end
                        end else begin
                            m_we <= 0; m_oe <= 1; is_rd <= 1; old_d <= dout; exp_d <= cur;
                        end
                    end
                end
            end else if (ph == 2'd2) m_latch <= 1;
        end
    end

    integer pend;
    initial begin
        wait (n_issued >= NACC);
        repeat (400) @(posedge clk);
        pend = s_cycles;
        $display("S3 se_mem: %0d machine edges in %0d base clocks, %0d requests issued (%0d idle), st_cycles %0d", mach_edges, base_clks, n_issued, n_idle, s_cycles);
        $display("S3 se_mem: reads %0d, misses %0d, prefetches %0d, writes %0d, stalled accesses %0d, st_age_max %0d", s_reads, s_miss, s_pf, s_writes, s_stalled, s_age_max);
        $display("S3 stall: %0d base clocks stalled (%0.2f %% of base clocks), longest run %0d base clocks", s_hold_clk, 100.0 * s_hold_clk / base_clks, run_max);
        $display("S3 assert: early %0d, data %0d, offedge %0d, st_viol %0d, st_cycles %0d vs issued %0d", e_early, e_data, e_off, s_viol, s_cycles, n_issued);
        if (NOHOLD) begin
            if (e_early + e_data + e_off + s_viol > 0) $display("CONTROL OK: without stall the assertions fire (%0d)", e_early + e_data + e_off + s_viol);
            else $display("FAIL: control did not fire");
        end else if (e_early == 0 && e_data == 0 && e_off == 0 && s_viol == 0 && s_cycles == n_issued) $display("PASS");
        else $display("FAIL");
        $finish;
    end
    initial begin #2000000000; $display("FAIL: timeout"); $finish; end
endmodule
