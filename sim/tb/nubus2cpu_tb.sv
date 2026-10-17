// SPDX-License-Identifier: CERN-OHL-S-2.0
// Copyright 2026 Romain Dolbeau
// Source location: https://github.com/MelkhiorVintageComputing/NuChip30

// nubus2cpu_tb -- NuBus cards reaching host memory through the bridge.
//
// 68030 bus: the CPU model (granting the bus), and host memory:
//   $0000_0000  RAM, 32-bit port, DSACK          $0100_0000  16-bit port
//   $0200_0000  8-bit port                       $0300_0000  32-bit port, STERM
//   $4000_0000  ROM (seen from NuBus at $F080_0000..$F0FF_FFFF, DCDMF table 7-3)
// NuBus: card masters $D and $C, a slow card slave in slot $9 for the deadlock
// case.

`timescale 1ns/1ps

module nubus2cpu_tb;

  `include "nubus_backplane.svh"
  `include "cpu_bus.svh"

  `define REGION(name_, port_, waits_, sync_, base_) \
    host_region #(.PORT_BYTES(port_), .WAITS(waits_), .SYNC(sync_), .BASE(base_)) name_ ( \
        .clk(clk_cpu), .rst_n(rst_n), .a(cpu_a), .siz(cpu_siz), .fc(cpu_fc), .as_n(cpu_as_n), \
        .ds_n(cpu_ds_n), .rw(cpu_rw), .d(cpu_d), .dsack_n(cpu_dsack_n), .sterm_n(cpu_sterm_n), \
        .berr_n(cpu_berr_n), .halt_n(cpu_halt_n));

  `REGION(ram,   4, 1, 1'b0, 32'h0000_0000)
  `REGION(ram16, 2, 0, 1'b0, 32'h0100_0000)
  `REGION(ram8,  1, 2, 1'b0, 32'h0200_0000)
  `REGION(sram,  4, 0, 1'b1, 32'h0300_0000)
  `REGION(rom,   4, 1, 1'b0, 32'h4000_0000)

  nubus_card_master #(.ID(4'hD)) u_mD (.clk(nub_clk), .ad_n(ad_n), .tm_n(tm_n),
      .start_n(start_n), .ack_n(ack_n), .rqst_n(rqst_n), .arb_n(arb_n),
      .ad_drv(ad_drv), .tm_drv(tm_drv), .start_drv(start_drv), .ack_drv(ack_drv),
      .rqst_drv(rqst_n), .arb_drv(arb_n));
  nubus_card_slave #(.SLOT(4'h9)) u_s9 (.clk(nub_clk), .ad_n(ad_n), .tm_n(tm_n),
      .start_n(start_n), .ack_n(ack_n), .ad_drv(ad_drv), .tm_drv(tm_drv), .ack_drv(ack_drv));

  int errors = 0;
  int checks = 0;

  task automatic check(input bit ok, input string what);
    checks++;
    if (!ok) begin
      errors++;
      $display("  FAIL %0t: %s", $time, what);
    end
  endtask

  localparam logic [1:0] RD_WORD = 2'b00, WR_WORD = 2'b10, RD_BYTE = 2'b01, WR_BYTE = 2'b11;
  localparam int R_OK = 0, R_BERR = 1, R_NORESP = 2;

  logic [31:0] rd, v, got;
  logic [1:0]  st;
  int          k, res, c0;
  realtime     t0;
  bit          ok;

  // The card's view: a NuBus word $78563412 written at W puts $12 at W, $34 at
  // W+1 ... (byte n on lane n, IEEE 3.1.3.1; same byte addresses, DCDMF fig 7-2).
  function automatic logic [31:0] host_word(input logic [31:0] a);
    return {ram.m.mem[(a + 3) % 4096], ram.m.mem[(a + 2) % 4096], ram.m.mem[(a + 1) % 4096], ram.m.mem[a % 4096]};
  endfunction

  // A third processor-bus master that can hold BGACK (single-wire arbitration,
  // UM 7.7.4), to keep the CPU off its bus for a while.
  logic extra_bgack = 1'b0;
  assign cpu_bgack_n = extra_bgack ? 1'b0 : 1'bz;

  // BGACK held from the first locked access to the attention-null.
  bit      bgack_seen_low = 0;
  int      bgack_rises = 0;
  logic    bgack_prev = 1;
  always @(posedge clk_cpu) begin
    if (cpu_bgack_n === 1'b0) bgack_seen_low = 1;
    if (bgack_prev === 1'b0 && cpu_bgack_n === 1'b1) bgack_rises++;
    bgack_prev = cpu_bgack_n;
  end

  initial begin
    ram.m.fill(8'h00); ram16.m.fill(8'h00); ram8.m.fill(8'h00); sram.m.fill(8'h00);
    for (k = 0; k < 4096; k++) rom.m.mem[k] = k[7:0] ^ 8'h5A;
    for (int w = 0; w < 64; w++) for (int b = 0; b < 4; b++) u_s9.mem[w][b] = 8'h00;
    reset_dut();

    // --- 1. word, halfwords, bytes into RAM; read back
    u_mD.xfer(32'h0000_0100, WR_WORD, 32'h7856_3412, rd, st, 0);
    check(st == nc30_pkg::ST_COMPLETE, $sformatf("word write status %b", st));
    check(host_word(32'h100) == 32'h7856_3412 && ram.m.mem[32'h100] == 8'h12,
          $sformatf("word write: host bytes %h", host_word(32'h100)));
    u_mD.xfer(32'h0000_0100, RD_WORD, 32'h0, rd, st, 0);
    check(st == nc30_pkg::ST_COMPLETE && rd == 32'h7856_3412, $sformatf("word read %h", rd));
    for (k = 0; k < 4; k++)
      u_mD.xfer(32'h0000_0110 | k, WR_BYTE, {4{8'hB0 + k[7:0]}}, rd, st, 0);
    check(host_word(32'h110) == 32'hB3B2_B1B0, $sformatf("byte writes %h", host_word(32'h110)));
    u_mD.xfer(32'h0000_0113, RD_BYTE, 32'h0, rd, st, 0);
    check(rd[31:24] == 8'hB3, $sformatf("byte 3 read on lane 3: %h", rd));
    u_mD.xfer(32'h0000_0111, WR_WORD, 32'h0000_C0DE, rd, st, 0);  // halfword 0
    u_mD.xfer(32'h0000_0113, WR_WORD, 32'hFACE_0000, rd, st, 0);  // halfword 1
    check(host_word(32'h110) == 32'hFACE_C0DE, $sformatf("halfword writes %h", host_word(32'h110)));
    u_mD.xfer(32'h0000_0113, RD_WORD, 32'h0, rd, st, 0);
    check(rd[31:16] == 16'hFACE, $sformatf("halfword 1 read %h", rd));

    // --- 2. narrow ports: the bridge runs the dynamic-sizing cycles (UM 7.2.1).
    // The external-transceiver variant cannot move bytes between lanes: a narrow
    // port's answer ends the access, after its one cycle, with a bus error.
    if (!DUT_EXT) begin
      c0 = ram16.m.cycles;
      u_mD.xfer(32'h0100_0040, WR_WORD, 32'h4433_2211, rd, st, 0);
      u_mD.xfer(32'h0100_0040, RD_WORD, 32'h0, rd, st, 0);
      check(st == nc30_pkg::ST_COMPLETE && rd == 32'h4433_2211, $sformatf("16-bit port word: %h", rd));
      check(ram16.m.cycles - c0 == 4, $sformatf("16-bit port: %0d cycles for a word write and read", ram16.m.cycles - c0));
      check(ram16.m.mem[12'h040] == 8'h11 && ram16.m.mem[12'h043] == 8'h44, "16-bit port bytes");
      c0 = ram8.m.cycles;
      u_mD.xfer(32'h0200_0081, WR_WORD, 32'h0000_9988, rd, st, 0);  // halfword 0 at $80
      u_mD.xfer(32'h0200_0080, RD_WORD, 32'h0, rd, st, 0);
      check(rd[15:0] == 16'h9988 && ram8.m.mem[12'h080] == 8'h88 && ram8.m.mem[12'h081] == 8'h99,
            $sformatf("8-bit port halfword: %h", rd));
      check(ram8.m.cycles - c0 == 6, $sformatf("8-bit port: %0d cycles", ram8.m.cycles - c0));
    end else begin
      c0 = ram16.m.cycles;
      u_mD.xfer(32'h0100_0040, WR_WORD, 32'h4433_2211, rd, st, 0);
      check(st == nc30_pkg::ST_ERROR, $sformatf("ext: 16-bit port word write: status %b", st));
      u_mD.xfer(32'h0100_0040, RD_WORD, 32'h0, rd, st, 0);
      check(st == nc30_pkg::ST_ERROR, $sformatf("ext: 16-bit port word read: status %b", st));
      check(ram16.m.cycles - c0 == 2, $sformatf("ext: 16-bit port: %0d cycles, want 2", ram16.m.cycles - c0));
      c0 = ram8.m.cycles;
      u_mD.xfer(32'h0200_0081, WR_WORD, 32'h0000_9988, rd, st, 0);
      check(st == nc30_pkg::ST_ERROR, $sformatf("ext: 8-bit port halfword write: status %b", st));
      u_mD.xfer(32'h0200_0080, RD_BYTE, 32'h0, rd, st, 0);
      check(st == nc30_pkg::ST_ERROR, $sformatf("ext: 8-bit port byte read: status %b", st));
      check(ram8.m.cycles - c0 == 2, $sformatf("ext: 8-bit port: %0d cycles, want 2", ram8.m.cycles - c0));
    end

    // --- 3. a synchronous (STERM) memory
    u_mD.xfer(32'h0300_0020, WR_WORD, 32'hCAFE_F00D, rd, st, 0);
    u_mD.xfer(32'h0300_0020, RD_WORD, 32'h0, rd, st, 0);
    check(st == nc30_pkg::ST_COMPLETE && rd == 32'hCAFE_F00D, $sformatf("STERM memory: %h", rd));

    // --- 4. ROM through its NuBus alias (DCDMF table 7-3)
    u_mD.xfer(32'hF080_0010, RD_WORD, 32'h0, rd, st, 0);
    check(st == nc30_pkg::ST_COMPLETE &&
          rd == {rom.m.mem[19], rom.m.mem[18], rom.m.mem[17], rom.m.mem[16]}, $sformatf("ROM alias read: %h", rd));
    // the I/O window is off by default: the timeout answers
    u_mD.xfer(32'hF000_0000, RD_WORD, 32'h0, rd, st, 0);
    check(st == nc30_pkg::ST_TIMEOUT, $sformatf("I/O window off: status %b", st));

    // --- 5. a bus error on the host side becomes an error status
    ram.m.berr_rt = 1;
    u_mD.xfer(32'h0000_0100, RD_WORD, 32'h0, rd, st, 0);
    ram.m.berr_rt = 0;
    check(st == nc30_pkg::ST_ERROR, $sformatf("host BERR: status %b", st));
    // a retry (BERR+HALT) is run again and succeeds (UM 7.5.2)
    ram.m.retry_rt = 1;
    u_mD.xfer(32'h0000_0104, WR_WORD, 32'h1357_9BDF, rd, st, 0);
    check(st == nc30_pkg::ST_COMPLETE && host_word(32'h104) == 32'h1357_9BDF, "host retry");

    // --- 6. block transfer: answered complete, no data (IEEE 3.1.4.3)
    c0 = ram.m.cycles;
    u_mD.xfer(32'h0000_0102, WR_WORD, 32'hFFFF_FFFF, rd, st, 0);  // AD1:0 = 10, 2 words
    check(st == nc30_pkg::ST_COMPLETE && ram.m.cycles == c0, "block transfer: complete, nothing done");

    // --- 7. the CPU is in a NuBus cycle while the card wants host memory: the
    //     CPU's cycle is retried (relinquish and retry, UM 7.5.2), the card's
    //     access completes at once, and the CPU's NuBus write happens once.
    u_s9.waits = 40;
    k  = u_cpu.retries;
    c0 = u_s9.count;
    fork
      begin
        v = 32'h0BAD_F00D;
        u_cpu.access(32'hF900_0000, 4, 0, v, res);
        check(res == R_OK, "CPU's NuBus write during the card's access");
      end
      begin
        // Together with the CPU: the card arbitrates at once and, with the
        // higher ID, owns NuBus while the bridge's request is still crossing.
        t0 = $realtime;
        u_mD.xfer(32'h0000_0120, WR_WORD, 32'h2468_ACE0, rd, st, 0);
        check(st == nc30_pkg::ST_COMPLETE && host_word(32'h120) == 32'h2468_ACE0,
              $sformatf("card during a CPU NuBus cycle: status %b", st));
        check($realtime - t0 < 3_000.0, $sformatf("card answered after %0.0f ns", $realtime - t0));
      end
    join
    repeat (10) @(posedge nub_clk);
    check(u_cpu.retries == k + 1, $sformatf("CPU retried %0d times", u_cpu.retries - k));
    check(u_s9.count == c0 + 1, $sformatf("slot 9 written %0d times", u_s9.count - c0));
    check({u_s9.mem[0][3], u_s9.mem[0][2], u_s9.mem[0][1], u_s9.mem[0][0]} == 32'h0DF0_AD0B,
          "the CPU's write landed (byte-swapped on NuBus)");

    // --- 7b. the same with the card in a resource-locked tenure: it keeps NuBus
    //     locked across two host accesses while the CPU waits for NuBus. Only a
    //     retry of the CPU can resolve it.
    k  = u_cpu.retries;
    fork
      begin
        u_mD.attn(nc30_pkg::ATT_LOCK, 1);
        u_mD.xfer(32'h0000_0140, RD_WORD, 32'h0, rd, st, 1);
        check(st == nc30_pkg::ST_COMPLETE, $sformatf("locked tenure, first access: %b", st));
        repeat (20) @(posedge nub_clk);
        u_mD.xfer(32'h0000_0140, WR_WORD, 32'h0000_0001, rd, st, 1);
        check(st == nc30_pkg::ST_COMPLETE, $sformatf("locked tenure, second access: %b", st));
        u_mD.attn(nc30_pkg::ATT_NULL, 0);
      end
      begin
        repeat (4) @(posedge nub_clk);
        got = '0;
        u_cpu.access(32'hF900_0004, 4, 1, got, res);
        check(res == R_OK, "CPU's NuBus read waits out the card's locked tenure");
      end
    join
    check(u_cpu.retries > k, "the CPU was retried during the card's locked tenure");

    check(!u_dut.u_nubus.u_slave.outstanding, "no request left over before 7c");

    // --- 7c. retry is not allowed past the first cycle of an RMC sequence: the
    //     card is told to try again later instead.
    fork
      begin
        u_cpu.rmw_begin();
        got = '0;
        u_cpu.access(32'h0000_0150, 1, 1, got, res);          // first cycle: host RAM
        u_cpu.access(32'hF900_0008, 4, 1, got, res);          // then NuBus
        u_cpu.rmw_end();
        check(res == R_OK, "CPU's RMC sequence completes");
      end
      begin
        @(posedge u_cpu.rmc_locked);
        u_mD.xfer(32'h0000_0154, RD_WORD, 32'h0, rd, st, 0);
        check(st == nc30_pkg::ST_TRYAGAIN, $sformatf("card during a later RMC cycle: %b", st));
        while (st == nc30_pkg::ST_TRYAGAIN) u_mD.xfer(32'h0000_0154, RD_WORD, 32'h0, rd, st, 0);
      end
    join
    // --- 7d. after a retry the CPU may run its cycle again only much later --
    //     here another processor-bus master takes the bus as the bridge lets it
    //     go -- and the NuBus answer arrives first. The slave must keep it.
    u_s9.waits = 0;
    k  = u_cpu.retries;
    c0 = u_s9.count;
    fork
      begin
        v = 32'h5A5A_A5A5;
        u_cpu.access(32'hF900_0010, 4, 0, v, res);
        check(res == R_OK, "CPU's write retried and run again late");
      end
      begin
        u_mD.xfer(32'h0000_0160, WR_WORD, 32'h1111_1111, rd, st, 0);
        check(st == nc30_pkg::ST_COMPLETE, "card's write during it");
      end
      begin
        @(negedge cpu_bgack_n);
        extra_bgack = 1'b1;
        #6000;
        extra_bgack = 1'b0;
      end
    join
    repeat (10) @(posedge nub_clk);
    check(u_cpu.retries == k + 1 && u_s9.count == c0 + 1,
          $sformatf("late re-run: %0d retries, %0d NuBus writes", u_cpu.retries - k, u_s9.count - c0));

    // --- 8. a resource-locked read-modify-write from the card: the processor
    //     bus stays with the bridge from the first access to the attention-null
    //     (DCDMF p104); a CPU access in the middle waits.
    ram.m.mem[12'h130] = 8'h01;
    c0 = bgack_rises;
    fork
      begin
        u_mD.attn(nc30_pkg::ATT_LOCK, 1);
        u_mD.xfer(32'h0000_0130, RD_BYTE, 32'h0, rd, st, 1);
        check(st == nc30_pkg::ST_COMPLETE && rd[7:0] == 8'h01, $sformatf("locked read %h", rd));
        u_mD.xfer(32'h0000_0130, WR_BYTE, 32'h8181_8181, rd, st, 1);
        u_mD.attn(nc30_pkg::ATT_NULL, 0);
      end
      begin
        repeat (30) @(posedge nub_clk);
        got = '0;
        u_cpu.access(32'h0000_0130, 1, 1, got, res);
        check(res == R_OK && got[7:0] == 8'h81, $sformatf("CPU sees the locked sequence whole: %h", got));
      end
    join
    repeat (20) @(posedge nub_clk);
    check(bgack_rises - c0 == 1, $sformatf("BGACK released %0d times over the locked tenure", bgack_rises - c0));
    check(ram.m.mem[12'h130] == 8'h81, "locked write landed");

    // Nothing left in flight, the processor bus given back.
    repeat (10) @(posedge nub_clk);
    check(!u_dut.u_nubus.u_slave.outstanding && !u_dut.u_nubus.u_master.pending &&
          !u_dut.u_cpu_master.own && cpu_bgack_n === 1'b1 && cpu_halt_n === 1'b1,
          "bridge idle at the end");
    if (errors == 0 && bp_errors == 0 && cpu_errors == 0)
      $display("PASS nubus2cpu_tb: %0d checks, %0d NuBus transactions, CPU clock %0.1f ns",
               checks, bp_starts, cpu_period);
    else
      $display("FAIL nubus2cpu_tb: %0d check(s), %0d NuBus and %0d 68030 protocol error(s)",
               errors, bp_errors, cpu_errors);
    $finish;
  end

  initial begin
    #5_000_000;
    $display("FAIL nubus2cpu_tb: timeout");
    $finish;
  end

endmodule
