// SPDX-License-Identifier: CERN-OHL-S-2.0
// Copyright 2026 Romain Dolbeau
// Source location: https://github.com/MelkhiorVintageComputing/NuChip30

// NuChip30 - MC68030 to NuBus host bridge
//
// Capture window: the clock of an external transceiver register (74ACT16651
// CLKAB / CLKBA, doc/spec.md 8) that must load what is on the bus at a falling
// edge of clk, when whether that edge's value is the one wanted is only known
// from that same edge's sample.
//
// While en is set, clk_o rises just after every falling edge of clk and falls at
// the next rising edge. The register keeps reloading until the rising-edge logic
// drops en, so its last load is the sample edge before that rising edge. This is
// how Apple's own card examples latch the NuBus address: "clocked ... every falling
// edge of /CLK until [the state machine] detects an access to the card" (DCDMF
// p234).
//
// clk_o is the XOR of a falling-edge and a rising-edge flop (doc/coding-standard.md):
// only one of them changes on any edge, so it does not glitch. en must come from a
// rising-edge flop, so it is stable at the falling edge.

module nc30_capwin (
    input  logic clk,
    input  logic rst_n,
    input  logic en,
    output logic clk_o
);

  logic q_neg, q_pos;

  always_ff @(negedge clk or negedge rst_n) begin
    if (!rst_n)  q_neg <= 1'b0;
    else if (en) q_neg <= ~q_neg;
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) q_pos <= 1'b0;
    else        q_pos <= q_neg;
  end

  assign clk_o = q_neg ^ q_pos;

endmodule
