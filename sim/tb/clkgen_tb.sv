// SPDX-License-Identifier: CERN-OHL-S-2.0
// Copyright 2026 Romain Dolbeau
// Source location: https://github.com/MelkhiorVintageComputing/NuChip30

// clkgen_tb -- nc30_clkgen: the /CLK shape (IEEE 3.2.1.1) and /RESET lengths
// (IEEE 3.1.8.2), with short counts.

`timescale 1ns/1ps

module clkgen_tb;

  logic clk40 = 0, rst_n = 0, req_n = 1;
  logic nclk, nrst_n;

  always #12.5 clk40 = ~clk40;

  nc30_clkgen #(.POR_CYCLES(50), .MIN_CYCLES(20)) u_dut (
      .clk40(clk40), .rst_n(rst_n), .reset_req_n(req_n),
      .nub_clk_o(nclk), .nub_reset_n_o(nrst_n));

  int errors = 0;
  realtime t_rise, t_fall, t_prev_rise, t;
  int highs = 0;

  bit measuring = 0;
  always @(posedge nclk) begin
    t_prev_rise = t_rise;
    t_rise = $realtime;
    if (measuring && t_rise - t_prev_rise != 100.0) begin
      errors++;
      $display("  FAIL period %0.1f ns", t_rise - t_prev_rise);
    end
  end
  always @(negedge nclk) begin
    t_fall = $realtime;
    if (measuring && t_fall - t_rise != 75.0) begin
      errors++;
      $display("  FAIL high time %0.1f ns", t_fall - t_rise);
    end
    highs++;
  end

  initial begin
    #100 rst_n = 1;
    t = $realtime;
    repeat (2) @(posedge nclk);
    measuring = 1;
    @(posedge nrst_n);
    if ($realtime - t < 50 * 100.0) begin errors++; $display("  FAIL power-on reset %0.0f ns", $realtime - t); end
    #2000;
    fork                            // a short request is stretched
      begin req_n = 0; #300; req_n = 1; end
      begin @(negedge nrst_n); t = $realtime; end
    join
    @(posedge nrst_n);
    if ($realtime - t < 20 * 100.0) begin errors++; $display("  FAIL stretched reset %0.0f ns", $realtime - t); end
    if (highs < 40) begin errors++; $display("  FAIL clock not running"); end
    if (errors == 0) $display("PASS clkgen_tb");
    else             $display("FAIL clkgen_tb: %0d errors", errors);
    $finish;
  end

  initial begin
    #1_000_000;
    $display("FAIL clkgen_tb: timeout");
    $finish;
  end

endmodule
