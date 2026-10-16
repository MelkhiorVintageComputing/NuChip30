// SPDX-License-Identifier: CERN-OHL-S-2.0
// Copyright 2026 Romain Dolbeau
// Source location: https://github.com/MelkhiorVintageComputing/NuChip30

// cpu2nubus_tb -- MC68030 accesses through the bridge to NuBus cards.
//
//   slot $9  card slave, no wait states      slot $A  card slave, waits
//   slot $B  empty                           slot $D  card master (contention)
//
// Every operand size at every offset, written and read back, with the byte
// addresses preserved end to end (DCDMF fig 7-2); the DCDMF p93-94 examples on
// the real buses; decode (FC 7, below $6000_0000, $F0xx_xxxx); every non-complete
// NuBus status as a bus error; CIIN on every cycle; a TAS as a resource-locked
// tenure that a contending card cannot break into.

`timescale 1ns/1ps

module cpu2nubus_tb;

  `include "nubus_backplane.svh"
  `include "cpu_bus.svh"

  nubus_card_slave #(.SLOT(4'h9)) u_s9 (.clk(nub_clk), .ad_n(ad_n), .tm_n(tm_n),
      .start_n(start_n), .ack_n(ack_n), .ad_drv(ad_drv), .tm_drv(tm_drv), .ack_drv(ack_drv));
  nubus_card_slave #(.SLOT(4'hA)) u_sA (.clk(nub_clk), .ad_n(ad_n), .tm_n(tm_n),
      .start_n(start_n), .ack_n(ack_n), .ad_drv(ad_drv), .tm_drv(tm_drv), .ack_drv(ack_drv));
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
      $display("  FAIL %0t: %s", $time, what);
    end
  endtask

  // Byte at NuBus address $F9000000 + x: word x/4, lane x%4 (IEEE 3.1.3.1).
  function automatic logic [7:0] s9_byte(input int x);
    return u_s9.mem[x / 4][x % 4];
  endfunction

  localparam int R_OK = 0, R_BERR = 1, R_NORESP = 2;

  int          res, n, off, k, st0, cyc0, ci0;
  logic [31:0] v, got, rd;
  logic [1:0]  stD;
  realtime     t0;
  bit          ok;

  initial begin
    for (int w = 0; w < 64; w++)
      for (int b = 0; b < 4; b++) begin
        u_s9.mem[w][b] = 8'h00;
        u_sA.mem[w][b] = 8'h00;
      end
    u_sA.waits = 3;
    reset_dut();

    // --- 1. every size at every offset, write then read back
    for (n = 1; n <= 4; n = n * 2)
      for (off = 0; off < 8; off++) begin
        v = $urandom;
        if (n < 4) v &= (32'h1 << (8 * n)) - 1;
        cyc0 = u_cpu.cycles; ci0 = u_cpu.ciin_count;
        u_cpu.access(32'hF900_0080 + off, n, 0, v, res);
        check(res == R_OK, $sformatf("write n=%0d off=%0d: result %0d (%s)", n, off, res, u_cpu.log));
        ok = 1;
        for (k = 0; k < n; k++) ok &= (s9_byte(32'h80 + off + k) == v[8 * (n - 1 - k) +: 8]);
        check(ok, $sformatf("write n=%0d off=%0d value %h: bytes at the wrong addresses", n, off, v));
        got = '0;
        u_cpu.access(32'hF900_0080 + off, n, 1, got, res);
        check(res == R_OK && got == v, $sformatf("read n=%0d off=%0d: %h want %h (%s)", n, off, got, v, u_cpu.log));
        check(u_cpu.ciin_count - ci0 == u_cpu.cycles - cyc0,
              $sformatf("CIIN on %0d of %0d cycles", u_cpu.ciin_count - ci0, u_cpu.cycles - cyc0));
      end

    // --- 2. DCDMF p93: a long read at $Fs00_0001 is a word read at 0, then a byte
    //     read at 4 -- two NuBus transactions, the first answered as 32-bit.
    st0 = bp_starts;
    u_cpu.access(32'hF900_0001, 4, 1, got, res);
    check(u_cpu.log == "r4@f9000001:D32 r1@f9000004:D32", {"DCDMF p93 on the 68030 bus: ", u_cpu.log});
    check(bp_starts - st0 == 2, $sformatf("DCDMF p93: %0d NuBus transactions", bp_starts - st0));
    // DCDMF p94: a long write at $Fs00_0001 is byte, halfword, byte.
    st0 = bp_starts;
    v = 32'h1122_3344;
    u_cpu.access(32'hF900_0001, 4, 0, v, res);
    check(u_cpu.log == "w4@f9000001:D16 w3@f9000002:D16 w1@f9000004:D32", {"DCDMF p94 on the 68030 bus: ", u_cpu.log});
    check(bp_starts - st0 == 3, $sformatf("DCDMF p94: %0d NuBus transactions", bp_starts - st0));
    check({s9_byte(1), s9_byte(2), s9_byte(3), s9_byte(4)} == 32'h1122_3344, "DCDMF p94 data");

    // --- 3. a slave with wait states
    v = 32'hDEAD_BEEF;
    u_cpu.access(32'hFA00_0010, 4, 0, v, res);
    got = '0;
    u_cpu.access(32'hFA00_0010, 4, 1, got, res);
    check(res == R_OK && got == 32'hDEAD_BEEF, $sformatf("slot A: %h", got));

    // --- 4. an empty slot: the NuBus timeout, then BERR (DCDMF p32)
    t0 = $realtime;
    u_cpu.access(32'hFB00_0000, 4, 1, got, res);
    check(res == R_BERR, $sformatf("empty slot: result %0d", res));
    check($realtime - t0 > 25_600.0, $sformatf("empty slot answered after %0.0f ns", $realtime - t0));

    // --- 5. $F0xx_xxxx: bus error at once, no NuBus transaction (DCDMF p33)
    st0 = bp_starts;
    t0 = $realtime;
    u_cpu.access(32'hF000_0000, 4, 1, got, res);
    check(res == R_BERR, "$F0 slot space: bus error");
    check(bp_starts == st0, "$F0 slot space: no NuBus transaction");
    check($realtime - t0 < 10 * cpu_period, $sformatf("$F0 slot space took %0.0f ns", $realtime - t0));

    // --- 6. not the bridge's: CPU space, and below $6000_0000
    st0 = bp_starts;
    u_cpu.fc_data = 3'b111;
    u_cpu.access(32'hF900_0000, 4, 1, got, res);
    u_cpu.fc_data = 3'b101;
    check(res == R_NORESP, "FC=7 is not answered");
    u_cpu.access(32'h5000_0000, 4, 1, got, res);
    check(res == R_NORESP, "$5000_0000 is not answered");
    check(bp_starts == st0, "no NuBus transaction for either");

    // --- 7. error and try-again-later from the card: bus error (DCDMF p63)
    u_s9.status = nc30_pkg::ST_ERROR;
    u_cpu.access(32'hF900_0000, 4, 1, got, res);
    check(res == R_BERR, "card error status: bus error");
    u_s9.status = nc30_pkg::ST_TRYAGAIN;
    v = 0;
    u_cpu.access(32'hF900_0000, 2, 0, v, res);
    check(res == R_BERR, "card try-again-later: bus error");
    u_s9.status = nc30_pkg::ST_COMPLETE;

    // --- 8. TAS: RMC around a read and a write. The bridge wraps them in
    //     attention-resource-lock / attention-null (DCDMF p104); card D asks for
    //     the bus in the middle and only gets it after the null.
    u_s9.mem[16][0] = 8'h05;
    st0 = u_s9.locks_seen;
    k   = u_s9.unlocks_seen;
    fork
      begin
        u_cpu.rmw_begin();
        got = '0;
        u_cpu.access(32'hF900_0040, 1, 1, got, res);
        check(res == R_OK && got[7:0] == 8'h05, $sformatf("TAS read: %h", got));
        got[7] = 1'b1;
        u_cpu.access(32'hF900_0040, 1, 0, got, res);
        check(res == R_OK, "TAS write");
        u_cpu.rmw_end();
      end
      begin
        repeat (8) @(posedge nub_clk);
        u_mD.xfer(32'hF900_0044, 2'b00, 32'h0, rd, stD, 0);
      end
    join
    repeat (40) @(posedge nub_clk);
    check(u_s9.mem[16][0] == 8'h85, $sformatf("TAS result %h", u_s9.mem[16][0]));
    check(u_s9.locks_seen == st0 + 1 && u_s9.unlocks_seen == k + 1,
          $sformatf("TAS: %0d lock, %0d null", u_s9.locks_seen - st0, u_s9.unlocks_seen - k));
    check(u_s9.last_addr == 32'hF900_0044, "card D's transaction came after the locked tenure");

    // --- 9. a CAS whose compare fails: RMC around a read only, still closed
    st0 = u_s9.unlocks_seen;
    u_cpu.rmw_begin();
    u_cpu.access(32'hF900_0040, 4, 1, got, res);
    u_cpu.rmw_end();
    repeat (40) @(posedge nub_clk);
    check(u_s9.unlocks_seen == st0 + 1, "read-only RMC sequence closed with attention-null");

    // --- 10. the CPU gives up on a cycle (as after a bus timer's BERR): the
    //     bridge must not answer it late, on whatever cycle comes next.
    k = u_cpu.watchdog;
    u_cpu.watchdog = 50;
    u_cpu.access(32'hFB00_0000, 4, 1, got, res);
    u_cpu.watchdog = k;
    check(res == R_NORESP, "abandoned cycle");
    v = 32'hA5A5_5A5A;
    u_cpu.access(32'hF900_00F0, 4, 0, v, res);
    got = '0;
    u_cpu.access(32'hF900_00F0, 4, 1, got, res);
    check(res == R_OK && got == 32'hA5A5_5A5A, $sformatf("after an abandoned cycle: %h (%s)", got, u_cpu.log));

    repeat (10) @(posedge nub_clk);
    if (errors == 0 && bp_errors == 0 && cpu_errors == 0)
      $display("PASS cpu2nubus_tb: %0d checks, %0d CPU cycles, %0d NuBus transactions, CPU clock %0.1f ns",
               checks, u_cpu.cycles, bp_starts, cpu_period);
    else
      $display("FAIL cpu2nubus_tb: %0d check(s), %0d NuBus and %0d 68030 protocol error(s)",
               errors, bp_errors, cpu_errors);
    $finish;
  end

  initial begin
    #5_000_000;
    $display("FAIL cpu2nubus_tb: timeout");
    $finish;
  end

endmodule
