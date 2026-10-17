// SPDX-License-Identifier: CERN-OHL-S-2.0
// Copyright 2026 Romain Dolbeau
// Source location: https://github.com/MelkhiorVintageComputing/NuChip30

// NuChip30 - MC68030 to NuBus host bridge
//
// The NuBus side of the bridge, everything in the nub_clk domain: input sampling,
// the master (CPU -> NuBus), the slave (NuBus -> host), the chassis timeout, and
// the pins. Internally all
// logical (1 = asserted); the inversion to the active-low pins is here.
//
// The units that can drive the same three-state line never do so in the same
// cycle (the master drives TM/ACK only in its own start/attention cycle and the
// cycle after; the timeout only in the ack cycle of a transaction that has no
// slave), so the pins are a plain OR of enables and a select of values. A
// change of driver on a rising edge may glitch for a few ns at the start of a
// cycle; NuBus samples 75 ns later.
//
// External transceivers (EXT_XCVR = 1): the x_* outputs control the B side of the
// 74ACT16651s (doc/design.md "External transceivers"); ad_oe then covers only the
// AD31-24 and AD1-0 the FPGA drives itself, in the master's start cycle. ba_busy
// says the data transceivers' B->A register holds a CPU read's answer that the
// CPU has not taken: set when the master loads it, cleared when the CPU side's
// rdel toggle (synchronised) says it is taken.

module nc30_nubus #(
    parameter int TIMEOUT_CYCLES = 256,
    parameter int SLAVE_LIMIT    = 200,
    parameter bit IO_WINDOW      = 1'b0,
    parameter bit EXT_XCVR       = 1'b0
) (
    input  logic        clk,
    input  logic        rst_n,         // synchronous to clk on release

    input  logic [3:0]  id_n_i,
    input  logic [31:0] ad_n_i,
    output logic [31:0] ad_n_o,
    output logic        ad_oe,
    input  logic [1:0]  tm_n_i,
    output logic [1:0]  tm_n_o,
    output logic        tm_oe,
    input  logic        start_n_i,
    output logic        start_n_o,
    output logic        start_oe,
    input  logic        ack_n_i,
    output logic        ack_n_o,
    output logic        ack_oe,
    input  logic        rqst_n_i,
    output logic        rqst_n_o,
    input  logic [3:0]  arb_n_i,
    output logic [3:0]  arb_n_o,

    // master requests (CPU side, already in this domain)
    input  logic        mreq,
    input  logic        mreq_unlock,
    input  logic        mreq_lock,
    input  logic [31:0] mreq_addr,
    input  logic [1:0]  mreq_tm,
    input  logic [31:0] mreq_wdata,
    output logic        mdone,
    output logic [1:0]  mrsp_status,
    output logic [31:0] mrsp_rdata,

    // slave requests (to the CPU side)
    output logic        sreq,
    output logic        sreq_release,
    output logic        sreq_lock,
    output logic [31:0] sreq_addr,
    output logic [2:0]  sreq_size,
    output logic        sreq_rw,
    output logic [31:0] sreq_wdata,
    input  logic        sdone,
    input  logic [1:0]  srsp_status,
    input  logic [31:0] srsp_rdata,

    // external transceivers (EXT_XCVR); both inputs synchronised already
    input  logic        cpu_attached,
    input  logic        rdel,
    output logic        x_oeab_a,
    output logic        x_oeab_d,
    output logic        x_sab_d,
    output logic        x_clkba_a,
    output logic        x_clkba_d
);

  logic [31:0] s_ad;
  logic [1:0]  s_tm;
  logic        s_start, s_ack, s_rqst, s_busy;

  nc30_nub_in u_in (
      .clk(clk), .rst_n(rst_n),
      .ad_n_i(ad_n_i), .tm_n_i(tm_n_i), .start_n_i(start_n_i), .ack_n_i(ack_n_i),
      .rqst_n_i(rqst_n_i),
      .s_ad(s_ad), .s_tm(s_tm), .s_start(s_start), .s_ack(s_ack), .s_rqst(s_rqst),
      .s_busy(s_busy));

  logic [3:0]  id;
  logic        start_now, rqst_now;
  logic [3:0]  arb_bus;

  assign id        = ~id_n_i;
  assign start_now = ~start_n_i;
  assign rqst_now  = ~rqst_n_i;
  assign arb_bus   = ~arb_n_i;

  logic [31:0] m_ad;
  logic        m_ad_oe;
  logic [1:0]  m_tm;
  logic        m_tm_oe;
  logic        m_start, m_start_oe;
  logic        m_ack, m_ack_oe;
  logic        m_rqst;
  logic [3:0]  m_arb;
  logic        m_x_oe_a, m_x_oe_d, m_rcap_en, m_rd_cap;
  logic        sl_kept, sl_acap_en, sl_dcap_en;
  logic        ba_busy, rdel_q;

  nc30_nubus_master #(.EXT_XCVR(EXT_XCVR)) u_master (
      .clk(clk), .rst_n(rst_n), .id(id),
      .s_ad(s_ad), .s_tm(s_tm), .s_ack(s_ack), .s_rqst(s_rqst), .s_busy(s_busy),
      .start_now(start_now), .rqst_now(rqst_now), .arb_bus(arb_bus),
      .ad_o(m_ad), .ad_oe(m_ad_oe), .tm_o(m_tm), .tm_oe(m_tm_oe),
      .start_o(m_start), .start_oe(m_start_oe), .ack_o(m_ack), .ack_oe(m_ack_oe),
      .rqst_o(m_rqst), .arb_o(m_arb),
      .req(mreq), .req_unlock(mreq_unlock), .req_lock(mreq_lock), .req_addr(mreq_addr),
      .req_tm(mreq_tm), .req_wdata(mreq_wdata),
      .done(mdone), .rsp_status(mrsp_status), .rsp_rdata(mrsp_rdata),
      .cpu_attached(cpu_attached), .kept(sl_kept), .x_oe_a(m_x_oe_a), .x_oe_d(m_x_oe_d),
      .x_sab_d(x_sab_d), .rcap_en(m_rcap_en), .rd_cap(m_rd_cap));

  logic [31:0] sl_ad;
  logic        sl_ad_oe;
  logic [1:0]  sl_tm;
  logic        sl_tm_oe, sl_ack, sl_ack_oe;

  nc30_nubus_slave #(.LIMIT(SLAVE_LIMIT), .IO_WINDOW(IO_WINDOW), .EXT_XCVR(EXT_XCVR)) u_slave (
      .clk(clk), .rst_n(rst_n),
      .s_ad(s_ad), .s_tm(s_tm), .s_start(s_start), .s_ack(s_ack),
      .ad_o(sl_ad), .ad_oe(sl_ad_oe), .tm_o(sl_tm), .tm_oe(sl_tm_oe),
      .ack_o(sl_ack), .ack_oe(sl_ack_oe),
      .req(sreq), .req_release(sreq_release), .req_lock(sreq_lock), .req_addr(sreq_addr),
      .req_size(sreq_size), .req_rw(sreq_rw), .req_wdata(sreq_wdata),
      .done(sdone), .rsp_status(srsp_status), .rsp_rdata(srsp_rdata),
      .ba_busy(ba_busy), .kept_o(sl_kept), .acap_en(sl_acap_en), .dcap_en(sl_dcap_en));

  logic       t_ack;
  logic [1:0] t_tm;
  logic       t_oe;

  nc30_timeout #(.TIMEOUT_CYCLES(TIMEOUT_CYCLES)) u_timeout (
      .clk(clk), .rst_n(rst_n), .s_start(s_start), .s_ack(s_ack), .s_busy(s_busy),
      .ack_o(t_ack), .tm_o(t_tm), .oe(t_oe));

  // Pins. The master, the slave and the timeout never drive the same line in the
  // same cycle (doc/design.md).
  assign ad_n_o    = ~(sl_ad_oe ? sl_ad : m_ad);
  assign ad_oe     = EXT_XCVR ? m_x_oe_a : (m_ad_oe | sl_ad_oe);
  assign tm_n_o    = ~(t_oe ? t_tm : (sl_tm_oe ? sl_tm : m_tm));
  assign tm_oe     = m_tm_oe | sl_tm_oe | t_oe;
  assign start_n_o = ~m_start;
  assign start_oe  = m_start_oe;
  assign ack_n_o   = ~(t_oe ? t_ack : (sl_ack_oe ? sl_ack : m_ack));
  assign ack_oe    = m_ack_oe | sl_ack_oe | t_oe;
  assign rqst_n_o  = ~m_rqst;
  assign arb_n_o   = ~m_arb;

  // ------------------------------------------------------------- transceivers
  assign x_oeab_a  = m_x_oe_a;
  assign x_oeab_d  = m_x_oe_d | sl_ad_oe;

  nc30_capwin u_cap_a (.clk(clk), .rst_n(rst_n), .en(sl_acap_en), .clk_o(x_clkba_a));
  nc30_capwin u_cap_d (.clk(clk), .rst_n(rst_n), .en(m_rcap_en | sl_dcap_en),
                       .clk_o(x_clkba_d));

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      ba_busy <= 1'b0;
      rdel_q  <= 1'b0;
    end else begin
      rdel_q <= rdel;
      if (m_rd_cap)            ba_busy <= 1'b1;
      else if (rdel != rdel_q) ba_busy <= 1'b0;
    end
  end

endmodule
