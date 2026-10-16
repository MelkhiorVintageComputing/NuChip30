# SPDX-License-Identifier: CERN-OHL-S-2.0
# Copyright 2026 Romain Dolbeau
# Source location: https://github.com/MelkhiorVintageComputing/NuChip30

# Quartus timing constraints. Mirrors scripts/nc30.xdc.
#
# derive_clock_uncertainty is explicit because Quartus adds none by default where
# Vivado does.

create_clock -period 20.000  -name clk_cpu -waveform {0.000 10.000} [get_ports clk_cpu]
create_clock -period 100.000 -name nub_clk -waveform {0.000 75.000} [get_ports nub_clk]
derive_clock_uncertainty

set_clock_groups -asynchronous -group [get_clocks clk_cpu] -group [get_clocks nub_clk]
set_false_path -from [get_ports rst_n]
