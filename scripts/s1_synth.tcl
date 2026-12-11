# S1: out-of-context synth of the Mac SE/30 pieces on the C64U's part (xc7a50tfgg484-1).
# Run by scripts/s1.sh (docker vivado-env:2024.1). Env: LBM (lbmactwo clone), IIVI (MacIIvi clone), PLAN, OUT,
# S1_CFGS (subset of: cpu030 cpu030_nc cpu030t cpu030t_nc cpu030t_nb dev dec); t = CPU type tied to 68030 as in MacIIvi.sv.
# Prints per config: "=== S1 <cfg> LUT <n> FF <n> BRAM <tiles> DSP <n>".
# Configs:
#   cpu030     MacIIvi rtl/tg68k: tg68k.v (Mac bus wrapper) + VHDL kernel/ALU/PMMU/cache, I-cache on.
#   cpu030_nc  same, I-cache off. tg68k.v has NO parameter for it (localparam USE_68030_CACHE = 1'b1), so the
#              config synthesises a patched COPY of tg68k.v (localparam flipped to 1'b0) from $OUT; upstream untouched.
#              The D-cache is already hard-off upstream (USE_68030_DCACHE = 1'b0).
#   dev        lbmactwo dataController_top: VIA x2, SCC, SWIM(+floppy), NCR5380, ASC, ADB+PS/2, RTC, video shifter.
#              No CPU, FPU, NuBus video, SDRAM or HMMU. No Intel primitives are reachable from this top
#              (altsource_probe only lives in dbg_*.sv, not read), so no rtl/xil replacement was needed.
#   dec        lbmactwo addrDecoder alone (address decode).
#   all        omitted: the only top that combines CPU + devices is LBMacTwo.sv (MiSTer shell, SDRAM, NuBus, FPU).
#              Sum cpu030 + dev + dec in the summary instead; the combined top is S2.
# The ghdl-converted TG68KdotC_Kernel.v is NOT used: Vivado reads the VHDL (as TG68K.qip does), per risk 2 in PLAN.md.
set up_lbm $::env(LBM)
set up_iv  $::env(IIVI)
set plan   $::env(PLAN)
set out    $::env(OUT)
set cfgs   $::env(S1_CFGS)
set part   xc7a50tfgg484-1
set tg     $up_iv/rtl/tg68k
set rtl    $up_lbm/rtl
file mkdir $out

proc patch_nocache {src dst} {
  set f [open $src r]; set t [read $f]; close $f
  set n [regsub {localparam\s+USE_68030_CACHE\s*=\s*1'b1} $t {localparam USE_68030_CACHE = 1'b0} t2]
  if {$n != 1} { error "USE_68030_CACHE localparam not found in $src" }
  set f [open $dst w]; puts -nonewline $f $t2; close $f
}

# MacIIvi.sv ties the CPU type to 2'b10 (68030); left as a port, synth keeps every 000/010/030 variant
proc patch_cputie {src dst} {
  set f [open $src r]; set t [read $f]; close $f
  set n [regsub {input \[1:0\] cpu,} $t {input [1:0] cpu_port_unused,} t]
  if {$n != 1} { error "cpu port not found in $src" }
  # the wire goes after the port list (first line that is only ");")
  set n [regsub {\n\);\n} $t "\n);\n\twire \[1:0\] cpu = 2'b10;\n" t]
  if {$n != 1} { error "end of port list not found in $src" }
  set f [open $dst w]; puts -nonewline $f $t; close $f
}
# kernel copy with BarrelShifter := 0 (shifts take more cycles, saves LUT)
proc patch_nobarrel {tg dstdir} {
  set f [open $tg/TG68KdotC_Kernel.vhd r]; set t [read $f]; close $f
  set n [regsub {BarrelShifter : integer := 1;} $t {BarrelShifter : integer := 0;} t]
  if {$n != 1} { error "BarrelShifter generic not found" }
  set f [open $dstdir/TG68KdotC_Kernel.vhd w]; puts -nonewline $f $t; close $f
  foreach g {TG68K_Pack TG68K_ALU TG68K_PMMU_030 TG68K_Cache_030} { file copy -force $tg/$g.vhd $dstdir/$g.vhd }
}

# dataController_top with macModel tied to 1 (Mac SE): lets synth drop the Mac II-only paths
proc patch_model_se {src dst} {
  set f [open $src r]; set t [read $f]; close $f
  set n [regsub {input \[2:0\] macModel,} $t {input [2:0] macModel_port_unused,} t]
  if {$n != 1} { error "macModel port not found in $src" }
  set n [regsub {\n\);\n} $t "\n);\n\twire \[2:0\] macModel = 3'd1;\n" t]
  if {$n != 1} { error "end of port list not found in $src" }
  set f [open $dst w]; puts -nonewline $f $t; close $f
}

# order as TG68K.qip: package, ALU, PMMU, cache, kernel (VHDL), then the Verilog wrapper
proc read_cpu {tg wrapper} {
  foreach f {TG68K_Pack TG68K_ALU TG68K_PMMU_030 TG68K_Cache_030 TG68KdotC_Kernel} {
    read_vhdl -vhdl2008 $tg/$f.vhd
  }
  read_verilog $wrapper
}

set dev_files [list \
  dataController_top.sv via6522.sv ncr5380.sv scsi.v swim.v floppy.v floppy_track_encoder.v mfm_track_encoder.v \
  scc.v uart/rxuart.v uart/txuart.v asc.sv rtc.v adb.sv ps2_kbd.sv ps2_mouse.v videoShifter.v]

proc run_cfg {name top reader} {
  global part out rtl
  puts "=== S1 start $name [clock format [clock seconds] -format %H:%M:%S]"
  close_project -quiet
  create_project -in_memory -part $part
  if {[catch {
    eval $reader
    set_property include_dirs [list $rtl $rtl/uart] [current_fileset]
    synth_design -top $top -part $part -mode out_of_context -flatten_hierarchy none
  } err]} { puts "=== S1 $name FAILED: $err"; return }
  report_utilization -file $out/$name.util.rpt
  report_utilization -hierarchical -hierarchical_depth 4 -file $out/$name.hier.rpt
  # flatten_hierarchy none keeps module boundaries; primitive counts over the whole netlist:
  set lut  [llength [get_cells -hier -filter {PRIMITIVE_GROUP == LUT}]]
  set ff   [llength [get_cells -hier -filter {PRIMITIVE_GROUP == FLOP_LATCH}]]
  set b36  [llength [get_cells -hier -filter {REF_NAME == RAMB36E1}]]
  set b18  [llength [get_cells -hier -filter {REF_NAME == RAMB18E1}]]
  set dsp  [llength [get_cells -hier -filter {REF_NAME == DSP48E1}]]
  set lutram [llength [get_cells -hier -filter {PRIMITIVE_GROUP == DMEM}]]
  puts "=== S1 $name LUT $lut FF $ff BRAM [expr {$b36 + $b18 / 2.0}] DSP $dsp LUTRAMcells $lutram"
}

foreach c $cfgs {
  switch $c {
    cpu030    { run_cfg $c tg68k [list read_cpu $tg $tg/tg68k.v] }
    cpu030_nc {
      patch_nocache $tg/tg68k.v $out/tg68k_nocache.v
      run_cfg $c tg68k [list read_cpu $tg $out/tg68k_nocache.v]
    }
    cpu030t {
      patch_cputie $tg/tg68k.v $out/tg68k_t.v
      run_cfg $c tg68k [list read_cpu $tg $out/tg68k_t.v]
    }
    cpu030t_nc {
      patch_nocache $tg/tg68k.v $out/tg68k_nc.v
      patch_cputie $out/tg68k_nc.v $out/tg68k_tnc.v
      run_cfg $c tg68k [list read_cpu $tg $out/tg68k_tnc.v]
    }
    cpu030t_nb {
      file mkdir $out/tg_nb
      patch_nobarrel $tg $out/tg_nb
      patch_nocache $tg/tg68k.v $out/tg68k_nc.v
      patch_cputie $out/tg68k_nc.v $out/tg68k_tnc.v
      run_cfg $c tg68k [list read_cpu $out/tg_nb $out/tg68k_tnc.v]
    }
    dev {
      set fl {}
      foreach f $dev_files { lappend fl $rtl/$f }
      run_cfg $c dataController_top [list apply {{fl} { foreach f $fl {
        read_verilog -sv $f } }} $fl]
    }
    dev_se {
      patch_model_se $rtl/dataController_top.sv $out/dataController_top_se.sv
      set fl [list $out/dataController_top_se.sv]
      foreach f $dev_files { if {$f ne "dataController_top.sv"} { lappend fl $rtl/$f } }
      run_cfg $c dataController_top [list apply {{fl} { foreach f $fl { read_verilog -sv $f } }} $fl]
    }
    dec       { run_cfg $c addrDecoder [list read_verilog $rtl/addrDecoder.v] }
    default   { puts "=== S1 unknown config $c" }
  }
}
puts "=== S1 done [clock format [clock seconds] -format %H:%M:%S]"
