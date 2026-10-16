// SPDX-License-Identifier: CERN-OHL-S-2.0
// Copyright 2026 Romain Dolbeau
// Source location: https://github.com/MelkhiorVintageComputing/NuChip30

// NuChip30 - MC68030 to NuBus host bridge
//
// Reset synchroniser: asserts asynchronously with rst_n, releases two edges of clk
// later, so that no flop of the domain leaves reset on an edge racing the release.
// One per clock domain (coding standard, "Reset").

module nc30_rst_sync (
    input  logic clk,
    input  logic rst_n,
    output logic rst_n_sync
);

  logic rank0;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      rank0      <= 1'b0;
      rst_n_sync <= 1'b0;
    end else begin
      rank0      <= 1'b1;
      rst_n_sync <= rank0;
    end
  end

endmodule
