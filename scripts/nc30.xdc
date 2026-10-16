# SPDX-License-Identifier: CERN-OHL-S-2.0
# Copyright 2026 Romain Dolbeau
# Source location: https://github.com/MelkhiorVintageComputing/NuChip30

# NuChip30 timing constraints (out of context).
#
# clk_cpu: the MC68030 CLK. The IIci runs it at 25 MHz; constrained here at 50 MHz,
# the fastest MC68030 grade (EC section 10), so that one bitstream serves every grade.
#
# nub_clk: the NuBus /CLK pin. IEEE 3.2.1.1: 100 ns period, 75 ns unasserted
# (electrically high) then 25 ns asserted (low). The rising edge is the driving
# edge, the falling edge the sampling edge, so input-register-to-state-machine
# paths have only the 25 ns low phase.
#
# The two are asynchronous; everything that crosses goes through nc30_sync or
# nc30_hs. A handshake's bundle is held stable from before its toggle is sent
# until after the answer has come back, and the toggle takes at least one whole
# destination period through its two flops, so a bundle path only has to be
# shorter than the destination's period. That is a datapath-only maximum delay,
# not a cut: set_clock_groups would leave the bundles unconstrained.

create_clock -period 20.000  -name clk_cpu -waveform {0.000 10.000} [get_ports clk_cpu]
create_clock -period 100.000 -name nub_clk -waveform {0.000 75.000} [get_ports nub_clk]

set_max_delay -datapath_only -from [get_clocks clk_cpu] -to [get_clocks nub_clk] 20.000
set_max_delay -datapath_only -from [get_clocks nub_clk] -to [get_clocks clk_cpu] 20.000

# rst_n is asynchronous by construction (released through nc30_rst_sync).
set_false_path -from [get_ports rst_n]
