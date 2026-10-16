# SPDX-License-Identifier: CERN-OHL-S-2.0
# Copyright 2026 Romain Dolbeau
# Source location: https://github.com/MelkhiorVintageComputing/NuChip30

# Vivado place and route, out of context (adapted from RD68021).
#
#   vivado -mode batch -source scripts/impl.tcl -tclargs <build> <top> <part>

set build  [lindex $argv 0]
set top    [lindex $argv 1]
set part   [lindex $argv 2]
# Optional: NAME=VALUE generics, e.g. USE_CLKGEN=1 (make GENERICS=...).
set gens   [lrange $argv 3 end]
set genargs {}
foreach g $gens { lappend genargs -generic $g }

puts "NC30: implementing $top for $part"

set fp [open $build/rtl.f r]
set rtl [split [string trim [read $fp]] "\n"]
close $fp

set_msg_config -id "Synth 8-6901" -new_severity ERROR

foreach f $rtl {
    if {[string length [string trim $f]] > 0} {
        read_verilog -sv $f
    }
}
# A top with its own constraints file uses it; otherwise the core's.
if {[file exists scripts/${top}.xdc]} {
    read_xdc scripts/${top}.xdc
} else {
    read_xdc scripts/nc30.xdc
}

synth_design -top $top -part $part -mode out_of_context -flatten_hierarchy none {*}$genargs
if {[file exists scripts/${top}.tcl]} { source scripts/${top}.tcl }
opt_design
place_design
phys_opt_design
route_design

report_utilization               -file $build/impl_utilization.rpt
report_utilization -hierarchical -file $build/impl_utilization_hier.rpt
report_timing_summary -delay_type max -max_paths 20 -file $build/impl_timing.rpt
report_cdc -file $build/impl_cdc.rpt
write_checkpoint -force $build/${top}_impl.dcp

set fail 0
foreach clk {clk_cpu nub_clk} {
    set p [get_timing_paths -delay_type max -group $clk -quiet]
    set h [get_timing_paths -delay_type min -group $clk -quiet]
    if {[llength $p] == 0} { puts "NC30: $clk no timing paths"; continue }
    set wns [get_property SLACK $p]
    set whs [get_property SLACK $h]
    puts "NC30: $clk routed WNS $wns ns, WHS $whs ns"
    if {$wns < 0 || $whs < 0} { set fail 1 }
}
puts "NC30: cells LUT [llength [get_cells -hier -filter {PRIMITIVE_GROUP == LUT}]] \
     FF [llength [get_cells -hier -filter {PRIMITIVE_GROUP == FLOP_LATCH}]]"
if {$fail} {
    puts "NC30: TIMING NOT MET"
    exit 1
}
puts "NC30: implementation ok"
exit 0
