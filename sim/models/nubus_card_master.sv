// SPDX-License-Identifier: CERN-OHL-S-2.0
// Copyright 2026 Romain Dolbeau
// Source location: https://github.com/MelkhiorVintageComputing/NuChip30

// nubus_card_master -- a behavioural NuBus master card.
//
// Written procedurally from the step lists of IEEE 3.1.3.4 (transactions),
// 3.1.5 (attention cycles) and 3.1.6.4.2 (arbitration contest), independently of
// nc30_nubus_master, so that the two check each other on the same backplane.
//
// Tasks (call from the testbench; each returns after its last driven cycle):
//   xfer(addr, tm, wdata, rdata, status, keep)  one transaction; addr carries the
//                                               mode's AD1:AD0, tm is {TM1,TM0};
//                                               keep = stay in a locked tenure
//   attn(code, keep)                            one attention cycle
//
// Also counts its own start cycles (starts) and records the time of the last.

`timescale 1ns/1ps

module nubus_card_master #(
    parameter logic [3:0] ID = 4'hC
) (
    input  logic        clk,
    input  logic [31:0] ad_n,
    input  logic [1:0]  tm_n,
    input  logic        start_n,
    input  logic        ack_n,
    input  logic        rqst_n,
    input  logic [3:0]  arb_n,
    output wire  [31:0] ad_drv,
    output wire  [1:0]  tm_drv,
    output wire         start_drv,
    output wire         ack_drv,
    output wire         rqst_drv,
    output wire  [3:0]  arb_drv
);

  // What this card drives, logical, with enables.
  logic [31:0] ad_v = '0;
  logic        ad_e = 0;
  logic [1:0]  tm_v = '0;
  logic        tm_e = 0;
  logic        start_v = 0, start_e = 0;
  logic        ack_v = 0, ack_e = 0;
  logic        rqst_on = 0;
  logic        arb_on = 0;

  assign ad_drv    = ad_e    ? ~ad_v    : 'z;
  assign tm_drv    = tm_e    ? ~tm_v    : 'z;
  assign start_drv = start_e ? ~start_v : 1'bz;
  assign ack_drv   = ack_e   ? ~ack_v   : 1'bz;
  assign rqst_drv  = rqst_on ? 1'b0     : 1'bz;

  // IEEE 3.1.6.4.3: drive the ID bits, dropping each lower one while the bus shows
  // a higher bit this card lacks. A few ns of delay, as real gates have, so the
  // contest settles through delta cycles rather than in one.
  logic [3:0] arb_bus;
  logic [3:0] arb_mine;
  assign arb_bus = ~arb_n;
  always_comb begin
    arb_mine = '0;
    if (arb_on) begin
      arb_mine[3] = ID[3];
      arb_mine[2] = ID[2] & (ID[3] | ~arb_bus[3]);
      arb_mine[1] = ID[1] & (ID[3] | ~arb_bus[3]) & (ID[2] | ~arb_bus[2]);
      arb_mine[0] = ID[0] & (ID[3] | ~arb_bus[3]) & (ID[2] | ~arb_bus[2]) & (ID[1] | ~arb_bus[1]);
    end
  end
  for (genvar k = 0; k < 4; k++) begin : g_arb
    assign #3 arb_drv[k] = arb_mine[k] ? 1'b0 : 1'bz;
  end

  // ---------------------------------------------------------------- tracker
  // Everything every module must know, updated at each sample edge.
  int  e = 0;                 // sample edge number
  int  settle_at = -1;        // edge at which the current contest settles
  bit  won = 0;
  bit  busy = 0;
  bit  owner = 0;
  bit  rqst_prev = 0;
  bit  rqst_at_ack = 0;
  int  starts = 0;
  realtime last_start = 0;

  always @(negedge clk) begin
    bit s, a, r;
    s = (start_n === 1'b0);
    a = (ack_n === 1'b0);
    r = (rqst_n === 1'b0);
    e = e + 1;
    // IEEE 3.2.1.3: contest starts at the sample edge of a start (or attention)
    // cycle with RQST asserted, settling two edges later; or at the edge before
    // RQST is asserted, which is seen here as RQST rising, settling at the next.
    if (s && r)              settle_at = e + 2;
    else if (r && !rqst_prev) settle_at = e + 1;
    if (e == settle_at) won = arb_on && (arb_bus == ID);
    if (s && !a)      busy = 1;
    else if (a && !s) busy = 0;
    if (r && !rqst_on) owner = 0;     // another module wants the bus
    rqst_prev = r;
  end

  // ---------------------------------------------------------------- tasks
  // Returns just after the rising edge at which this card's start/attention
  // cycle begins (the caller drives it then).
  task automatic acquire(input bit tenure);
    @(posedge clk);
    #1;
    if (!(owner && !rqst_prev && !busy && !tenure && !rqst_on)) begin
      if (!rqst_on) begin
        // IEEE 3.1.6.4.2 S1: wait for a sample edge with RQST unasserted, drive
        // ARB right after it, RQST from the next driving edge.
        @(negedge clk);
        while (rqst_n === 1'b0) @(negedge clk);
        #1 arb_on = 1;
        @(posedge clk);
        #1 rqst_on = 1;
      end
      // Wait for a settled contest we won, and an idle bus.
      do begin
        @(negedge clk);
        #2;
      end while (!(won && e >= settle_at && !busy));
      @(posedge clk);
      #1;
    end
  endtask

  task automatic finish_start(input bit keep);
    owner = 1;
    won   = keep ? won : 0;
    starts++;
    last_start = $realtime;
    if (!keep) rqst_on = 0;           // IEEE p38 Dn
    @(negedge clk);
    #1 if (!keep) arb_on = 0;         // IEEE p38 Sn
  endtask

  task automatic xfer(input logic [31:0] addr, input logic [1:0] tm, input logic [31:0] wdata,
                      output logic [31:0] rdata, output logic [1:0] status, input bit keep);
    bit got;
    acquire(keep && rqst_on);
    // D1
    start_v = 1; start_e = 1; ack_v = 0; ack_e = 1;
    tm_v = tm; tm_e = 1; ad_v = addr; ad_e = 1;
    finish_start(keep);
    // D2
    @(posedge clk);
    #1;
    start_v = 0; start_e = 1; ack_e = 0; tm_e = 0;
    if (tm[1]) begin ad_v = wdata; ad_e = 1; end
    else       ad_e = 0;
    got = 0;
    while (!got) begin
      @(negedge clk);
      #1;
      if (ack_n === 1'b0) begin
        got = 1;
        rdata = ~ad_n;
        status = ~tm_n;
        rqst_at_ack = rqst_prev;
      end else begin
        @(posedge clk);
        #1 start_e = 0;
      end
    end
    // Dn+1: release AD; keep ACK determinate if still the owner.
    @(posedge clk);
    #1;
    ad_e = 0; start_e = 0;
    ack_v = 0;
    ack_e = keep || !rqst_at_ack || (e < settle_at);
    @(posedge clk);
    #1 ack_e = 0;
  endtask

  task automatic attn(input logic [1:0] code, input bit keep);
    acquire(rqst_on);
    start_v = 1; start_e = 1; ack_v = 1; ack_e = 1; tm_v = code; tm_e = 1;
    finish_start(keep);
    @(posedge clk);
    #1;
    start_v = 0; ack_v = 0; tm_e = 0;   // the owner drives both after an attention cycle
    @(posedge clk);
    #1 start_e = 0; ack_e = 0;
  endtask

endmodule
