// SPDX-License-Identifier: CERN-OHL-S-2.0
// Copyright 2026 Romain Dolbeau
// Source location: https://github.com/MelkhiorVintageComputing/NuChip30

// NuChip30 - MC68030 to NuBus host bridge
//
// The chassis bus timeout -- IEEE 3.1.3.3.3: "If a period of 256 cycles have
// elapsed since a start cycle, and there has been no corresponding ack cycle, then
// the bus timeout logic shall assume the role of the slave, and shall generate an
// ack cycle with a bus timeout error code." A slave must answer within 255 cycles
// (IEEE 3.1.3.3), so the timeout acks in cycle 256, counting the start cycle as
// cycle 1. On a Mac this is the fourth state machine of the bus interface (DCDMF
// p32, p63) and it watches every master's transactions, not only the bridge's.
//
// cyc holds the number of the bus cycle that begins at each rising edge: the start
// cycle is seen at its falling edge S1, so the next rising edge D2 sets cyc = 2.

module nc30_timeout #(
    parameter int TIMEOUT_CYCLES = 256
) (
    input  logic       clk,
    input  logic       rst_n,
    input  logic       s_start,     // sampled, logical
    input  logic       s_ack,
    input  logic       s_busy,
    output logic       ack_o,       // logical; the status goes with it
    output logic [1:0] tm_o,
    output logic       oe           // drives ACK and TM
);

  localparam logic [8:0] LAST = TIMEOUT_CYCLES[8:0];

  logic [8:0] cyc;
  logic [8:0] cyc_nxt;
  logic       start_seen;

  // Never 1 while a timeout ack is in progress, so that cycle is not counted.
  assign start_seen = s_start & ~s_ack;

  always_comb begin
    if (start_seen)      cyc_nxt = 9'd2;
    else if (s_busy)     cyc_nxt = cyc + 9'd1;
    else                 cyc_nxt = '0;
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      cyc   <= '0;
      ack_o <= 1'b0;
      oe    <= 1'b0;
    end else begin
      cyc   <= cyc_nxt;
      // The ack cycle itself; released at the next rising edge like any slave
      // (IEEE 3.1.3.4.1, Dn+1).
      ack_o <= s_busy & (cyc_nxt == LAST);
      oe    <= s_busy & (cyc_nxt == LAST);
    end
  end

  assign tm_o = nc30_pkg::ST_TIMEOUT;

endmodule
