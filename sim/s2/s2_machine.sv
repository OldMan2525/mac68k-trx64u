// S2: MacPlus_MiSTer's machine at model SE (68000/fx68k, 1 MB RAM, 256K SE ROM) without the MiSTer shell
// (no hps_io, PLL, OSD, sdram.v, floppy loaders, cd_mix). Wiring copied from MacPlus.sv @47c7ecf; the memory bus is
// left as ports (mem_*), the same bus MacPlus.sv drives into sdram.v. Used by sim (s2_top + s2_mem) and by the
// S1b synth (top). GPL v2 (derived from MacPlus_MiSTer). Model strap is a constant (mac_model, model 1); mem_big is a port (S15).
`include "sdram_map.vh"
module s2_machine
(
	input         clk,          // clk_sys, 31.3344 MHz (addrController divides it into the 4-phase bus cycle)
	input         locked,       // stands for pll_locked
	// memory bus (what MacPlus.sv gives sdram.v); data/latch timing see s2_mem.sv
	output [24:0] mem_addr,     // word address incl. region base (RAM 0, disk 0x200000, ROM 0x400000)
	output [15:0] mem_din,
	output  [1:0] mem_ds,       // active high byte strobes {upper, lower}
	output        mem_we,
	output        mem_oe,
	input  [15:0] mem_dout,
	output        mem_latch,    // memoryLatch (busPhase 3)
	// video
	output        pixelOut,     // 1 = white
	output        vid_de,
	output        hsync,
	output        vsync,
	output        ce_pix,       // clk16_en_p
	// audio
	output [10:0] audio,
	// S6/S7: keyboard / mouse (adb.sv inputs) and the floppy control (se_fdd); constants in s2_top / s3_top / s5_top
	input  [10:0] ps2_key,
	input  [24:0] ps2_mouse,
	input   [1:0] insertDisk,
	input   [1:0] img800k,
	input   [1:0] mediaSides,
	input   [1:0] writeProtect,
	output  [1:0] diskEject,
	output  [1:0] diskMotor,
	output  [1:0] diskAct,
	output        dsk_rd_ack,     // a disk image word read (internal drive), for the S7 activity count
	output        dsk_commit,     // S14: the Mac wrote a sector to the floppy (dskCommitDoneInt), dsk_commit_addr = the image byte offset of it (sector = [21:9])
	output [21:0] dsk_commit_addr,
	output        dsk_commit_x,   // S16: the same for the external drive (second floppy); dsk_wr_ext = the disk-region write on the memory bus belongs to it (dskLoadSelExt)
	output [21:0] dsk_commit_addr_x,
	output        dsk_wr_ext,
	// debug
	output [23:1] dbg_cpu_addr,
	output        dbg_cpu_as_n,
	output  [2:0] dbg_cpu_fc,
	// S9 / S16: SCSI hard disks = targets 0 (ID 6) and 1 (ID 5), MiSTer block interface (se_hdd); the harnesses of S2-S7 tie it off (hd_mounted 0)
	input   [1:0] hd_mounted,   // img_mounted pulses (per unit); the size is shared and valid with the pulse
	input  [31:0] hd_size,      // image size in 512-byte sectors
	output [31:0] hd_lba0,
	output [31:0] hd_lba1,
	output  [1:0] hd_rd,
	output  [1:0] hd_wr,
	input   [1:0] hd_ack,       // sd_ack per unit
	input   [7:0] hd_buff_addr,
	input  [15:0] hd_buff_dout,
	input         hd_buff_wr,
	output [15:0] hd_buff_din0,
	output [15:0] hd_buff_din1,
	// S9c: SCSI target diagnostics (patched scsi.v / ncr5380.sv / dataController_top.sv: scripts/macse_patch.py)
	output [255:0] scsi_dbg,
	output [255:0] scsi_trc,    // S17: the last four SCSI commands of target 0 (low half) and 1 (high half)
	// S15: RAM size strap (mac_model mem_big: 0 = 1 MB, 1 = 4 MB; constant for the whole run, changed only while the machine is in reset) and the RTC's start time
	// (unix seconds, 0 = none: rtc.v loads it once, at the first release after power-up, as MacPlus.sv's TIMESTAMP)
	input         mem_big,
	input  [31:0] timestamp,
	// S17: the RTC's PRAM (20 bytes): load pulse + data from the application, the live bytes and the Mac's write counter back (patched rtc.v / dataController_top.sv)
	input         pram_ld,
	input [159:0] pram_i,
	output [159:0] pram_o,
	output  [7:0] pram_wcnt
);

localparam SCSI_DEVS   = 2;     // S9: one disk (ID 6); S16: two (ID 6 and 5, as MacPlus.sv); the CD-ROM target of MacPlus.sv is left out (LUT, BRAM)
localparam SCSI_CD_DEV = 2;     // = SCSI_DEVS: no CD target

wire status_turbo = 1'b0;

reg n_reset = 0;
reg [15:0] rst_cnt = 0;
always @(posedge clk) begin
	if (clk8_en_p) begin
		if (~locked || ~_cpuReset_o) begin
			rst_cnt <= '1;
			n_reset <= 0;
		end
		else if (rst_cnt) rst_cnt <= rst_cnt - 1'd1;
		else n_reset <= 1;
	end
end

wire [1:0] configROMSize, configRAMSize, romSlot;
wire       scsiPresent, machineType, drive800k;
mac_model mac_model
(
	.model(3'd1), .mem_big(mem_big),
	.configROMSize(configROMSize), .scsiPresent(scsiPresent), .configRAMSize(configRAMSize),
	.machineType(machineType), .romSlot(romSlot), .drive800k(drive800k), .ramSoldered()
);

wire clk8, _cpuReset, _cpuReset_o, _cpuUDS, _cpuLDS, _cpuRW, _cpuAS;
wire clk8_en_p, clk8_en_n, clk16_en_p, clk16_en_n;
wire _cpuVMA, _cpuVPA, _cpuDTACK;
wire E_rising, E_falling;
wire [2:0] _cpuIPL;
wire [2:0] cpuFC;
wire [23:0] cpuAddr;
wire [15:0] cpuDataOut;
wire _romOE, _ramOE, _ramWE, _memoryUDS, _memoryLDS;
wire videoBusControl, dioBusControl, cpuBusControl;
wire [21:0] memoryAddr;
wire [15:0] memoryDataOut;
wire memoryLatch;
wire vid_alt, loadPixels, _hblank, _vblank;
wire memoryOverlayOn, selectSCSI, selectSCC, selectIWM, selectVIA, selectRAM, selectROM, selectSEOverlay;
wire scsi_bus_hold;
wire [15:0] dataControllerDataOut;
wire snd_alt, loadSound, snd_advance;
wire dskReadAckInt, dskReadAckExt;
wire [21:0] dskReadAddrInt, dskReadAddrExt;

// floppy write-back path (IWM -> RAM region) on the extra slot 3; no loader here
wire [21:0] wc_int_wr_addr, wc_ext_wr_addr;
wire        wc_int_wr_req,  wc_ext_wr_req;
wire        slot3_int_ack,  slot3_ext_ack;
wire [15:0] wc_int_wr_data, wc_ext_wr_data;
wire        wc_int_commit_done, wc_ext_commit_done;
wire [21:0] wc_int_commit_addr, wc_ext_commit_addr;
wire        dskLoadWrEn, dskLoadSelExt, dskLoadRdEn;

wire cpu_wait_hold;
reg  turbo_dtack_en, cpuBusControl_d;
always @(posedge clk) begin
	if (!_cpuReset) turbo_dtack_en <= 0;
	else begin
		cpuBusControl_d <= cpuBusControl;
		if (_cpuAS) turbo_dtack_en <= 0;
		if (!_cpuAS & ((!cpuBusControl_d & cpuBusControl) | (!selectROM & !selectRAM))) turbo_dtack_en <= 1;
	end
end

assign _cpuVPA   = (cpuFC == 3'b111) ? 1'b0 : ~(!_cpuAS && cpuAddr[23:21] == 3'b111);
assign _cpuDTACK = ~(!_cpuAS && cpuAddr[23:21] != 3'b111) | (status_turbo & !turbo_dtack_en) | scsi_bus_hold | cpu_wait_hold;

cpu_wait cpu_wait
(
	.clk(clk), .clk8_en_p(clk8_en_p), .authentic(1'b1), .machineType(machineType),
	._vblank(_vblank), .snd_advance(snd_advance), ._cpuAS(_cpuAS),
	.selectRAM(selectRAM), .selectROM(selectROM), .selectSCSI(selectSCSI), .selectIWM(selectIWM), .selectSCC(selectSCC),
	.phase(), .display(), .hold(cpu_wait_hold)
);

wire        fx68_rw, fx68_as_n, fx68_uds_n, fx68_lds_n, fx68_E_falling, fx68_E_rising, fx68_vma_n;
wire        fx68_fc0, fx68_fc1, fx68_fc2, fx68_reset_n;
wire [15:0] fx68_dout;
wire [23:1] fx68_a;
assign _cpuReset_o   = fx68_reset_n;
assign _cpuRW        = fx68_rw;
assign _cpuAS        = fx68_as_n;
assign _cpuUDS       = fx68_uds_n;
assign _cpuLDS       = fx68_lds_n;
assign E_falling     = fx68_E_falling;
assign E_rising      = fx68_E_rising;
assign _cpuVMA       = fx68_vma_n;
assign cpuFC         = {fx68_fc2, fx68_fc1, fx68_fc0};
assign cpuAddr[23:1] = fx68_a;
assign cpuAddr[0]    = 1'b0;
assign cpuDataOut    = fx68_dout;

fx68k fx68k (
	.clk(clk), .extReset(!_cpuReset), .pwrUp(!_cpuReset),
	.enPhi1(clk8_en_p), .enPhi2(clk8_en_n),
	.eRWn(fx68_rw), .ASn(fx68_as_n), .LDSn(fx68_lds_n), .UDSn(fx68_uds_n), .E(),
	.E_div(status_turbo), .E_PosClkEn(fx68_E_falling), .E_NegClkEn(fx68_E_rising),
	.VMAn(fx68_vma_n), .FC0(fx68_fc0), .FC1(fx68_fc1), .FC2(fx68_fc2),
	.BGn(), .oRESETn(fx68_reset_n), .oHALTEDn(),
	.DTACKn(_cpuDTACK), .VPAn(_cpuVPA), .HALTn(1'b1), .BERRn(1'b1), .BRn(1'b1), .BGACKn(1'b1),
	.IPL0n(_cpuIPL[0]), .IPL1n(_cpuIPL[1]), .IPL2n(_cpuIPL[2]),
	.iEdb(dataControllerDataOut), .oEdb(fx68_dout), .eab(fx68_a)
);

assign dbg_cpu_addr = fx68_a;
assign dbg_cpu_as_n = fx68_as_n;
assign dbg_cpu_fc   = cpuFC;

addrController_top ac0
(
	.clk(clk), .clk8(clk8), .clk8_en_p(clk8_en_p), .clk8_en_n(clk8_en_n),
	.clk16_en_p(clk16_en_p), .clk16_en_n(clk16_en_n),
	.cpuAddr(cpuAddr), ._cpuUDS(_cpuUDS), ._cpuLDS(_cpuLDS), ._cpuRW(_cpuRW), ._cpuAS(_cpuAS),
	.turbo(status_turbo), .configROMSize(configROMSize), .scsiPresent(scsiPresent), .configRAMSize(configRAMSize),
	.memoryAddr(memoryAddr), .memoryLatch(memoryLatch), ._memoryUDS(_memoryUDS), ._memoryLDS(_memoryLDS),
	._romOE(_romOE), ._ramOE(_ramOE), ._ramWE(_ramWE),
	.videoBusControl(videoBusControl), .dioBusControl(dioBusControl), .cpuBusControl(cpuBusControl),
	.selectSCSI(selectSCSI), .selectSCC(selectSCC), .selectIWM(selectIWM), .selectVIA(selectVIA),
	.selectRAM(selectRAM), .selectROM(selectROM), .selectSEOverlay(selectSEOverlay),
	.hsync(hsync), .vsync(vsync), ._hblank(_hblank), ._vblank(_vblank), .de(vid_de),
	.loadPixels(loadPixels), .vid_alt(vid_alt), .memoryOverlayOn(memoryOverlayOn),
	.snd_alt(snd_alt), .loadSound(loadSound), .snd_advance(snd_advance),
	.dskReadAddrInt(dskReadAddrInt), .dskReadAckInt(dskReadAckInt),
	.dskReadAddrExt(dskReadAddrExt), .dskReadAckExt(dskReadAckExt),
	.dskLoadAddrInt(wc_int_wr_addr), .dskLoadReqInt(wc_int_wr_req), .dskLoadAckInt(slot3_int_ack),
	.dskLoadAddrExt(wc_ext_wr_addr), .dskLoadReqExt(wc_ext_wr_req), .dskLoadAckExt(slot3_ext_ack),
	.dskLoadWrEn(dskLoadWrEn), .dskLoadSelExt(dskLoadSelExt),
	.dskFetchAddrInt(22'd0), .dskFetchReqInt(1'b0), .dskFetchAckInt(),
	.dskFetchAddrExt(22'd0), .dskFetchReqExt(1'b0), .dskFetchAckExt(),
	.dskLoadRdEn(dskLoadRdEn)
);

// SCSI block interface (S9: target 0 from se_hdd) and HD20 (tied off)
wire [31:0] scsi_lba [SCSI_DEVS];
wire [SCSI_DEVS-1:0] scsi_rd, scsi_wr;
wire [15:0] scsi_buff_din [SCSI_DEVS];
assign hd_lba0 = scsi_lba[0];
assign hd_lba1 = scsi_lba[1];
assign hd_rd = scsi_rd;
assign hd_wr = scsi_wr;
assign hd_buff_din0 = scsi_buff_din[0];
assign hd_buff_din1 = scsi_buff_din[1];
wire [31:0] dcd_lba;
wire dcd_rd, dcd_wr;
wire [15:0] dcd_buff_din;
assign dsk_rd_ack = dskReadAckInt | dskReadAckExt;
assign dsk_commit = wc_int_commit_done;
assign dsk_commit_addr = wc_int_commit_addr;
assign dsk_commit_x = wc_ext_commit_done;
assign dsk_commit_addr_x = wc_ext_commit_addr;
assign dsk_wr_ext = dskLoadSelExt;

dataController_top #(.SCSI_DEVS(SCSI_DEVS), .SCSI_CD_DEV(SCSI_CD_DEV)) dc0
(
	.clk32(clk), .clk8_en_p(clk8_en_p), .clk8_en_n(clk8_en_n), .clk16_en_p(clk16_en_p), .clk16_en_n(clk16_en_n),
	.E_rising(E_rising), .E_falling(E_falling), .machineType(machineType), .turbo(status_turbo),
	._systemReset(n_reset), ._cpuReset(_cpuReset), ._cpuIPL(_cpuIPL),
	._cpuUDS(_cpuUDS), ._cpuLDS(_cpuLDS), ._cpuRW(_cpuRW), ._cpuVMA(_cpuVMA),
	.cpuDataIn(cpuDataOut), .cpuDataOut(dataControllerDataOut), .scsi_bus_hold(scsi_bus_hold), .scsi_dbg(scsi_dbg), .scsi_trc(scsi_trc),
	.cpuAddrRegHi(cpuAddr[12:9]), .cpuAddrRegMid(cpuAddr[6:4]), .cpuAddrRegLo(cpuAddr[2:1]),
	.selectSCSI(selectSCSI), .selectSCC(selectSCC), .selectIWM(selectIWM), .selectVIA(selectVIA),
	.selectSEOverlay(selectSEOverlay), .cpuBusControl(cpuBusControl), .videoBusControl(videoBusControl),
	.memoryDataOut(memoryDataOut), .memoryDataIn(sdram_do), .memoryLatch(memoryLatch),
	// keyboard/mouse idle
	.ps2_key(ps2_key), .capslock(), .ps2_mouse(ps2_mouse), .mouseDiv(5'd8),
	.serialIn(1'b1), .serialOut(), .serialCTS(1'b0), .serialRTS(),
	.timestamp({1'b0, timestamp}),
	.pram_ld(pram_ld), .pram_i(pram_i), .pram_o(pram_o), .pram_wcnt(pram_wcnt),
	._hblank(_hblank), ._vblank(_vblank), .pixelOut(pixelOut), .loadPixels(loadPixels), .vid_alt(vid_alt),
	.memoryOverlayOn(memoryOverlayOn),
	.audioOut(audio), .snd_alt(snd_alt), .loadSound(loadSound), .snd_advance(snd_advance),
	// floppy: from se_fdd (S7); S2-S5 harnesses tie insertDisk to 0
	.insertDisk(insertDisk), .img800k(img800k), .drive800k(drive800k), .mediaSides(mediaSides),
	.diskEject(diskEject),
	.dskReadAddrInt(dskReadAddrInt), .dskReadAckInt(dskReadAckInt),
	.dskReadAddrExt(dskReadAddrExt), .dskReadAckExt(dskReadAckExt),
	.diskMotor(diskMotor), .diskAct(diskAct),
	.writeProtect(writeProtect),
	.dskWriteAddrInt(wc_int_wr_addr), .dskWriteDataInt(wc_int_wr_data), .dskWriteReqInt(wc_int_wr_req), .dskWriteAckInt(slot3_int_ack),
	.dskWriteAddrExt(wc_ext_wr_addr), .dskWriteDataExt(wc_ext_wr_data), .dskWriteReqExt(wc_ext_wr_req), .dskWriteAckExt(slot3_ext_ack),
	.dskCommitDoneInt(wc_int_commit_done), .dskCommitAddrInt(wc_int_commit_addr),
	.dskCommitDoneExt(wc_ext_commit_done), .dskCommitAddrExt(wc_ext_commit_addr),
	// no SCSI images, CD-ROM target disabled
	.img_mounted(hd_mounted), .img_size(hd_size), .cd_enable(1'b0),
	.io_lba(scsi_lba), .io_rd(scsi_rd), .io_wr(scsi_wr), .io_ack(hd_ack),
	.sd_buff_addr(hd_buff_addr), .sd_buff_addr_hi(5'd0), .sd_buff_dout(hd_buff_dout), .sd_buff_din(scsi_buff_din), .sd_buff_wr(hd_buff_wr),
	.cd_snd_l(), .cd_snd_r(),
	.dcd_sd_lba(dcd_lba), .dcd_sd_rd(dcd_rd), .dcd_sd_wr(dcd_wr), .dcd_sd_ack(1'b0),
	.dcd_sd_buff_addr(8'd0), .dcd_sd_buff_dout(16'd0), .dcd_sd_buff_din(dcd_buff_din), .dcd_sd_buff_wr(1'b0),
	.dcd_img_mounted(1'b0), .dcd_img_size(64'd0), .dcd_img_readonly(1'b0)
);

// ---- memory bus, as in MacPlus.sv minus the ROM download path ----
wire dsk_cycle = dskReadAckInt || dskReadAckExt || dskLoadWrEn || dskLoadRdEn;
wire [15:0] slot3_wr_data = dskLoadSelExt ? wc_ext_wr_data : wc_int_wr_data;
wire [20:0] rom_read_addr = {1'b0, romSlot, memoryAddr[18:1]};

assign mem_addr = ~_romOE   ? (`SDRAM_ROM_BASE  + rom_read_addr)    :
                  dsk_cycle ? (`SDRAM_DISK_BASE + memoryAddr[21:1]) :
                              (`SDRAM_RAM_BASE  + memoryAddr[21:1]);
assign mem_din  = dskLoadWrEn ? slot3_wr_data : memoryDataOut;
assign mem_ds   = dskLoadWrEn ? 2'b11 : {!_memoryUDS, !_memoryLDS};
assign mem_we   = dskLoadWrEn ? 1'b1 : !_ramWE;
assign mem_oe   = (!_ramOE || !_romOE || dskReadAckInt || dskReadAckExt || dskLoadRdEn);
assign mem_latch = memoryLatch;
assign ce_pix   = clk16_en_p;

wire [15:0] extra_rom_data_demux = memoryAddr[0] ? {mem_dout[7:0], mem_dout[7:0]} : {mem_dout[15:8], mem_dout[15:8]};
wire [15:0] sdram_do = (dskReadAckInt || dskReadAckExt) ? extra_rom_data_demux : mem_dout;

endmodule
