// SPDX-License-Identifier: CERN-OHL-S-2.0
// Copyright 2026 Romain Dolbeau
// Source location: https://github.com/MelkhiorVintageComputing/NuChip30

// nub_line -- one group of NuBus three-state lines as the terminators make them.
//
// IEEE 3.1.1 / 3.2.2.2: a three-state signal asserted (low) in cycle n and not
// driven in cycle n+1 is NOT guaranteed determinate in n+1, only unasserted from
// n+2; a signal unasserted in n and undriven in n+1 stays unasserted. This model
// makes the indeterminate cycle an X, so a bus owner that forgets its duty to
// drive START/ACK after an assertion (IEEE p34) is caught by whoever samples it.
//
// drv is the wired net every agent drives ('z when not driving); bus is what every
// agent reads.

`timescale 1ns/1ps

module nub_line #(
    parameter int W = 1
) (
    input  logic         clk,
    input  wire  [W-1:0] drv,
    output logic [W-1:0] bus
);

  logic [W-1:0] was_low;

  initial was_low = '0;

  always @(posedge clk) begin
    for (int i = 0; i < W; i++) was_low[i] <= (bus[i] === 1'b0);
  end

  always_comb begin
    for (int i = 0; i < W; i++) begin
      if (drv[i] === 1'bz) bus[i] = was_low[i] ? 1'bx : 1'b1;
      else                 bus[i] = drv[i];
    end
  end

endmodule
