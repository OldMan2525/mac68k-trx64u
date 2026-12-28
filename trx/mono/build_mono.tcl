# v0.3.5 (S19), unchanged for v0.3.8: with the A/V port (av_rgb, av_port, avid_pins.xdc, trx_mtim_static) as cores/amiga1200/mono/build_mono.tcl has it.
# PLAN S8: the Mac SE (MacPlus_MiSTer's machine, fx68k) as a LARGE core: one full bitstream of the XC7A50T, no partition. The flow is the Atari ST's
# (cores/atarist/mono/build_mono.tcl), itself cores/amiga1200/mono/build_mono.tcl's: the host top (mono/host/top.v, the A1200's copy of v0.3.7 plus the base
# clock, tools/gen_mono.py) and layer2_macse (as the module "layer2" top.v instantiates) in ONE design; pins and timing are
# the host's own (mono/host/*.xdc) plus mono/macse_timing.xdc. The Mac's sources: cores/macse/core_sources.tcl (vendored MacPlus_MiSTer in rtl/src,
# unpatched; our RTL in rtl/trx). Not taken over from the Amiga's build: the 25 MHz SD of T149, the trx_afifo rename (our FIFOs are se_afifo).
#
# Environment (all optional, as the Amiga's):
#   TRX_BUILD     output directory under host/ (default build_mono)
#   TRX_STOP      synth | place | route (default route = also writes the bitstream)
#   TRX_FEATURES  host blocks: uci, jtag, streams (default "jtag")
#   TRX_DEFS      extra Verilog defines for the whole design, space separated
set part xc7a50tfgg484-1
set bdir build_mono
if {[info exists ::env(TRX_BUILD)] && $::env(TRX_BUILD) ne ""} { set bdir $::env(TRX_BUILD) }
set stop route
if {[info exists ::env(TRX_STOP)] && $::env(TRX_STOP) ne ""} { set stop $::env(TRX_STOP) }
set fpga_type 2
set core ../vendor/icepi
source ../tools/vivado_lib.tcl
set common ../cores/common
set hd     ../cores/macse/mono/host
set me     ../cores/macse
file mkdir $bdir
set ::trx_build $bdir
set ::env(TRX_MONO) 1

# the Mac's sources: the lists of cores/macse/core_sources.tcl (se_v, se_vhdl, se_incs; also writes $bdir/fx68k.sv)
source $me/core_sources.tcl

# Gideon's VHDL (the host's)
source $hd/gideon_vhdl.tcl

# Defines: the Amiga's, the host's switches from TRX_FEATURES (as the reference core derives them) and the variant's
set trx_on {jtag}
if {[info exists ::env(TRX_FEATURES)] && $::env(TRX_FEATURES) ne ""} { set trx_on [split $::env(TRX_FEATURES) ", "] }
set defs {}
if {"uci" ni $trx_on}     { lappend defs NO_UCI }
if {"jtag" ni $trx_on}    { lappend defs NO_JTAG_DBG }
if {"streams" ni $trx_on} { lappend defs NO_STREAMS }
if {[info exists ::env(TRX_DEFS)]} { foreach d $::env(TRX_DEFS) { lappend defs $d } }
set defs [lsort -unique $defs]
set synth_defs {}
foreach d $defs { lappend synth_defs -verilog_define $d }
puts "=== S8 mono: defines $defs"

create_project -in_memory -part $part
set_property target_language Verilog [current_project]
set_msg_config -id {Project 1-486} -new_severity INFO

trx_ip gt_hdmi xilinx.com:ip:gtwizard [list \
  CONFIG.identical_val_tx_line_rate {1.5} \
  CONFIG.identical_val_tx_reference_clock {150.000} \
  CONFIG.identical_val_rx_line_rate {1.5} \
  CONFIG.identical_val_rx_reference_clock {150.000} \
  CONFIG.identical_val_no_rx {true} \
  CONFIG.gt0_val {true} CONFIG.gt1_val {true} CONFIG.gt2_val {true} CONFIG.gt3_val {true} \
  CONFIG.gt0_val_tx_refclk {REFCLK0_Q0} CONFIG.gt1_val_tx_refclk {REFCLK0_Q0} \
  CONFIG.gt2_val_tx_refclk {REFCLK0_Q0} CONFIG.gt3_val_tx_refclk {REFCLK0_Q0} \
  CONFIG.gt0_val_encoding {None} CONFIG.gt0_val_tx_data_width {20} CONFIG.gt0_val_tx_int_datawidth {20} \
  CONFIG.gt0_val_txbuf_en {true} CONFIG.gt0_usesharedlogic {1} CONFIG.gt_val_drp {false} \
]

# host (the file list of host/build.tcl as in cores/amiga/mono/build_mono.tcl; every file is the core's copy in mono/host, T164 WP18: no fork of top, overlay, pix_layer,
# bling_io, hdmi_timing, cdce_mode, hdmi_modes or the encoder is left)
read_verilog -sv $hd/hdmi_gtp.v
read_verilog -sv [list {*}[glob $hd/hdmi_enc/*.sv] $hd/hdmi_enc/hdmi.v $core/hdmi/audio_sample_packet.sv $core/hdmi/audio_info_frame.sv \
  $core/hdmi/source_product_description_info_frame.sv]
read_verilog [list $hd/top.v $hd/vic_scaler.v $hd/pal_ram.v $hd/hdmi_out.v $hd/hdmi_timing.v $hd/mode_req.v $hd/cdce_mode.v $hd/tmds_rep.v $hd/mode_ctl.v $hd/c64u_keyboard.v $hd/bling_keyboard.v $hd/jtag_dbg.v $hd/ddr2_port.v $hd/ddr2_ctrl.v $hd/ddr2_lean.v $hd/cal_seq.v $hd/i2s_out.v $hd/trx_gain.v $hd/trx_tone.v $hd/portlock_clk.v $hd/esp_ctl.v $hd/ui_buttons.v \
  $hd/con_ring.v $hd/pktport_host.v $hd/app_i2c.v $hd/overlay.v $hd/usb_phy.v $common/iec_bus.v \
  $hd/cart_fill.v $common/trx_io.v $common/trx_sys.v $common/dma_win.v $hd/pix_layer.v $hd/av_rgb.v $hd/c64_text.v $common/trx_engine.v \
  $common/drv_dbg.v $hd/app_input.v $hd/rv_dbg.v $hd/bling_io.v $hd/case_leds.v $hd/reu_ddr_map.v $hd/dfx_decouple.v]
read_vhdl -library work $gvhdl
# T259 P6: the A/V port's foundation block (av_rgb.v instantiates it)
read_verilog [list $common/av_port.v]

# layer 2: cores/macse/rtl/layer2_macse.v becomes the module "layer2" that top.v instantiates (top.v passes no parameters)
set fh [open $me/rtl/layer2_macse.v]; set txt [read $fh]; close $fh
set n [regsub {module layer2_macse } $txt {module layer2 } txt]
if {$n != 1} { error "layer2_macse.v: 'module layer2_macse ' not found exactly once" }
set fh [open $bdir/layer2_mono.v w]; puts -nonewline $fh $txt; close $fh
read_verilog -sv $se_v
if {[llength $se_vhdl]} { read_vhdl -library work $se_vhdl }
read_verilog -sv $bdir/layer2_mono.v

read_xdc $hd/ddr2_pins.xdc
read_xdc $hd/pins.xdc
read_xdc $hd/gtp_pins.xdc
read_xdc $hd/usb_pins.xdc
read_xdc ../cores/macse/mono/avid_pins.xdc   ;# T259 P6: the A/V port's balls (copy of the A1200's, tools/gen_mono.py)
if {[info exists ::env(TRX_NOXDC)] && $::env(TRX_NOXDC) ne ""} { puts "=== S8 EXPERIMENT: macse_timing.xdc not read" } else { read_xdc ../cores/macse/mono/macse_timing.xdc }
if {[info exists ::env(TRX_PRE)] && $::env(TRX_PRE) ne ""} { puts "=== S8 EXPERIMENT: $::env(TRX_PRE)"; eval $::env(TRX_PRE) }
set st_xtra {}
if {[info exists ::env(TRX_SYNTH_EXTRA)] && $::env(TRX_SYNTH_EXTRA) ne ""} { set st_xtra $::env(TRX_SYNTH_EXTRA); puts "=== S8 EXPERIMENT: synth_design extra args: $st_xtra" }

set incs [list $core $hd {*}$se_incs]
synth_design -top top -part $part -generic FPGA_TYPE=$fpga_type -include_dirs $incs {*}$synth_defs {*}$st_xtra
puts "=== S8 mono: synth_design returned"
write_checkpoint -force $bdir/synth.dcp
puts "=== S8 mono: synth.dcp written"
if {[catch {report_utilization -file $bdir/utilization_synth.rpt} e]} { puts "=== S8 report_utilization failed: $e" }
if {[catch {report_utilization -hierarchical -hierarchical_depth 8 -file $bdir/utilization_hier_synth.rpt} e]} { puts "=== S8 hier report failed: $e" }
puts "=== S8 mono: synthesis done"
if {$stop eq "synth"} { return }

opt_design
opt_design -control_set_merge
trx_mtim_static   ;# T259 D31: tools/vivado_lib.tcl
write_checkpoint -force $bdir/opt.dcp
report_utilization -file $bdir/utilization_opt.rpt

proc impl_pass {place_dir} {
  place_design -directive $place_dir
  phys_opt_design -directive AggressiveExplore
  if {$::stop eq "place"} { return 1000.0 }
  route_design -directive Explore
  phys_opt_design -directive AggressiveExplore
  set p [get_timing_paths -setup -max_paths 1]
  if {[llength $p] == 0} { return 1000.0 }
  foreach d {AlternateReplication AggressiveFanoutOpt} {
    if {[get_property SLACK $p] >= 0} break
    phys_opt_design -directive $d
    set p [get_timing_paths -setup -max_paths 1]
    puts "=== post-route phys_opt $d: WNS [get_property SLACK $p] ns"
  }
  return [get_property SLACK $p]
}
# pass 1 is the C128's flat flow; then, while timing misses: the place directive of the partial (cores/amiga1200/core.toml place) and two extra directives
set wns [impl_pass ExtraTimingOpt]
puts "=== impl pass 1 (ExtraTimingOpt): WNS $wns ns"
if {$wns < 0 && $stop eq "route"} {
  write_checkpoint -force $bdir/routed_pass1.dcp
  set best $wns; set best_dcp $bdir/routed_pass1.dcp
  # main run de1061fe (T195 + T192, 2026-11-09): -0.103 ns on a path nobody touched (hout/mtim yact0 -> the HDMI audio packet CE), placement
  # noise after the board-button logic came in; two more placement directives before the run is red
  foreach dir {AltSpreadLogic_high ExtraNetDelay_high ExtraPostPlacementOpt} {
    open_checkpoint $bdir/opt.dcp
    set w [impl_pass $dir]
    puts "=== impl pass ($dir): WNS $w ns"
    if {$w > $best} { set best $w; write_checkpoint -force $bdir/routed_alt.dcp; set best_dcp $bdir/routed_alt.dcp }
    if {$best >= 0} break
  }
  open_checkpoint $best_dcp
  puts "=== kept: $best_dcp (WNS $best ns)"
}
write_checkpoint -force $bdir/routed.dcp
report_utilization -file $bdir/utilization.rpt
report_utilization -hierarchical -hierarchical_depth 8 -file $bdir/utilization_hier.rpt
report_timing_summary -max_paths 5 -file $bdir/timing.rpt
report_route_status -file $bdir/route_status.rpt
report_design_analysis -congestion -file $bdir/congestion.rpt
puts "=== S8 mono: reports written"
if {$stop eq "route"} {
  write_bitstream -force $bdir/macse_mono.bit
  puts "=== bitstream: $bdir/macse_mono.bit [file size $bdir/macse_mono.bit] bytes"
}
