// SPDX-License-Identifier: CERN-OHL-S-2.0
// Copyright 2026 Romain Dolbeau
// Source location: https://github.com/MelkhiorVintageComputing/NuChip30

// NuChip30 - MC68030 to NuBus host bridge
//
// Optional chassis utilities: the NuBus clock and reset. IEEE 3.1.8 places them on
// the terminator or another backplane module; on a Mac they come from the main
// logic board. Not part of nc30_core, which takes /CLK as an input.
//
// /CLK (IEEE 3.2.1.1): 100 ns period, 75 ns unasserted (high), 25 ns asserted
// (low). Made from a 40 MHz clock by counting four periods, high for three -- the
// output comes from a flip-flop, so it does not glitch.
//
// /RESET (IEEE 3.1.8.2), open collector: asserted at power-up for POR_CYCLES
// cycles of /CLK (IEEE: at least 100 ms after the supplies are stable; a Mac uses
// about 200 ms, DCDMF), and whenever reset_req_n is asserted -- e.g. the 68030's
// RESET pin, which the RESET instruction drives -- stretched to at least
// MIN_CYCLES (IEEE: "it shall remain asserted for a minimum of 1 ms").

module nc30_clkgen #(
    parameter int POR_CYCLES = 2_000_000,   // 200 ms of 10 MHz
    parameter int MIN_CYCLES = 10_000       // 1 ms
) (
    input  logic clk40,           // 40 MHz
    input  logic rst_n,           // power-on: asynchronous
    input  logic reset_req_n,     // asynchronous request, e.g. 68030 RESET
    output logic nub_clk_o,       // /CLK
    output logic nub_reset_n_o    // /RESET, open collector: 0 pulls
);

  logic [1:0] phase;

  always_ff @(posedge clk40 or negedge rst_n) begin
    if (!rst_n) begin
      phase     <= '0;
      nub_clk_o <= 1'b1;
    end else begin
      phase     <= phase + 2'd1;
      nub_clk_o <= (phase != 2'd2);   // low while phase is 3: 1/4 of the period
    end
  end

  // The reset counter runs on the generated clock's rising edge, the NuBus
  // driving edge.
  nc30_nubreset #(.POR_CYCLES(POR_CYCLES), .MIN_CYCLES(MIN_CYCLES)) u_reset (
      .clk(nub_clk_o), .rst_n(rst_n), .reset_req_n(reset_req_n),
      .nub_reset_n_o(nub_reset_n_o));

endmodule
