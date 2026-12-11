// S2: behavioural stand-in for sdram.v (sim only). Same bus as MacPlus.sv gives sdram.v (addr/din/ds/we/oe, dout).
// Timing (GUESS, mirrors sdram.v's schedule): addr/we/oe are sampled at the first clk after memoryLatch (= busPhase 0,
// where sdram.v's state t==0 samples them), write and read happen one clk later, dout then holds until the next
// read; dataController/videoShifter consume it at memoryLatch (busPhase 3). 16 MB word array, ROM preloaded
// from a hex file ($readmemh, one 16-bit big-endian word per line, from `xxd -p -c2`), plusarg +rom_hex=<file>,
// +rom_slot=<n> (default 1 = SE slot, word base 0x400000 + n*0x40000 per rtl/sdram_map.vh).
module s2_mem
(
	input             clk,
	input             latch,       // memoryLatch
	input      [24:0] addr,
	input      [15:0] din,
	input       [1:0] ds,
	input             we,
	input             oe,
	output reg [15:0] dout
);
	reg [15:0] mem [0:(1<<23)-1] /* verilator public_flat_rd */;
	reg [31:0] slot;
	reg [1023:0] fname;
	initial begin
		dout = 16'hffff;
		slot = 1;
		if ($value$plusargs("rom_slot=%d", slot)) ;
		if ($value$plusargs("rom_hex=%s", fname)) begin
			$display("s2_mem: loading %0s at word %0h", fname, 32'h400000 + slot * 32'h40000);
			$readmemh(fname, mem, 32'h400000 + slot * 32'h40000);
		end else
			$display("s2_mem: WARNING no +rom_hex given");
	end

	reg        lat_d = 0, we_l = 0, oe_l = 0;
	reg [22:0] a_l = 0;
	always @(posedge clk) begin
		lat_d <= latch;
		if (lat_d) begin
			a_l <= addr[22:0]; we_l <= we; oe_l <= oe;
		end else begin
			we_l <= 0; oe_l <= 0;
			if (we_l) begin
				if (ds[1]) mem[a_l][15:8] <= din[15:8];
				if (ds[0]) mem[a_l][7:0]  <= din[7:0];
			end
			if (oe_l) dout <= mem[a_l];
		end
	end
endmodule
