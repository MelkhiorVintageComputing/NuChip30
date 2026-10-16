// SPDX-License-Identifier: CERN-OHL-S-2.0
// Copyright 2026 Romain Dolbeau
// Source location: https://github.com/MelkhiorVintageComputing/NuChip30

// nubus_card_slave -- a NuBus slave card answering in its standard slot space
// $Fsxxxxxx (IEEE 3.1.7.1), written from the step lists of IEEE 3.1.3.4.
//
// Memory: MEM_WORDS words of byte lanes, indexed by AD[2+:log2]; byte n of a word
// is lane n (IEEE 3.1.3.1). A read drives the whole word, so every AD line is
// determinate (IEEE 3.1.3.4.1).
//
// Knobs, set by the testbench at any time:
//   waits    -- extra cycles: the ack is cycle 2 + waits
//   status   -- logical {TM1, TM0} status to answer with (nc30_pkg::ST_*)
//   respond  -- 0: ignore the transaction (the chassis timeout answers)
//   locks_seen / unlocks_seen -- attention-resource-lock / -null cycles counted

`timescale 1ns/1ps

module nubus_card_slave #(
    parameter logic [3:0] SLOT      = 4'h9,
    parameter int         MEM_WORDS = 64
) (
    input  logic        clk,
    input  logic [31:0] ad_n,
    input  logic [1:0]  tm_n,
    input  logic        start_n,
    input  logic        ack_n,
    output wire  [31:0] ad_drv,
    output wire  [1:0]  tm_drv,
    output wire         ack_drv
);

  localparam int AW = $clog2(MEM_WORDS);

  int         waits   = 0;
  logic [1:0] status  = nc30_pkg::ST_COMPLETE;
  bit         respond = 1;
  int         count   = 0;
  int         locks_seen = 0;
  int         unlocks_seen = 0;

  logic [7:0] mem [0:MEM_WORDS-1][0:3];

  logic        active = 0;
  logic        acking = 0;
  int          cyc = 0;
  logic [31:0] addr;
  logic [1:0]  tmode;          // logical {TM1, TM0}
  logic [31:0] ad_val;
  logic [1:0]  tm_val;
  logic        oe = 0;

  logic [3:0]  wl;
  logic [31:0] last_addr;
  logic [1:0]  last_tm;

  assign ad_drv  = (oe && !tmode[1]) ? ~ad_val : 'z;   // data only for reads
  assign tm_drv  = oe ? ~tm_val : 'z;
  assign ack_drv = oe ? 1'b0 : 1'bz;

  function automatic logic [3:0] lanes(input logic [1:0] t, input logic [1:0] ad);
    if (t[0]) return 4'b0001 << ad;
    case (ad)
      2'b00:   return 4'b1111;
      2'b01:   return 4'b0011;
      2'b11:   return 4'b1100;
      default: return 4'b0000;
    endcase
  endfunction

  // Sample edge.
  always @(negedge clk) begin
    if (!start_n && !ack_n) begin
      // Attention cycle: IEEE 3.1.5, AD ignored.
      if (~tm_n == nc30_pkg::ATT_LOCK) locks_seen++;
      if (~tm_n == nc30_pkg::ATT_NULL) unlocks_seen++;
    end else if (!start_n && ack_n) begin
      // Start cycle (IEEE 3.1.3): decode START and not ACK.
      if (~ad_n[31:24] == {4'hF, SLOT} && respond) begin
        active    <= 1;
        cyc       <= 1;
        addr      <= ~ad_n;
        tmode     <= ~tm_n;
        last_addr <= ~ad_n;
        last_tm   <= ~tm_n;
      end
    end else if (active && !ack_n && !acking) begin
      active <= 0;                       // somebody else (the timeout) acked
    end
    if (acking) begin
      // Our ack cycle's sample edge: a write's data is on AD now (it may be
      // sampled any time from S2 to Sn, IEEE 3.1.3.4.2).
      if (tmode[1]) begin
        wl = lanes(tmode, addr[1:0]);
        for (int k = 0; k < 4; k++)
          if (wl[k] && status == nc30_pkg::ST_COMPLETE)
            mem[addr[2 +: AW]][k] = ~ad_n[8 * k +: 8];
      end
      count++;
      active <= 0;
    end
  end

  // Driving edge.
  always @(posedge clk) begin
    if (acking) begin
      acking <= 0;                       // Dn+1: release
      oe     <= 0;
    end else if (active) begin
      cyc <= cyc + 1;
      if (cyc + 1 == 2 + waits) begin
        acking <= 1;
        oe     <= 1;
        tm_val <= status;
        ad_val <= {mem[addr[2 +: AW]][3], mem[addr[2 +: AW]][2],
                   mem[addr[2 +: AW]][1], mem[addr[2 +: AW]][0]};
      end
    end
  end

endmodule
