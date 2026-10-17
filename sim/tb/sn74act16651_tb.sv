// SPDX-License-Identifier: CERN-OHL-S-2.0
// Copyright 2026 Romain Dolbeau
// Source location: https://github.com/MelkhiorVintageComputing/NuChip30

// sn74act16651_tb -- the sn74act16651 model against its datasheet (doc/spec.md 8); the
// tests are in xcvr_chip_test.svh.

`timescale 1ns/1ps

module sn74act16651_tb;

  localparam bit    INV  = 1'b1;
  localparam real   TSU  = 5.3;
  localparam real   TH   = 1.0;
  localparam real   TW   = 5.5;
  localparam real   TMIN = 3.0;
  localparam real   TMAX = 17.8;
  localparam string NAME = "sn74act16651_tb";

`define XCVR_CHIP sn74act16651
`include "xcvr_chip_test.svh"

endmodule
