// S4: the clock enable of the Mac SE machine (se_mem's partner). Pattern of atarist-trx64u st_ce.v, written for this project.
//
// The machine (MacPlus_MiSTer's, model SE) runs on a gated clock: BUFGCE(base clock, CE = ce). ce = 1 in the clock before a base edge
// means that edge is a rising edge of the machine clock (a "machine edge"). The BUFGCE latches CE while the base clock is low, so `ce`
// may be combinational: it is `due & ~hold & ~pause & ~rst`; `hold` is se_mem's `stall` (or a flush), se_mem gets the same wire as m_edge.
//
// What the machine clock is: MacPlus' clk_sys = 31.3344 MHz = 4 x 7.8336 MHz CPU clock (addrController_top divides it into the 4-phase bus
// cycle, clk8_en = CPU clock 7.8336 MHz, clk16_en = dot clock 15.6672 MHz = every 2nd machine edge, VIA E clock 783.36 kHz = 1/40).
// Everything else (dot clock, CPU, E clock, floppy/SCC/sound timing) is an enable inside the machine on this one clock, so ONE NCO is
// all the SE needs. The base clock is the one of the ST port (mmcm_ddr CLKOUT3 / 29 = 34.4828 MHz, from the 50 MHz crystal) and does
// not depend on vmode (sys_clk of the host moves with the vmode, 31.53..32.77 MHz): the machine rate is exact in all four modes.
//
// NCO: `tick` fires at F_se / F_base on average (FTW = 2^32 * 31.3344 / F_base). A tick is owed until a machine edge is granted for it:
// while `hold` blocks, ticks pile up in `owed`, afterwards the machine gets an edge on every base clock until `owed` is 0 again (the base
// clock is faster than F_se: headroom 9.13 % at 34.4828 MHz, 7.84 % at 34.000 MHz). `owed` is the lag behind real time, in machine clocks.
// A debt beyond 2^DW - 1 is dropped and counted (st_lost). `pause` (the app's Freeze / System Mode hold) stops the machine WITHOUT a debt:
// the ticks of the pause are not owed (as st_ce S12), the debt from before the pause stays.
`timescale 1ns / 1ps
module se_ce #(
    parameter [31:0] FTW = 32'd3902826474,        // 2^32 * 31.3344 / 34.482759 (34.4828 MHz = 1000/29)
    parameter        DW  = 18                     // 2^18 ticks = 8.4 ms of lag
) (
    input  wire        clk,                       // base clock
    input  wire        rst,
    input  wire        hold,                      // se_mem: do not grant the next machine edge (the debt grows)
    input  wire        pause,                     // no machine edge, and no tick is owed for it
    output wire        ce,                        // the next base edge is a machine edge
    output reg [31:0]  st_edges = 32'd0,          // machine edges granted
    output reg [31:0]  st_blocked = 32'd0,        // base clocks in which hold stopped an edge that was due
    output reg [31:0]  st_lost = 32'd0,           // ticks dropped because the debt was full
    output reg [DW-1:0] st_lag_max = {DW{1'b0}},  // the deepest debt, in machine clocks
    output wire [DW-1:0] lag                      // the debt now
);
    reg  [31:0]  acc  = 32'd0;
    reg          tick = 1'b0;
    reg  [DW-1:0] owed = {DW{1'b0}};
    wire [32:0]  sum  = {1'b0, acc} + {1'b0, FTW};
    wire         due  = tick | (|owed);
    assign ce  = due & ~hold & ~pause & ~rst;
    assign lag = owed;
    wire [DW:0]  nxt  = {1'b0, owed} + {{DW{1'b0}}, tick & ~pause} - {{DW{1'b0}}, ce};
    always @(posedge clk) begin
        if (rst) begin
            acc <= 32'd0; tick <= 1'b0; owed <= {DW{1'b0}};
        end else begin
            acc  <= sum[31:0];
            tick <= sum[32];
            if (nxt[DW]) begin
                owed <= {DW{1'b1}};
                st_lost <= st_lost + 32'd1;
            end else begin
                owed <= nxt[DW-1:0];
                if (nxt[DW-1:0] > st_lag_max) st_lag_max <= nxt[DW-1:0];
            end
            if (ce) st_edges <= st_edges + 32'd1;
            if (due & hold & ~pause) st_blocked <= st_blocked + 32'd1;
        end
    end
endmodule
