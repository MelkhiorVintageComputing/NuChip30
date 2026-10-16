// SPDX-License-Identifier: CERN-OHL-S-2.0
// Copyright 2026 Romain Dolbeau
// Source location: https://github.com/MelkhiorVintageComputing/NuChip30

// NuChip30 - MC68030 to NuBus host bridge
//
// Two-rank synchroniser for a level crossing into the domain of clk (rising edge).
// Only for signals that are allowed to be seen one or two clocks late and whose
// bits are independent -- a toggle, a level request. Multi-bit data cross through
// nc30_hs, never through this.

module nc30_sync #(
    parameter int WIDTH = 1,
    // Explicit, because there is no power-on state: an active-low input resets to
    // its negated value. Sized by WIDTH rather than fixed at 32 bits, or every
    // instantiation is a width-expansion warning.
    parameter logic [WIDTH-1:0] RESET_VAL = '0
) (
    input  logic             clk,
    input  logic             rst_n,
    input  logic [WIDTH-1:0] d,
    output logic [WIDTH-1:0] q
);

  (* ASYNC_REG = "TRUE" *) logic [WIDTH-1:0] rank0;
  (* ASYNC_REG = "TRUE" *) logic [WIDTH-1:0] rank1;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      rank0 <= RESET_VAL;
      rank1 <= RESET_VAL;
    end else begin
      rank0 <= d;
      rank1 <= rank0;
    end
  end

  assign q = rank1;

endmodule
