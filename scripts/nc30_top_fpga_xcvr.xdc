# SPDX-License-Identifier: CERN-OHL-S-2.0
# Copyright 2026 Romain Dolbeau
# Source location: https://github.com/MelkhiorVintageComputing/NuChip30

# nc30_top_fpga_xcvr (the external-transceiver variant), out of context: clocks only (no board, so no pin locations or
# I/O delays yet). See scripts/nc30.xdc for the reasoning; with USE_CLKGEN the
# NuBus clock is generated from clk40.

create_clock -period 20.000  -name clk_cpu -waveform {0.000 10.000} [get_ports clk_cpu]
create_clock -period 25.000  -name clk40   -waveform {0.000 12.500} [get_ports clk40]
create_clock -period 100.000 -name nub_clk -waveform {0.000 75.000} [get_ports nub_clk]

set_max_delay -datapath_only -from [get_clocks clk_cpu] -to [get_clocks nub_clk] 20.000
set_max_delay -datapath_only -from [get_clocks nub_clk] -to [get_clocks clk_cpu] 20.000

# With USE_CLKGEN the core runs from a generated clock: scripts/nc30_top_fpga.tcl
# declares it once the netlist exists (an XDC file cannot test for the cell).

set_false_path -from [get_ports rst_n]
set_false_path -from [get_ports cpu_reset_n]
