// SPDX-License-Identifier: CERN-OHL-S-2.0
// Copyright 2026 Romain Dolbeau
// Source location: https://github.com/MelkhiorVintageComputing/NuChip30

// sn74abt16652 -- TI SN74ABT16652 16-bit bus transceiver and register, from the
// datasheet (SCBS215B; doc/spec.md 8). Two independent 8-bit groups.
//
// Per group (function table, p2):
//   B port driven when OEAB = 1, with SAB ? stored A : real-time A;
//   A port driven when OEBA = 0, with SBA ? stored B : real-time B;
//   the A->B register loads A on every CLKAB rising edge, the B->A register B on
//   every CLKBA rising edge, whatever the enables and selects.
//
// TIMING (parameter):
//   0  zero delay;
//   1  every output change after the maximum delay (5.9 ns);
//   2  every output change goes X after the minimum delay (1 ns) and takes its
//      value at the maximum: whoever samples inside the window sees X.
//
// Checks:
//   - a register bit whose input changed less than t_su before the edge, or at
//     the edge itself (t_h = 0: a same-instant change is a race), loads X. It is
//     not an error by itself: a capture window clocks the register while the bus
//     is still settling, and only the final load matters. Using an X is what a
//     testbench catches;
//   - a clock pulse shorter than t_w, and both ports enabled in real-time mode
//     (the bus-hold configuration, which the bridge never uses), count in
//     `violations`, which a testbench requires to be 0.

`timescale 1ns/1ps

module sn74abt16652_grp #(
    parameter int TIMING = 0
) (
    input  logic       oeab,
    input  logic       oeba_n,
    input  logic       clkab,
    input  logic       clkba,
    input  logic       sab,
    input  logic       sba,
    inout  wire  [7:0] a,
    inout  wire  [7:0] b
);

  localparam realtime TSU  = 3.0;
  localparam realtime TW   = 4.3;
  localparam realtime TMIN = 1.0;
  localparam realtime TMAX = 5.9;

  int violations = 0;

  logic [7:0] rab, rba;            // the A->B and B->A registers
  logic [7:0] a_val, b_val;        // what each port should drive, zero delay
  logic [7:0] a_drv, b_drv;        // the same after the output delay

  initial begin
    rab = 'x;
    rba = 'x;
  end

  always_comb begin
    for (int i = 0; i < 8; i++) begin
      b_val[i] = (oeab   === 1'b1) ? (sab ? rab[i] : a[i]) :
                 (oeab   === 1'b0) ? 1'bz : 1'bx;
      a_val[i] = (oeba_n === 1'b0) ? (sba ? rba[i] : b[i]) :
                 (oeba_n === 1'b1) ? 1'bz : 1'bx;
    end
  end

  genvar k;
  generate
  for (k = 0; k < 8; k++) begin : g_bit
    if (TIMING == 0) begin : g_zero
      always @* begin a_drv[k] = a_val[k]; b_drv[k] = b_val[k]; end
    end else if (TIMING == 1) begin : g_max
      always @(a_val[k]) a_drv[k] <= #(TMAX) a_val[k];
      always @(b_val[k]) b_drv[k] <= #(TMAX) b_val[k];
    end else begin : g_window
      always @(a_val[k]) begin
        a_drv[k] <= #(TMIN) 1'bx;
        a_drv[k] <= #(TMAX) a_val[k];
      end
      always @(b_val[k]) begin
        b_drv[k] <= #(TMIN) 1'bx;
        b_drv[k] <= #(TMAX) b_val[k];
      end
    end
  end
  endgenerate

  assign a = a_drv;
  assign b = b_drv;

  // ------------------------------------------------------------ registers
  realtime ta [0:7];               // when each port bit last changed
  realtime tb [0:7];
  realtime t_ab_rise, t_ba_rise;
  realtime t_ab_edge, t_ba_edge;   // last edge of either sense, for t_w

  initial begin
    for (int i = 0; i < 8; i++) begin ta[i] = -100.0; tb[i] = -100.0; end
    t_ab_rise = -100.0; t_ba_rise = -100.0;
    t_ab_edge = -100.0; t_ba_edge = -100.0;
  end

  generate
  for (k = 0; k < 8; k++) begin : g_watch
    always @(a[k]) begin
      ta[k] = $realtime;
      if ($realtime == t_ab_rise) rab[k] = 1'bx;      // hold: a race with the edge
    end
    always @(b[k]) begin
      tb[k] = $realtime;
      if ($realtime == t_ba_rise) rba[k] = 1'bx;
    end
  end
  endgenerate

  always @(posedge clkab) begin
    t_ab_rise = $realtime;
    for (int i = 0; i < 8; i++)
      rab[i] = ($realtime - ta[i] < TSU) ? 1'bx : a[i];
  end

  always @(posedge clkba) begin
    t_ba_rise = $realtime;
    for (int i = 0; i < 8; i++)
      rba[i] = ($realtime - tb[i] < TSU) ? 1'bx : b[i];
  end

  // t_w: both the high and the low phase. The first edge after time 0 is not
  // judged (the clock was not running).
  always @(clkab) begin
    if (t_ab_edge > 0.0 && $realtime - t_ab_edge < TW) begin
      violations++;
      $display("%t sn74abt16652 %m: CLKAB pulse %0.2f ns < t_w", $realtime, $realtime - t_ab_edge);
    end
    t_ab_edge = $realtime;
  end

  always @(clkba) begin
    if (t_ba_edge > 0.0 && $realtime - t_ba_edge < TW) begin
      violations++;
      $display("%t sn74abt16652 %m: CLKBA pulse %0.2f ns < t_w", $realtime, $realtime - t_ba_edge);
    end
    t_ba_edge = $realtime;
  end

  // The bus-hold loop: both ports driven from each other.
  always @(oeab or oeba_n or sab or sba) begin
    #0;
    if (oeab === 1'b1 && oeba_n === 1'b0 && sab === 1'b0 && sba === 1'b0) begin
      violations++;
      $display("%t sn74abt16652 %m: both ports enabled in real-time mode", $realtime);
    end
  end

endmodule

module sn74abt16652 #(
    parameter int TIMING = 0
) (
    input  logic       oeab1, oeba1_n, clkab1, clkba1, sab1, sba1,
    inout  wire  [7:0] a1, b1,
    input  logic       oeab2, oeba2_n, clkab2, clkba2, sab2, sba2,
    inout  wire  [7:0] a2, b2
);

  sn74abt16652_grp #(.TIMING(TIMING)) g1 (
      .oeab(oeab1), .oeba_n(oeba1_n), .clkab(clkab1), .clkba(clkba1),
      .sab(sab1), .sba(sba1), .a(a1), .b(b1));
  sn74abt16652_grp #(.TIMING(TIMING)) g2 (
      .oeab(oeab2), .oeba_n(oeba2_n), .clkab(clkab2), .clkba(clkba2),
      .sab(sab2), .sba(sba2), .a(a2), .b(b2));

  function automatic int violations();
    return g1.violations + g2.violations;
  endfunction

endmodule
