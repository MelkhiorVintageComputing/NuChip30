// SPDX-License-Identifier: CERN-OHL-S-2.0
// Copyright 2026 Romain Dolbeau
// Source location: https://github.com/MelkhiorVintageComputing/NuChip30

// NuChip30 - MC68030 to NuBus host bridge
//
// The 68030-side slave: answers the CPU's accesses to NuBus space. clk_cpu domain
// (the 68030's own CLK, so its outputs are synchronous to it -- UM 7.2.9).
//
// Decode (doc/spec.md 1, 6.3; DCDMF p32-33):
//   FC = 7 (CPU space) is never ours;
//   A31-28 >= $6 is NuBus, except $F0xx_xxxx -- the main logic board's own slot
//   space -- which gets an immediate bus error and no NuBus transaction.
//
// A cycle (UM 7.3.1, 7.3.2): AS is asserted in S1 and seen at the next rising
// edge; a write's data are stable once DS is asserted (S3), so a write waits for
// DS. The request crosses to the NuBus side; when it comes back:
//   complete            -> DSACK as nc30_lanes says (32- or 16-bit port), read
//                          data on D31-0;
//   error, timeout, try-again-later -> BERR (DCDMF p63).
// DSACK, BERR and the data are held until AS is seen negated, then removed within
// a clock (UM 7.3.1 state 5): DSACK is driven negated for the half clock after that
// rising edge and released at the falling edge, before any other slave can
// answer the next cycle.
//
// CIIN is asserted for the whole of every cycle the bridge answers: NuBus space
// is never cacheable (DCDMF p94; doc/spec.md 5.6). It is a synchronous input that
// must be valid on every rising edge while AS is asserted (UM 7.2.8).
//
// AS negated while the bridge is still waiting means the cycle was ended by
// somebody else -- a bus timer's BERR, for instance (DCDMF p352). The bridge then
// lets its DSACK go and waits for the NuBus side quietly, so that its late
// answer never lands on a later cycle.
//
// Relinquish and retry (UM 7.5.2, 7.7.4; doc/spec.md 7): when a NuBus card needs
// the processor bus while the CPU is held here waiting for NuBus, nc30_cpu_master
// asserts BR and asks (retry_req) for the CPU's cycle to be ended with BERR+HALT.
// The NuBus request stays in flight. HALT is held until the bridge has the
// processor bus (halt_release), so the CPU cannot run the cycle again first. The
// CPU then runs exactly the same cycle again (UM 7.5.2: same address, function
// code and size), and the slave picks up the same request -- its answer may have
// arrived meanwhile. Retry is not allowed in a read-modify-write sequence after
// its first cycle (UM 7.5.2); retry_ok says when it is.
//
// Read-modify-write (UM 7.3.3): an access with RMC asserted is a locked request;
// the NuBus side opens the resource-locked tenure (DCDMF p104). When RMC is seen
// negated between cycles the tenure is closed, before anything else.
//
// External transceivers (EXT_XCVR = 1, doc/design.md "External transceivers"):
// D31-0 and A23-2 do not reach the FPGA. x_clkab_a loads the CPU's address into
// the address transceivers when the cycle is latched; d_oe enables the data
// transceivers' stored B->A path onto D31-0 for a read's answer. A write's data
// go to NuBus in real time from the CPU's pins, so the NuBus master starts a
// write only while the CPU is in the cycle (attached), and a re-run write is
// picked up again only once its DS says the data are on the bus. rdel toggles each
// time the answer of a NuBus read has been taken (or dropped), freeing the data
// transceivers' B->A register.

module nc30_cpu_slave #(
    parameter bit EXT_XCVR = 1'b0
) (
    input  logic        clk,
    input  logic        rst_n,

    input  logic [31:0] a_i,
    input  logic [2:0]  fc_i,
    input  logic [1:0]  siz_i,
    input  logic        rw_i,
    input  logic        as_n_i,
    input  logic        ds_n_i,
    input  logic        rmc_n_i,
    input  logic [31:0] d_i,
    output logic [31:0] d_o,
    output logic        d_oe,
    output logic [1:0]  dsack_n_o,
    output logic        ciin_n_o,
    output logic        dsack_oe,
    output logic        berr_n_o,      // open collector
    output logic        waiting,       // the CPU is held in a cycle waiting for NuBus
    output logic        retry_ok,      // ... and that cycle may be retried
    input  logic        retry_req,     // end it with BERR+HALT (relinquish and retry)
    input  logic        halt_release,  // the bridge has the processor bus
    output logic        halt_n_o,      // open collector

    // to the NuBus master, through nc30_hs
    output logic        req,           // pulse, with the bundle below loaded
    output logic        req_unlock,
    output logic        req_lock,
    output logic [31:0] req_addr,
    output logic [1:0]  req_tm,
    output logic [31:0] req_wdata,
    input  logic        done,          // pulse, response below valid
    input  logic [1:0]  rsp_status,
    input  logic [31:0] rsp_rdata,

    // external transceivers (EXT_XCVR)
    output logic        attached,      // the CPU is in the cycle the request is for
    output logic        rdel,          // toggle: a read's answer has been taken
    output logic        x_clkab_a      // load the address transceivers
);

  typedef enum logic [3:0] {
    C_IDLE,
    C_WAIT,      // request sent, waiting for the NuBus side
    C_TERM,      // DSACK or BERR asserted, waiting for AS negated
    C_REL,       // DSACK driven negated for half a clock
    C_BERR,      // immediate bus error, waiting for AS negated
    C_UNLK,      // closing a locked tenure
    C_ABORT,     // the CPU gave up on the cycle; waiting for the NuBus side
    C_RTERM,     // BERR+HALT asserted, waiting for AS negated
    C_RHOLD,     // HALT held until the bridge has the processor bus
    C_RETRIED    // waiting for the CPU to run the cycle again
  } st_e;

  st_e st, st_nxt;

  // Latched cycle.
  logic [31:0] a_q;
  logic [1:0]  siz_q;
  logic        rw_q;
  logic [31:0] d_q;
  logic        rmc_active, rmc_active_nxt;
  logic        done_seen, done_seen_nxt;   // the answer came while retrying
  logic        rmc_later;                  // a cycle of this RMC sequence has ended
  logic        as_q;

  // nc30_lanes on the latched cycle.
  logic [1:0]  l_tm, l_ad10;
  logic        l_dsack32;
  logic [31:0] l_nub_wdata, l_cpu_rdata;

  nc30_lanes u_lanes (
      .siz(siz_q), .a10(a_q[1:0]), .rw(rw_q),
      .tm(l_tm), .ad10(l_ad10), .dsack32(l_dsack32),
      .cpu_wdata(d_q), .nub_wdata(l_nub_wdata),
      .nub_rdata(rsp_rdata), .cpu_rdata(l_cpu_rdata));

  assign req_addr  = {a_q[31:2], l_ad10};
  assign req_tm    = l_tm;
  assign req_wdata = l_nub_wdata;

  logic sel, mb_slot;
  assign sel     = ~as_n_i & (fc_i != nc30_pkg::FC_CPU_SPACE) &
                   (a_i[31:28] >= nc30_pkg::CPU_NUBUS_MIN_A31_28);
  assign mb_slot = (a_i[31:24] == nc30_pkg::MOTHERBOARD_SLOT_A31_24);

  logic        dsack_oe_p;     // rising-edge enable
  logic        dsack_off;      // falling-edge release

  logic        latch;
  logic        req_nxt, unlock_nxt, lock_nxt;
  logic [31:0] d_nxt;
  logic        d_oe_nxt;
  logic [1:0]  dsack_nxt;
  logic        ciin_nxt;
  logic        dsack_oe_nxt;
  logic        berr_nxt;
  logic        halt_nxt;
  logic        rsp_ready;
  logic        same_cycle;

  assign rsp_ready  = done | done_seen;
  // Nothing is latched again for a re-run (the write data are already in the
  // request), so a write need not wait for its DS here.
  assign same_cycle = sel && (a_i == a_q) && (siz_i == siz_q) && (rw_i == rw_q);

  // The answer of a read request is taken, or dropped: its data are no longer
  // needed in the transceiver register.
  logic taken;
  assign taken = rw_q && (((st == C_TERM) && as_n_i) ||
                          ((st == C_WAIT) && as_n_i && rsp_ready) ||
                          ((st == C_ABORT) && rsp_ready));

  always_comb begin
    st_nxt         = st;
    rmc_active_nxt = rmc_active;
    latch          = 1'b0;
    req_nxt        = 1'b0;
    unlock_nxt     = req_unlock;
    lock_nxt       = req_lock;
    d_nxt          = d_o;
    d_oe_nxt       = d_oe;
    dsack_nxt      = dsack_n_o;
    ciin_nxt       = ciin_n_o;
    dsack_oe_nxt   = dsack_oe_p;
    berr_nxt       = berr_n_o;
    halt_nxt       = halt_n_o;
    done_seen_nxt  = done_seen | done;

    unique case (st)
      C_IDLE: begin
        if (rmc_active && rmc_n_i) begin
          // The read-modify-write sequence is over (UM 7.3.3 "negate RMC"):
          // close the tenure before anything else, even a new access.
          req_nxt        = 1'b1;
          unlock_nxt     = 1'b1;
          lock_nxt       = 1'b0;
          rmc_active_nxt = 1'b0;
          st_nxt         = C_UNLK;
        end else if (sel && mb_slot) begin
          berr_nxt = 1'b0;                            // DCDMF p33 note
          st_nxt   = C_BERR;
        end else if (sel && (rw_i || !ds_n_i)) begin
          latch          = 1'b1;
          req_nxt        = 1'b1;
          unlock_nxt     = 1'b0;
          lock_nxt       = ~rmc_n_i;
          rmc_active_nxt = rmc_active | ~rmc_n_i;
          dsack_oe_nxt   = 1'b1;                      // own the cycle: DSACK negated,
          dsack_nxt      = 2'b11;                     // CIIN asserted from now on
          ciin_nxt       = 1'b0;
          done_seen_nxt  = 1'b0;
          st_nxt         = C_WAIT;
        end
      end

      C_WAIT: begin
        if (as_n_i) begin
          dsack_nxt = 2'b11;
          ciin_nxt  = 1'b1;
          if (rsp_ready) st_nxt = C_REL;
          else           st_nxt = C_ABORT;
        end else if (retry_req && retry_ok && !rsp_ready) begin
          berr_nxt = 1'b0;                            // UM 7.5.2: BERR+HALT = retry
          halt_nxt = 1'b0;
          st_nxt   = C_RTERM;
        end else if (rsp_ready) begin
          done_seen_nxt = 1'b0;
          st_nxt = C_TERM;
          if (rsp_status == nc30_pkg::ST_COMPLETE) begin
            // UM table 7-1: DSACK1/0 = L/L 32-bit port, L/H 16-bit port.
            dsack_nxt = l_dsack32 ? 2'b00 : 2'b01;
            if (rw_q) begin
              d_nxt    = l_cpu_rdata;
              d_oe_nxt = 1'b1;
            end
          end else begin
            berr_nxt = 1'b0;                          // DCDMF p63
          end
        end
      end

      C_TERM: begin
        if (as_n_i) begin
          dsack_nxt = 2'b11;                          // negate, release at the falling edge
          d_oe_nxt  = 1'b0;
          ciin_nxt  = 1'b1;
          berr_nxt  = 1'b1;
          st_nxt    = C_REL;
        end
      end

      C_REL: begin
        dsack_oe_nxt = 1'b0;
        st_nxt       = C_IDLE;
      end

      C_BERR: begin
        if (as_n_i) begin
          berr_nxt = 1'b1;
          st_nxt   = C_IDLE;
        end
      end

      C_UNLK: begin
        if (done) st_nxt = C_IDLE;
      end

      C_ABORT: begin
        dsack_oe_nxt = 1'b0;
        if (rsp_ready) st_nxt = C_IDLE;
      end

      C_RTERM: begin
        if (as_n_i) begin
          berr_nxt  = 1'b1;
          dsack_nxt = 2'b11;
          ciin_nxt  = 1'b1;
          st_nxt    = C_RHOLD;
        end
      end

      C_RHOLD: begin
        dsack_oe_nxt = 1'b0;
        if (halt_release) begin
          halt_nxt = 1'b1;
          st_nxt   = C_RETRIED;
        end
      end

      C_RETRIED: begin
        if (same_cycle && EXT_XCVR && !rw_q && ds_n_i) begin
          // a write's data are on the pins once DS is asserted: wait for it
        end else if (same_cycle) begin
          dsack_oe_nxt = 1'b1;                        // the same cycle again
          dsack_nxt    = 2'b11;
          ciin_nxt     = 1'b0;
          st_nxt       = C_WAIT;
        end else if (sel) begin
          st_nxt = C_ABORT;                           // not what was retried
        end
      end

      default: st_nxt = C_IDLE;
    endcase
  end


  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      st         <= C_IDLE;
      rmc_active <= 1'b0;
      a_q        <= '0;
      siz_q      <= '0;
      rw_q       <= 1'b1;
      d_q        <= '0;
      req        <= 1'b0;
      req_unlock <= 1'b0;
      req_lock   <= 1'b0;
      d_o        <= '0;
      d_oe       <= 1'b0;
      dsack_n_o  <= 2'b11;
      ciin_n_o   <= 1'b1;
      dsack_oe_p <= 1'b0;
      berr_n_o   <= 1'b1;
      halt_n_o   <= 1'b1;
      done_seen  <= 1'b0;
      rmc_later  <= 1'b0;
      as_q       <= 1'b1;
      rdel       <= 1'b0;
      x_clkab_a  <= 1'b0;
      attached   <= 1'b0;
    end else begin
      st         <= st_nxt;
      rmc_active <= rmc_active_nxt;
      if (latch) begin
        a_q   <= a_i;
        siz_q <= siz_i;
        rw_q  <= rw_i;
        d_q   <= d_i;
      end
      req        <= req_nxt;
      req_unlock <= unlock_nxt;
      req_lock   <= lock_nxt;
      d_o        <= d_nxt;
      d_oe       <= d_oe_nxt;
      dsack_n_o  <= dsack_nxt;
      ciin_n_o   <= ciin_nxt;
      dsack_oe_p <= dsack_oe_nxt;
      berr_n_o   <= berr_nxt;
      halt_n_o   <= halt_nxt;
      done_seen  <= done_seen_nxt;
      if (taken) rdel <= ~rdel;
      x_clkab_a  <= latch;
      attached   <= (st_nxt == C_WAIT);        // crosses domains: from a flop
      // UM 7.5.2: only the first cycle of an RMC sequence may be retried. A
      // cycle has ended when AS rises; any cycle counts, not only ours.
      as_q       <= as_n_i;
      if (rmc_n_i)                rmc_later <= 1'b0;
      else if (!as_q && as_n_i)   rmc_later <= 1'b1;
    end
  end

  // Half a clock of active negation (UM 7.3.1 state 5): the falling edge after
  // the rising edge that saw AS negated releases DSACK and CIIN. Only one of the
  // two flops changes on any edge, so the AND does not glitch.
  always_ff @(negedge clk or negedge rst_n) begin
    if (!rst_n) dsack_off <= 1'b0;
    else        dsack_off <= (st == C_REL) || (st == C_ABORT) || (st == C_RHOLD);
  end

  assign dsack_oe = dsack_oe_p & ~dsack_off;
  assign waiting  = (st == C_WAIT);
  assign retry_ok = (st == C_WAIT) & (rmc_n_i | ~rmc_later);

endmodule
