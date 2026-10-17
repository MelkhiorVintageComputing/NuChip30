# SPDX-License-Identifier: CERN-OHL-S-2.0
# Copyright 2026 Romain Dolbeau
# Source location: https://github.com/MelkhiorVintageComputing/NuChip30

# Constraints for nc30_top_fpga_xcvr (as for nc30_top_fpga) that depend on the netlist, sourced by synth.tcl
# and impl.tcl after synthesis (an XDC file cannot use if).
#
# With USE_CLKGEN the core runs from nc30_clkgen's flip-flop: clk40 divided by
# four, high for three of its periods -- rising on source edge 1, falling on 7,
# rising again on 9 (IEEE 3.2.1.1: 75 ns high, 25 ns low).

set gen_q [get_pins -quiet -hier -filter {NAME =~ *u_clkgen/nub_clk_o_reg/Q}]
if {[llength $gen_q] > 0} {
    create_generated_clock -name nub_gen -source [get_ports clk40] -edges {1 7 9} $gen_q
    set_max_delay -datapath_only -from [get_clocks clk_cpu] -to [get_clocks nub_gen] 20.000
    set_max_delay -datapath_only -from [get_clocks nub_gen] -to [get_clocks clk_cpu] 20.000
    puts "NC30: generated NuBus clock declared on $gen_q"
}
