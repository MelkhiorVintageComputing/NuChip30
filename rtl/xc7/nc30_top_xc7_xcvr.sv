// SPDX-License-Identifier: CERN-OHL-S-2.0
// Copyright 2026 Romain Dolbeau
// Source location: https://github.com/MelkhiorVintageComputing/NuChip30

// NuChip30 - MC68030 to NuBus host bridge
//
// Xilinx 7-series top of the external-transceiver variant, with MMCM clocking.
// Vendor-specific: it instantiates MMCME2_BASE, BUFG and ODDR, so it is not in the
// portable source list (iverilog, Verilator and yosys do not know them); Vivado
// builds it, and the testbenches simulate it with Xilinx's own models (make sim
// XC7=1). The core, pads and transceiver controls are nc30_xcvr_io.
//
// clk_cpu, the 68030's CLK, goes through MMCM 1 with zero-delay feedback
// (CLKFBOUT -> BUFG -> CLKFBIN), so the core's clk_cpu domain is aligned with the
// pin instead of lagging it by the input buffer and the global clock buffer
// (about 5 ns on a Spartan-7 -1). That is what x_clkab_d needs: for a card read
// from a synchronous (STERM) port it must reach the transceivers within 68030 EC
// #30 less the 74ACT16651's hold, 5 ns at 50 MHz (doc/design.md "Board timing").
// The VCO runs at 1 GHz: the multiplier is the CPU clock period in ns
// (CPU_PERIOD_NS, 15.6 to 64 ns: every 68030 grade), the output divider the same.
//
// The NuBus clock (IEEE 3.2.1.1: 100 ns, 75 ns high, 25 ns low) comes from an
// oscillator through MMCM 2: VCO = 800 MHz, divided by 80 with a 0.75 duty cycle
// (high 60 VCO periods, low 20; an MMCM output counts each phase in 6 bits, at
// most 64, so 1 GHz / 100 cannot make 75/25). The multiplier is 800 MHz over the
// oscillator frequency, OSC_PERIOD_NS * 0.8: 20 for 40 MHz. The core runs from it;
// an ODDR (D1 = 1, D2 = 0) puts the same waveform on the /CLK pin.
//
// Reset: the core and /RESET are held while rst_n is asserted or either MMCM is
// not locked; /RESET then follows nc30_nubreset (power-on stretch, 68030 RESET).

module nc30_top_xc7_xcvr #(
    parameter real CPU_PERIOD_NS  = 40.0,       // 68030 CLK: 25 MHz, the IIci's
    parameter real OSC_PERIOD_NS  = 25.0,       // oscillator: 40 MHz
    parameter int  TIMEOUT_CYCLES = 256,
    parameter int  POR_CYCLES     = 2_000_000,  // /RESET at power-up: 200 ms
    parameter int  MIN_CYCLES     = 10_000      // /RESET on request: 1 ms
) (
    input  logic        rst_n,
    input  logic        clk_osc,       // NuBus clock source, on an MRCC/SRCC P pin

    // MC68030
    input  logic        clk_cpu,       // on an MRCC/SRCC P pin
    inout  wire  [7:0]  a_hi,          // A31-24
    inout  wire  [1:0]  a_lo,          // A1-0
    inout  wire  [2:0]  fc,
    inout  wire  [1:0]  siz,
    inout  wire         rw,
    inout  wire         as_n,
    inout  wire         ds_n,
    input  logic        rmc_n,
    inout  wire  [1:0]  dsack_n,
    inout  wire         ciin_n,
    input  logic        sterm_n,
    inout  wire         berr_n,
    inout  wire         halt_n,
    inout  wire         br_n,
    input  logic        bg_n,
    inout  wire         bgack_n,
    input  logic        cpu_reset_n,   // 68030 RESET, a NuBus reset request

    // NuBus
    output logic        nub_clk,       // /CLK, this bridge is the clock source
    inout  wire         nub_reset_n,   // /RESET, open collector
    input  logic [3:0]  nub_id_n,
    inout  wire  [7:0]  nub_ad_hi_n,   // /AD31-24
    input  logic        nub_ad23_n,    // /AD23
    inout  wire  [1:0]  nub_ad_lo_n,   // /AD1-0
    inout  wire  [1:0]  nub_tm_n,
    inout  wire         nub_start_n,
    inout  wire         nub_ack_n,
    inout  wire         nub_rqst_n,
    inout  wire  [3:0]  nub_arb_n,

    // 74ACT16651 controls: address pair (a), data pair (d)
    output logic        x_oeab_a,
    output logic        x_oeba_a_n,
    output logic        x_clkab_a,
    output logic        x_clkba_a,
    output logic        x_sab_a,
    output logic        x_sba_a,
    output logic        x_oeab_d,
    output logic        x_oeba_d_n,
    output logic        x_clkab_d,
    output logic        x_clkba_d,
    output logic        x_sab_d,
    output logic        x_sba_d
);

  localparam real CPU_MULT = CPU_PERIOD_NS;          // VCO 1 GHz
  localparam real NUB_MULT = OSC_PERIOD_NS * 0.8;    // VCO 800 MHz

  // ------------------------------------------------------------- MMCM 1: clk_cpu
  logic cpu_fb, cpu_fb_g, cpu_out, cpu_clk_g, cpu_locked;

  MMCME2_BASE #(
      .CLKIN1_PERIOD(CPU_PERIOD_NS),
      .CLKFBOUT_MULT_F(CPU_MULT),
      .CLKOUT0_DIVIDE_F(CPU_MULT),
      .DIVCLK_DIVIDE(1)
  ) u_mmcm_cpu (
      .CLKIN1(clk_cpu), .CLKFBIN(cpu_fb_g), .CLKFBOUT(cpu_fb), .CLKFBOUTB(),
      .CLKOUT0(cpu_out), .CLKOUT0B(), .CLKOUT1(), .CLKOUT1B(), .CLKOUT2(), .CLKOUT2B(),
      .CLKOUT3(), .CLKOUT3B(), .CLKOUT4(), .CLKOUT5(), .CLKOUT6(),
      .LOCKED(cpu_locked), .PWRDWN(1'b0), .RST(~rst_n));

  BUFG u_bufg_cpu_fb (.I(cpu_fb),  .O(cpu_fb_g));
  BUFG u_bufg_cpu    (.I(cpu_out), .O(cpu_clk_g));

  // ------------------------------------------------------------- MMCM 2: NuBus
  logic nub_fb, nub_out, nub_clk_g, nub_locked;

  MMCME2_BASE #(
      .CLKIN1_PERIOD(OSC_PERIOD_NS),
      .CLKFBOUT_MULT_F(NUB_MULT),
      .CLKOUT0_DIVIDE_F(80.0),
      .CLKOUT0_DUTY_CYCLE(0.75),
      .DIVCLK_DIVIDE(1)
  ) u_mmcm_nub (
      .CLKIN1(clk_osc), .CLKFBIN(nub_fb), .CLKFBOUT(nub_fb), .CLKFBOUTB(),
      .CLKOUT0(nub_out), .CLKOUT0B(), .CLKOUT1(), .CLKOUT1B(), .CLKOUT2(), .CLKOUT2B(),
      .CLKOUT3(), .CLKOUT3B(), .CLKOUT4(), .CLKOUT5(), .CLKOUT6(),
      .LOCKED(nub_locked), .PWRDWN(1'b0), .RST(~rst_n));

  BUFG u_bufg_nub (.I(nub_out), .O(nub_clk_g));

  // /CLK on the backplane: the same waveform through the output register.
  ODDR #(.DDR_CLK_EDGE("SAME_EDGE"), .INIT(1'b1), .SRTYPE("ASYNC")) u_oddr_nub (
      .Q(nub_clk), .C(nub_clk_g), .CE(1'b1), .D1(1'b1), .D2(1'b0), .R(1'b0), .S(1'b0));

  // ------------------------------------------------------------- resets
  logic locked_n;
  assign locked_n = rst_n & cpu_locked & nub_locked;

  logic nub_reset_o;
  nc30_nubreset #(.POR_CYCLES(POR_CYCLES), .MIN_CYCLES(MIN_CYCLES)) u_nubreset (
      .clk(nub_clk_g), .rst_n(locked_n), .reset_req_n(cpu_reset_n),
      .nub_reset_n_o(nub_reset_o));
  assign nub_reset_n = nub_reset_o ? 1'bz : 1'b0;

  // ------------------------------------------------------------- core and pads
  nc30_xcvr_io #(.TIMEOUT_CYCLES(TIMEOUT_CYCLES)) u_io (
      .rst_n(locked_n), .clk_cpu(cpu_clk_g), .nub_clk(nub_clk_g), .nub_reset_n_i(nub_reset_n),
      .a_hi(a_hi), .a_lo(a_lo), .fc(fc), .siz(siz), .rw(rw), .as_n(as_n), .ds_n(ds_n),
      .rmc_n(rmc_n), .dsack_n(dsack_n), .ciin_n(ciin_n), .sterm_n(sterm_n), .berr_n(berr_n),
      .halt_n(halt_n), .br_n(br_n), .bg_n(bg_n), .bgack_n(bgack_n),
      .nub_id_n(nub_id_n), .nub_ad_hi_n(nub_ad_hi_n), .nub_ad23_n(nub_ad23_n),
      .nub_ad_lo_n(nub_ad_lo_n), .nub_tm_n(nub_tm_n), .nub_start_n(nub_start_n),
      .nub_ack_n(nub_ack_n), .nub_rqst_n(nub_rqst_n), .nub_arb_n(nub_arb_n),
      .x_oeab_a(x_oeab_a), .x_oeba_a_n(x_oeba_a_n), .x_clkab_a(x_clkab_a), .x_clkba_a(x_clkba_a),
      .x_sab_a(x_sab_a), .x_sba_a(x_sba_a), .x_oeab_d(x_oeab_d), .x_oeba_d_n(x_oeba_d_n),
      .x_clkab_d(x_clkab_d), .x_clkba_d(x_clkba_d), .x_sab_d(x_sab_d), .x_sba_d(x_sba_d));

endmodule
