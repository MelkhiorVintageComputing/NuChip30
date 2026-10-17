// SPDX-License-Identifier: CERN-OHL-S-2.0
// Copyright 2026 Romain Dolbeau
// Source location: https://github.com/MelkhiorVintageComputing/NuChip30

// NuChip30 - MC68030 to NuBus host bridge
//
// FPGA top level of the external-transceiver variant (nc30_core with EXT_XCVR = 1,
// doc/design.md "External transceivers", doc/pinout.md). Four inverting
// 74ACT16651s on the board join
//   A23-2  <-> /AD23-2   (address pair, straight)
//   D31-0  <-> /AD31-0   (data pair, byte-swapped: D31-24 <-> /AD7-0, ...)
// and this FPGA keeps only the address bits it must compute or decode itself:
//   A31-24 and A1-0     (the ROM alias rewrite $F08x -> $4x, the size; decode)
//   /AD31-24 and /AD1-0 (the start cycle's slot and size; decode)
//   /AD23, input        (the ROM window decode)
// D31-0 does not reach the FPGA at all. The x_* outputs are the transceivers'
// controls, one set per pair; the board pulls OEBA up and OEAB down so that the
// transceivers are off until the FPGA is configured, as TI advises for the same
// pins of the '16652 (SCBS215B p2).
//
// Pads as in nc30_top_fpga: three-state pad = oe ? o : 'z, open collector
// pad = o_n ? 'z : 0. The core inputs for the bits that are not pins are tied:
// the 68030 address bits to 0 (both sides of the core's same-cycle compare then
// agree on them), the NuBus ones to 1, unasserted.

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

  // ------------------------------------------------------------- the core
  logic [31:0] a_o, d_o, nub_ad_n_o;
  logic [2:0]  fc_o;
  logic [1:0]  siz_o, dsack_n_o, nub_tm_n_o;
  logic        rw_o, as_n_o, ds_n_o, mst_oe, d_oe, ciin_n_o, dsack_oe;
  logic        berr_n_o, halt_n_o, br_n_o, bgack_n_o;
  logic        nub_ad_oe, nub_tm_oe, nub_start_n_o, nub_start_oe, nub_ack_n_o, nub_ack_oe;
  logic        nub_rqst_n_o;
  logic [3:0]  nub_arb_n_o;

  logic [31:0] a_i, nub_ad_n_i;
  assign a_i        = {a_hi, 22'h0, a_lo};
  assign nub_ad_n_i = {nub_ad_hi_n, nub_ad23_n, {21{1'b1}}, nub_ad_lo_n};

  nc30_core #(.TIMEOUT_CYCLES(TIMEOUT_CYCLES), .IO_WINDOW(1'b0), .EXT_XCVR(1'b1)) u_core (
      .rst_n(rst_n),
      .clk_cpu(clk_cpu),
      .a_i(a_i), .a_o(a_o), .fc_i(fc), .fc_o(fc_o), .siz_i(siz), .siz_o(siz_o),
      .rw_i(rw), .rw_o(rw_o), .as_n_i(as_n), .as_n_o(as_n_o), .ds_n_i(ds_n), .ds_n_o(ds_n_o),
      .mst_oe(mst_oe), .d_i(32'h0), .d_o(d_o), .d_oe(d_oe), .rmc_n_i(rmc_n),
      .dsack_n_i(dsack_n), .dsack_n_o(dsack_n_o), .ciin_n_o(ciin_n_o), .dsack_oe(dsack_oe),
      .sterm_n_i(sterm_n), .berr_n_i(berr_n), .berr_n_o(berr_n_o),
      .halt_n_i(halt_n), .halt_n_o(halt_n_o), .br_n_o(br_n_o), .bg_n_i(bg_n),
      .bgack_n_i(bgack_n), .bgack_n_o(bgack_n_o),
      .nub_clk(core_nub_clk), .nub_reset_n_i(nub_reset_n), .nub_id_n_i(nub_id_n),
      .nub_ad_n_i(nub_ad_n_i), .nub_ad_n_o(nub_ad_n_o), .nub_ad_oe(nub_ad_oe),
      .nub_tm_n_i(nub_tm_n), .nub_tm_n_o(nub_tm_n_o), .nub_tm_oe(nub_tm_oe),
      .nub_start_n_i(nub_start_n), .nub_start_n_o(nub_start_n_o), .nub_start_oe(nub_start_oe),
      .nub_ack_n_i(nub_ack_n), .nub_ack_n_o(nub_ack_n_o), .nub_ack_oe(nub_ack_oe),
      .nub_rqst_n_i(nub_rqst_n), .nub_rqst_n_o(nub_rqst_n_o),
      .nub_arb_n_i(nub_arb_n), .nub_arb_n_o(nub_arb_n_o),
      .x_oeab_a(x_oeab_a), .x_oeab_d(x_oeab_d), .x_clkba_a(x_clkba_a), .x_clkba_d(x_clkba_d),
      .x_sab_a(x_sab_a), .x_sab_d(x_sab_d), .x_oeba_a_n(x_oeba_a_n), .x_oeba_d_n(x_oeba_d_n),
      .x_clkab_a(x_clkab_a), .x_clkab_d(x_clkab_d), .x_sba_a(x_sba_a), .x_sba_d(x_sba_d));

  // ------------------------------------------------------------- pads
  assign a_hi    = mst_oe   ? a_o[31:24] : 'z;
  assign a_lo    = mst_oe   ? a_o[1:0]   : 'z;
  assign fc      = mst_oe   ? fc_o       : 'z;
  assign siz     = mst_oe   ? siz_o      : 'z;
  assign rw      = mst_oe   ? rw_o       : 1'bz;
  assign as_n    = mst_oe   ? as_n_o     : 1'bz;
  assign ds_n    = mst_oe   ? ds_n_o     : 1'bz;
  assign dsack_n = dsack_oe ? dsack_n_o  : 'z;
  assign ciin_n  = dsack_oe ? ciin_n_o   : 1'bz;
  assign berr_n  = berr_n_o  ? 1'bz : 1'b0;
  assign halt_n  = halt_n_o  ? 1'bz : 1'b0;
  assign br_n    = br_n_o    ? 1'bz : 1'b0;
  assign bgack_n = bgack_n_o ? 1'bz : 1'b0;

  assign nub_ad_hi_n = nub_ad_oe    ? nub_ad_n_o[31:24] : 'z;
  assign nub_ad_lo_n = nub_ad_oe    ? nub_ad_n_o[1:0]   : 'z;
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

  // The core's outputs for the bits that are not pins.
  logic unused_ok;
  assign unused_ok = &{1'b1, clk40, gen_clk, gen_reset_n, cpu_reset_n, a_o[23:2], d_o, d_oe,
                       nub_ad_n_o[23:2]};

endmodule
