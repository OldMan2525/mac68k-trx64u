# S1b: out-of-context synth of the Mac SE machine (MacPlus_MiSTer @47c7ecf) on xc7a50tfgg484-1.
# Run by scripts/s1b.sh (docker vivado-env:2024.1). Env: MP (MacPlus clone), PLAN, OUT, S1B_CFGS.
# Configs:
#   se       top s2_machine (fx68k + addrController + dataController: VIA(VHDL), SCC, IWM+floppy, 5380/SCSI(+CD), ADB,
#            RTC, HD20(dcd), video, cpu_wait), model SE/1 MB tied inside, memory bus as ports. -flatten_hierarchy none:
#            per-module table, but dead logic behind unconnected outputs (CD audio, HD20) is NOT removed.
#   se_flat  same top, -flatten_hierarchy full: cross-boundary constant propagation removes what the ties kill (the
#            honest total). Report is flat (top row only).
#   fx68k    the CPU alone.
# Prints per config: "=== S1b <cfg> LUT <n> FF <n> BRAM <tiles> DSP <n>". Use the hier top row of *.hier.rpt for
# LUT as well (as in S1, the LUT-cell count includes LUT-RAM/carry-adjacent cells).
set up   $::env(MP)
set out  $::env(OUT)
set cfgs $::env(S1B_CFGS)
set plan $::env(PLAN)
set part xc7a50tfgg484-1
set rtl  $up/rtl
file mkdir $out

# order does not matter to Vivado; list = MacPlus files.qip minus sdram.v, pll, tg68k, cd_mix/dc_blocker, floppy loaders
set rtl_files {
  adb.sv addrController_top.v addrDecoder.v cd_audio.sv cpu_wait.v dataController_top.sv dcd.v dcd_disk.v dcd_link.v
  disk_pwm_duty.v floppy.v floppy_track_decoder.v floppy_track_encoder.v floppy_write_committer.v iwm.v mac_model.v
  ncr5380.sv ps2_kbd.sv ps2_mouse.v rtc.v scc.v scsi.v uart/rxuart.v uart/txuart.v videoShifter.v videoTimer.v
  fx68k/fx68k.sv fx68k/fx68kAlu.sv fx68k/uaddrPla.sv
}

proc read_machine {} {
  global rtl rtl_files plan out
  foreach f $rtl_files { read_verilog -sv $rtl/$f }
  read_verilog -sv $plan/sim/s2/s2_machine.sv
  read_vhdl $rtl/via6522.vhd
  # fx68k reads its ROMs with $readmemb("microrom.mem"): register them with the project as well as the cwd copy
  add_files -norecurse [list $rtl/fx68k/microrom.mem $rtl/fx68k/nanorom.mem]
  set_property file_type {Memory Initialization Files} [get_files *.mem]
}
proc read_fx68k {} {
  global rtl
  foreach f {fx68k fx68kAlu uaddrPla} { read_verilog -sv $rtl/fx68k/$f.sv }
  add_files -norecurse [list $rtl/fx68k/microrom.mem $rtl/fx68k/nanorom.mem]
  set_property file_type {Memory Initialization Files} [get_files *.mem]
}

proc run_cfg {name top reader flatten} {
  global part out rtl
  puts "=== S1b start $name [clock format [clock seconds] -format %H:%M:%S]"
  close_project -quiet
  create_project -in_memory -part $part
  if {[catch {
    eval $reader
    set_property include_dirs [list $rtl $rtl/uart] [current_fileset]
    synth_design -top $top -part $part -mode out_of_context -flatten_hierarchy $flatten
  } err]} { puts "=== S1b $name FAILED: $err"; return }
  report_utilization -file $out/$name.util.rpt
  report_utilization -hierarchical -hierarchical_depth 4 -file $out/$name.hier.rpt
  set lut  [llength [get_cells -hier -filter {PRIMITIVE_GROUP == LUT}]]
  set ff   [llength [get_cells -hier -filter {PRIMITIVE_GROUP == FLOP_LATCH}]]
  set b36  [llength [get_cells -hier -filter {REF_NAME == RAMB36E1}]]
  set b18  [llength [get_cells -hier -filter {REF_NAME == RAMB18E1}]]
  set dsp  [llength [get_cells -hier -filter {REF_NAME == DSP48E1}]]
  set lutram [llength [get_cells -hier -filter {PRIMITIVE_GROUP == DMEM}]]
  puts "=== S1b $name LUT $lut FF $ff BRAM [expr {$b36 + $b18 / 2.0}] DSP $dsp LUTRAMcells $lutram"
}

foreach c $cfgs {
  switch $c {
    se       { run_cfg $c s2_machine read_machine none }
    se_flat  { run_cfg $c s2_machine read_machine full }
    fx68k    { run_cfg $c fx68k read_fx68k none }
    default  { puts "=== S1b unknown config $c" }
  }
}
puts "=== S1b done [clock format [clock seconds] -format %H:%M:%S]"
