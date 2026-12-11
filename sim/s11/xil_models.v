// S11a: simulation models of the two Xilinx clock buffers macse_core.v instantiates.
`timescale 1ns / 1ps
module BUFG (input wire I, output wire O);
    assign O = I;
endmodule
// BUFGCE: CE is latched while I is low (glitch free gating), as the primitive does.
module BUFGCE (input wire I, input wire CE, output wire O);
    reg ce_l = 1'b0;
    always @* if (!I) ce_l = CE;
    assign O = I & ce_l;
endmodule
