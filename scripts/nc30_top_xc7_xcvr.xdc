# SPDX-License-Identifier: CERN-OHL-S-2.0
# Copyright 2026 Romain Dolbeau
# Source location: https://github.com/MelkhiorVintageComputing/NuChip30

# nc30_top_xc7_xcvr: what does not depend on the generics. The input clocks are
# declared by scripts/nc30_top_xc7_xcvr.tcl from the MMCMs' CLKIN1_PERIOD, so that
# they follow CPU_PERIOD_NS and OSC_PERIOD_NS; the MMCM outputs are derived by
# Vivado from them. Pin locations and I/O delays wait for a board.

set_false_path -from [get_ports rst_n]
set_false_path -from [get_ports cpu_reset_n]
