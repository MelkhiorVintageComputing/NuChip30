// SPDX-License-Identifier: CERN-OHL-S-2.0
// Copyright 2026 Romain Dolbeau
// Source location: https://github.com/MelkhiorVintageComputing/NuChip30

// lanes_tb -- nc30_lanes against the documents.
//
// 1. Every (SIZ, A1:A0, R/W) against the table of doc/spec.md 6.2, transcribed
//    here independently of the RTL.
// 2. Every operand (byte, word, long) at every offset, read and written, through a
//    model of the 68030's dynamic bus sizing (UM 7.2.1), its write multiplexer
//    (UM table 7-5, transcribed from the page) and a NuBus byte-lane memory
//    (IEEE 3.1.3.1). Checks: every NuBus transfer is a legal non-block one; a read
//    transfer covers every byte the CPU takes from it; a write transfer writes
//    exactly the bytes the CPU counts as done -- no more; the data arrive intact.
// 3. The two worked examples of DCDMF p93-94.

module lanes_tb;

  logic [1:0]  siz, a10, tm, ad10;
  logic        rw, dsack32;
  logic [31:0] cpu_wdata, nub_wdata, nub_rdata, cpu_rdata;

  nc30_lanes u_dut (
      .siz(siz), .a10(a10), .rw(rw), .tm(tm), .ad10(ad10), .dsack32(dsack32),
      .cpu_wdata(cpu_wdata), .nub_wdata(nub_wdata),
      .nub_rdata(nub_rdata), .cpu_rdata(cpu_rdata));

  int errors = 0;
  int checks = 0;

  task automatic check(input bit ok, input string what);
    checks++;
    if (!ok) begin
      errors++;
      $display("  FAIL %s", what);
    end
  endtask

  // ---------------------------------------------------------------- 1. table
  // doc/spec.md 6.2. Returns the expected {TM1,TM0}, {AD1,AD0} and DSACK32.
  task automatic expected(input int s, input int o, input bit read,
                          output logic [1:0] etm, output logic [1:0] ead,
                          output bit e32);
    etm = {~read, 1'b0};
    e32 = 1;
    if (read) begin
      if (s == 1)                    begin etm[0] = 1; ead = o[1:0]; end
      else if (s == 2 && o == 0)     ead = 2'b01;
      else if (s == 2 && o == 2)     ead = 2'b11;
      else                           ead = 2'b00;
    end else begin
      if (s == 4 && o == 0)          ead = 2'b00;
      else if (s == 1)               begin etm[0] = 1; ead = o[1:0]; end
      else if (o % 2 == 0)           begin ead = (o == 0) ? 2'b01 : 2'b11; e32 = 0; end
      else                           begin etm[0] = 1; ead = o[1:0]; e32 = 0; end
    end
  endtask

  function automatic logic [1:0] siz_of(input int s);
    return (s == 4) ? 2'b00 : s[1:0];
  endfunction

  // ---------------------------------------------------------------- 2. model
  logic [7:0] mem [0:15];         // NuBus byte-addressed memory, 4 words

  // UM table 7-5 and table 7-4, shared with the 68030 model.
  `include "m68030_tables.svh"

  // Lanes a NuBus start cycle addresses (IEEE table 1); 0 for block.
  function automatic logic [3:0] lanes_of(input logic [1:0] t, input logic [1:0] ad);
    if (t[0]) return 4'b0001 << ad;
    case (ad)
      2'b00:   return 4'b1111;
      2'b01:   return 4'b0011;
      2'b11:   return 4'b1100;
      default: return 4'b0000;
    endcase
  endfunction

  string log;                     // the NuBus transactions of the last operand

  function automatic string xfer_name(input logic [1:0] t, input logic [1:0] ad, input int word);
    string sz;
    if (t[0])               sz = $sformatf("byte%0d", ad);
    else if (ad == 2'b00)   sz = "word";
    else if (ad == 2'b01)   sz = "half0";
    else if (ad == 2'b11)   sz = "half1";
    else                    sz = "BLOCK";
    return $sformatf("%s %s@%0d", t[1] ? "wr" : "rd", sz, word * 4);
  endfunction

  // One operand of n bytes at byte address addr (in mem), through the CPU's
  // dynamic sizing loop. For a read, value_io returns what the CPU assembled.
  task automatic operand(input int n, input int addr, input bit read,
                         inout logic [31:0] value_io);
    int s, a, cyc, o, port, t, k, lane, word;
    logic [31:0] opv;
    logic [7:0] got [0:3];
    logic [3:0] xl, taken;
    logic [31:0] w;
    s = n; a = addr; cyc = 0; log = "";
    while (s > 0 && cyc < 8) begin
      cyc++;
      o = a % 4; word = a / 4;
      siz = siz_of(s); a10 = o[1:0]; rw = read;
      // OP0..OP3: the s remaining bytes right-aligned (UM 7.2.1 -- the CPU shifts
      // the remaining operand down as it goes). value_io is big-endian: byte 0
      // of the operand is its most significant.
      opv = '0;
      for (k = 0; k < s; k++) opv[8 * (4 - s + k) +: 8] = value_io[8 * (n - 1 - (n - s + k)) +: 8];
      cpu_wdata = m68030_wmux(s, o, opv);
      nub_rdata = {mem[word * 4 + 3], mem[word * 4 + 2], mem[word * 4 + 1], mem[word * 4]};
      #1;
      xl   = lanes_of(tm, ad10);
      log  = {log, (log == "") ? "" : ", ", xfer_name(tm, ad10, word)};
      port = dsack32 ? 4 : 2;
      t    = port - (a % port);
      if (t > s) t = s;
      taken = '0;
      for (k = 0; k < t; k++) taken[o + k] = 1'b1;
      check(xl != 4'b0000, $sformatf("n=%0d addr=%0d %s cycle %0d: block transfer", n, addr,
                                     read ? "read" : "write", cyc));
      check(tm[1] == ~read, $sformatf("n=%0d addr=%0d: TM1 direction", n, addr));
      if (read) begin
        check((taken & ~xl) == 0, $sformatf("n=%0d addr=%0d read cycle %0d: CPU takes %b, NuBus reads %b",
                                            n, addr, cyc, taken, xl));
        // The CPU reads offset k from the 32-bit-port position, or for a 16-bit
        // port from D31:24 (even) / D23:16 (odd) (UM table 7-4).
        for (k = 0; k < t; k++) begin
          got[k] = m68030_rbyte(port, a + k, cpu_rdata);
          value_io[8 * (n - 1 - (n - s + k)) +: 8] = got[k];
        end
      end else begin
        check(taken == xl, $sformatf("n=%0d addr=%0d write cycle %0d: CPU counts %b done, NuBus writes %b",
                                     n, addr, cyc, taken, xl));
        for (lane = 0; lane < 4; lane++)
          if (xl[lane]) mem[word * 4 + lane] = nub_wdata[8 * lane +: 8];
      end
      a += t; s -= t;
    end
    check(s == 0, $sformatf("n=%0d addr=%0d: did not finish in 8 cycles", n, addr));
  endtask

  // ---------------------------------------------------------------- run
  int s, o, r, n, addr, k;
  logic [1:0] etm, ead;
  bit e32;
  logic [31:0] v, got;
  logic [7:0] ref_mem [0:15];

  initial begin
    // 1. the table
    for (r = 0; r < 2; r++)
      for (s = 1; s <= 4; s++)
        for (o = 0; o < 4; o++) begin
          siz = siz_of(s); a10 = o[1:0]; rw = r[0];
          #1;
          expected(s, o, r[0], etm, ead, e32);
          check(tm == etm && ad10 == ead && dsack32 == e32,
                $sformatf("table: %s s=%0d o=%0d: got TM=%b AD=%b D32=%b, want TM=%b AD=%b D32=%b",
                          r ? "read" : "write", s, o, tm, ad10, dsack32, etm, ead, e32));
        end

    // 2. every operand at every offset, write then read back
    for (n = 1; n <= 4; n = n * 2)
      for (addr = 0; addr < 8; addr++) begin
        for (k = 0; k < 16; k++) begin mem[k] = 8'h10 + k[7:0]; ref_mem[k] = mem[k]; end
        v = $urandom;
        if (n < 4) v = v & ((32'h1 << (8 * n)) - 1);
        operand(n, addr, 0, v);
        for (k = 0; k < n; k++) ref_mem[addr + k] = v[8 * (n - 1 - k) +: 8];
        for (k = 0; k < 16; k++)
          check(mem[k] == ref_mem[k], $sformatf("write n=%0d addr=%0d: mem[%0d]=%h want %h",
                                                n, addr, k, mem[k], ref_mem[k]));
        got = '0;
        operand(n, addr, 1, got);
        check(got == v, $sformatf("read n=%0d addr=%0d: got %h want %h", n, addr, got, v));
      end

    // 3. DCDMF p93: "a NuBus word read of $Fs00 0001 generates a word read to
    // $Fs00 0000 and a byte read to $Fs00 0004"; p94: "a NuBus word write to
    // $Fs00 0001 would be performed in three pieces: a byte write to $Fs00 0001, a
    // NuBus halfword write to $Fs00 0002, and a byte write to $Fs00 0004".
    got = '0;
    operand(4, 1, 1, got);
    check(log == "rd word@0, rd byte0@4", {"DCDMF p93 read example: ", log});
    v = 32'h12345678;
    operand(4, 1, 0, v);
    check(log == "wr byte1@0, wr half1@0, wr byte0@4", {"DCDMF p94 write example: ", log});
    // DCDMF p138-139 / IEEE A9: a long word $12345678 at an aligned address is
    // $78563412 on AD31-0.
    operand(4, 0, 0, v);
    check(log == "wr word@0", {"aligned long write: ", log});
    check({mem[3], mem[2], mem[1], mem[0]} == 32'h78563412,
          $sformatf("aligned long on AD31-0: %h", {mem[3], mem[2], mem[1], mem[0]}));

    if (errors == 0) $display("PASS lanes_tb: %0d checks", checks);
    else             $display("FAIL lanes_tb: %0d of %0d checks failed", errors, checks);
    $finish;
  end

endmodule
