# SPDX-License-Identifier: CERN-OHL-S-2.0
# Copyright 2026 Romain Dolbeau
# Source location: https://github.com/MelkhiorVintageComputing/NuChip30

# NuChip30 -- MC68030 to NuBus host bridge
#
# Adapted from RD68021's Makefile. The three always-available front-ends --
# iverilog, Verilator, yosys -- are what `make lint` runs and what the RTL is
# written against day to day. Vivado, Quartus and Questa each have their own
# target and none of them is in `make check`.

SHELL := /bin/bash

TOP   ?= nc30_core
BUILD ?= build
# Vivado generics for synth/impl, NAME=VALUE separated by spaces (USE_CLKGEN=1).
GENERICS ?=

VIVADO_SETTINGS ?= /opt/Xilinx/2025.2/Vivado/settings64.sh
QUARTUS_ROOTDIR ?= /opt/Altera/quartus
QUESTA_ROOTDIR  ?= /opt/Altera/questa_fse
XPART           ?= xc7a100tcsg324-1
AFAMILY         ?= "Cyclone V"
APART           ?= 5CSEMA5F31C6
export VIVADO_SETTINGS QUARTUS_ROOTDIR QUESTA_ROOTDIR

# ---------------------------------------------------------------------------
# The file list. Dependency-ordered, packages first: Vivado, Questa and iverilog
# need a package read before its users.
# ---------------------------------------------------------------------------
PKGS := rtl/nc30_pkg.sv
SRCS := rtl/nc30_rst_sync.sv \
        rtl/nc30_sync.sv \
        rtl/nc30_hs.sv \
        rtl/nc30_lanes.sv \
        rtl/nc30_nub_in.sv \
        rtl/nc30_capwin.sv \
        rtl/nc30_arbiter.sv \
        rtl/nc30_timeout.sv \
        rtl/nc30_nubus_master.sv \
        rtl/nc30_nubus_slave.sv \
        rtl/nc30_nubus.sv \
        rtl/nc30_cpu_slave.sv \
        rtl/nc30_cpu_master.sv \
        rtl/nc30_core.sv \
        rtl/nc30_nubreset.sv \
        rtl/nc30_clkgen.sv \
        rtl/nc30_top_fpga.sv \
        rtl/nc30_xcvr_io.sv \
        rtl/nc30_top_fpga_xcvr.sv

RTL := $(PKGS) $(SRCS)
VLT := rtl/nc30.vlt

IVFLAGS := -g2012 -Wall -Wno-timescale

.PHONY: all help dirs lint lint-source lint-iverilog lint-verilator lint-yosys \
        sim sim-ext sim-xc7 sweep stress print-rtl check synth impl lint-quartus quartus lint-questa clean

all: lint

help:
	@echo "NuChip30 -- MC68030 to NuBus host bridge"
	@echo
	@echo "The gate:"
	@echo "  make check        lint and sim, together"
	@echo "  make lint         source rules, then iverilog, Verilator and yosys"
	@echo "  make sim          the directed testbenches (iverilog); TBS=\"a_tb b_tb\" for some"
	@echo "  make sim-ext      the end-to-end testbenches on the external-transceiver variant"
	@echo "  make sweep        the CPU-side testbenches at every 68030 clock grade"
	@echo "  make stress       random concurrent traffic, several seeds and clocks"
	@echo "                    (EXT=1 for both: the external-transceiver variant)"
	@echo
	@echo "Vendor tools:"
	@echo "  make synth        Vivado synthesis, out of context ($(XPART))"
	@echo "  make impl         Vivado place and route, out of context"
	@echo "  make lint-quartus Quartus analysis and synthesis ($(AFAMILY) $(APART))"
	@echo "  make quartus      Quartus fit and timing"
	@echo "  make lint-questa  Questa vlog + vopt"
	@echo
	@echo "  make clean        remove build/"

dirs:
	@mkdir -p $(BUILD)

# ---------------------------------------------------------------------------
# Lint -- the three that need no vendor installation
# ---------------------------------------------------------------------------
lint: lint-source lint-iverilog lint-verilator lint-yosys
	@echo "PASS: lint"

lint-source:
	@python3 tools/src_lint.py $(SRCS)

# Run each tool into a log and decide from its exit status, rather than piping it
# through a filter (coding standard: a pipe throws the status away).
#
# iverilog prints a "sorry: ..." note for every unique case and every variable
# part-select in an always_ block; they are notes, filtered from what is shown.
NOTES := ': sorry: .*\(ignored\|all bits will be included\)\.$$'

# The core and both FPGA tops (with their pads and the clock generator; the
# external-transceiver one elaborates the core with EXT_XCVR = 1) are elaborated;
# LINT_TOPS lists them.
LINT_TOPS ?= nc30_core nc30_top_fpga nc30_top_fpga_xcvr

lint-iverilog: dirs
	@for t in $(LINT_TOPS); do \
	  iverilog $(IVFLAGS) -o $(BUILD)/$$t.vvp -s $$t $(RTL) > $(BUILD)/iverilog.$$t.log 2>&1 \
	    || { grep -v $(NOTES) $(BUILD)/iverilog.$$t.log; exit 1; }; \
	done
	@echo "  iverilog: ok"

lint-verilator: dirs
	@for t in $(LINT_TOPS); do \
	  verilator --lint-only -Wall --top-module $$t $(VLT) $(RTL) > $(BUILD)/verilator.$$t.log 2>&1 \
	    || { grep -v '^- V e r i l a t i o n\|^- Verilator:' $(BUILD)/verilator.$$t.log; exit 1; }; \
	done
	@echo "  verilator: ok"

# The full synth pass, so anything unsynthesisable is caught here. yosys returns 0
# on a warning, and two of its warnings are defects: multiple conflicting drivers
# and an inferred latch. Both are gates, not the exit code.
lint-yosys: dirs
	@for t in $(LINT_TOPS); do \
	  yosys -p "read_verilog -sv $(RTL); synth -top $$t; \
	      write_verilog $(BUILD)/$${t}_yosys.v" > $(BUILD)/yosys.$$t.log 2>&1 \
	    || { tail -40 $(BUILD)/yosys.$$t.log; exit 1; }; \
	  if grep -q 'multiple conflicting drivers\|Warning: Identifier .* is implicitly declared\|inferring latch\|Latch inferred' $(BUILD)/yosys.$$t.log; then \
	    echo "FAIL: yosys $$t"; \
	    grep -n 'multiple conflicting drivers\|implicitly declared\|inferring latch\|Latch inferred' $(BUILD)/yosys.$$t.log | head -20; \
	    exit 1; fi; \
	done
	@echo "  yosys: ok"

# ---------------------------------------------------------------------------
# Directed testbenches
#
# Each one runs to completion and prints PASS or FAIL. The loop fails on a FAIL
# and ALSO on a missing PASS: a testbench that stopped early without saying so is
# not a testbench that passed.
# ---------------------------------------------------------------------------
TBS ?= $(patsubst sim/tb/%.sv,%,$(wildcard sim/tb/*_tb.sv))
MODELS := $(wildcard sim/models/*.sv)

# EXT=1 builds the testbenches with NC30_EXT: the bridge is the external-
# transceiver variant (EXT_XCVR = 1) behind the board of sim/tb/xcvr_board.svh.
# Its builds and logs are named <tb>.ext.*.
#
# XC7=1 goes further: the bridge is the Xilinx top rtl/xc7/nc30_top_xc7_xcvr.sv,
# its MMCMs, BUFGs and ODDR simulated with Xilinx's own models from the Vivado
# installation. Builds and logs are <tb>.xc7.*; XC7_CPU_PERIOD is the 68030 clock
# its MMCM is built for (the testbench is run at the same period).
EXT ?= 0
XC7 ?= 0
XC7_CPU_PERIOD ?= 40.0
XILINX_VSRC ?= /opt/Xilinx/2025.2/Vivado/data/verilog/src
XC7_SRCS := $(wildcard rtl/xc7/*.sv)
XC7_SIMLIB := $(addprefix $(XILINX_VSRC)/unisims/,MMCME2_BASE.v MMCME2_ADV.v BUFG.v ODDR.v) \
              $(XILINX_VSRC)/glbl.v
ifeq ($(XC7),1)
SIMDEFS := -DNC30_EXT -DNC30_XC7 -DXC7_CPU_PERIOD=$(XC7_CPU_PERIOD)
SIMSUF  := .xc7
SIMTAG  := (xc7)
SIMXTRA := $(XC7_SRCS) $(XC7_SIMLIB)
SIMTOPS := -s glbl
PLUSARGS += +cpu_period=$(XC7_CPU_PERIOD)
else ifeq ($(EXT),1)
SIMDEFS := -DNC30_EXT
SIMSUF  := .ext
SIMTAG  := (ext)
else
SIMDEFS :=
SIMSUF  :=
SIMTAG  :=
endif
# The testbenches that put the whole bridge between a 68030 and NuBus.
EXT_TBS ?= cpu2nubus_tb nubus2cpu_tb stress_tb

sim: dirs
	@ok=1; for tb in $(TBS); do \
	  b=$(BUILD)/$$tb$(SIMSUF); \
	  iverilog $(IVFLAGS) $(SIMDEFS) -I sim/tb -I sim/models -o $$b.vvp -s $$tb $(SIMTOPS) \
	      $(RTL) $(SIMXTRA) $(MODELS) sim/tb/$$tb.sv > $$b.build.log 2>&1 \
	    || { echo "FAIL: $$tb $(SIMTAG) did not elaborate"; \
	         grep -v $(NOTES) $$b.build.log; ok=0; continue; }; \
	  vvp -n $$b.vvp $(PLUSARGS) > $$b.log 2>&1; \
	  if grep -q '^FAIL' $$b.log; then \
	    echo "FAIL: $$tb $(SIMTAG)"; grep -E '^  FAIL|^FAIL' $$b.log | head -30; ok=0; \
	  elif ! grep -q '^PASS' $$b.log; then \
	    echo "FAIL: $$tb $(SIMTAG) reported no PASS"; tail -20 $$b.log; ok=0; \
	  else \
	    echo "  $$(grep -E '^PASS' $$b.log | head -1) $(SIMTAG)"; \
	  fi; \
	done; test $$ok -eq 1

sim-ext:
	@$(MAKE) --no-print-directory sim EXT=1 TBS="$(EXT_TBS)"

# The Xilinx top, simulated with the Vivado installation's models (not in check:
# it needs Vivado installed).
sim-xc7:
	@$(MAKE) --no-print-directory sim XC7=1 TBS="$(EXT_TBS)"

check: lint sim sim-ext
	@echo "PASS: check"

# Random concurrent traffic: stress_tb over seeds and CPU clock periods.
STRESS_SEEDS   ?= 1 2 3 4 5 6 7 8
STRESS_PERIODS ?= 62.5 40 33.3 20
stress: dirs
	@$(MAKE) --no-print-directory sim TBS=stress_tb > /dev/null || true
	@ok=1; for s in $(STRESS_SEEDS); do for p in $(STRESS_PERIODS); do \
	  l=$(BUILD)/stress$(SIMSUF).$$s.$$p.log; \
	  vvp -n $(BUILD)/stress_tb$(SIMSUF).vvp +seed=$$s +cpu_period=$$p > $$l 2>&1; \
	  if grep -q '^PASS' $$l && ! grep -q '^FAIL' $$l; then \
	    echo "  $$(grep '^PASS' $$l) $(SIMTAG)"; \
	  else echo "FAIL: stress_tb $(SIMTAG) seed $$s at $$p ns"; grep FAIL $$l | head; ok=0; fi; \
	done; done; test $$ok -eq 1

# The clock-domain crossing at every MC68030 speed grade (16, 20, 25, 33, 50 MHz)
# and at two periods unrelated to the NuBus clock.
SWEEP_PERIODS ?= 62.5 50 40 30 20 37.3 23.1
SWEEP_TBS     ?= cpu2nubus_tb nubus2cpu_tb
sweep: dirs
	@$(MAKE) --no-print-directory sim TBS="$(SWEEP_TBS)" > /dev/null || true
	@ok=1; for tb in $(SWEEP_TBS); do for p in $(SWEEP_PERIODS); do \
	  l=$(BUILD)/$$tb$(SIMSUF).$$p.log; \
	  vvp -n $(BUILD)/$$tb$(SIMSUF).vvp +cpu_period=$$p > $$l 2>&1; \
	  if grep -q '^PASS' $$l && ! grep -q '^FAIL' $$l; then \
	    echo "  $$(grep '^PASS' $$l) $(SIMTAG)"; \
	  else echo "FAIL: $$tb $(SIMTAG) at $$p ns"; grep FAIL $$l | head; ok=0; fi; \
	done; done; test $$ok -eq 1

# ---------------------------------------------------------------------------
# Vendor tools
# ---------------------------------------------------------------------------
$(BUILD)/rtl.f: Makefile | dirs
	@printf '%s\n' $(RTL) > $@

# Vivado also reads the Xilinx-only sources (rtl/xc7/); Quartus and Questa do not.
$(BUILD)/xc7.f: Makefile | dirs
	@printf '%s\n' $(XC7_SRCS) > $@

synth: $(BUILD)/rtl.f $(BUILD)/xc7.f
	@set -o pipefail; scripts/vivado.sh -mode batch -nojournal -nolog \
	    -source scripts/synth.tcl -tclargs $(BUILD) $(TOP) $(XPART) $(GENERICS) \
	    > $(BUILD)/vivado_synth.log 2>&1 \
	  || { grep -E 'ERROR|CRITICAL' $(BUILD)/vivado_synth.log | head -30; tail -20 $(BUILD)/vivado_synth.log; exit 1; }
	@grep -E '^SYNTH:' $(BUILD)/vivado_synth.log
	@if grep -q 'CRITICAL WARNING' $(BUILD)/vivado_synth.log; then \
	    echo "FAIL: vivado critical warnings"; grep 'CRITICAL WARNING' $(BUILD)/vivado_synth.log | head; exit 1; fi
	@echo "  vivado synth: ok"

impl: $(BUILD)/rtl.f $(BUILD)/xc7.f
	@set -o pipefail; scripts/vivado.sh -mode batch -nojournal -nolog \
	    -source scripts/impl.tcl -tclargs $(BUILD) $(TOP) $(XPART) $(GENERICS) \
	    > $(BUILD)/vivado_impl.log 2>&1 \
	  || { grep -E 'ERROR|CRITICAL|NC30:' $(BUILD)/vivado_impl.log | head -30; exit 1; }
	@grep -E '^NC30:' $(BUILD)/vivado_impl.log

# Quartus turns a package-scoped name in a port connection into an implicit net
# and exits 0 (coding standard); grep for it.
lint-quartus: $(BUILD)/rtl.f
	@scripts/altera.sh quartus_sh -t scripts/quartus.tcl map $(BUILD) $(TOP) $(AFAMILY) $(APART) \
	    > $(BUILD)/quartus_map.log 2>&1 \
	  || { grep -E 'Error|QUARTUS' $(BUILD)/quartus_map.log | head -30; exit 1; }
	@if grep -q 'Warning (10236)\|Implicit Net warning' $(BUILD)/quartus_map.log; then \
	    echo "FAIL: quartus implicit net"; grep 'Warning (10236)' $(BUILD)/quartus_map.log | head; exit 1; fi
	@echo "  quartus map: ok"

quartus: $(BUILD)/rtl.f
	@scripts/altera.sh quartus_sh -t scripts/quartus.tcl fit $(BUILD) $(TOP) $(AFAMILY) $(APART) \
	    > $(BUILD)/quartus_fit.log 2>&1 \
	  || { grep -E 'Error|QUARTUS' $(BUILD)/quartus_fit.log | head -30; exit 1; }
	@echo "  quartus fit: ok"

lint-questa: dirs
	@scripts/questa.sh $(BUILD) $(TOP) $(RTL) > $(BUILD)/questa.log 2>&1 \
	  || { cat $(BUILD)/questa.log; exit 1; }
	@echo "  questa: ok"

clean:
	rm -rf $(BUILD)

# The dependency-ordered file list, for ad-hoc runs: iverilog $$(make -s print-rtl) ...
print-rtl:
	@echo $(RTL)
