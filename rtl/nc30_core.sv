// SPDX-License-Identifier: CERN-OHL-S-2.0
// Copyright 2026 Romain Dolbeau
// Source location: https://github.com/MelkhiorVintageComputing/NuChip30

// NuChip30 - MC68030 to NuBus host bridge
//
// The bridge core. Split pins throughout (doc/pinout.md):
//   three-state pins  x_i / x_o plus an _oe, active high = the core drives;
//   open-collector    x_n_i / x_n_o, where x_n_o == 0 pulls the line low and
//                     x_n_o == 1 releases it -- the wrapper makes it 'z.
//
// Two clock domains: clk_cpu (the MC68030 CLK) and nub_clk (the NuBus /CLK pin,
// rising edge = driving edge, falling edge = sampling edge).
//
// Both directions: CPU -> NuBus (nc30_cpu_slave, nc30_nubus_master) and
// NuBus -> host (nc30_nubus_slave, nc30_cpu_master).
//
// EXT_XCVR = 1: the external-transceiver variant (doc/design.md "External
// transceivers"). Four inverting 74ACT16651s join A23-2 to AD23-2 and D31-0 to
// AD31-0; the x_* outputs control them, and only A31-24, A1-0, AD31-24, AD23 (in)
// and AD1-0 of the address and data pins are used. Cards then reach 32-bit host
// ports only, and the I/O window is off. With EXT_XCVR = 0 the x_* outputs are
// unused.

module nc30_core #(
    parameter int TIMEOUT_CYCLES = 256,
    parameter int SLAVE_LIMIT    = 200,
    parameter bit IO_WINDOW      = 1'b0,
    parameter bit EXT_XCVR       = 1'b0
) (
    input  logic        rst_n,

    // ---------------------------------------------------------------- MC68030
    input  logic        clk_cpu,
    input  logic [31:0] a_i,
    output logic [31:0] a_o,
    input  logic [2:0]  fc_i,
    output logic [2:0]  fc_o,
    input  logic [1:0]  siz_i,
    output logic [1:0]  siz_o,
    input  logic        rw_i,
    output logic        rw_o,
    input  logic        as_n_i,
    output logic        as_n_o,
    input  logic        ds_n_i,
    output logic        ds_n_o,
    output logic        mst_oe,        // A, FC, SIZ, R/W, AS, DS
    input  logic [31:0] d_i,
    output logic [31:0] d_o,
    output logic        d_oe,
    input  logic        rmc_n_i,
    input  logic [1:0]  dsack_n_i,
    output logic [1:0]  dsack_n_o,
    output logic        ciin_n_o,
    output logic        dsack_oe,      // DSACK1/0 and CIIN
    input  logic        sterm_n_i,
    input  logic        berr_n_i,
    output logic        berr_n_o,      // open collector
    input  logic        halt_n_i,
    output logic        halt_n_o,      // open collector
    output logic        br_n_o,        // open collector
    input  logic        bg_n_i,
    input  logic        bgack_n_i,
    output logic        bgack_n_o,     // open collector

    // ------------------------------------------------------------------ NuBus
    input  logic        nub_clk,
    input  logic        nub_reset_n_i,
    input  logic [3:0]  nub_id_n_i,
    input  logic [31:0] nub_ad_n_i,
    output logic [31:0] nub_ad_n_o,
    output logic        nub_ad_oe,
    input  logic [1:0]  nub_tm_n_i,
    output logic [1:0]  nub_tm_n_o,
    output logic        nub_tm_oe,
    input  logic        nub_start_n_i,
    output logic        nub_start_n_o,
    output logic        nub_start_oe,
    input  logic        nub_ack_n_i,
    output logic        nub_ack_n_o,
    output logic        nub_ack_oe,
    input  logic        nub_rqst_n_i,
    output logic        nub_rqst_n_o,  // open collector
    input  logic [3:0]  nub_arb_n_i,
    output logic [3:0]  nub_arb_n_o,   // open collector

    // ------------------------------------------------- external transceivers
    // a = address pair (A23-2 <-> AD23-2), d = data pair (D31-0 <-> AD31-0).
    // B side (NuBus), nub_clk domain:
    output logic        x_oeab_a,
    output logic        x_oeab_d,
    output logic        x_clkba_a,
    output logic        x_clkba_d,
    output logic        x_sab_a,
    output logic        x_sab_d,
    // A side (68030), clk_cpu domain:
    output logic        x_oeba_a_n,
    output logic        x_oeba_d_n,
    output logic        x_clkab_a,
    output logic        x_clkab_d,
    output logic        x_sba_a,
    output logic        x_sba_d
);

  logic rst_cpu_n;
  logic rst_nub_n;

  nc30_rst_sync u_rst_cpu (.clk(clk_cpu), .rst_n(rst_n), .rst_n_sync(rst_cpu_n));
  // NuBus /RESET resets the NuBus side as well (asynchronous assert, released in
  // step with nub_clk).
  logic rst_nub_in_n;
  assign rst_nub_in_n = rst_n & nub_reset_n_i;
  nc30_rst_sync u_rst_nub (.clk(nub_clk), .rst_n(rst_nub_in_n), .rst_n_sync(rst_nub_n));

  // ------------------------------------------------------------- CPU side
  // 68030 accesses to NuBus space: nc30_cpu_slave, then nc30_hs into the NuBus
  // domain. The request bundle is held by the CPU side from req to done, the
  // response by the NuBus side from mdone to the next request.
  logic        creq, creq_unlock, creq_lock;
  logic [31:0] creq_addr, creq_wdata;
  logic [1:0]  creq_tm;
  logic        cdone;

  logic        mreq;
  logic        mdone;
  logic [1:0]  mrsp_status;
  logic [31:0] mrsp_rdata;

  logic [31:0] s_d_o;
  logic        s_d_oe;
  logic        s_berr_n;
  logic        cpu_wait, cpu_retry_ok, retry_req, bus_owned;
  logic        s_halt_n;
  logic        cpu_attached, rdel;

  nc30_cpu_slave #(.EXT_XCVR(EXT_XCVR)) u_cpu_slave (
      .clk(clk_cpu), .rst_n(rst_cpu_n),
      .a_i(a_i), .fc_i(fc_i), .siz_i(siz_i), .rw_i(rw_i), .as_n_i(as_n_i), .ds_n_i(ds_n_i),
      .rmc_n_i(rmc_n_i), .d_i(d_i), .d_o(s_d_o), .d_oe(s_d_oe),
      .dsack_n_o(dsack_n_o), .ciin_n_o(ciin_n_o), .dsack_oe(dsack_oe), .berr_n_o(s_berr_n),
      .waiting(cpu_wait), .retry_ok(cpu_retry_ok), .retry_req(retry_req),
      .halt_release(bus_owned), .halt_n_o(s_halt_n), .req(creq), .req_unlock(creq_unlock), .req_lock(creq_lock), .req_addr(creq_addr),
      .req_tm(creq_tm), .req_wdata(creq_wdata),
      .done(cdone), .rsp_status(mrsp_status), .rsp_rdata(mrsp_rdata),
      .attached(cpu_attached), .rdel(rdel), .x_clkab_a(x_clkab_a));

  nc30_hs u_hs_m (
      .clk_a(clk_cpu), .rst_a_n(rst_cpu_n), .a_req(creq), .a_done(cdone),
      .clk_b(nub_clk), .rst_b_n(rst_nub_n), .b_req(mreq), .b_done(mdone));

  // NuBus cards reaching host memory: nc30_nubus_slave in the NuBus domain asks,
  // through a second nc30_hs, nc30_cpu_master to do the access on the 68030 bus.
  logic        sreq_n, sreq_release, sreq_lock, sreq_rw;
  logic [31:0] sreq_addr, sreq_wdata;
  logic [2:0]  sreq_size;
  logic        sdone_n;
  logic        sreq_c, sdone_c;
  logic [1:0]  srsp_status;
  logic [31:0] srsp_rdata;

  logic [31:0] m_d_o;
  logic        m_d_oe;

  nc30_cpu_master #(.EXT_XCVR(EXT_XCVR)) u_cpu_master (
      .clk(clk_cpu), .rst_n(rst_cpu_n),
      .a_o(a_o), .fc_o(fc_o), .siz_o(siz_o), .rw_o(rw_o), .as_n_o(as_n_o), .ds_n_o(ds_n_o),
      .mst_oe(mst_oe), .as_n_i(as_n_i), .d_i(d_i), .d_o(m_d_o), .d_oe(m_d_oe),
      .dsack_n_i(dsack_n_i), .sterm_n_i(sterm_n_i), .berr_n_i(berr_n_i), .halt_n_i(halt_n_i),
      .br_n_o(br_n_o), .bg_n_i(bg_n_i), .bgack_n_i(bgack_n_i), .bgack_n_o(bgack_n_o),
      .cpu_wait(cpu_wait), .cpu_retry_ok(cpu_retry_ok), .retry_req(retry_req),
      .bus_owned(bus_owned),
      .req(sreq_c), .req_release(sreq_release), .req_lock(sreq_lock), .req_addr(sreq_addr),
      .req_size(sreq_size), .req_rw(sreq_rw), .req_wdata(sreq_wdata),
      .done(sdone_c), .rsp_status(srsp_status), .rsp_rdata(srsp_rdata),
      .x_clkab_d(x_clkab_d));

  nc30_hs u_hs_s (
      .clk_a(nub_clk), .rst_a_n(rst_nub_n), .a_req(sreq_n), .a_done(sdone_n),
      .clk_b(clk_cpu), .rst_b_n(rst_cpu_n), .b_req(sreq_c), .b_done(sdone_c));

  // ------------------------------------------------------------- NuBus side
  // EXT_XCVR: two CPU-side signals cross as levels (doc/design.md).
  logic cpu_attached_n, rdel_n;
  nc30_sync u_sync_att  (.clk(nub_clk), .rst_n(rst_nub_n), .d(cpu_attached), .q(cpu_attached_n));
  nc30_sync u_sync_rdel (.clk(nub_clk), .rst_n(rst_nub_n), .d(rdel), .q(rdel_n));

  nc30_nubus #(.TIMEOUT_CYCLES(TIMEOUT_CYCLES), .SLAVE_LIMIT(SLAVE_LIMIT),
               .IO_WINDOW(IO_WINDOW & ~EXT_XCVR), .EXT_XCVR(EXT_XCVR)) u_nubus (
      .clk(nub_clk), .rst_n(rst_nub_n),
      .id_n_i(nub_id_n_i),
      .ad_n_i(nub_ad_n_i), .ad_n_o(nub_ad_n_o), .ad_oe(nub_ad_oe),
      .tm_n_i(nub_tm_n_i), .tm_n_o(nub_tm_n_o), .tm_oe(nub_tm_oe),
      .start_n_i(nub_start_n_i), .start_n_o(nub_start_n_o), .start_oe(nub_start_oe),
      .ack_n_i(nub_ack_n_i), .ack_n_o(nub_ack_n_o), .ack_oe(nub_ack_oe),
      .rqst_n_i(nub_rqst_n_i), .rqst_n_o(nub_rqst_n_o),
      .arb_n_i(nub_arb_n_i), .arb_n_o(nub_arb_n_o),
      .mreq(mreq), .mreq_unlock(creq_unlock), .mreq_lock(creq_lock),
      .mreq_addr(creq_addr), .mreq_tm(creq_tm), .mreq_wdata(creq_wdata),
      .mdone(mdone), .mrsp_status(mrsp_status), .mrsp_rdata(mrsp_rdata),
      .sreq(sreq_n), .sreq_release(sreq_release), .sreq_lock(sreq_lock),
      .sreq_addr(sreq_addr), .sreq_size(sreq_size), .sreq_rw(sreq_rw),
      .sreq_wdata(sreq_wdata), .sdone(sdone_n), .srsp_status(srsp_status),
      .srsp_rdata(srsp_rdata),
      .cpu_attached(cpu_attached_n), .rdel(rdel_n),
      .x_oeab_a(x_oeab_a), .x_oeab_d(x_oeab_d), .x_sab_d(x_sab_d),
      .x_clkba_a(x_clkba_a), .x_clkba_d(x_clkba_d));

  // D31-0: the slave drives it answering a CPU read, the master on its own
  // writes; never both, since the master only drives with the bus granted.
  assign d_o           = m_d_oe ? m_d_o : s_d_o;
  assign d_oe          = m_d_oe | s_d_oe;
  assign berr_n_o      = s_berr_n;
  assign halt_n_o      = s_halt_n;

  // Transceivers, A side: the address pair drives A23-2 while the bridge masters
  // the processor bus, the data pair drives D31-0 whenever the bridge would have.
  // Every transfer but a CPU write goes through a register (S = 1).
  assign x_oeba_a_n    = ~mst_oe;
  assign x_oeba_d_n    = ~d_oe;
  assign x_sab_a       = 1'b1;
  assign x_sba_a       = 1'b1;
  assign x_sba_d       = 1'b1;

  logic unused_ok;
  assign unused_ok = &{1'b1};

endmodule
