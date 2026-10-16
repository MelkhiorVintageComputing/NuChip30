// SPDX-License-Identifier: CERN-OHL-S-2.0
// Copyright 2026 Romain Dolbeau
// Source location: https://github.com/MelkhiorVintageComputing/NuChip30

// m68030_bfm -- a behavioural MC68030 bus master, asynchronous (DSACK) cycles.
//
// Written from UM section 7:
//   7.3.1/7.3.2  read and write cycles, state by state: address, FC, SIZ, R/W
//                in S0 (rising edge); AS (and DS for a read) in S1 (falling);
//                write data in S2; a write's DS in S3; DSACK/BERR sampled on
//                each falling edge from the end of S2; CIIN at the rising edge
//                of S4; data latched and AS/DS negated at the end of S4.
//   7.2.1        dynamic bus sizing: the next cycle has address + bytes done and
//                SIZ - bytes done, bytes done = min(SIZ, port - A mod port).
//   table 7-5    the write multiplexer (m68030_tables.svh).
//   7.5          BERR, late BERR, retry (BERR+HALT: wait for HALT negated and
//                run the same cycle again, UM 7.5.2).
//   7.3.3        RMC asserted from S0 of the first cycle of the sequence until
//                after the last one (rmw_begin / rmw_end).
//   7.7          bus arbitration, after the state diagram of fig 7-61: BR and
//                BGACK synchronised over two clocks; BG asserted on a falling
//                edge, never while RMC is asserted; the bus three-stated once no
//                cycle is in progress; BGACK alone also takes the bus (single-
//                wire arbitration).
//
// Tasks:
//   access(addr, n, read, value, result)  one operand of n bytes (1, 2, 4)
//   rmw_begin / rmw_end                   bracket a read-modify-write sequence
// result: R_OK, R_BERR, R_NORESP (no termination within the watchdog).
// After each access, `log` lists its cycles ("r4@00000001:D32 ...").

`timescale 1ns/1ps

module m68030_bfm (
    input  logic        clk,
    inout  wire  [31:0] a,
    inout  wire  [2:0]  fc,
    inout  wire  [1:0]  siz,
    inout  wire         rw,
    inout  wire         as_n,
    inout  wire         ds_n,
    output wire         rmc_n,
    inout  wire  [31:0] d,
    input  logic [1:0]  dsack_n,
    input  logic        berr_n,
    input  logic        halt_n,
    input  logic        ciin_n,
    input  logic        br_n,
    output logic        bg_n,
    input  logic        bgack_n
);

  `include "m68030_tables.svh"

  localparam int R_OK     = 0;
  localparam int R_BERR   = 1;
  localparam int R_NORESP = 2;

  localparam int T_NONE  = 0;
  localparam int T_D8    = 1;
  localparam int T_D16   = 2;
  localparam int T_D32   = 4;
  localparam int T_BERR  = 5;
  localparam int T_RETRY = 6;

  // ---------------------------------------------------------------- pins
  logic [31:0] a_v = '0;
  logic [2:0]  fc_v = 3'b101;
  logic [1:0]  siz_v = '0;
  logic        rw_v = 1, as_v = 1, ds_v = 1, rmc_v = 1;
  logic [31:0] d_v = '0;
  logic        d_e = 0;
  logic        own = 1;              // drive the bus (T negated)

  assign a     = own ? a_v   : 'z;
  assign fc    = own ? fc_v  : 'z;
  assign siz   = own ? siz_v : 'z;
  assign rw    = own ? rw_v  : 1'bz;
  assign as_n  = own ? as_v  : 1'bz;
  assign ds_n  = own ? ds_v  : 1'bz;
  assign rmc_n = own ? rmc_v : 1'bz;
  assign d     = (own && d_e) ? d_v : 'z;

  // ---------------------------------------------------------------- state
  logic [2:0] fc_data = 3'b101;      // supervisor data, the default space
  int         watchdog = 1000;       // clocks without a termination before giving up
  bit         rmc_flag = 0;
  bit         rmc_locked = 0;        // a cycle of the RMC sequence has completed
  bit         in_cycle = 0;
  int         cycles = 0;
  int         retries = 0;
  int         ciin_count = 0;
  string      log = "";
  bit         last_ciin;
  int         last_waits;

  // ---------------------------------------------------------------- arbiter
  // UM fig 7-61. R and A are BR and BGACK after two clocks of synchronisation.
  logic r1 = 0, r2 = 0, a1 = 0, a2 = 0;
  int   arb = 0;                     // state 0..4
  logic g = 0, t = 0;
  int   grants = 0;

  always @(posedge clk) begin
    r1 <= (br_n === 1'b0);    r2 <= r1;
    a1 <= (bgack_n === 1'b0); a2 <= a1;
    case (arb)
      0: if (a2)                    begin arb <= 4; t <= 1; end
         else if (r2 && !rmc_locked) begin arb <= 1; g <= 1; t <= 1; grants++; end
      1: arb <= 2;
      2: if (a2 || !r2)             begin arb <= 3; g <= 0; end
      3: if (a2) arb <= 4;
         else    begin arb <= 0; t <= 0; end
      default: if (!a2) begin
                 if (r2 && !rmc_locked) begin arb <= 1; g <= 1; grants++; end
                 else                 begin arb <= 0; t <= 0; end
               end
    endcase
  end

  // BG changes on the falling edge (UM 7.7.4).
  initial bg_n = 1'b1;
  always @(negedge clk) bg_n <= ~g;

  // Three-state once T is asserted and no cycle is in progress; drive again when
  // mastership comes back.
  always @(posedge clk) begin
    #1;
    if (t && !in_cycle) own = 0;
    else if (!t)        own = 1;
  end

  // ---------------------------------------------------------------- cycle
  task automatic bus_cycle(input logic [31:0] addr, input logic [1:0] sz, input bit read,
                           input logic [31:0] wd, output logic [31:0] rd, output int term);
    bit   done;
    int   k;
    logic [1:0] dk;
    logic be, ha, lbe, lha;
    // Wait to be bus master, then S0 on a rising edge.
    @(posedge clk);
    while (t || !own) @(posedge clk);
    in_cycle = 1;
    #1;
    a_v = addr; fc_v = fc_data; siz_v = sz; rw_v = read;
    if (rmc_flag) rmc_v = 0;
    // S1
    @(negedge clk);
    #1;
    as_v = 0;
    if (read) ds_v = 0;
    // S2
    @(posedge clk);
    #1;
    if (!read) begin d_v = wd; d_e = 1; end
    // End of S2, then wait states: sample on falling edges.
    done = 0; k = 0;
    while (!done && k < watchdog) begin
      @(negedge clk);
      dk = dsack_n; be = berr_n; ha = halt_n;
      if (dk !== 2'b11 || be === 1'b0) done = 1;
      else k++;
      #1;
      if (!read) ds_v = 0;             // S3
    end
    last_waits = k;
    if (!done) begin
      term = T_NONE;
      @(posedge clk);
      #1 as_v = 1; ds_v = 1; d_e = 0;
    end else begin
      // S4: CIIN at the rising edge, data and late BERR/HALT at the falling edge.
      @(posedge clk);
      last_ciin = (ciin_n === 1'b0);
      if (last_ciin) ciin_count++;
      @(negedge clk);
      rd = d; lbe = berr_n; lha = halt_n;
      #1;
      as_v = 1; ds_v = 1;              // S5
      if (be === 1'b0)                 term = (ha === 1'b0) ? T_RETRY : T_BERR;
      else if (lbe === 1'b0)           term = (lha === 1'b0) ? T_RETRY : T_BERR;
      else if (dk === 2'b00)           term = T_D32;
      else if (dk === 2'b01)           term = T_D16;
      else if (dk === 2'b10)           term = T_D8;
      else                             term = T_BERR;   // unknown DSACK
      @(posedge clk);
      #1 d_e = 0;
    end
    in_cycle = 0;
    cycles++;
  endtask

  function automatic string term_name(input int tm);
    case (tm)
      T_D8: return "D8"; T_D16: return "D16"; T_D32: return "D32";
      T_BERR: return "BERR"; T_RETRY: return "RETRY"; default: return "NONE";
    endcase
  endfunction

  // One operand, big-endian in value (byte 0 is the most significant of n).
  task automatic access(input logic [31:0] addr, input int n, input bit read,
                        inout logic [31:0] value, output int result);
    int s, o, port, tb, k, tm, rt;
    logic [31:0] cur, opv, wd, rd;
    s = n; cur = addr; result = R_OK; log = ""; rt = 0;
    while (s > 0 && result == R_OK) begin
      o = cur % 4;
      opv = '0;
      for (k = 0; k < s; k++) opv[8 * (4 - s + k) +: 8] = value[8 * (n - 1 - (n - s + k)) +: 8];
      wd = m68030_wmux(s, o, opv);
      bus_cycle(cur, (s == 4) ? 2'b00 : s[1:0], read, wd, rd, tm);
      log = {log, (log == "") ? "" : " ", $sformatf("%s%0d@%h:%s", read ? "r" : "w", s, cur, term_name(tm))};
      // UM 7.7.4: bus requests are honoured during the first read of an RMC
      // sequence (so relinquish-and-retry works there), not after it.
      if (rmc_flag && tm != T_RETRY) rmc_locked = 1;
      if (tm == T_RETRY) begin
        // UM 7.5.2: wait for HALT negated, then the same cycle again.
        retries++;
        rt++;
        do @(negedge clk); while (halt_n === 1'b0);
        if (rt > 100) result = R_BERR;
      end else if (tm == T_BERR) begin
        result = R_BERR;
      end else if (tm == T_NONE) begin
        result = R_NORESP;
      end else begin
        port = tm;
        tb = port - (cur % port);
        if (tb > s) tb = s;
        if (read)
          for (k = 0; k < tb; k++)
            value[8 * (n - 1 - (n - s + k)) +: 8] = m68030_rbyte(port, cur + k, rd);
        cur = cur + tb;
        s = s - tb;
      end
    end
  endtask

  task automatic rmw_begin;
    rmc_flag = 1;
  endtask

  task automatic rmw_end;
    @(posedge clk);
    #1;
    rmc_v = 1;
    rmc_flag = 0;
    rmc_locked = 0;
  endtask

endmodule
