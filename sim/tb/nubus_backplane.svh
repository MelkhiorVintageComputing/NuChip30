// SPDX-License-Identifier: CERN-OHL-S-2.0
// Copyright 2026 Romain Dolbeau
// Source location: https://github.com/MelkhiorVintageComputing/NuChip30

// nubus_backplane.svh -- `include inside a testbench module.
//
// The NuBus clock, the wired nets, the terminators (nub_line), and a protocol
// checker that runs on every sample edge. Agents drive the *_drv nets ('z when
// not driving) and read the resolved *_n nets.
//
// Open-collector lines (RQST, ARB) are tri1: pulled up, pulled low by any driver,
// and IEEE 3.1.1 rule (3) makes them determinate the cycle after release.

// IEEE 3.2.1.1: 100 ns period, 75 ns unasserted (high), 25 ns asserted (low).
// With NC30_XC7 the bridge under test is the clock source and drives nub_clk.
`ifdef NC30_XC7
wire  nub_clk;
`else
logic nub_clk = 1'b1;
always begin
  #75 nub_clk = 1'b0;
  #25 nub_clk = 1'b1;
end
`endif

tri   [31:0] ad_drv;
tri   [1:0]  tm_drv;
tri          start_drv;
tri          ack_drv;
tri1         rqst_n;
tri1  [3:0]  arb_n;

logic [31:0] ad_n;
logic [1:0]  tm_n;
logic        start_n;
logic        ack_n;

nub_line #(.W(32)) u_line_ad    (.clk(nub_clk), .drv(ad_drv),    .bus(ad_n));
nub_line #(.W(2))  u_line_tm    (.clk(nub_clk), .drv(tm_drv),    .bus(tm_n));
nub_line #(.W(1))  u_line_start (.clk(nub_clk), .drv(start_drv), .bus(start_n));
nub_line #(.W(1))  u_line_ack   (.clk(nub_clk), .drv(ack_drv),   .bus(ack_n));

// ---------------------------------------------------------------- checker
int  bp_errors = 0;
bit  bp_check  = 0;        // set once reset is over
bit  bp_busy   = 0;
bit  bp_write  = 0;
int  bp_starts = 0;
int  bp_acks   = 0;
int  bp_attns  = 0;

always @(negedge nub_clk) begin
  if (bp_check) begin
    if ($isunknown(start_n) || $isunknown(ack_n)) begin
      bp_errors++;
      $display("  FAIL %0t: START/ACK indeterminate at a sample edge (START=%b ACK=%b)",
               $time, start_n, ack_n);
    end else begin
      if (!start_n || !ack_n) begin
        if ($isunknown(tm_n)) begin
          bp_errors++;
          $display("  FAIL %0t: TM indeterminate in a start/ack/attention cycle", $time);
        end
      end
      if (!start_n && ack_n) begin
        bp_starts++;
        if (bp_busy) begin
          bp_errors++;
          $display("  FAIL %0t: start cycle while the bus is busy", $time);
        end
        if ($isunknown(ad_n)) begin
          bp_errors++;
          $display("  FAIL %0t: address indeterminate in a start cycle: %h", $time, ad_n);
        end
        bp_busy  = 1;
        bp_write = !tm_n[1];
      end else if (!start_n && !ack_n) begin
        bp_attns++;
        if (bp_busy) begin
          bp_errors++;
          $display("  FAIL %0t: attention cycle while the bus is busy", $time);
        end
      end else if (bp_busy) begin
        // Data cycles: a write's data, and the read data of the ack cycle.
        if ((bp_write || !ack_n) && $isunknown(ad_n)) begin
          bp_errors++;
          $display("  FAIL %0t: AD indeterminate in a data cycle: %h", $time, ad_n);
        end
        if (!ack_n) begin
          bp_acks++;
          bp_busy = 0;
        end
      end
    end
    if ($isunknown(rqst_n) || $isunknown(arb_n)) begin
      bp_errors++;
      $display("  FAIL %0t: RQST/ARB unknown", $time);
    end
  end
end
