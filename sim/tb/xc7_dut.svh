// SPDX-License-Identifier: CERN-OHL-S-2.0
// Copyright 2026 Romain Dolbeau
// Source location: https://github.com/MelkhiorVintageComputing/NuChip30

// xc7_dut.svh -- `included by cpu_bus.svh when NC30_XC7 is defined (make sim
// XC7=1): the bridge is rtl/xc7/nc30_top_xc7_xcvr.sv, its MMCMs, BUFGs and ODDR
// simulated with Xilinx's own models (unisims), behind the transceiver board of
// xcvr_board.svh.
//
// The top is the NuBus clock and /RESET source here: nub_clk (a wire in
// nubus_backplane.svh) is its ODDR output, and it holds /RESET until both MMCMs
// have locked and POR_CYCLES have passed. Its oscillator is clk_osc, 40 MHz. The
// MMCM on the 68030 CLK is built for one period, `XC7_CPU_PERIOD (default 40 ns),
// which +cpu_period must match.
//
// The top's NuBus pins are inout; the three-state lines go through the
// terminator model (nub_line), whose drive and bus nets are apart. Each such pin
// is joined to them by the pad enable inside the top: while it drives, its value
// goes onto the drive net; while not, it reads the terminated bus.

`ifndef XC7_CPU_PERIOD
`define XC7_CPU_PERIOD 40.0
`endif

logic clk_osc = 1'b0;
always #12.5 clk_osc = ~clk_osc;

tri1         nub_reset_n;
wire  [7:0]  p_ad_hi;
wire  [1:0]  p_ad_lo, p_tm;
wire         p_start, p_ack;

logic        x_oeab_a, x_oeab_d, x_clkba_a, x_clkba_d, x_sab_a, x_sab_d;
logic        x_oeba_a_n, x_oeba_d_n, x_clkab_a, x_clkab_d, x_sba_a, x_sba_d;

nc30_top_xc7_xcvr #(.CPU_PERIOD_NS(`XC7_CPU_PERIOD), .OSC_PERIOD_NS(25.0),
                    .TIMEOUT_CYCLES(256), .POR_CYCLES(20), .MIN_CYCLES(10)) u_dut (
    .rst_n(rst_n), .clk_osc(clk_osc), .clk_cpu(clk_cpu),
    .a_hi(cpu_a[31:24]), .a_lo(cpu_a[1:0]), .fc(cpu_fc), .siz(cpu_siz), .rw(cpu_rw),
    .as_n(cpu_as_n), .ds_n(cpu_ds_n), .rmc_n(cpu_rmc_n), .dsack_n(cpu_dsack_n),
    .ciin_n(cpu_ciin_n), .sterm_n(cpu_sterm_n), .berr_n(cpu_berr_n), .halt_n(cpu_halt_n),
    .br_n(cpu_br_n), .bg_n(cpu_bg_n), .bgack_n(cpu_bgack_n), .cpu_reset_n(1'b1),
    .nub_clk(nub_clk), .nub_reset_n(nub_reset_n), .nub_id_n(dut_id_n),
    .nub_ad_hi_n(p_ad_hi), .nub_ad23_n(ad_n[23]), .nub_ad_lo_n(p_ad_lo), .nub_tm_n(p_tm),
    .nub_start_n(p_start), .nub_ack_n(p_ack), .nub_rqst_n(rqst_n), .nub_arb_n(arb_n),
    .x_oeab_a(x_oeab_a), .x_oeba_a_n(x_oeba_a_n), .x_clkab_a(x_clkab_a), .x_clkba_a(x_clkba_a),
    .x_sab_a(x_sab_a), .x_sba_a(x_sba_a), .x_oeab_d(x_oeab_d), .x_oeba_d_n(x_oeba_d_n),
    .x_clkab_d(x_clkab_d), .x_clkba_d(x_clkba_d), .x_sab_d(x_sab_d), .x_sba_d(x_sba_d));

// The terminated three-state lines, joined through the top's own pad enables.
wire g_ad_oe    = u_dut.u_io.nub_ad_oe;
wire g_tm_oe    = u_dut.u_io.nub_tm_oe;
wire g_start_oe = u_dut.u_io.nub_start_oe;
wire g_ack_oe   = u_dut.u_io.nub_ack_oe;

assign p_ad_hi        = g_ad_oe    ? 'z : ad_n[31:24];
assign p_ad_lo        = g_ad_oe    ? 'z : ad_n[1:0];
assign p_tm           = g_tm_oe    ? 'z : tm_n;
assign p_start        = g_start_oe ? 1'bz : start_n;
assign p_ack          = g_ack_oe   ? 1'bz : ack_n;
assign ad_drv[31:24]  = g_ad_oe    ? p_ad_hi : 'z;
assign ad_drv[1:0]    = g_ad_oe    ? p_ad_lo : 'z;
assign tm_drv         = g_tm_oe    ? p_tm    : 'z;
assign start_drv      = g_start_oe ? p_start : 1'bz;
assign ack_drv        = g_ack_oe   ? p_ack   : 1'bz;

// For the 68030-side checks in cpu_bus.svh.
wire        c_dsack_oe  = `DUT_CORE.dsack_oe;
wire [1:0]  c_dsack_n_o = `DUT_CORE.dsack_n_o;

if (1) begin : g_ext_pins
  `include "xcvr_board.svh"
end

// Reset: release rst_n, then wait for both MMCMs to lock and for /RESET to be
// released -- the top holds it until then.
task automatic reset_dut;
  rst_n = 1'b0;
  #200;
  rst_n = 1'b1;
  wait (u_dut.locked_n === 1'b1);
  wait (nub_reset_n === 1'b1);
  repeat (4) @(posedge nub_clk);
  bp_check = 1;
endtask
