// SPDX-License-Identifier: CERN-OHL-S-2.0
// Copyright 2026 Romain Dolbeau
// Source location: https://github.com/MelkhiorVintageComputing/NuChip30

// sn74abt16652_tb -- the sn74abt16652 model against its datasheet (doc/spec.md 8); the
// tests are in xcvr_chip_test.svh.

`timescale 1ns/1ps

module sn74abt16652_tb;

  localparam bit    INV  = 1'b0;
  localparam real   TSU  = 3.0;
  localparam real   TH   = 0.0;
  localparam real   TW   = 4.3;
  localparam real   TMIN = 1.0;
  localparam real   TMAX = 5.9;
  localparam string NAME = "sn74abt16652_tb";

`define XCVR_CHIP sn74abt16652
`include "xcvr_chip_test.svh"

endmodule
