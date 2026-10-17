// SPDX-License-Identifier: CERN-OHL-S-2.0
// Copyright 2026 Romain Dolbeau
// Source location: https://github.com/MelkhiorVintageComputing/NuChip30

// host_region -- one host_mem on the shared 68030 bus nets: its data, DSACK and
// STERM driven only while it is selected, BERR and HALT open collector. The
// memory itself is the instance m (testbenches reach m.mem, m.berr_rt, ...).
//
// Read data reach the pins DHOLD after host_mem produces them, so that they stay
// valid that long after the clock edge where host_mem moves on: MC68030 EC #30,
// "Clock Low to Data-In Invalid (Synchronous Hold)", at least 6 ns at 50 MHz (8 at
// 25 MHz). host_mem itself changes its synchronous data at that very edge. The
// delay is well inside #31 (DSACK asserted to data valid, 13 ns at 50 MHz) and
// #29A (data off within 20 ns of AS negated).

`timescale 1ns/1ps

module host_region #(
    parameter int          PORT_BYTES = 4,
    parameter int          WAITS      = 0,
    parameter bit          SYNC       = 1'b0,
    parameter logic [31:0] BASE       = 32'h0,
    parameter real         DHOLD      = 6.0
) (
    input  logic        clk,
    input  logic        rst_n,
    input  logic [31:0] a,
    input  logic [1:0]  siz,
    input  logic [2:0]  fc,
    input  logic        as_n,
    input  logic        ds_n,
    input  logic        rw,
    inout  wire  [31:0] d,
    output wire  [1:0]  dsack_n,
    output wire         sterm_n,
    output wire         berr_n,
    output wire         halt_n
);

  logic [31:0] d_o;
  logic        d_oe, sel, sterm, berr, halt, cback, ciin;
  logic [1:0]  dsack;

  host_mem #(.PORT_BYTES(PORT_BYTES), .WAITS(WAITS), .SYNC(SYNC), .BASE(BASE),
             .MASK(32'hFF00_0000), .ABITS(12)) m (
      .clk(clk), .rst_n(rst_n), .a_i(a), .siz_i(siz), .fc_i(fc), .as_n_i(as_n),
      .ds_n_i(ds_n), .rw_i(rw), .cbreq_n_i(1'b1), .d_i(d), .wr_inhibit_i(1'b0),
      .d_o(d_o), .d_oe(d_oe), .dsack_n_o(dsack), .sterm_n_o(sterm), .cback_n_o(cback),
      .ciin_n_o(ciin), .sel_o(sel), .berr_n_o(berr), .halt_n_o(halt));

  assign #(DHOLD) d = d_oe ? d_o : 'z;
  assign dsack_n = sel  ? dsack : 'z;
  assign sterm_n = sel  ? sterm : 1'bz;
  assign berr_n  = berr ? 1'bz  : 1'b0;
  assign halt_n  = halt ? 1'bz  : 1'b0;

endmodule
