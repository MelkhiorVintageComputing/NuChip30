// SPDX-License-Identifier: CERN-OHL-S-2.0
// Copyright 2026 Romain Dolbeau
// Source location: https://github.com/MelkhiorVintageComputing/NuChip30

// xcvr_chip_test.svh -- the body of a transceiver-model testbench, `included
// inside the testbench module after it defines:
//   `XCVR_CHIP                     the chip module (sn74abt16652, sn74act16651)
//   INV, TSU, TH, TW, TMIN, TMAX   its datasheet figures (doc/spec.md 8)
//   NAME                           the testbench name for PASS / FAIL
//
// 1. Every row of the function table (p2) and the four modes of Figure 1 (p3), on
//    group 1 of a zero-delay instance; group 2 held in a different mode meanwhile
//    to show the groups are independent. For the inverting part every output is
//    the complement of its source (inv() below), the registers hold the input.
// 2. Output delays: TIMING = 1 (value at TMAX) and TIMING = 2 (X from TMIN).
// 3. The checks: setup and hold load X; a short clock pulse and the real-time
//    bus-hold loop count as violations.

int errors = 0;
int checks = 0;

task automatic check(input bit ok, input string what);
  checks++;
  if (!ok) begin
    errors++;
    $display("  FAIL %s", what);
  end
endtask

function automatic logic [7:0] inv(input logic [7:0] v);
  return INV ? ~v : v;
endfunction

// ------------------------------------------------------------ instances
// u0: zero delay, both groups. u1: TIMING 1, u2: TIMING 2, group 1 only used.
logic       oeab [0:3], oeba_n [0:3], clkab [0:3], clkba [0:3], sab [0:3], sba [0:3];
logic [7:0] a_tb [0:3], b_tb [0:3];        // testbench drivers, 'z when idle
wire  [7:0] a [0:3], b [0:3];              // 0,1: u0 groups 1,2; 2: u1; 3: u2

genvar g;
generate
for (g = 0; g < 4; g++) begin : g_drv
  assign a[g] = a_tb[g];
  assign b[g] = b_tb[g];
end
endgenerate

`XCVR_CHIP #(.TIMING(0)) u0 (
    .oeab1(oeab[0]), .oeba1_n(oeba_n[0]), .clkab1(clkab[0]), .clkba1(clkba[0]),
    .sab1(sab[0]), .sba1(sba[0]), .a1(a[0]), .b1(b[0]),
    .oeab2(oeab[1]), .oeba2_n(oeba_n[1]), .clkab2(clkab[1]), .clkba2(clkba[1]),
    .sab2(sab[1]), .sba2(sba[1]), .a2(a[1]), .b2(b[1]));

// u1 and u2: group 2 is tied off in isolation.
wire [7:0] nc1a, nc1b, nc2a, nc2b;
`XCVR_CHIP #(.TIMING(1)) u1 (
    .oeab1(oeab[2]), .oeba1_n(oeba_n[2]), .clkab1(clkab[2]), .clkba1(clkba[2]),
    .sab1(sab[2]), .sba1(sba[2]), .a1(a[2]), .b1(b[2]),
    .oeab2(1'b0), .oeba2_n(1'b1), .clkab2(1'b0), .clkba2(1'b0),
    .sab2(1'b0), .sba2(1'b0), .a2(nc1a), .b2(nc1b));
`XCVR_CHIP #(.TIMING(2)) u2 (
    .oeab1(oeab[3]), .oeba1_n(oeba_n[3]), .clkab1(clkab[3]), .clkba1(clkba[3]),
    .sab1(sab[3]), .sba1(sba[3]), .a1(a[3]), .b1(b[3]),
    .oeab2(1'b0), .oeba2_n(1'b1), .clkab2(1'b0), .clkba2(1'b0),
    .sab2(1'b0), .sba2(1'b0), .a2(nc2a), .b2(nc2b));

// Set a group's controls: {OEAB, OEBA_n, SAB, SBA}.
task automatic ctl(input int n, input logic eab, input logic eba_n, input logic s_ab,
                   input logic s_ba);
  oeab[n] = eab; oeba_n[n] = eba_n; sab[n] = s_ab; sba[n] = s_ba;
endtask

// A clean rising edge on one or both clocks, 10 ns high, 10 ns low after.
task automatic pulse(input int n, input bit ab, input bit ba);
  if (ab) clkab[n] = 1;
  if (ba) clkba[n] = 1;
  #10;
  clkab[n] = 0;
  clkba[n] = 0;
  #10;
endtask

initial begin
  for (int n = 0; n < 4; n++) begin
    ctl(n, 0, 1, 0, 0);
    clkab[n] = 0; clkba[n] = 0;
    a_tb[n] = 'z; b_tb[n] = 'z;
  end
  #20;

  // ---------------------------------------------------- 1. function table
  // Group 2 sits in "real-time A to B" with 8'h96 on its A port throughout.
  ctl(1, 1, 1, 0, 0);
  a_tb[1] = 8'h96;
  #20;

  // Isolation (OEAB L, OEBA H): neither port driven.
  ctl(0, 0, 1, 0, 0);
  #20;
  check(a[0] === 8'hzz && b[0] === 8'hzz, $sformatf("isolation: a=%h b=%h", a[0], b[0]));

  // Store A and B data, isolated; then each register on the other port.
  a_tb[0] = 8'h5A; b_tb[0] = 8'hC3;
  #20;
  pulse(0, 1, 1);
  a_tb[0] = 8'h11; b_tb[0] = 'z;
  ctl(0, 1, 1, 1, 0);                       // stored A data to B bus
  #20;
  check(b[0] === inv(8'h5A), $sformatf("stored A to B: %h", b[0]));
  a_tb[0] = 'z; b_tb[0] = 8'h22;
  ctl(0, 0, 0, 0, 1);                       // stored B data to A bus
  #20;
  check(a[0] === inv(8'hC3), $sformatf("stored B to A: %h", a[0]));
  a_tb[0] = 'z; b_tb[0] = 'z;
  ctl(0, 1, 0, 1, 1);                       // both stored, both driven
  #20;
  check(b[0] === inv(8'h5A) && a[0] === inv(8'hC3),
        $sformatf("stored A to B and stored B to A: b=%h a=%h", b[0], a[0]));

  // Store A, hold B (OEBA H, CLKAB only): the B register keeps C3.
  ctl(0, 0, 1, 0, 0);
  a_tb[0] = 8'h3C; b_tb[0] = 8'hFF;
  #20;
  pulse(0, 1, 0);
  a_tb[0] = 'z; b_tb[0] = 'z;
  ctl(0, 1, 0, 1, 1);
  #20;
  check(b[0] === inv(8'h3C) && a[0] === inv(8'hC3),
        $sformatf("store A, hold B: b=%h a=%h", b[0], a[0]));

  // Hold A, store B (OEAB L, CLKBA only).
  ctl(0, 0, 1, 0, 0);
  a_tb[0] = 8'h00; b_tb[0] = 8'hA5;
  #20;
  pulse(0, 0, 1);
  a_tb[0] = 'z; b_tb[0] = 'z;
  ctl(0, 1, 0, 1, 1);
  #20;
  check(b[0] === inv(8'h3C) && a[0] === inv(8'hA5),
        $sformatf("hold A, store B: b=%h a=%h", b[0], a[0]));

  // Real-time A to B (OEAB H, OEBA H, SAB L): B follows A.
  ctl(0, 1, 1, 0, 0);
  a_tb[0] = 8'h81;
  #20;
  check(b[0] === inv(8'h81), $sformatf("real-time A to B: %h", b[0]));
  a_tb[0] = 8'h7E;
  #20;
  check(b[0] === inv(8'h7E), $sformatf("real-time A to B follows: %h", b[0]));

  // Store A in both registers: real-time A to B, both clocks together; the B
  // register takes what the chip drives on B.
  pulse(0, 1, 1);
  a_tb[0] = 'z;
  ctl(0, 1, 0, 1, 1);
  #20;
  check(b[0] === inv(8'h7E) && a[0] === inv(inv(8'h7E)),
        $sformatf("store A in both: b=%h a=%h", b[0], a[0]));

  // Real-time B to A (OEAB L, OEBA L, SBA L).
  ctl(0, 0, 0, 0, 0);
  b_tb[0] = 8'h18;
  #20;
  check(a[0] === inv(8'h18), $sformatf("real-time B to A: %h", a[0]));

  // Store B in both registers.
  pulse(0, 1, 1);
  b_tb[0] = 'z;
  ctl(0, 1, 0, 1, 1);
  #20;
  check(b[0] === inv(inv(8'h18)) && a[0] === inv(8'h18),
        $sformatf("store B in both: b=%h a=%h", b[0], a[0]));

  // The registers load whatever the enables: stored A to B while CLKAB loads.
  ctl(0, 1, 1, 1, 0);
  a_tb[0] = 8'hE7;
  #20;
  check(b[0] === inv(inv(8'h18)), $sformatf("stored A to B before the edge: %h", b[0]));
  pulse(0, 1, 0);
  check(b[0] === inv(8'hE7), $sformatf("stored A to B after the edge: %h", b[0]));
  a_tb[0] = 'z;
  ctl(0, 0, 1, 0, 0);

  // Group 2 never moved.
  check(b[1] === inv(8'h96), $sformatf("group 2 real-time A to B throughout: %h", b[1]));
  ctl(1, 0, 1, 0, 0);
  a_tb[1] = 'z;
  check(u0.violations() == 0, $sformatf("u0 violations %0d", u0.violations()));

  // ---------------------------------------------------- 2. delays
  // Real-time A to B on u1 (max delay) and u2 (X window).
  ctl(2, 1, 1, 0, 0);
  ctl(3, 1, 1, 0, 0);
  a_tb[2] = 8'h00; a_tb[3] = 8'h00;
  #40;
  a_tb[2] = 8'hFF; a_tb[3] = 8'hFF;
  #(TMIN / 2.0);
  check(b[2] === inv(8'h00) && b[3] === inv(8'h00),
        $sformatf("TMIN/2: old values %h %h", b[2], b[3]));
  #((TMIN + TMAX) / 2.0 - TMIN / 2.0);
  check(b[2] === inv(8'h00), $sformatf("TIMING 1 mid-window: old value %h", b[2]));
  check(b[3] === 8'hxx, $sformatf("TIMING 2 mid-window: X %h", b[3]));
  #(TMAX - 0.2 - (TMIN + TMAX) / 2.0);
  check(b[2] === inv(8'h00) && b[3] === 8'hxx, $sformatf("TMAX-0.2: %h %h", b[2], b[3]));
  #0.3;
  check(b[2] === inv(8'hFF) && b[3] === inv(8'hFF),
        $sformatf("TMAX+0.1: new values %h %h", b[2], b[3]));

  // Disable through the window too: z only after the maximum.
  ctl(3, 0, 1, 0, 0);
  #((TMIN + TMAX) / 2.0);
  check(b[3] === 8'hxx, $sformatf("TIMING 2 disable mid-window: %h", b[3]));
  #(TMAX);
  check(b[3] === 8'hzz, $sformatf("TIMING 2 disable after TMAX: %h", b[3]));
  a_tb[2] = 'z; a_tb[3] = 'z;
  ctl(2, 0, 1, 0, 0);

  // ---------------------------------------------------- 3. checks
  // Setup: data TSU + 0.5 ns before the edge loads; TSU - 1 ns before loads X.
  ctl(0, 0, 1, 0, 0);
  a_tb[0] = 8'h00;
  #20;
  a_tb[0] = 8'h0F;
  #(TSU + 0.5);
  pulse(0, 1, 0);
  ctl(0, 1, 1, 1, 0);
  #1;
  check(b[0] === inv(8'h0F), $sformatf("setup met: %h", b[0]));
  ctl(0, 0, 1, 0, 0);
  a_tb[0] = 8'h03;                          // bits 3:2 change TSU - 1 before the edge
  #(TSU - 1.0);
  pulse(0, 1, 0);
  ctl(0, 1, 1, 1, 0);
  #1;
  check(b[0] === inv(8'b0000_xx11),
        $sformatf("setup violated on bits 3:2: %b", b[0]));

  // Hold: a change at the very instant of the edge is a race and loads X; so
  // is one within t_h after it.
  ctl(0, 0, 1, 0, 0);
  #20;
  fork
    clkab[0] = 1;
    a_tb[0] = 8'h83;
  join
  #10 clkab[0] = 0;
  #10;
  ctl(0, 1, 1, 1, 0);
  #1;
  check(b[0] === inv(8'bx000_0011), $sformatf("same-instant change loads X: %b", b[0]));
  ctl(0, 0, 1, 0, 0);
  #20;
  clkab[0] = 1;
  if (TH > 0.0) begin
    #(TH / 2.0) a_tb[0] = 8'h03;           // bit 7 falls t_h/2 after the edge
    #(10.0 - TH / 2.0) clkab[0] = 0;
    #10;
    ctl(0, 1, 1, 1, 0);
    #1;
    check(b[0] === inv(8'bx000_0011), $sformatf("change within t_h loads X: %b", b[0]));
  end else begin
    #10 clkab[0] = 0;
    #10;
  end
  ctl(0, 0, 1, 0, 0);
  a_tb[0] = 'z;
  check(u0.violations() == 0, "setup and hold are not violations");

  // A clock pulse 1 ns short of t_w, and the bus-hold loop: two violations.
  #20;
  clkba[0] = 1;
  #(TW - 1.0) clkba[0] = 0;
  #20;
  ctl(0, 1, 0, 0, 0);
  #5;
  ctl(0, 0, 1, 0, 0);
  #5;
  check(u0.violations() == 2, $sformatf("short pulse and loop: %0d violations, want 2",
                                        u0.violations()));
  check(u1.violations() == 0 && u2.violations() == 0, "u1, u2: no violations");

  if (errors == 0) $display("PASS %s: %0d checks", NAME, checks);
  else             $display("FAIL %s: %0d of %0d checks failed", NAME, errors, checks);
  $finish;
end
