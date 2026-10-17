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

# Every pin 3.3 V CMOS: the 74ACT16651 controls have TTL thresholds (V_IH 2 V,
# SCAS449A p6), and the NuBus and 68030 lines reach the FPGA through level
# translation on the board. Pin locations wait for the board.
set_property IOSTANDARD LVCMOS33 [get_ports *]

# The transceiver clocks and enables are timing-critical board signals: fast
# edges. x_clkab_d, the clock of a card read's data from a synchronous (STERM)
# port, has to reach the 74ACT16651 within 68030 EC #30 (6 ns at 50 MHz) less its
# 1 ns hold after CLK low (doc/design.md "Board timing"): its flip-flop goes into
# the I/O block.
set_property SLEW FAST [get_ports x_*]
set_property DRIVE 16  [get_ports x_*]
set xab [get_cells -quiet -hier -filter {NAME =~ *u_cpu_master/x_clkab_d_reg}]
if {[llength $xab] > 0} { set_property IOB TRUE $xab }
