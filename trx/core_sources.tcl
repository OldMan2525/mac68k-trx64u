# S8: the source lists of the Mac SE core (cores/macse), shared by mono/build_mono.tcl (the flat build) and synth_check.tcl (the OOC check of
# macse_core alone). Sourced by them; defines, relative to the Vivado working directory host/:
#   se_v      Verilog / SystemVerilog files (vendored MacPlus_MiSTer, our own RTL)   se_vhdl   VHDL (the VIA)
#   se_incs   include directories              fx68k.sv is read from a copy in $bdir with its two $readmemb paths made absolute (pristine rtl/src
#                                              stays as vendored; Vivado runs in host/ and would not find microrom.mem / nanorom.mem)
# Needs: $me = ../cores/macse (relative to host/), $bdir (output directory under host/, created here).
file mkdir $bdir
set se_src  $me/rtl/src
set se_trx  $me/rtl/trx
set fxdir   [file normalize $se_src/fx68k]
set fh [open $se_src/fx68k/fx68k.sv]; set txt [read $fh]; close $fh
set fxnew [string map [list {$readmemb("microrom.mem"} "\$readmemb(\"$fxdir/microrom.mem\"" {$readmemb("nanorom.mem"} "\$readmemb(\"$fxdir/nanorom.mem\""] $txt]
if {[string first "$fxdir/microrom.mem" $fxnew] < 0 || [string first "$fxdir/nanorom.mem" $fxnew] < 0} { error "fx68k.sv: the \$readmemb lines were not found (upstream changed?)" }
set fh [open $bdir/fx68k.sv w]; puts -nonewline $fh $fxnew; close $fh
set se_v [list $bdir/fx68k.sv $se_src/fx68k/fx68kAlu.sv $se_src/fx68k/uaddrPla.sv]
# S11b: MacPlus' via6522.vhd uses the same entity (via6522) and architecture (Gideon) names as the host's 1541 VIA (vendor/gideon): Vivado
# keeps only one of them ("[Synth 8-9872] overwriting existing secondary unit 'gideon'"), so the Mac may get the host's VIA. Renamed copies in
# the build dir (the vendored files stay pristine, NOTICE sha256 unchanged): entity se_via6522 / architecture se_gideon, and a copy of
# dataController_top.sv that instantiates se_via6522.
# S11g: by default the SV VIA the simulations boot with (rtl/lbm/via6522.sv renamed via6522_lbm in the build dir + rtl/trx/se_via6522.sv,
# the adapter to MacPlus' VIA ports). SE_VIA_VHDL=1 in the environment takes the renamed VHDL copy instead.
set se_via_vhdl [expr {[info exists ::env(SE_VIA_VHDL)] && $::env(SE_VIA_VHDL) eq "1"}]
set fh [open $me/rtl/lbm/via6522.sv]; set ltxt [read $fh]; close $fh
if {[regsub {(?n)^module via6522 *\(} $ltxt {module via6522_lbm (} ltxt] != 1} { error "rtl/lbm/via6522.sv: the module line was not found" }
set fh [open $bdir/via6522_lbm.sv w]; puts -nonewline $fh $ltxt; close $fh
set fh [open $se_src/via6522.vhd]; set txt [read $fh]; close $fh
set n1 [regsub -all -nocase {\mvia6522\M} $txt se_via6522 txt]
set n2 [regsub -all -nocase {\mgideon\M} $txt se_gideon txt]
if {$n1 != 3 || $n2 != 4} { error "via6522.vhd: expected 3 via6522 / 4 gideon words, found $n1 / $n2 (upstream changed?)" }
set fh [open $bdir/se_via6522.vhd w]; puts -nonewline $fh $txt; close $fh
set fh [open $se_src/dataController_top.sv]; set txt [read $fh]; close $fh
set n3 [regsub {\mvia6522(\s+via\s*\()} $txt {se_via6522\1} txt]
if {$n3 != 1} { error "dataController_top.sv: the via6522 instance was not found (upstream changed?)" }
set fh [open $bdir/dataController_top.sv w]; puts -nonewline $fh $txt; close $fh
lappend se_v $bdir/dataController_top.sv
foreach f {adb.sv cd_audio.sv ncr5380.sv ps2_kbd.sv \
           addrController_top.v addrDecoder.v cpu_wait.v dcd.v dcd_disk.v floppy.v floppy_track_decoder.v floppy_track_encoder.v \
           floppy_write_committer.v iwm.v mac_model.v ps2_mouse.v rtc.v scc.v scsi.v videoShifter.v videoTimer.v \
           dcd_link.v disk_pwm_duty.v uart/rxuart.v uart/txuart.v} { lappend se_v $se_src/$f }
lappend se_v $se_trx/se_machine.sv
set se_own [list]
foreach f {macse_core se_raster se_regs se_mem se_ce se_pixw se_dbgov se_keys se_mouse se_audio se_fdd se_wlog se_dskgate se_hdd se_eport se_afifo_rr} { lappend se_own $se_trx/$f.v }
lappend se_v {*}$se_own
if {$se_via_vhdl} { set se_vhdl [list $bdir/se_via6522.vhd] } else {
    set se_vhdl [list]
    lappend se_v $bdir/via6522_lbm.sv $se_trx/se_via6522.sv
}
puts "=== S11g VIA: [expr {$se_via_vhdl ? {VHDL (renamed se_via6522)} : {SV via6522_lbm + adapter se_via6522}}]"
set se_incs [list $se_src $se_src/fx68k]
puts "=== S8 sources: [llength $se_v] Verilog/SV files, [llength $se_vhdl] VHDL"
