// SPDX-License-Identifier: CERN-OHL-S-2.0
// Copyright 2026 Romain Dolbeau
// Source location: https://github.com/MelkhiorVintageComputing/NuChip30

// NuChip30 - MC68030 to NuBus host bridge
//
// FPGA top level: nc30_core's split pins made into real pads.
//   three-state:     pad = oe ? o : 'z, and the pad is the _i;
//   open collector:  pad = o_n ? 'z : 0.
// Both forms are inferred as I/O buffers by Vivado and Quartus.
//
// NuBus is 5 V TTL and the FPGA is not; a board puts transceivers in between, as
// NuBusFPGA does (74LVTH245 on AD, 74LVTH125 for the control lines, switches for
// the inputs). nub_ad_dir and cpu_d_dir are the direction controls for the two
// 32-bit buses (1 = the FPGA drives), taken straight from the output enables.
//
// USE_CLKGEN = 1 makes this the NuBus clock and reset source as well
// (nc30_clkgen, from a 40 MHz clk40): nub_clk and nub_reset_n are then driven, and
// the core runs from the generated clock. With USE_CLKGEN = 0 they are inputs and
// clk40 is unused.

module nc30_top_fpga #(
    parameter bit USE_CLKGEN     = 1'b0,
    parameter int TIMEOUT_CYCLES = 256,
    parameter bit IO_WINDOW      = 1'b0
) (
    input  logic        rst_n,
    input  logic        clk40,

    // MC68030
    input  logic        clk_cpu,
    inout  wire  [31:0] a,
    inout  wire  [2:0]  fc,
    inout  wire  [1:0]  siz,
    inout  wire         rw,
    inout  wire         as_n,
    inout  wire         ds_n,
    inout  wire  [31:0] d,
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
    output logic        cpu_d_dir,

    // NuBus
    inout  wire         nub_clk,
    inout  wire         nub_reset_n,
    input  logic [3:0]  nub_id_n,
    inout  wire  [31:0] nub_ad_n,
    inout  wire  [1:0]  nub_tm_n,
    inout  wire         nub_start_n,
    inout  wire         nub_ack_n,
    inout  wire         nub_rqst_n,
    inout  wire  [3:0]  nub_arb_n,
    output logic        nub_ad_dir
);

  // ------------------------------------------------------------- clock source
  logic gen_clk, gen_reset_n;
  logic core_nub_clk;

  // Explicit generate/endgenerate: Quartus refuses a bare generate if or for at
  // module level (coding standard).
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

  // ------------------------------------------------------------- the core
  logic [31:0] a_o, d_o, nub_ad_n_o;
  logic [2:0]  fc_o;
  logic [1:0]  siz_o, dsack_n_o, nub_tm_n_o;
  logic        rw_o, as_n_o, ds_n_o, mst_oe, d_oe, ciin_n_o, dsack_oe;
  logic        berr_n_o, halt_n_o, br_n_o, bgack_n_o;
  logic        nub_ad_oe, nub_tm_oe, nub_start_n_o, nub_start_oe, nub_ack_n_o, nub_ack_oe;
  logic        nub_rqst_n_o;
  logic [3:0]  nub_arb_n_o;
  logic [11:0] x_nc;

  nc30_core #(.TIMEOUT_CYCLES(TIMEOUT_CYCLES), .IO_WINDOW(IO_WINDOW)) u_core (
      .rst_n(rst_n),
      .clk_cpu(clk_cpu),
      .a_i(a), .a_o(a_o), .fc_i(fc), .fc_o(fc_o), .siz_i(siz), .siz_o(siz_o),
      .rw_i(rw), .rw_o(rw_o), .as_n_i(as_n), .as_n_o(as_n_o), .ds_n_i(ds_n), .ds_n_o(ds_n_o),
      .mst_oe(mst_oe), .d_i(d), .d_o(d_o), .d_oe(d_oe), .rmc_n_i(rmc_n),
      .dsack_n_i(dsack_n), .dsack_n_o(dsack_n_o), .ciin_n_o(ciin_n_o), .dsack_oe(dsack_oe),
      .sterm_n_i(sterm_n), .berr_n_i(berr_n), .berr_n_o(berr_n_o),
      .halt_n_i(halt_n), .halt_n_o(halt_n_o), .br_n_o(br_n_o), .bg_n_i(bg_n),
      .bgack_n_i(bgack_n), .bgack_n_o(bgack_n_o),
      .nub_clk(core_nub_clk), .nub_reset_n_i(nub_reset_n), .nub_id_n_i(nub_id_n),
      .nub_ad_n_i(nub_ad_n), .nub_ad_n_o(nub_ad_n_o), .nub_ad_oe(nub_ad_oe),
      .nub_tm_n_i(nub_tm_n), .nub_tm_n_o(nub_tm_n_o), .nub_tm_oe(nub_tm_oe),
      .nub_start_n_i(nub_start_n), .nub_start_n_o(nub_start_n_o), .nub_start_oe(nub_start_oe),
      .nub_ack_n_i(nub_ack_n), .nub_ack_n_o(nub_ack_n_o), .nub_ack_oe(nub_ack_oe),
      .nub_rqst_n_i(nub_rqst_n), .nub_rqst_n_o(nub_rqst_n_o),
      .nub_arb_n_i(nub_arb_n), .nub_arb_n_o(nub_arb_n_o),
      // the external-transceiver outputs, unused here (nc30_top_fpga_xcvr)
      .x_oeab_a(x_nc[0]), .x_oeab_d(x_nc[1]), .x_clkba_a(x_nc[2]), .x_clkba_d(x_nc[3]),
      .x_sab_a(x_nc[4]), .x_sab_d(x_nc[5]), .x_oeba_a_n(x_nc[6]), .x_oeba_d_n(x_nc[7]),
      .x_clkab_a(x_nc[8]), .x_clkab_d(x_nc[9]), .x_sba_a(x_nc[10]), .x_sba_d(x_nc[11]));

  // ------------------------------------------------------------- pads
  assign a       = mst_oe   ? a_o       : 'z;
  assign fc      = mst_oe   ? fc_o      : 'z;
  assign siz     = mst_oe   ? siz_o     : 'z;
  assign rw      = mst_oe   ? rw_o      : 1'bz;
  assign as_n    = mst_oe   ? as_n_o    : 1'bz;
  assign ds_n    = mst_oe   ? ds_n_o    : 1'bz;
  assign d       = d_oe     ? d_o       : 'z;
  assign dsack_n = dsack_oe ? dsack_n_o : 'z;
  assign ciin_n  = dsack_oe ? ciin_n_o  : 1'bz;
  assign berr_n  = berr_n_o  ? 1'bz : 1'b0;
  assign halt_n  = halt_n_o  ? 1'bz : 1'b0;
  assign br_n    = br_n_o    ? 1'bz : 1'b0;
  assign bgack_n = bgack_n_o ? 1'bz : 1'b0;

  assign nub_ad_n    = nub_ad_oe    ? nub_ad_n_o    : 'z;
  assign nub_tm_n    = nub_tm_oe    ? nub_tm_n_o    : 'z;
  assign nub_start_n = nub_start_oe ? nub_start_n_o : 1'bz;
  assign nub_ack_n   = nub_ack_oe   ? nub_ack_n_o   : 1'bz;
  assign nub_rqst_n  = nub_rqst_n_o ? 1'bz : 1'b0;
  genvar k;
  generate
  for (k = 0; k < 4; k++) begin : g_arb
    assign nub_arb_n[k] = nub_arb_n_o[k] ? 1'bz : 1'b0;
  end
  endgenerate

  assign cpu_d_dir  = d_oe;
  assign nub_ad_dir = nub_ad_oe;

  logic unused_ok;
  assign unused_ok = &{1'b1, clk40, gen_clk, gen_reset_n, cpu_reset_n, x_nc};

endmodule
