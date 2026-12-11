// S2: Verilator cannot read MacPlus' via6522.vhd. Adapter with the VHDL entity's ports around lbmactwo's
// rtl/via6522.sv (copied by s2.sh with `module via6522` renamed to via6522_lbm). Same Gideon Zweijtzer core; the SV
// version counts its timers on timer_tick (lbmactwo derives it from a 783.36 kHz accumulator) where the VHDL counts
// on `rising` (E clock = 783.36 kHz in MacPlus): timer_tick := rising. Level overlays and ext. shift reg tied off.
// UNVERIFIED equivalence: SV may carry lbmactwo-only edits besides these ports. Sim only (Vivado reads the VHDL).
module via6522
(
	input        clock,
	input        rising,
	input        falling,
	input        reset,
	input  [3:0] addr,
	input        wen,
	input        ren,
	input  [7:0] data_in,
	output [7:0] data_out,
	output       phi2_ref,
	output [7:0] port_a_o,
	output [7:0] port_a_t,
	input  [7:0] port_a_i,
	output [7:0] port_b_o,
	output [7:0] port_b_t,
	input  [7:0] port_b_i,
	input        ca1_i,
	output       ca2_o,
	input        ca2_i,
	output       ca2_t,
	output       cb1_o,
	input        cb1_i,
	output       cb1_t,
	output       cb2_o,
	input        cb2_i,
	output       cb2_t,
	output       irq
);
	via6522_lbm v (
		.clock(clock), .rising(rising), .falling(falling), .timer_tick(rising), .reset(reset),
		.addr(addr), .wen(wen), .ren(ren), .data_in(data_in), .data_out(data_out), .phi2_ref(phi2_ref),
		.port_a_o(port_a_o), .port_a_t(port_a_t), .port_a_i(port_a_i),
		.port_b_o(port_b_o), .port_b_t(port_b_t), .port_b_i(port_b_i),
		.ca1_i(ca1_i), .ca2_o(ca2_o), .ca2_i(ca2_i), .ca2_t(ca2_t),
		.cb1_o(cb1_o), .cb1_i(cb1_i), .cb1_t(cb1_t), .cb2_o(cb2_o), .cb2_i(cb2_i), .cb2_t(cb2_t),
		.ca2_lvl_i(1'b0), .cb2_lvl_i(1'b0),
		.irq(irq), .dbg_irq_state(), .sr_active(),
		.sr_ext_complete(1'b0), .sr_ext_load(1'b0), .sr_ext_data(8'd0)
	);
endmodule
