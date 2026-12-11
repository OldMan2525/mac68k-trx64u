# S8: out-of-context synthesis of macse_core alone (machine + glue, no host): LUT / BRAM / DSP of the core, in minutes. From the repo:
#   docker run --rm --user "$(id -u):$(id -g)" -e HOME=/tmp -v ~/TRX64U-MultiCore:/w -w /w/host vivado-env:2024.1 vivado -mode batch -nojournal -nolog \
#     -source /w/cores/macse/synth_check.tcl 2>&1 | grep -E "ERROR|CRITICAL|=== |Finished Synth"
# (scripts/s8.sh quick does this and prints the table.) Writes /w/macse-synth-out (delete it afterwards).
set part xc7a50tfgg484-1
set me ../cores/macse
set bdir /w/macse-synth-out
source $me/core_sources.tcl
create_project -in_memory -part $part
set_property target_language Verilog [current_project]
read_verilog -sv $se_v
if {[llength $se_vhdl]} { read_vhdl -library work $se_vhdl }
synth_design -top macse_core -part $part -mode out_of_context -include_dirs $se_incs
report_utilization -file $bdir/utilization.rpt
report_utilization -hierarchical -hierarchical_depth 3 -file $bdir/utilization_hier.rpt
set fh [open $bdir/utilization.rpt]; set t [read $fh]; close $fh
foreach ln [split $t "\n"] { if {[regexp {^\| (Slice LUTs|LUT as Logic|LUT as Memory|Slice Registers|Block RAM Tile|RAMB36/FIFO|RAMB18|DSPs) } $ln]} { puts "=== $ln" } }
puts "=== S8 synth_check: done"
