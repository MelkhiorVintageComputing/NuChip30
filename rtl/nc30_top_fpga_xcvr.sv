// SPDX-License-Identifier: CERN-OHL-S-2.0
// Copyright 2026 Romain Dolbeau
// Source location: https://github.com/MelkhiorVintageComputing/NuChip30

// NuChip30 - MC68030 to NuBus host bridge
//
// FPGA top level of the external-transceiver variant (nc30_core with EXT_XCVR = 1,
// doc/design.md "External transceivers", doc/pinout.md), with portable clocking:
// the NuBus clock from the backplane, or (USE_CLKGEN) divided from clk40 by
// nc30_clkgen. The core, the pads and the transceiver controls are nc30_xcvr_io,
// which says what the board carries and what the FPGA keeps.

module nc30_top_fpga_xcvr #(
    parameter bit USE_CLKGEN     = 1'b0,
    parameter int TIMEOUT_CYCLES = 256
) (
    input  logic        rst_n,
    input  logic        clk40,

    // MC68030
    input  logic        clk_cpu,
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
    inout  wire         nub_clk,
    inout  wire         nub_reset_n,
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

  // ------------------------------------------------------------- clock source
  logic gen_clk, gen_reset_n;
  logic core_nub_clk;

  generate
  if (USE_CLKGEN) begin : g_clkgen
    nc30_clkgen u_clkgen (
        .clk40(clk40), .rst_n(rst_n), .reset_req_n(cpu_reset_n),
        .nub_clk_o(gen_clk), .nub_reset_n_o(gen_reset_n));
    assign nub_clk      = gen_clk;
    assign nub_reset_n  = gen_reset_n ? 1'bz : 1'b0;
    assign core_nub_clk = gen_clk;
  end else begin : g_noclkgen
    assign gen_clk      = 1'b1;
    assign gen_reset_n  = 1'b1;
    assign core_nub_clk = nub_clk;
  end
  endgenerate

  // ------------------------------------------------------------- core and pads
  nc30_xcvr_io #(.TIMEOUT_CYCLES(TIMEOUT_CYCLES)) u_io (
      .rst_n(rst_n), .clk_cpu(clk_cpu), .nub_clk(core_nub_clk), .nub_reset_n_i(nub_reset_n),
      .a_hi(a_hi), .a_lo(a_lo), .fc(fc), .siz(siz), .rw(rw), .as_n(as_n), .ds_n(ds_n),
      .rmc_n(rmc_n), .dsack_n(dsack_n), .ciin_n(ciin_n), .sterm_n(sterm_n), .berr_n(berr_n),
      .halt_n(halt_n), .br_n(br_n), .bg_n(bg_n), .bgack_n(bgack_n),
      .nub_id_n(nub_id_n), .nub_ad_hi_n(nub_ad_hi_n), .nub_ad23_n(nub_ad23_n),
      .nub_ad_lo_n(nub_ad_lo_n), .nub_tm_n(nub_tm_n), .nub_start_n(nub_start_n),
      .nub_ack_n(nub_ack_n), .nub_rqst_n(nub_rqst_n), .nub_arb_n(nub_arb_n),
      .x_oeab_a(x_oeab_a), .x_oeba_a_n(x_oeba_a_n), .x_clkab_a(x_clkab_a), .x_clkba_a(x_clkba_a),
      .x_sab_a(x_sab_a), .x_sba_a(x_sba_a), .x_oeab_d(x_oeab_d), .x_oeba_d_n(x_oeba_d_n),
      .x_clkab_d(x_clkab_d), .x_clkba_d(x_clkba_d), .x_sab_d(x_sab_d), .x_sba_d(x_sba_d));

  logic unused_ok;
  assign unused_ok = &{1'b1, clk40, gen_clk, gen_reset_n, cpu_reset_n};

endmodule
