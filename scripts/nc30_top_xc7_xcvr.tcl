# SPDX-License-Identifier: CERN-OHL-S-2.0
# Copyright 2026 Romain Dolbeau
# Source location: https://github.com/MelkhiorVintageComputing/NuChip30

# Constraints for nc30_top_xc7_xcvr that depend on the netlist and its generics,
# sourced by synth.tcl and impl.tcl after synthesis.

# Input clocks at the periods the MMCMs were built for. Vivado derives the MMCM
# outputs: the core's clk_cpu (deskewed) and the NuBus clock (75/25).
set mcpu [get_cells -hier -filter {NAME =~ *u_mmcm_cpu}]
set mnub [get_cells -hier -filter {NAME =~ *u_mmcm_nub}]
set pcpu [get_property CLKIN1_PERIOD $mcpu]
set posc [get_property CLKIN1_PERIOD $mnub]
create_clock -name clk_cpu -period $pcpu [get_ports clk_cpu]
create_clock -name clk_osc -period $posc [get_ports clk_osc]
set ccpu [get_clocks -of_objects [get_pins $mcpu/CLKOUT0]]
set cnub [get_clocks -of_objects [get_pins $mnub/CLKOUT0]]
puts "NC30: clk_cpu $pcpu ns -> $ccpu, clk_osc $posc ns -> $cnub"

# The two domains cross only through nc30_sync / nc30_hs (doc/design.md): bundled
# data held for whole periods, so a datapath-only bound of one CPU period.
set_max_delay -datapath_only -from $ccpu -to $cnub $pcpu
set_max_delay -datapath_only -from $cnub -to $ccpu $pcpu

# Every pin 3.3 V CMOS; the transceiver controls fast; x_clkab_d's flip-flop in
# the IOB (doc/design.md "Board timing").
set_property IOSTANDARD LVCMOS33 [get_ports *]
set_property SLEW FAST [get_ports x_*]
set_property DRIVE 16  [get_ports x_*]
set xab [get_cells -quiet -hier -filter {NAME =~ *u_cpu_master/x_clkab_d_reg}]
if {[llength $xab] > 0} { set_property IOB TRUE $xab }
