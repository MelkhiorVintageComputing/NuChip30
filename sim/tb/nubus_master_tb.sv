// SPDX-License-Identifier: CERN-OHL-S-2.0
// Copyright 2026 Romain Dolbeau
// Source location: https://github.com/MelkhiorVintageComputing/NuChip30

// nubus_master_tb -- the NuBus side of the bridge (nc30_nubus) on a backplane.
//
//   slot $0  the DUT (motherboard ID 0, the lowest priority)
//   slot $9  card slave, no wait states
//   slot $A  card slave, waits
//   slot $B  empty -- only the timeout answers
//   slot $C  card master          slot $D  card master
//
// Requests are driven on falling edges, as the coding standard asks of every
// input a rising-edge design samples.

`timescale 1ns/1ps

module nubus_master_tb;

  `include "nubus_backplane.svh"

  // ---------------------------------------------------------------- DUT
  logic        rst_n = 1'b0;
  logic [31:0] dut_ad_n_o;
  logic        dut_ad_oe;
  logic [1:0]  dut_tm_n_o;
  logic        dut_tm_oe;
  logic        dut_start_n_o, dut_start_oe, dut_ack_n_o, dut_ack_oe;
  logic        dut_rqst_n_o;
  logic [3:0]  dut_arb_n_o;

  logic        mreq = 0, mreq_unlock = 0, mreq_lock = 0;
  logic [31:0] mreq_addr = '0, mreq_wdata = '0;
  logic [1:0]  mreq_tm = '0;
  logic        mdone;
  logic [1:0]  mrsp_status;
  logic [31:0] mrsp_rdata;

  nc30_nubus #(.TIMEOUT_CYCLES(256)) u_dut (
      .clk(nub_clk), .rst_n(rst_n), .id_n_i(4'hF),
      .ad_n_i(ad_n), .ad_n_o(dut_ad_n_o), .ad_oe(dut_ad_oe),
      .tm_n_i(tm_n), .tm_n_o(dut_tm_n_o), .tm_oe(dut_tm_oe),
      .start_n_i(start_n), .start_n_o(dut_start_n_o), .start_oe(dut_start_oe),
      .ack_n_i(ack_n), .ack_n_o(dut_ack_n_o), .ack_oe(dut_ack_oe),
      .rqst_n_i(rqst_n), .rqst_n_o(dut_rqst_n_o),
      .arb_n_i(arb_n), .arb_n_o(dut_arb_n_o),
      .mreq(mreq), .mreq_unlock(mreq_unlock), .mreq_lock(mreq_lock),
      .mreq_addr(mreq_addr), .mreq_tm(mreq_tm), .mreq_wdata(mreq_wdata),
      .mdone(mdone), .mrsp_status(mrsp_status), .mrsp_rdata(mrsp_rdata));

  assign ad_drv    = dut_ad_oe    ? dut_ad_n_o    : 'z;
  assign tm_drv    = dut_tm_oe    ? dut_tm_n_o    : 'z;
  assign start_drv = dut_start_oe ? dut_start_n_o : 1'bz;
  assign ack_drv   = dut_ack_oe   ? dut_ack_n_o   : 1'bz;
  assign rqst_n    = dut_rqst_n_o ? 1'bz : 1'b0;
  for (genvar k = 0; k < 4; k++) begin : g_dut_arb
    assign arb_n[k] = dut_arb_n_o[k] ? 1'bz : 1'b0;
  end

  // ---------------------------------------------------------------- cards
  nubus_card_slave #(.SLOT(4'h9)) u_s9 (.clk(nub_clk), .ad_n(ad_n), .tm_n(tm_n),
      .start_n(start_n), .ack_n(ack_n), .ad_drv(ad_drv), .tm_drv(tm_drv), .ack_drv(ack_drv));
  nubus_card_slave #(.SLOT(4'hA)) u_sA (.clk(nub_clk), .ad_n(ad_n), .tm_n(tm_n),
      .start_n(start_n), .ack_n(ack_n), .ad_drv(ad_drv), .tm_drv(tm_drv), .ack_drv(ack_drv));

  nubus_card_master #(.ID(4'hC)) u_mC (.clk(nub_clk), .ad_n(ad_n), .tm_n(tm_n),
      .start_n(start_n), .ack_n(ack_n), .rqst_n(rqst_n), .arb_n(arb_n),
      .ad_drv(ad_drv), .tm_drv(tm_drv), .start_drv(start_drv), .ack_drv(ack_drv),
      .rqst_drv(rqst_n), .arb_drv(arb_n));
  nubus_card_master #(.ID(4'hD)) u_mD (.clk(nub_clk), .ad_n(ad_n), .tm_n(tm_n),
      .start_n(start_n), .ack_n(ack_n), .rqst_n(rqst_n), .arb_n(arb_n),
      .ad_drv(ad_drv), .tm_drv(tm_drv), .start_drv(start_drv), .ack_drv(ack_drv),
      .rqst_drv(rqst_n), .arb_drv(arb_n));

  // ---------------------------------------------------------------- checks
  int errors = 0;
  int checks = 0;

  task automatic check(input bit ok, input string what);
    checks++;
    if (!ok) begin
      errors++;
      $display("  FAIL %0t: %s", $time, what);
    end
  endtask

  // The DUT's own cycles, seen at sample edges.
  int      dut_starts = 0;
  int      dut_attns  = 0;
  int      dut_rqsts  = 0;
  realtime dut_last_start = 0, dut_last_attn = 0, dut_last_ack = 0;
  bit      rqst_bus_prev = 0;
  logic    dut_rqst_prev = 1;

  always @(negedge nub_clk) begin
    if (dut_start_oe && !dut_start_n_o && dut_ack_n_o) begin
      dut_starts++;
      dut_last_start = $realtime;
    end
    if (dut_start_oe && !dut_start_n_o && dut_ack_oe && !dut_ack_n_o) begin
      dut_attns++;
      dut_last_attn = $realtime;
    end
    if (!ack_n && start_n) dut_last_ack = $realtime;
    rqst_bus_prev = (rqst_n === 1'b0);
  end

  // IEEE 3.1.6.2: a module shall not begin to drive RQST if it was asserted at
  // the previous sample edge.
  always @(posedge nub_clk) begin
    #1;
    if (dut_rqst_prev && !dut_rqst_n_o) begin
      dut_rqsts++;
      check(!rqst_bus_prev, "DUT began asserting RQST while RQST was asserted");
    end
    dut_rqst_prev = dut_rqst_n_o;
  end

  // No X on any DUT output once out of reset. (Per signal: iverilog 12 has been
  // seen to return 1 from $isunknown of a concatenation of known values.)
  always @(negedge nub_clk) begin
    if (rst_n && (^{dut_ad_oe, dut_tm_oe, dut_start_oe, dut_ack_oe, dut_rqst_n_o,
                    dut_arb_n_o, dut_start_n_o, dut_ack_n_o} === 1'bx)) begin
      errors++;
      $display("  FAIL %0t: DUT output unknown: oe %b%b%b%b rqst %b arb %b start %b ack %b", $time,
               dut_ad_oe, dut_tm_oe, dut_start_oe, dut_ack_oe, dut_rqst_n_o, dut_arb_n_o,
               dut_start_n_o, dut_ack_n_o);
    end
  end

  // ---------------------------------------------------------------- requests
  localparam logic [1:0] RD_WORD = 2'b00;   // {TM1,TM0}
  localparam logic [1:0] WR_WORD = 2'b10;
  localparam logic [1:0] RD_BYTE = 2'b01;
  localparam logic [1:0] WR_BYTE = 2'b11;

  task automatic dut_req(input bit unlock, input bit lock, input logic [31:0] addr,
                         input logic [1:0] tm, input logic [31:0] wdata,
                         output logic [31:0] rdata, output logic [1:0] status);
    @(negedge nub_clk);
    #1;
    mreq = 1; mreq_unlock = unlock; mreq_lock = lock;
    mreq_addr = addr; mreq_tm = tm; mreq_wdata = wdata;
    @(negedge nub_clk);
    #1 mreq = 0;
    while (!mdone) @(posedge nub_clk);
    #1;
    rdata  = mrsp_rdata;
    status = mrsp_status;
  endtask

  task automatic dut_rd(input logic [31:0] addr, input logic [1:0] tm,
                        output logic [31:0] rdata, output logic [1:0] status);
    dut_req(0, 0, addr, tm, '0, rdata, status);
  endtask

  task automatic dut_wr(input logic [31:0] addr, input logic [1:0] tm, input logic [31:0] wdata,
                        output logic [1:0] status);
    logic [31:0] dummy;
    dut_req(0, 0, addr, tm, wdata, dummy, status);
  endtask

  function automatic logic [31:0] s9_word(input int w);
    return {u_s9.mem[w][3], u_s9.mem[w][2], u_s9.mem[w][1], u_s9.mem[w][0]};
  endfunction

  // ---------------------------------------------------------------- run
  logic [31:0] rd, rdC, rdD;
  logic [1:0]  st, stC, stD;
  int          r0, k;
  realtime     t0;

  initial begin
    for (int w = 0; w < 64; w++)
      for (int b = 0; b < 4; b++) begin
        u_s9.mem[w][b] = 8'h00;
        u_sA.mem[w][b] = 8'h00;
      end
    u_sA.waits = 5;

    repeat (3) @(posedge nub_clk);
    #10 rst_n = 1;
    repeat (2) @(posedge nub_clk);
    bp_check = 1;

    // --- 1. words, bytes, halfwords to slot 9 (no waits)
    dut_wr(32'hF900_0010, WR_WORD, 32'h7856_3412, st);
    check(st == nc30_pkg::ST_COMPLETE, "word write status");
    check(s9_word(4) == 32'h7856_3412, $sformatf("word write landed: %h", s9_word(4)));
    dut_rd(32'hF900_0010, RD_WORD, rd, st);
    check(st == nc30_pkg::ST_COMPLETE && rd == 32'h7856_3412, $sformatf("word read: %h", rd));
    for (k = 0; k < 4; k++) begin
      // byte k on lane k (IEEE 3.1.3.1); the mode's AD1:AD0 = k
      dut_wr(32'hF900_0020 | k, WR_BYTE, {4{8'hA0 + k[7:0]}}, st);
    end
    check(s9_word(8) == 32'hA3A2_A1A0, $sformatf("byte writes by lane: %h", s9_word(8)));
    dut_rd(32'hF900_0022, RD_BYTE, rd, st);
    check(rd[23:16] == 8'hA2, $sformatf("byte 2 read on lane 2: %h", rd));
    dut_wr(32'hF900_0021, 2'b10, 32'h0000_BEEF, st);   // halfword 0 = AD1:0 01
    dut_wr(32'hF900_0023, 2'b10, 32'hCAFE_0000, st);   // halfword 1 = AD1:0 11
    check(s9_word(8) == 32'hCAFE_BEEF, $sformatf("halfword writes: %h", s9_word(8)));

    // --- 2. waits
    dut_wr(32'hFA00_0004, WR_WORD, 32'h0102_0304, st);
    dut_rd(32'hFA00_0004, RD_WORD, rd, st);
    check(st == nc30_pkg::ST_COMPLETE && rd == 32'h0102_0304, $sformatf("slot A with waits: %h", rd));

    // --- 3. status codes come back as they were given
    u_s9.status = nc30_pkg::ST_ERROR;
    dut_rd(32'hF900_0000, RD_WORD, rd, st);
    check(st == nc30_pkg::ST_ERROR, $sformatf("error status: %b", st));
    u_s9.status = nc30_pkg::ST_TRYAGAIN;
    dut_wr(32'hF900_0000, WR_WORD, 32'h0, st);
    check(st == nc30_pkg::ST_TRYAGAIN, $sformatf("try-again-later status: %b", st));
    u_s9.status = nc30_pkg::ST_COMPLETE;

    // --- 4. parked: all of the above with nobody else asking needs one RQST
    check(dut_rqsts == 1, $sformatf("parked owner arbitrated %0d times, want 1", dut_rqsts));

    // --- 5. timeout on the DUT's own transaction: ack in cycle 256
    dut_rd(32'hFB00_0000, RD_WORD, rd, st);
    check(st == nc30_pkg::ST_TIMEOUT, $sformatf("empty slot: status %b", st));
    check(dut_last_ack - dut_last_start == 255 * 100.0,
          $sformatf("timeout ack %0.0f ns after the start cycle, want 25500", dut_last_ack - dut_last_start));

    // --- 6. the timeout also covers another master
    u_mC.xfer(32'hFB00_0100, RD_WORD, 32'h0, rdC, stC, 0);
    check(stC == nc30_pkg::ST_TIMEOUT, $sformatf("card master to empty slot: status %b", stC));

    // --- 7. card to card while the DUT sits idle
    u_mC.xfer(32'hF900_0030, WR_WORD, 32'h5555_AAAA, rdC, stC, 0);
    check(stC == nc30_pkg::ST_COMPLETE && s9_word(12) == 32'h5555_AAAA, "card C writes slot 9");

    // --- 8. three requesters at once. C did the last transaction, so it is the
    //     parked owner and starts without a contest (IEEE 3.1.6.2.5); D and the
    //     DUT contend, highest ID first, the motherboard last.
    r0 = dut_rqsts;
    fork
      u_mC.xfer(32'hF900_0000, RD_WORD, 32'h0, rdC, stC, 0);
      u_mD.xfer(32'hF900_0004, RD_WORD, 32'h0, rdD, stD, 0);
      dut_rd(32'hF900_0008, RD_WORD, rd, st);
    join
    check(u_mC.last_start < u_mD.last_start && u_mD.last_start < dut_last_start,
          $sformatf("contest order D %0.0f, C %0.0f, DUT %0.0f", u_mD.last_start,
                    u_mC.last_start, dut_last_start));
    check(dut_rqsts == r0 + 1, "DUT requested once in the contest");

    // --- 9. fairness: D asks again while the DUT is waiting in a group
    fork
      begin
        u_mC.xfer(32'hF900_0000, RD_WORD, 32'h0, rdC, stC, 0);
      end
      begin
        dut_rd(32'hF900_0008, RD_WORD, rd, st);
      end
      begin
        repeat (2) @(posedge nub_clk);
        u_mD.xfer(32'hF900_0004, RD_WORD, 32'h0, rdD, stD, 0);
      end
    join
    check(dut_last_start < u_mD.last_start,
          "a later requester waits for the earlier group, even the lowest ID");

    // --- 10. locked tenure: attention-resource-lock, two locked transactions,
    //     attention-null; a card asking in the middle waits for the null
    r0 = u_s9.locks_seen;
    k  = u_s9.unlocks_seen;
    dut_req(0, 1, 32'hF900_0040, RD_WORD, '0, rd, st);
    check(dut_attns == 1, "attention-resource-lock before the first locked transaction");
    fork
      begin
        dut_req(0, 1, 32'hF900_0040, WR_WORD, 32'h1111_2222, rd, st);
        repeat (3) @(posedge nub_clk);
        t0 = $realtime;
        dut_req(1, 0, '0, 2'b00, '0, rd, st);
      end
      begin
        @(posedge nub_clk);
        u_mD.xfer(32'hF900_0044, RD_WORD, 32'h0, rdD, stD, 0);
      end
    join
    check(u_s9.locks_seen == r0 + 1 && u_s9.unlocks_seen == k + 1,
          $sformatf("lock/null seen by the slave: %0d/%0d", u_s9.locks_seen - r0, u_s9.unlocks_seen - k));
    check(u_mD.last_start > dut_last_attn && dut_last_attn > t0,
          "a card waits until the locked tenure ends with attention-null");
    check(s9_word(16) == 32'h1111_2222, "locked write landed");

    // --- 11. unlock with no tenure: nothing on the bus
    k = dut_attns;
    dut_req(1, 0, '0, 2'b00, '0, rd, st);
    check(dut_attns == k, "unlock without a tenure issues nothing");

    repeat (4) @(posedge nub_clk);
    if (errors == 0 && bp_errors == 0)
      $display("PASS nubus_master_tb: %0d checks, %0d start cycles, %0d attention cycles",
               checks, bp_starts, bp_attns);
    else
      $display("FAIL nubus_master_tb: %0d check(s) and %0d protocol error(s)", errors, bp_errors);
    $finish;
  end

  initial begin
    #2_000_000;
    $display("FAIL nubus_master_tb: timeout");
    $finish;
  end

endmodule
