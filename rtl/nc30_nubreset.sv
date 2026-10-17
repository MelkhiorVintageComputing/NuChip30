// SPDX-License-Identifier: CERN-OHL-S-2.0
// Copyright 2026 Romain Dolbeau
// Source location: https://github.com/MelkhiorVintageComputing/NuChip30

// NuChip30 - MC68030 to NuBus host bridge
//
// NuBus /RESET (IEEE 3.1.8.2), open collector, for a bridge that is also the
// backplane's clock and reset source: asserted while rst_n is (power-up, or a
// clock source not yet locked), then for POR_CYCLES cycles of the NuBus clock
// (IEEE: at least 100 ms after the supplies are stable; a Mac uses about 200 ms,
// DCDMF), and whenever reset_req_n is asserted -- e.g. the 68030's RESET pin, which
// the RESET instruction drives -- stretched to at least MIN_CYCLES (IEEE: "it
// shall remain asserted for a minimum of 1 ms"). Counts on the NuBus clock's
// rising edge, the driving edge. Used by nc30_clkgen and by the vendor tops that
// make the NuBus clock with a PLL.

module nc30_nubreset #(
    parameter int POR_CYCLES = 2_000_000,   // 200 ms of 10 MHz
    parameter int MIN_CYCLES = 10_000       // 1 ms
) (
    input  logic clk,             // the NuBus clock
    input  logic rst_n,           // asynchronous
    input  logic reset_req_n,     // asynchronous request
    output logic nub_reset_n_o    // /RESET, open collector: 0 pulls
);

  logic        req_sync;
  logic [21:0] cnt;

  localparam logic [21:0] POR = POR_CYCLES[21:0];
  localparam logic [21:0] MIN = MIN_CYCLES[21:0];

  nc30_sync #(.WIDTH(1), .RESET_VAL(1'b1)) u_req (
      .clk(clk), .rst_n(rst_n), .d(reset_req_n), .q(req_sync));

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      cnt           <= POR;
      nub_reset_n_o <= 1'b0;
    end else begin
      if (!req_sync && cnt < MIN) cnt <= MIN;
      else if (cnt != '0)          cnt <= cnt - 22'd1;
      nub_reset_n_o <= (cnt == '0) && req_sync;
    end
  end

endmodule
