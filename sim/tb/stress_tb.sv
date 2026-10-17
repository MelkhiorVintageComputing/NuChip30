// SPDX-License-Identifier: CERN-OHL-S-2.0
// Copyright 2026 Romain Dolbeau
// Source location: https://github.com/MelkhiorVintageComputing/NuChip30

// stress_tb -- random concurrent traffic through the bridge, checked against
// shadow memories.
//
//   CPU (68030 model):  random reads/writes of 1, 2, 4 bytes at any offset to the
//                       NuBus cards in slots $9 and $A; now and then a TAS.
//   cards $C and $D:    random NuBus transfers (byte, halfword, word) to host RAM
//                       (32-bit and 16-bit ports; NC30_EXT: 32-bit DSACK and
//                       STERM ports) and to the slot $9/$A cards;
//                       now and then a resource-locked read-modify-write.
//
// Every master owns its own part of every memory, so its reads are predictable
// whatever the interleaving; the shadow memories are updated as each write
// completes. The protocol checkers (NuBus backplane, 68030 DSACK) run throughout.
// +seed=<n> picks the random sequence, +ops=<n> the operations per master.

`timescale 1ns/1ps

module stress_tb;

  `include "nubus_backplane.svh"
  `include "cpu_bus.svh"

  `define REGION(name_, port_, waits_, sync_, base_) \
    host_region #(.PORT_BYTES(port_), .WAITS(waits_), .SYNC(sync_), .BASE(base_)) name_ ( \
        .clk(clk_cpu), .rst_n(rst_n), .a(cpu_a), .siz(cpu_siz), .fc(cpu_fc), .as_n(cpu_as_n), \
        .ds_n(cpu_ds_n), .rw(cpu_rw), .d(cpu_d), .dsack_n(cpu_dsack_n), .sterm_n(cpu_sterm_n), \
        .berr_n(cpu_berr_n), .halt_n(cpu_halt_n));

  `REGION(ram,   4, 1, 1'b0, 32'h0000_0000)
  // A 16-bit port; in the external-transceiver variant, which serves cards on
  // 32-bit ports only, a synchronous (STERM) 32-bit port instead.
  `REGION(ram16, (DUT_EXT ? 4 : 2), 0, DUT_EXT, 32'h0100_0000)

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

  int errors = 0;
  int checks = 0;

  task automatic check(input bit ok, input string what);
    checks++;
    if (!ok) begin
      errors++;
      if (errors < 30) $display("  FAIL %0t: %s", $time, what);
    end
  endtask

  // ---------------------------------------------------------------- shadows
  // Memory ids: 0 slot 9, 1 slot A (256 bytes each), 2 RAM, 3 RAM16 (4 KiB).
  logic [7:0] sh [0:3][0:4095];

  function automatic logic [7:0] dev_byte(input int m, input int x);
    case (m)
      0:       return u_s9.mem[(x / 4) % 64][x % 4];
      1:       return u_sA.mem[(x / 4) % 64][x % 4];
      2:       return ram.m.mem[x % 4096];
      default: return ram16.m.mem[x % 4096];
    endcase
  endfunction

  // Each master's own part: 64 bytes per slot card, 1 KiB per RAM.
  //   CPU: slot bytes 0..63          card C: slot 64..127, RAM 0..1023
  //   card D: slot 128..191, RAM 1024..2047
  function automatic int base_of(input int who, input int m);
    if (m < 2) return 64 * who;
    return 1024 * (who - 1);
  endfunction
  function automatic int span_of(input int m);
    return (m < 2) ? 64 : 1024;
  endfunction

  // ---------------------------------------------------------------- CPU
  localparam int R_OK = 0;
  int ops = 150;

  task automatic cpu_op(input int i);
    int m, n, off, res, k, r;
    logic [31:0] v, got, addr;
    bit ok;
    m   = $urandom_range(0, 1);
    r   = $urandom_range(0, 2);
    n   = (r == 0) ? 1 : (r == 1) ? 2 : 4;
    off = base_of(0, m) + $urandom_range(0, span_of(m) - n);
    addr = (m == 0 ? 32'hF900_0000 : 32'hFA00_0000) + off;
    if ($urandom_range(0, 19) == 0 && n == 1) begin
      // TAS: RMC around a byte read and a write with bit 7 set
      u_cpu.rmw_begin();
      got = '0;
      u_cpu.access(addr, 1, 1, got, res);
      check(res == R_OK && got[7:0] == sh[m][off], $sformatf("CPU TAS read m%0d+%0d: %h want %h", m, off, got[7:0], sh[m][off]));
      v = {24'h0, got[7:0] | 8'h80};
      u_cpu.access(addr, 1, 0, v, res);
      u_cpu.rmw_end();
      sh[m][off] = v[7:0];
    end else if ($urandom_range(0, 1)) begin
      v = $urandom;
      u_cpu.access(addr, n, 0, v, res);
      check(res == R_OK, $sformatf("CPU write m%0d+%0d n%0d: result %0d", m, off, n, res));
      for (k = 0; k < n; k++) sh[m][off + k] = v[8 * (n - 1 - k) +: 8];
    end else begin
      got = '0;
      u_cpu.access(addr, n, 1, got, res);
      ok = (res == R_OK);
      for (k = 0; k < n; k++) ok &= (got[8 * (n - 1 - k) +: 8] == sh[m][off + k]);
      check(ok, $sformatf("CPU read m%0d+%0d n%0d: %h (%s)", m, off, n, got, u_cpu.log));
    end
  endtask

  // ---------------------------------------------------------------- cards
  // One random NuBus transfer from card `who` (1 = C, 2 = D) into its part of
  // memory m (0/1: the other slot cards, 2/3: host RAM).
  task automatic card_xfer(input int who, input int m, input int sz, input int off,
                           input bit wr, input bit keep, input logic [31:0] wv,
                           output logic [31:0] rd, output logic [1:0] st);
    logic [31:0] base, addr;
    logic [1:0]  tm;
    base = (m == 0) ? 32'hF900_0000 : (m == 1) ? 32'hFA00_0000 :
           (m == 2) ? 32'h0000_0000 : 32'h0100_0000;
    // IEEE table 1: byte n -> AD1:0 = n, TM0; halfword at 0/2 -> AD1:0 = 01/11;
    // word -> 00.
    if (sz == 1)      begin addr = base + off;                        tm = {wr, 1'b1}; end
    else if (sz == 2) begin addr = base + (off & ~3) + ((off & 2) | 1); tm = {wr, 1'b0}; end
    else              begin addr = base + off;                        tm = {wr, 1'b0}; end
    if (who == 1) u_mC.xfer(addr, tm, wv, rd, st, keep);
    else          u_mD.xfer(addr, tm, wv, rd, st, keep);
  endtask

  task automatic card_op(input int who);
    int m, sz, off, k, r, tries;
    logic [31:0] wv, rd;
    logic [1:0]  st;
    bit wr, ok;
    m  = $urandom_range(0, 3);
    r  = $urandom_range(0, 2);
    sz = (r == 0) ? 1 : (r == 1) ? 2 : 4;
    off = base_of(who, m) + $urandom_range(0, span_of(m) / sz - 1) * sz;   // aligned
    if (m >= 2 && sz == 1 && $urandom_range(0, 9) == 0) begin
      // resource-locked read-modify-write of a host byte (DCDMF p104)
      if (who == 1) u_mC.attn(nc30_pkg::ATT_LOCK, 1); else u_mD.attn(nc30_pkg::ATT_LOCK, 1);
      card_xfer(who, m, 1, off, 0, 1, '0, rd, st);
      check(st == nc30_pkg::ST_COMPLETE && rd[8 * (off % 4) +: 8] == sh[m][off],
            $sformatf("card %0d locked read m%0d+%0d: st %b %h want %h", who, m, off, st,
                      rd[8 * (off % 4) +: 8], sh[m][off]));
      wv = {4{rd[8 * (off % 4) +: 8] + 8'd1}};
      card_xfer(who, m, 1, off, 1, 1, wv, rd, st);
      check(st == nc30_pkg::ST_COMPLETE, $sformatf("card %0d locked write: st %b", who, st));
      if (st == nc30_pkg::ST_COMPLETE) sh[m][off] = wv[7:0];
      if (who == 1) u_mC.attn(nc30_pkg::ATT_NULL, 0); else u_mD.attn(nc30_pkg::ATT_NULL, 0);
    end else begin
    wr = $urandom_range(0, 1);
    wv = $urandom;
    tries = 0;
    do begin
      card_xfer(who, m, sz, off, wr, 0, wv, rd, st);
      tries++;
    end while (st == nc30_pkg::ST_TRYAGAIN && tries < 50);
    check(st == nc30_pkg::ST_COMPLETE, $sformatf("card %0d m%0d+%0d sz%0d wr%0d: status %b", who, m, off, sz, wr, st));
    if (st == nc30_pkg::ST_COMPLETE && wr) begin
      for (k = 0; k < sz; k++) sh[m][off + k] = wv[8 * ((off + k) % 4) +: 8];
    end else if (st == nc30_pkg::ST_COMPLETE) begin
      ok = 1;
      for (k = 0; k < sz; k++) ok &= (rd[8 * ((off + k) % 4) +: 8] == sh[m][off + k]);
      check(ok, $sformatf("card %0d read m%0d+%0d sz%0d: %h", who, m, off, sz, rd));
    end
    end
  endtask

  // ---------------------------------------------------------------- run
  int seed = 1;
  int seed_v;
  int done_cpu = 0, done_c = 0, done_d = 0;

  initial begin
    void'($value$plusargs("seed=%d", seed));
    void'($value$plusargs("ops=%d", ops));
    seed_v = seed;
    void'($urandom(seed_v));            // seeds this thread; seed_v is clobbered
    for (int x = 0; x < 4096; x++) begin
      ram.m.mem[x]   = x[7:0] ^ 8'hA5;  sh[2][x] = x[7:0] ^ 8'hA5;
      ram16.m.mem[x] = x[7:0] ^ 8'h3C;  sh[3][x] = x[7:0] ^ 8'h3C;
    end
    for (int x = 0; x < 256; x++) begin
      u_s9.mem[x / 4][x % 4] = x[7:0];        sh[0][x] = x[7:0];
      u_sA.mem[x / 4][x % 4] = ~x[7:0];       sh[1][x] = ~x[7:0];
    end
    u_s9.waits = 2;
    u_sA.waits = 9;
    reset_dut();

    fork
      begin
        for (int i = 0; i < ops; i++) begin
          repeat ($urandom_range(0, 6)) @(posedge clk_cpu);
          cpu_op(i);
          done_cpu++;
        end
      end
      begin
        for (int i = 0; i < ops; i++) begin
          repeat ($urandom_range(0, 8)) @(posedge nub_clk);
          card_op(1);
          done_c++;
        end
      end
      begin
        for (int i = 0; i < ops; i++) begin
          repeat ($urandom_range(0, 8)) @(posedge nub_clk);
          card_op(2);
          done_d++;
        end
      end
    join

    // Final sweep: every byte of every memory agrees with its shadow.
    repeat (20) @(posedge nub_clk);
    for (int m = 0; m < 4; m++)
      for (int x = 0; x < ((m < 2) ? 256 : 4096); x++)
        check(dev_byte(m, x) == sh[m][x], $sformatf("final m%0d+%0d: %h want %h", m, x, dev_byte(m, x), sh[m][x]));
    check(!`DUT_CORE.u_nubus.u_slave.outstanding && !`DUT_CORE.u_nubus.u_master.pending &&
          !`DUT_CORE.u_cpu_master.own, "bridge idle at the end");

    if (errors == 0 && bp_errors == 0 && cpu_errors == 0)
      $display("PASS stress_tb: seed %0d, %0d ops/master, %0d checks, %0d NuBus transactions, %0d CPU retries, CPU clock %0.1f ns",
               seed, ops, checks, bp_starts, u_cpu.retries, cpu_period);
    else
      $display("FAIL stress_tb: seed %0d, %0d check(s), %0d NuBus and %0d 68030 protocol error(s)",
               seed, errors, bp_errors, cpu_errors);
    $finish;
  end

  initial begin
    #50_000_000;
    $display("FAIL stress_tb: timeout (cpu %0d, C %0d, D %0d ops done)", done_cpu, done_c, done_d);
    $finish;
  end

endmodule
