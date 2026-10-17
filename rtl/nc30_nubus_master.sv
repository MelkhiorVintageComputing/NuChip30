// SPDX-License-Identifier: CERN-OHL-S-2.0
// Copyright 2026 Romain Dolbeau
// Source location: https://github.com/MelkhiorVintageComputing/NuChip30

// NuChip30 - MC68030 to NuBus host bridge
//
// NuBus master: runs one NuBus transaction (or attention cycle) per request, for
// the CPU side. NuBus domain. doc/spec.md sections 3 and 4.
//
// Requests: req pulses with the bundle held stable until done pulses.
//   req_unlock = 0: a transaction. If req_lock is set and no locked tenure is in
//                   progress, the tenure is opened first with an
//                   attention-resource-lock cycle (DCDMF p104: the Mac interface
//                   does this automatically around a read-modify-write).
//   req_unlock = 1: close the locked tenure with an attention-null cycle (IEEE
//                   3.1.6.2.4). Done at once if no tenure is open.
//
// Timing, all from IEEE 3.1.3.4 and 3.1.6.4.2:
//   - state and every output change on the rising edge (D); decisions use the
//     values nc30_nub_in sampled at the falling edge (S) before it;
//   - ARB is driven from just after the sample edge S1 at which RQST was seen
//     unasserted (arb_en is a falling-edge flop), RQST from D2;
//   - a contest settles two sample edges after it starts: it starts at the sample
//     edge before RQST is asserted, or at a start/attention cycle sampled while
//     RQST is asserted (IEEE 3.2.1.3); GRANT is sampled on the settling edge
//     (DCDMF p101);
//   - the winner starts once the bus is idle; RQST is released at its start
//     cycle's D and ARB at its S, unless the bus is being kept (locked tenure);
//   - parked (IEEE 3.1.6.2.5): while this module is the owner and RQST stays
//     unasserted it starts without a contest -- but never a locked tenure, which
//     must be arbitrated for (IEEE p37).
//
// Owner duties (IEEE 3.1.6.1.1, doc/spec.md 3.8): ACK is driven unasserted in the
// start cycle; START is driven unasserted in the cycle after a start cycle; START
// and ACK are driven unasserted in the cycle after an attention cycle, and ACK in
// the cycle after the ack cycle while this module is still the owner.
//
// External transceivers (EXT_XCVR = 1, doc/design.md "External transceivers"):
// AD is not driven from here except AD31-24 and AD1-0 of the start cycle; x_oe_a
// enables the address transceivers (AD23-2) in the start cycle, x_oe_d the data
// transceivers in a write's data cycles, with x_sab_d = 0 so that they pass the
// CPU's D31-0 through in real time. A read's ack-cycle data are loaded into the
// data transceivers' B->A register by the capture window rcap_en (every sample
// edge from cycle 2 to the ack cycle); rd_cap pulses when that has happened. Two
// conditions hold a request back, and withdraw from arbitration if they fall
// while contending:
//   a write starts only while the CPU is attached to it (cpu_attached), since its
//     data come straight from the CPU's pins;
//   a read starts only while no card holds a resource-locked tenure with the
//     processor bus kept (kept): its data stay in the transceiver register until
//     the CPU takes them, which it cannot do while the bus is kept.

module nc30_nubus_master #(
    parameter bit EXT_XCVR = 1'b0
) (
    input  logic        clk,
    input  logic        rst_n,
    input  logic [3:0]  id,             // logical slot ID

    // sampled bus (nc30_nub_in), logical
    input  logic [31:0] s_ad,
    input  logic [1:0]  s_tm,
    input  logic        s_ack,
    input  logic        s_rqst,
    input  logic        s_busy,
    // raw bus, logical, for the falling-edge arbitration logic
    input  logic        start_now,
    input  logic        rqst_now,
    input  logic [3:0]  arb_bus,

    // outputs, logical; each group with its enable
    output logic [31:0] ad_o,
    output logic        ad_oe,
    output logic [1:0]  tm_o,
    output logic        tm_oe,
    output logic        start_o,
    output logic        start_oe,
    output logic        ack_o,
    output logic        ack_oe,
    output logic        rqst_o,         // open collector: 1 = pull
    output logic [3:0]  arb_o,          // open collector: 1 = pull

    // requests from the CPU side
    input  logic        req,
    input  logic        req_unlock,
    input  logic        req_lock,
    input  logic [31:0] req_addr,       // A31-2, with AD1:AD0 of the mode in [1:0]
    input  logic [1:0]  req_tm,         // {TM1, TM0} of the start cycle
    input  logic [31:0] req_wdata,      // already on NuBus lanes
    output logic        done,           // one-clock pulse
    output logic [1:0]  rsp_status,     // ack status, logical (nc30_pkg::ST_*)
    output logic [31:0] rsp_rdata,      // AD31-0 of the ack cycle, logical

    // external transceivers (EXT_XCVR)
    input  logic        cpu_attached,   // the CPU is in the cycle (synchronised)
    input  logic        kept,           // nc30_nubus_slave keeps the processor bus
    output logic        x_oe_a,         // address transceivers drive AD23-2
    output logic        x_oe_d,         // data transceivers drive AD31-0
    output logic        x_sab_d,        // 0: real-time A->B on the data transceivers
    output logic        rcap_en,        // capture window for the read data
    output logic        rd_cap          // a read's ack-cycle data were loaded at the
                                        // falling edge just past (combinational)
);

  typedef enum logic [2:0] {
    ST_IDLE,
    ST_ARB,      // contending, waiting to win and for the bus to be idle
    ST_ADDR,     // in our start cycle (cycle 1)
    ST_WDATA,    // write, cycles 2..n
    ST_RWAIT,    // read, cycles 2..n
    ST_ATT,      // in our attention cycle
    ST_POST      // the cycle after the ack or attention cycle
  } st_e;

  st_e         st, st_nxt;
  logic        pending;
  logic        tenure, tenure_nxt;     // a resource-locked tenure is open
  logic        keep, keep_nxt;         // keep RQST/ARB after the current cycle
  logic        owner, owner_nxt;
  logic        want, want_nxt;         // contend (falling-edge logic takes it)
  logic        att_null, att_null_nxt; // the attention cycle in progress is a null

  logic [31:0] ad_nxt;
  logic        ad_oe_nxt;
  logic [1:0]  tm_nxt;
  logic        tm_oe_nxt;
  logic        start_nxt, start_oe_nxt;
  logic        ack_nxt, ack_oe_nxt;
  logic        rqst_nxt;
  logic        done_nxt;
  logic        capture;
  logic        x_oe_a_nxt, x_oe_d_nxt;

  // EXT_XCVR: may this request start now? Unlock and attention-only work never
  // waits.
  // The last load was the ack cycle's: whoever decides at this rising edge must
  // already count the register as taken, so this is not registered.
  assign rd_cap = capture & (req_tm[1] != nc30_pkg::TM1_WRITE);

  logic        ready;
  assign ready = !EXT_XCVR || req_unlock ||
                 ((req_tm[1] == nc30_pkg::TM1_WRITE) ? cpu_attached : !kept);

  // Falling-edge arbitration state.
  logic [1:0]  cnt;                    // sample edges until the contest settles
  logic        won;
  logic        arb_en;
  logic        grant;
  logic        restart2, restart1;

  nc30_arbiter u_arb (.id(id), .arb(arb_en), .arb_bus(arb_bus), .arb_drv(arb_o), .grant(grant));

  // IEEE 3.2.1.3: a contest starts at the sample edge of a start cycle while RQST
  // is asserted (and attention cycles restart arbitration, IEEE 3.1.5), and at the
  // sample edge before RQST is asserted -- which is seen one edge late, as RQST
  // rising, so it settles one edge after that. A start cycle wins if both happen.
  assign restart2 = start_now & rqst_now;
  assign restart1 = rqst_now & ~s_rqst;

  always_ff @(negedge clk or negedge rst_n) begin
    if (!rst_n) begin
      cnt    <= '0;
      won    <= 1'b0;
      arb_en <= 1'b0;
    end else begin
      if (restart2)         cnt <= 2'd2;
      else if (restart1)    cnt <= 2'd1;
      else if (cnt != 2'd0) cnt <= cnt - 2'd1;

      if (cnt == 2'd1 && !restart2 && !restart1)
        won <= arb_en & grant;
      else if ((st == ST_ADDR || st == ST_ATT) && !keep)
        won <= 1'b0;
      else if (EXT_XCVR && st == ST_IDLE && !want && !keep)
        won <= 1'b0;                                  // withdrawn (EXT_XCVR)

      // IEEE 3.1.6.4.2 S1: drive ARB right after a sample edge with RQST
      // unasserted; Sn: stop at our own start cycle's sample edge.
      if (want && !arb_en && !rqst_now)
        arb_en <= 1'b1;
      else if ((st == ST_ADDR || st == ST_ATT) && !keep)
        arb_en <= 1'b0;
      else if (EXT_XCVR && st == ST_IDLE && !want && !keep)
        arb_en <= 1'b0;                               // withdrawn (EXT_XCVR)
    end
  end

  logic go;
  assign go = won & (cnt == 2'd0) & ~s_busy;

  always_comb begin
    st_nxt         = st;
    tenure_nxt     = tenure;
    keep_nxt       = keep;
    owner_nxt      = owner & ~(s_rqst & ~rqst_o);   // someone else wants the bus
    want_nxt       = want;
    att_null_nxt   = att_null;
    ad_nxt         = ad_o;
    ad_oe_nxt      = 1'b0;
    tm_nxt         = tm_o;
    tm_oe_nxt      = 1'b0;
    start_nxt      = 1'b0;
    start_oe_nxt   = 1'b0;
    ack_nxt        = 1'b0;
    ack_oe_nxt     = 1'b0;
    rqst_nxt       = rqst_o | (want & arb_en);       // D2: RQST follows ARB
    done_nxt       = 1'b0;
    capture        = 1'b0;
    x_oe_a_nxt     = 1'b0;
    x_oe_d_nxt     = 1'b0;

    unique case (st)
      ST_IDLE, ST_ARB: begin
        if (pending) begin
          if (req_unlock && !tenure) begin
            done_nxt = 1'b1;                          // nothing to unlock
          end else if (!ready) begin
            // EXT_XCVR: not yet. Withdraw from the contest, unless a locked
            // tenure of our own holds the bus (no card can then have made the
            // CPU let go of its cycle).
            if (!tenure) begin
              st_nxt   = ST_IDLE;
              want_nxt = 1'b0;
              rqst_nxt = 1'b0;
            end
          end else if (go || (st == ST_IDLE && !tenure && !req_lock && !req_unlock &&
                                owner && !s_rqst && !s_busy)) begin
            // Issue: our start or attention cycle begins at this edge.
            owner_nxt    = 1'b1;
            want_nxt     = 1'b0;
            start_nxt    = 1'b1;
            start_oe_nxt = 1'b1;
            ack_oe_nxt   = 1'b1;
            tm_oe_nxt    = 1'b1;
            if (req_lock && !tenure) begin
              st_nxt       = ST_ATT;                  // DCDMF p104, IEEE 3.1.6.2.4
              ack_nxt      = 1'b1;
              tm_nxt       = nc30_pkg::ATT_LOCK;
              tenure_nxt   = 1'b1;
              keep_nxt     = 1'b1;
              att_null_nxt = 1'b0;
            end else if (req_unlock) begin
              st_nxt       = ST_ATT;
              ack_nxt      = 1'b1;
              tm_nxt       = nc30_pkg::ATT_NULL;
              tenure_nxt   = 1'b0;
              keep_nxt     = 1'b0;
              att_null_nxt = 1'b1;
            end else begin
              st_nxt       = ST_ADDR;
              tm_nxt       = req_tm;
              ad_nxt       = req_addr;
              ad_oe_nxt    = 1'b1;
              x_oe_a_nxt   = 1'b1;
              keep_nxt     = tenure;
            end
            rqst_nxt = keep_nxt;                      // IEEE p38 Dn: quit RQST
          end else if (!tenure) begin
            st_nxt   = ST_ARB;
            want_nxt = 1'b1;
          end
        end
      end

      ST_ADDR: begin
        // D2: release TM and ACK, drive START unasserted; a write puts its data
        // on all of AD (IEEE 3.1.3.4.2), a read releases AD.
        start_oe_nxt = 1'b1;
        if (req_tm[1] == nc30_pkg::TM1_WRITE) begin
          st_nxt     = ST_WDATA;
          ad_nxt     = req_wdata;
          ad_oe_nxt  = 1'b1;
          x_oe_d_nxt = 1'b1;
        end else begin
          st_nxt    = ST_RWAIT;
        end
      end

      ST_WDATA, ST_RWAIT: begin
        if (st == ST_WDATA) begin
          ad_oe_nxt  = 1'b1;
          x_oe_d_nxt = 1'b1;
        end
        if (s_ack) begin
          // The ack cycle was the one that just ended. Dn+1: the master releases
          // AD; the owner keeps ACK determinate (IEEE 3.1.3.4) unless another
          // module's contest has already settled and it owns the bus now.
          ad_oe_nxt  = 1'b0;
          x_oe_d_nxt = 1'b0;
          capture    = 1'b1;
          done_nxt   = 1'b1;
          st_nxt     = ST_POST;
          ack_oe_nxt = keep | ~s_rqst | (cnt != 2'd0);
        end
      end

      ST_ATT: begin
        // The cycle after an attention cycle: START and ACK were both asserted,
        // the owner drives both (IEEE p34). Ownership moves only at the end of the
        // contest the attention cycle began (IEEE 3.1.6.3), so it is still ours.
        st_nxt       = ST_POST;
        start_oe_nxt = 1'b1;
        ack_oe_nxt   = 1'b1;
        done_nxt     = att_null;                      // a lock cycle is not the end
      end

      ST_POST: begin
        st_nxt = ST_IDLE;
      end

      default: st_nxt = ST_IDLE;
    endcase
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      st         <= ST_IDLE;
      pending    <= 1'b0;
      tenure     <= 1'b0;
      keep       <= 1'b0;
      owner      <= 1'b0;
      want       <= 1'b0;
      att_null   <= 1'b0;
      ad_o       <= '0;
      ad_oe      <= 1'b0;
      tm_o       <= '0;
      tm_oe      <= 1'b0;
      start_o    <= 1'b0;
      start_oe   <= 1'b0;
      ack_o      <= 1'b0;
      ack_oe     <= 1'b0;
      rqst_o     <= 1'b0;
      done       <= 1'b0;
      rsp_status <= '0;
      rsp_rdata  <= '0;
      x_oe_a     <= 1'b0;
      x_oe_d     <= 1'b0;
      x_sab_d    <= 1'b1;
      rcap_en    <= 1'b0;
    end else begin
      st         <= st_nxt;
      tenure     <= tenure_nxt;
      keep       <= keep_nxt;
      owner      <= owner_nxt;
      want       <= want_nxt;
      att_null   <= att_null_nxt;
      ad_o       <= ad_nxt;
      ad_oe      <= ad_oe_nxt;
      tm_o       <= tm_nxt;
      tm_oe      <= tm_oe_nxt;
      start_o    <= start_nxt;
      start_oe   <= start_oe_nxt;
      ack_o      <= ack_nxt;
      ack_oe     <= ack_oe_nxt;
      rqst_o     <= rqst_nxt;
      done       <= done_nxt;
      x_oe_a     <= x_oe_a_nxt;
      x_oe_d     <= x_oe_d_nxt;
      x_sab_d    <= ~x_oe_d_nxt;
      rcap_en    <= (st_nxt == ST_RWAIT);
      if (req)           pending <= 1'b1;
      else if (done_nxt) pending <= 1'b0;
      if (capture) begin
        rsp_status <= s_tm;
        rsp_rdata  <= s_ad;
      end else if (done_nxt) begin
        rsp_status <= nc30_pkg::ST_COMPLETE;          // attention / nothing to unlock
      end
    end
  end

endmodule
