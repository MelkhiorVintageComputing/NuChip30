# SPDX-License-Identifier: CERN-OHL-S-2.0
# Copyright 2026 Romain Dolbeau
# Source location: https://github.com/MelkhiorVintageComputing/NuChip30

# Vivado out-of-context synthesis (adapted from RD68021).
#
#   vivado -mode batch -source scripts/synth.tcl -tclargs <build> <top> <part>
#
# Out of context: the bridge core has split _i/_o/_oe pins and no pads; the numbers
# are about the logic. nc30_top_fpga, which has real three-state pads, is the
# in-context run (make impl-fpga, later).

set build   [lindex $argv 0]
set top     [lindex $argv 1]
set part    [lindex $argv 2]
# Optional: NAME=VALUE generics, e.g. USE_CLKGEN=1 (make GENERICS=...).
set gens    [lrange $argv 3 end]
set genargs {}
foreach g $gens { lappend genargs -generic $g }

# A signal used before its declaration is only [Synth 8-6901], an *info* message.
# Questa rejects the same thing outright, so make Vivado agree. [Synth 8-3332]
# ("sequential element is unused") is deliberately NOT promoted -- coding standard.
set_msg_config -id {Synth 8-6901} -new_severity ERROR

set fp [open $build/rtl.f r]
set files [split [string trim [read $fp]] "\n"]
close $fp
# The Xilinx-only sources (rtl/xc7/), when the Makefile listed them.
if {[file exists $build/xc7.f]} {
    set fp [open $build/xc7.f r]
    set files [concat $files [split [string trim [read $fp]] "\n"]]
    close $fp
}

foreach f $files {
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

# A top with pads (nc30_top_fpga) is synthesised in context, so that its
# three-state pins become I/O buffers; out of context Vivado turns them into logic
# ([Synth 8-5799], a critical warning).
if {[string match "*top_*" $top]} {
    synth_design -top $top -part $part {*}$genargs
} else {
    synth_design -top $top -part $part -mode out_of_context {*}$genargs
}

if {[file exists scripts/${top}.tcl]} { source scripts/${top}.tcl }

write_checkpoint -force $build/${top}_synth.dcp
report_utilization -file $build/${top}_synth_util.rpt
report_timing_summary -file $build/${top}_synth_timing.rpt

# A skeleton has no timing paths at all, which is not an error -- do not let
# reporting it fail the run (coding standard, Vivado get_timing_paths quirk).
foreach clk [get_clocks] {
    set paths [get_timing_paths -delay_type max -group $clk -quiet]
    if {[llength $paths] > 0} {
        puts [format "SYNTH: %s  WNS %s ns" [get_property NAME $clk] [get_property SLACK [lindex $paths 0]]]
    } else {
        puts "SYNTH: [get_property NAME $clk]  no timing paths"
    }
}
puts [format "SYNTH: part %s  LUT %s  FF %s  BRAM %s" $part \
    [llength [get_cells -hier -filter {PRIMITIVE_GROUP == LUT}]] \
    [llength [get_cells -hier -filter {PRIMITIVE_GROUP == FLOP_LATCH}]] \
    [llength [get_cells -hier -filter {PRIMITIVE_GROUP == BLOCKRAM}]]]
