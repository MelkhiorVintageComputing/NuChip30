# SPDX-License-Identifier: CERN-OHL-S-2.0
# Copyright 2026 Romain Dolbeau
# Source location: https://github.com/MelkhiorVintageComputing/NuChip30

# Vivado place and route (adapted from RD68021).
#
#   vivado -mode batch -source scripts/impl.tcl -tclargs <build> <top> <part>
#
# The core out of context. A top with pads (*top_*) in context, as synth.tcl
# does, so that its pins stay I/O buffers; with no board yet the placer chooses the
# pins and there are no I/O delays, so the result is the logic's and the clocks'.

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
# The Xilinx-only sources (rtl/xc7/), when the Makefile listed them.
if {[file exists $build/xc7.f]} {
    set fp [open $build/xc7.f r]
    set rtl [concat $rtl [split [string trim [read $fp]] "\n"]]
    close $fp
}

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

if {[string match "*top_*" $top]} {
    synth_design -top $top -part $part -flatten_hierarchy none {*}$genargs
} else {
    synth_design -top $top -part $part -mode out_of_context -flatten_hierarchy none {*}$genargs
}
if {[file exists scripts/${top}.tcl]} { source scripts/${top}.tcl }
opt_design
place_design

# 7-series: a single-ended clock input must be on the P side of an MRCC or SRCC
# pair (the only pin of the pair with a dedicated route to the clock buffers).
# Checked on every primary clock whose source is an input pin, whether the placer
# chose the pin or a board's XDC did.
set ckfail 0
foreach clk [get_clocks -quiet] {
    foreach port [get_ports -quiet [get_property SOURCE_PINS $clk]] {
        # Only a pin the clock comes in through: an input buffer behind it (with
        # USE_CLKGEN, nub_clk is declared a clock but is an output).
        set ibuf [get_cells -quiet -of [get_nets -quiet -of $port] \
                      -filter {REF_NAME =~ IBUF* || REF_NAME =~ IOBUF*}]
        if {[llength $ibuf] == 0} { continue }
        set pin [get_property PACKAGE_PIN $port]
        if {$pin eq ""} { continue }
        set func [get_property PIN_FUNC [get_package_pins $pin]]
        if {[regexp {_L[0-9]+P_.*_(MRCC|SRCC)_} $func]} {
            puts "NC30: clock input $port on $pin ($func)"
        } else {
            puts "NC30: clock input $port on $pin ($func) is not the P side of an MRCC/SRCC pair"
            set ckfail 1
        }
    }
}
if {$ckfail} { puts "NC30: CLOCK PIN RULE BROKEN"; exit 1 }
phys_opt_design
route_design

report_utilization               -file $build/impl_utilization.rpt
report_utilization -hierarchical -file $build/impl_utilization_hier.rpt
report_timing_summary -delay_type max -max_paths 20 -file $build/impl_timing.rpt
report_cdc -file $build/impl_cdc.rpt
write_checkpoint -force $build/${top}_impl.dcp

set fail 0
foreach clk [get_clocks] {
    set p [get_timing_paths -delay_type max -group $clk -quiet]
    set h [get_timing_paths -delay_type min -group $clk -quiet]
    if {[llength $p] == 0} { puts "NC30: $clk no timing paths"; continue }
    set wns [get_property SLACK $p]
    set whs [get_property SLACK $h]
    puts "NC30: $clk routed WNS $wns ns, WHS $whs ns"
    if {$wns < 0 || $whs < 0} { set fail 1 }
}
puts "NC30: cells LUT [llength [get_cells -hier -filter {PRIMITIVE_GROUP == LUT}]] \
     FF [llength [get_cells -hier -filter {PRIMITIVE_GROUP == FLOP_LATCH}]] \
     (LUT cells, not slice LUTs: see impl_utilization.rpt)"
# A top's own post-route measurements, if it has some, last: they may add
# constraints of their own.
if {[file exists scripts/${top}_post.tcl]} { source scripts/${top}_post.tcl }
if {$fail} {
    puts "NC30: TIMING NOT MET"
    exit 1
}
puts "NC30: implementation ok"
exit 0
