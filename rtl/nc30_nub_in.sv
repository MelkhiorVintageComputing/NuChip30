// SPDX-License-Identifier: CERN-OHL-S-2.0
// Copyright 2026 Romain Dolbeau
// Source location: https://github.com/MelkhiorVintageComputing/NuChip30

// NuChip30 - MC68030 to NuBus host bridge
//
// NuBus input sampling. IEEE 3.1.8.1: "bus signals shall be changed only at the
// rising edge of CLK*, and shall be sampled only at the falling edge." Every NuBus
// input the state machines look at is registered here, on the falling edge, and
// converted to logical polarity (1 = asserted). The rising-edge state machines then
// see the values of the sample edge just before them -- 25 ns earlier.
//
// Also tracks the bus state everyone agrees on (IEEE 2.2.1):
//   busy -- between a start cycle (START and not ACK) and its ack cycle
//           (ACK and not START). An attention cycle (both) changes nothing.

module nc30_nub_in (
    input  logic        clk,
    input  logic        rst_n,

    input  logic [31:0] ad_n_i,
    input  logic [1:0]  tm_n_i,
    input  logic        start_n_i,
    input  logic        ack_n_i,
    input  logic        rqst_n_i,

    output logic [31:0] s_ad,      // as sampled at the last falling edge
    output logic [1:0]  s_tm,
    output logic        s_start,
    output logic        s_ack,
    output logic        s_rqst,
    output logic        s_busy     // bus busy after the last falling edge
);

  logic start_cyc;
  logic ack_cyc;

  assign start_cyc = ~start_n_i & ack_n_i;
  assign ack_cyc   = ~ack_n_i & start_n_i;

  always_ff @(negedge clk or negedge rst_n) begin
    if (!rst_n) begin
      s_ad    <= '0;
      s_tm    <= '0;
      s_start <= 1'b0;
      s_ack   <= 1'b0;
      s_rqst  <= 1'b0;
      s_busy  <= 1'b0;
    end else begin
      s_ad    <= ~ad_n_i;
      s_tm    <= ~tm_n_i;
      s_start <= ~start_n_i;
      s_ack   <= ~ack_n_i;
      s_rqst  <= ~rqst_n_i;
      s_busy  <= start_cyc | (s_busy & ~ack_cyc);
    end
  end

endmodule
