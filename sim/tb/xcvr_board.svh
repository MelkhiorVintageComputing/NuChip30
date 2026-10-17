// SPDX-License-Identifier: CERN-OHL-S-2.0
// Copyright 2026 Romain Dolbeau
// Source location: https://github.com/MelkhiorVintageComputing/NuChip30

// xcvr_board.svh -- `included by cpu_bus.svh inside its NC30_EXT generate block:
// the four 74ACT16651s of the external-transceiver board (doc/pinout.md).
//
//   address pair  A23-2  <-> /AD23-2, straight; the two spare bits of the low
//                 group and the whole of the second chip's group 2 are unused
//   data pair     D31-24 <-> /AD7-0,  D23-16 <-> /AD15-8,
//                 D15-8  <-> /AD23-16, D7-0  <-> /AD31-24 (the byte swap, DCDMF
//                 Fig 1-8), all inverting: /AD is active low
//
// A side on the 68030 nets, B side on the NuBus drive nets (ad_drv), which is what
// the transceivers see of the bus. Each control from the FPGA arrives XCVR_TCO
// later, for its clock-to-out and the trace. 4 ns: an Artix-7 output flop in the
// IOB, a short trace. It has to be below 5 ns for CLKAB of a card read from a
// synchronous (STERM) port at 50 MHz: 68030 EC #30 holds the data 6 ns after CLK
// low, the 74ACT16651 needs 1 ns of it after CLKAB (doc/design.md). XCVR_TIMING selects the models'
// output timing (sim/models/ti_xcvr16.sv); 2 by default, so that a value used
// inside a transceiver's switching window is an X.
//
// A transceiver violation (short clock pulse, real-time loop) counts in
// cpu_errors.

`ifndef XCVR_TIMING
`define XCVR_TIMING 2
`endif

localparam real XCVR_TCO = 4.0;

wire bx_oeab_a, bx_oeab_d, bx_clkba_a, bx_clkba_d, bx_sab_a, bx_sab_d;
wire bx_oeba_a_n, bx_oeba_d_n, bx_clkab_a, bx_clkab_d, bx_sba_a, bx_sba_d;

assign #(XCVR_TCO) bx_oeab_a   = x_oeab_a;
assign #(XCVR_TCO) bx_oeab_d   = x_oeab_d;
assign #(XCVR_TCO) bx_clkba_a  = x_clkba_a;
assign #(XCVR_TCO) bx_clkba_d  = x_clkba_d;
assign #(XCVR_TCO) bx_sab_a    = x_sab_a;
assign #(XCVR_TCO) bx_sab_d    = x_sab_d;
assign #(XCVR_TCO) bx_oeba_a_n = x_oeba_a_n;
assign #(XCVR_TCO) bx_oeba_d_n = x_oeba_d_n;
assign #(XCVR_TCO) bx_clkab_a  = x_clkab_a;
assign #(XCVR_TCO) bx_clkab_d  = x_clkab_d;
assign #(XCVR_TCO) bx_sba_a    = x_sba_a;
assign #(XCVR_TCO) bx_sba_d    = x_sba_d;

// Unused transceiver pins, held by pull-ups (the datasheet asks for unused inputs
// to be held high or low).
tri1 [1:0] xa_spare_a, xa_spare_b;
tri1 [7:0] xa_unused_a, xa_unused_b;

sn74act16651 #(.TIMING(`XCVR_TIMING)) u_xa0 (
    .oeab1(bx_oeab_a), .oeba1_n(bx_oeba_a_n), .clkab1(bx_clkab_a), .clkba1(bx_clkba_a),
    .sab1(bx_sab_a), .sba1(bx_sba_a), .a1(cpu_a[23:16]), .b1(ad_drv[23:16]),
    .oeab2(bx_oeab_a), .oeba2_n(bx_oeba_a_n), .clkab2(bx_clkab_a), .clkba2(bx_clkba_a),
    .sab2(bx_sab_a), .sba2(bx_sba_a), .a2(cpu_a[15:8]), .b2(ad_drv[15:8]));

sn74act16651 #(.TIMING(`XCVR_TIMING)) u_xa1 (
    .oeab1(bx_oeab_a), .oeba1_n(bx_oeba_a_n), .clkab1(bx_clkab_a), .clkba1(bx_clkba_a),
    .sab1(bx_sab_a), .sba1(bx_sba_a),
    .a1({cpu_a[7:2], xa_spare_a}), .b1({ad_drv[7:2], xa_spare_b}),
    .oeab2(1'b0), .oeba2_n(1'b1), .clkab2(1'b0), .clkba2(1'b0),
    .sab2(1'b0), .sba2(1'b0), .a2(xa_unused_a), .b2(xa_unused_b));

sn74act16651 #(.TIMING(`XCVR_TIMING)) u_xd0 (
    .oeab1(bx_oeab_d), .oeba1_n(bx_oeba_d_n), .clkab1(bx_clkab_d), .clkba1(bx_clkba_d),
    .sab1(bx_sab_d), .sba1(bx_sba_d), .a1(cpu_d[31:24]), .b1(ad_drv[7:0]),
    .oeab2(bx_oeab_d), .oeba2_n(bx_oeba_d_n), .clkab2(bx_clkab_d), .clkba2(bx_clkba_d),
    .sab2(bx_sab_d), .sba2(bx_sba_d), .a2(cpu_d[23:16]), .b2(ad_drv[15:8]));

sn74act16651 #(.TIMING(`XCVR_TIMING)) u_xd1 (
    .oeab1(bx_oeab_d), .oeba1_n(bx_oeba_d_n), .clkab1(bx_clkab_d), .clkba1(bx_clkba_d),
    .sab1(bx_sab_d), .sba1(bx_sba_d), .a1(cpu_d[15:8]), .b1(ad_drv[23:16]),
    .oeab2(bx_oeab_d), .oeba2_n(bx_oeba_d_n), .clkab2(bx_clkab_d), .clkba2(bx_clkba_d),
    .sab2(bx_sab_d), .sba2(bx_sba_d), .a2(cpu_d[7:0]), .b2(ad_drv[31:24]));

int xcvr_seen = 0;
int xcvr_v;
always @(negedge nub_clk) begin
  xcvr_v = u_xa0.violations() + u_xa1.violations() +
           u_xd0.violations() + u_xd1.violations();
  if (xcvr_v != xcvr_seen) begin
    cpu_errors += xcvr_v - xcvr_seen;
    $display("  FAIL %0t: %0d transceiver violation(s)", $time, xcvr_v - xcvr_seen);
    xcvr_seen = xcvr_v;
  end
end
