// SPDX-License-Identifier: CERN-OHL-S-2.0
// Copyright 2026 Romain Dolbeau
// Source location: https://github.com/MelkhiorVintageComputing/NuChip30

// NuChip30 - MC68030 to NuBus host bridge
//
// NuBus slave: NuBus cards reaching host memory. NuBus domain. It is the "NuBus
// slave" state machine of DCDMF ch.1 p35; the processor-bus side is
// nc30_cpu_master, reached through nc30_hs.
//
// Windows (DCDMF ch.1 p34, table 7-3 p135; doc/spec.md 1):
//   $0000_0000..$3FFF_FFFF  RAM, same address
//   $F080_0000..$F0FF_FFFF  ROM, at $40xx_xxxx
//   $F000_0000..$F07F_FFFF  processor-bus I/O at $50xx_xxxx, only if IO_WINDOW
//
// Transaction (IEEE 3.1.3.4): decoded at the start cycle's sample edge; a read is
// passed on at once, a write once its data has been sampled (S2); the ack cycle
// carries the processor bus's answer:
//   complete -> complete; bus error -> error; the processor bus could not be had
//   (nc30_cpu_master's deadlock rule) -> try again later.
// A block transfer is answered at once with "complete" and no intermediate data
// cycles: IEEE 3.1.4.3, the normal response of a slave that does not do block
// transfers (no pre-Quadra Mac does, DCDMF p60).
//
// A slave must ack within 255 cycles (IEEE 3.1.3.3). If the processor bus has not
// answered after LIMIT cycles the transaction is acked try-again-later; the
// request still in flight is then abandoned -- its answer is dropped when it comes
// -- and until it does every new access is acked try-again-later at once.
//
// Resource locking (IEEE 3.1.6.2.4; DCDMF p104): an attention-resource-lock cycle
// sets a flag; host accesses while it is set ask the processor bus to be kept
// (lock); the attention-null cycle that ends the tenure releases it.
//
// External transceivers (EXT_XCVR = 1, doc/design.md "External transceivers"):
// the card's address is loaded into the address transceivers' B->A register by the
// capture window acap_en -- every sample edge while idle with nothing in flight,
// so the last load is the start cycle's -- and a write's data into the data
// transceivers' B->A register by dcap_en at the data's sample edge. A read's ack
// cycle is driven by the data transceivers from their A->B register (ad_oe; the
// processor-bus master loaded it). The data transceivers' B->A register may still
// hold a CPU read's answer that the CPU has not taken (ba_busy); no card access is
// passed on until it has, so that a card write cannot overwrite it and a locked
// tenure cannot keep the processor bus from the CPU that has to take it. The
// give-up rule still applies while waiting.

module nc30_nubus_slave #(
    parameter int LIMIT     = 200,
    parameter bit IO_WINDOW = 1'b0,
    parameter bit EXT_XCVR  = 1'b0
) (
    input  logic        clk,
    input  logic        rst_n,

    // sampled bus (nc30_nub_in), logical
    input  logic [31:0] s_ad,
    input  logic [1:0]  s_tm,
    input  logic        s_start,
    input  logic        s_ack,

    output logic [31:0] ad_o,
    output logic        ad_oe,
    output logic [1:0]  tm_o,
    output logic        tm_oe,
    output logic        ack_o,
    output logic        ack_oe,

    // to nc30_cpu_master, through nc30_hs
    output logic        req,           // pulse, with the bundle below loaded
    output logic        req_release,   // no transfer: release a kept processor bus
    output logic        req_lock,      // keep the processor bus afterwards
    output logic [31:0] req_addr,      // processor address of the first byte
    output logic [2:0]  req_size,      // 1, 2 or 4 bytes
    output logic        req_rw,        // 1 = read
    output logic [31:0] req_wdata,     // NuBus lanes
    input  logic        done,          // pulse, response below valid
    input  logic [1:0]  rsp_status,    // nc30_pkg::ST_*
    input  logic [31:0] rsp_rdata,     // NuBus lanes

    // external transceivers (EXT_XCVR)
    input  logic        ba_busy,       // a CPU read's answer is still in the register
    output logic        kept_o,        // the processor bus is kept for a locked tenure
    output logic        acap_en,       // capture window for the card's address
    output logic        dcap_en        // capture window for a card write's data
);

  typedef enum logic [2:0] {
    N_IDLE,
    N_WDATA,     // write: waiting for the data's sample edge
    N_WAIT,      // request sent
    N_ACK,       // in our ack cycle
    N_HOLD       // EXT_XCVR read: waiting for the CPU to take its answer
  } st_e;

  st_e st, st_nxt;

  localparam logic [7:0] LAST = LIMIT[7:0];

  logic        locked, locked_nxt;        // a resource-locked tenure is open
  logic        kept, kept_nxt;            // the processor bus is being kept for it
  logic        outstanding, outst_nxt;    // a request is in flight
  logic        abandoned, aband_nxt;      // ... and its answer is to be dropped
  logic        rel_pending, rel_pend_nxt; // a release waits for the handshake
  logic [7:0]  cyc, cyc_nxt;

  // Decode of the start cycle being sampled.
  logic        start_cyc, att_cyc;
  logic        hit_ram, hit_rom, hit_io, hit;
  logic [31:0] paddr;
  logic        is_block;
  logic [1:0]  off;
  logic [2:0]  size;

  assign start_cyc = s_start & ~s_ack;
  assign att_cyc   = s_start & s_ack;
  assign hit_ram   = (s_ad[31:30] == 2'b00);
  assign hit_rom   = (s_ad[31:24] == nc30_pkg::MOTHERBOARD_SLOT_A31_24) & s_ad[23];
  assign hit_io    = IO_WINDOW & (s_ad[31:24] == nc30_pkg::MOTHERBOARD_SLOT_A31_24) & ~s_ad[23];
  assign hit       = hit_ram | hit_rom | hit_io;
  assign is_block  = ~s_tm[0] & (s_ad[1:0] == nc30_pkg::AD10_BLOCK);

  // IEEE table 1: byte n -> offset n; halfword 0/1 -> offset 0/2; word -> 0.
  always_comb begin
    if (s_tm[0]) begin
      off  = s_ad[1:0];
      size = 3'd1;
    end else if (s_ad[0]) begin
      off  = {s_ad[1], 1'b0};
      size = 3'd2;
    end else begin
      off  = 2'b00;
      size = 3'd4;
    end
    if (hit_rom)      paddr = {nc30_pkg::HOST_ROM_A31_24, s_ad[23:2], off};
    else if (hit_io)  paddr = {nc30_pkg::HOST_IO_A31_24, s_ad[23:2], off};
    else              paddr = {s_ad[31:2], off};
  end

  logic [31:0] ad_nxt;
  logic        ad_oe_nxt;
  logic [1:0]  tm_nxt;
  logic        ack_nxt;
  logic        req_nxt, release_nxt, lock_nxt;
  logic        latch, latch_wdata;
  logic        rw_q;
  logic        dcap_nxt;

  always_comb begin
    st_nxt       = st;
    locked_nxt   = locked;
    kept_nxt     = kept;
    outst_nxt    = outstanding;
    aband_nxt    = abandoned;
    rel_pend_nxt = rel_pending;
    cyc_nxt      = cyc + 8'd1;
    ad_nxt       = ad_o;
    ad_oe_nxt    = 1'b0;
    tm_nxt       = tm_o;
    ack_nxt      = 1'b0;
    req_nxt      = 1'b0;
    release_nxt  = req_release;
    lock_nxt     = req_lock;
    latch        = 1'b0;
    latch_wdata  = 1'b0;
    dcap_nxt     = 1'b0;

    // An answer comes back: the one being waited for, or an abandoned one.
    if (done) begin
      outst_nxt = 1'b0;
      aband_nxt = 1'b0;
    end

    // Attention cycles (IEEE 3.1.5): record the resource lock.
    if (att_cyc) begin
      if (s_tm == nc30_pkg::ATT_LOCK) locked_nxt = 1'b1;
      if (s_tm == nc30_pkg::ATT_NULL) begin
        locked_nxt = 1'b0;
        if (kept) begin
          rel_pend_nxt = 1'b1;
          kept_nxt     = 1'b0;
        end
      end
    end

    unique case (st)
      N_IDLE: begin
        if (start_cyc && hit) begin
          cyc_nxt = 8'd2;                          // the next cycle is cycle 2
          // A read's ack cycle drives every AD line, whatever the status (IEEE
          // 3.1.3.4.1: the slave "shall ensure that AD(31...0)* lines not
          // indicated by the transfer mode are determinate").
          if (is_block) begin
            st_nxt    = N_ACK;                     // IEEE 3.1.4.3
            tm_nxt    = nc30_pkg::ST_COMPLETE;
            ack_nxt   = 1'b1;
            ad_oe_nxt = ~s_tm[1];
          end else if (outstanding || rel_pending) begin
            st_nxt    = N_ACK;                     // still busy with an old one
            tm_nxt    = nc30_pkg::ST_TRYAGAIN;
            ack_nxt   = 1'b1;
            ad_oe_nxt = ~s_tm[1];
          end else begin
            latch = 1'b1;
            if (s_tm[1] == nc30_pkg::TM1_WRITE) begin
              st_nxt   = N_WDATA;
              dcap_nxt = ~ba_busy;
            end else if (EXT_XCVR && ba_busy) begin
              st_nxt   = N_HOLD;
            end else begin
              st_nxt      = N_WAIT;
              req_nxt     = 1'b1;
              release_nxt = 1'b0;
              lock_nxt    = locked_nxt;
              kept_nxt    = kept | locked_nxt;
              outst_nxt   = 1'b1;
            end
          end
        end else if (rel_pending && !outstanding) begin
          req_nxt      = 1'b1;
          release_nxt  = 1'b1;
          lock_nxt     = 1'b0;
          outst_nxt    = 1'b1;
          aband_nxt    = 1'b1;                     // nobody waits for this answer
          rel_pend_nxt = 1'b0;
        end
      end

      N_WDATA: begin
        // s_ad is the data sampled at S2 (IEEE 3.1.3.4.2). EXT_XCVR: the data
        // transceivers loaded them at the same edge if dcap_en was set; if not,
        // the register was busy, and the data are still on AD until the ack.
        if (!EXT_XCVR || dcap_en) begin
          latch_wdata = 1'b1;
          st_nxt      = N_WAIT;
          req_nxt     = 1'b1;
          release_nxt = 1'b0;
          lock_nxt    = locked;
          kept_nxt    = kept | locked;
          outst_nxt   = 1'b1;
        end else if (cyc == LAST) begin
          st_nxt  = N_ACK;                         // give up; nothing in flight
          tm_nxt  = nc30_pkg::ST_TRYAGAIN;
          ack_nxt = 1'b1;
        end else begin
          dcap_nxt = ~ba_busy;
        end
      end

      N_HOLD: begin
        if (!ba_busy) begin
          st_nxt      = N_WAIT;
          req_nxt     = 1'b1;
          release_nxt = 1'b0;
          lock_nxt    = locked;
          kept_nxt    = kept | locked;
          outst_nxt   = 1'b1;
        end else if (cyc == LAST) begin
          st_nxt    = N_ACK;                       // give up; nothing in flight
          tm_nxt    = nc30_pkg::ST_TRYAGAIN;
          ack_nxt   = 1'b1;
          ad_oe_nxt = 1'b1;
        end
      end

      N_WAIT: begin
        if (done && !abandoned) begin
          st_nxt    = N_ACK;
          tm_nxt    = rsp_status;
          ack_nxt   = 1'b1;
          ad_nxt    = rsp_rdata;
          ad_oe_nxt = rw_q;
        end else if (cyc == LAST) begin
          st_nxt    = N_ACK;                       // 255-cycle rule: give up
          tm_nxt    = nc30_pkg::ST_TRYAGAIN;
          ack_nxt   = 1'b1;
          ad_oe_nxt = rw_q;
          aband_nxt = 1'b1;
        end
      end

      N_ACK: begin
        st_nxt = N_IDLE;                           // Dn+1: release
      end

      default: st_nxt = N_IDLE;
    endcase
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      st          <= N_IDLE;
      locked      <= 1'b0;
      kept        <= 1'b0;
      outstanding <= 1'b0;
      abandoned   <= 1'b0;
      rel_pending <= 1'b0;
      cyc         <= '0;
      ad_o        <= '0;
      ad_oe       <= 1'b0;
      tm_o        <= '0;
      tm_oe       <= 1'b0;
      ack_o       <= 1'b0;
      ack_oe      <= 1'b0;
      req         <= 1'b0;
      req_release <= 1'b0;
      req_lock    <= 1'b0;
      req_addr    <= '0;
      req_size    <= 3'd4;
      req_rw      <= 1'b1;
      req_wdata   <= '0;
      rw_q        <= 1'b1;
      acap_en     <= 1'b0;
      dcap_en     <= 1'b0;
    end else begin
      st          <= st_nxt;
      locked      <= locked_nxt;
      kept        <= kept_nxt;
      outstanding <= outst_nxt;
      abandoned   <= aband_nxt;
      rel_pending <= rel_pend_nxt;
      cyc         <= cyc_nxt;
      ad_o        <= ad_nxt;
      ad_oe       <= ad_oe_nxt;
      tm_o        <= tm_nxt;
      tm_oe       <= ack_nxt;
      ack_o       <= ack_nxt;
      ack_oe      <= ack_nxt;
      req         <= req_nxt;
      req_release <= release_nxt;
      req_lock    <= lock_nxt;
      if (latch) begin
        req_addr <= paddr;
        req_size <= size;
        req_rw   <= ~s_tm[1];
        rw_q     <= ~s_tm[1];
      end
      if (latch_wdata) req_wdata <= s_ad;
      acap_en     <= (st_nxt == N_IDLE) & ~outst_nxt;
      dcap_en     <= dcap_nxt;
    end
  end

  assign kept_o = kept;

endmodule
