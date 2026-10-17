// SPDX-License-Identifier: CERN-OHL-S-2.0
// Copyright 2026 Romain Dolbeau
// Source location: https://github.com/MelkhiorVintageComputing/NuChip30

// NuChip30 - MC68030 to NuBus host bridge
//
// Processor-bus master: performs, on the 68030 bus, the host accesses NuBus cards
// make (DCDMF ch.1 p34, "requests the processor bus from the microprocessor and
// performs a RAM access to the same address"). clk_cpu domain.
//
// Arbitration (UM 7.7): assert BR; once BG is asserted and AS, DSACKx, STERM and
// BGACK are all negated (UM 7.7.3), assert BGACK and negate BR; drive the bus from
// the next clock. Release: three-state and negate BGACK.
//
// Cycles: 68030-shaped (UM 7.3.1, 7.3.2), on rising edges, slower than the CPU's
// own by half a clock where that is simpler: address, FC (supervisor data), SIZ,
// R/W at S0; AS (and DS for a read) and a write's data one clock later; a write's
// DS one clock after that. The termination is sampled on rising edges: DSACKx,
// STERM (32-bit port, UM 7.2.10), BERR, BERR+HALT (retry, UM 7.5.2: wait for HALT
// negated, run the cycle again). Data are latched on the falling edge after the
// termination was seen, as the 68030 does (UM 7.2.9, 7.3.4), then AS and DS are
// negated. Write data are smeared as the 68030 smears them (UM table 7-5), so a
// narrow port gets its bytes where it expects them; dynamic bus sizing (UM 7.2.1)
// runs as many cycles as the port needs for the NuBus transfer, which never
// crosses a NuBus word.
//
// Deadlock (doc/spec.md 7): if the CPU is held in a cycle waiting for NuBus
// (cpu_wait) the processor bus will not come before the NuBus transaction that
// asked for it is over. If that cycle may be retried (cpu_retry_ok) the CPU is
// made to relinquish and retry -- BR together with BERR+HALT (UM 7.5.2, 7.7.4),
// the BERR+HALT from nc30_cpu_slave on retry_req. Otherwise (an RMC sequence past
// its first cycle) the request is answered try-again-later at once, and BR is
// withdrawn if it was asserted (UM 7.7.1: "If no acknowledge is received while
// the BR is active, the processor remains bus master once BR is negated").
//
// Lock (DCDMF p104): a request with lock set keeps the bus afterwards, until a
// release request.
//
// External transceivers (EXT_XCVR = 1, doc/design.md "External transceivers"):
// A23-2 and D31-0 come from the transceivers' B->A registers (the card's address
// and write data); d_oe and mst_oe enable them. A read's data are loaded into the
// data transceivers' A->B register by x_clkab_d at the falling edge where d_cap
// would latch them. The transceivers' lanes are wired, so bytes cannot be moved:
// only a 32-bit port (DSACK1/0 = L/L or STERM) can be served, and a narrower
// answer ends the request with a bus error.

module nc30_cpu_master #(
    parameter int WATCHDOG = 1023,
    parameter bit EXT_XCVR = 1'b0
) (
    input  logic        clk,
    input  logic        rst_n,

    output logic [31:0] a_o,
    output logic [2:0]  fc_o,
    output logic [1:0]  siz_o,
    output logic        rw_o,
    output logic        as_n_o,
    output logic        ds_n_o,
    output logic        mst_oe,
    input  logic        as_n_i,
    input  logic [31:0] d_i,
    output logic [31:0] d_o,
    output logic        d_oe,
    input  logic [1:0]  dsack_n_i,
    input  logic        sterm_n_i,
    input  logic        berr_n_i,
    input  logic        halt_n_i,
    output logic        br_n_o,       // open collector
    input  logic        bg_n_i,
    input  logic        bgack_n_i,
    output logic        bgack_n_o,    // open collector

    input  logic        cpu_wait,     // the CPU is held in a cycle waiting for NuBus
    input  logic        cpu_retry_ok, // ... and that cycle may be retried
    output logic        retry_req,    // ask nc30_cpu_slave for BERR+HALT on it
    output logic        bus_owned,    // BGACK is ours

    // from nc30_nubus_slave, through nc30_hs
    input  logic        req,
    input  logic        req_release,
    input  logic        req_lock,
    input  logic [31:0] req_addr,
    input  logic [2:0]  req_size,
    input  logic        req_rw,
    input  logic [31:0] req_wdata,    // NuBus lanes
    output logic        done,
    output logic [1:0]  rsp_status,
    output logic [31:0] rsp_rdata,    // NuBus lanes

    output logic        x_clkab_d     // EXT_XCVR: load the data transceivers
);

  typedef enum logic [3:0] {
    M_IDLE,
    M_BR,        // BR asserted, waiting for the bus
    M_GO,        // BGACK asserted, start driving next
    M_S0,        // address phase
    M_S1,        // AS asserted
    M_S2,        // waiting for the termination
    M_S3,        // termination seen; data latched at this falling edge
    M_RETRY,     // waiting for HALT negated
    M_REL        // releasing the bus
  } st_e;

  st_e st, st_nxt;

  localparam logic [9:0] WD_LAST = WATCHDOG[9:0];

  logic        own, own_nxt;           // BGACK is ours
  logic [1:0]  off, off_nxt;           // current byte offset in the NuBus word
  logic [2:0]  rem, rem_nxt;           // bytes still to transfer
  logic [31:0] lanes, lanes_nxt;       // read data, NuBus lanes
  logic [1:0]  t_dsack;                // termination as seen
  logic        t_sterm, t_berr, t_halt;
  logic [9:0]  wd, wd_nxt;
  logic [31:0] d_cap;                  // falling-edge data latch

  // UM table 7-5, the write multiplexer, for the rem bytes at lanes off.. of
  // the NuBus word. OPk is the operand byte that ends up at offset k when the
  // remaining operand is right-aligned in OP0..OP3.
  function automatic logic [31:0] wmux(input logic [2:0] r, input logic [1:0] o,
                                       input logic [31:0] ln);
    logic [7:0] op0, op1, op2, op3;
    logic [1:0] i0, i1, i2, i3;
    i3  = o + r[1:0] - 2'd1;
    i2  = o + r[1:0] - 2'd2;
    i1  = o + r[1:0] - 2'd3;
    i0  = o;                           // only used when r = 4, o = 0
    op3 = ln[8 * i3 +: 8];
    op2 = ln[8 * i2 +: 8];
    op1 = ln[8 * i1 +: 8];
    op0 = ln[8 * i0 +: 8];
    case (r)
      3'd1:    wmux = {op3, op3, op3, op3};
      3'd2:    wmux = o[0] ? {op2, op2, op3, op2} : {op2, op3, op2, op3};
      3'd3: begin
        case (o)
          2'd0:    wmux = {op1, op2, op3, op3};
          2'd1:    wmux = {op1, op1, op2, op3};
          2'd2:    wmux = {op1, op2, op1, op2};
          default: wmux = {op1, op1, op2, op1};
        endcase
      end
      default: begin
        case (o)
          2'd0:    wmux = {op0, op1, op2, op3};
          2'd1:    wmux = {op0, op0, op1, op2};
          2'd2:    wmux = {op0, op1, op0, op1};
          default: wmux = {op0, op0, op1, op0};
        endcase
      end
    endcase
  endfunction

  // Port width from the termination (UM table 7-1; STERM is 32-bit only).
  logic [2:0] port;
  logic [2:0] room, step;
  always_comb begin
    if (t_sterm)                port = 3'd4;
    else if (t_dsack == 2'b00)  port = 3'd4;
    else if (t_dsack == 2'b01)  port = 3'd2;
    else                        port = 3'd1;
    if (port == 3'd4)      room = 3'd4 - {1'b0, off};
    else if (port == 3'd2) room = off[0] ? 3'd1 : 3'd2;
    else                   room = 3'd1;
    step = (rem < room) ? rem : room;
  end

  // Read bytes the cycle delivered, into their lanes (UM table 7-4).
  logic [31:0] lanes_rd;
  logic [2:0]  first, last1;           // lanes first .. last1-1 are delivered
  assign first = {1'b0, off};
  assign last1 = {1'b0, off} + step;
  always_comb begin
    lanes_rd = lanes;
    for (int k = 0; k < 4; k++) begin
      if (3'(k) >= first && 3'(k) < last1) begin
        if (port == 3'd4)           lanes_rd[8 * k +: 8] = d_cap[31 - 8 * k -: 8];
        else if (port == 3'd2 && k[0]) lanes_rd[8 * k +: 8] = d_cap[23:16];
        else                        lanes_rd[8 * k +: 8] = d_cap[31:24];
      end
    end
  end

  logic        term_now;
  assign term_now = ~sterm_n_i | (dsack_n_i != 2'b11) | ~berr_n_i;

  logic [31:0] a_nxt, d_nxt;
  logic [1:0]  siz_nxt;
  logic        rw_nxt, as_nxt, ds_nxt, mst_oe_nxt, d_oe_nxt;
  logic        br_nxt, bgack_nxt;
  logic        done_nxt;
  logic [1:0]  status_nxt;
  logic        capture_term;

  always_comb begin
    st_nxt       = st;
    own_nxt      = own;
    off_nxt      = off;
    rem_nxt      = rem;
    lanes_nxt    = lanes;
    wd_nxt       = '0;
    a_nxt        = a_o;
    siz_nxt      = siz_o;
    rw_nxt       = rw_o;
    as_nxt       = as_n_o;
    ds_nxt       = ds_n_o;
    mst_oe_nxt   = mst_oe;
    d_nxt        = d_o;
    d_oe_nxt     = d_oe;
    br_nxt       = br_n_o;
    bgack_nxt    = bgack_n_o;
    done_nxt     = 1'b0;
    status_nxt   = rsp_status;
    capture_term = 1'b0;

    unique case (st)
      M_IDLE: begin
        if (req) begin
          off_nxt   = req_addr[1:0];
          rem_nxt   = req_size;
          lanes_nxt = '0;
          if (req_release) begin
            done_nxt   = 1'b1;
            status_nxt = nc30_pkg::ST_COMPLETE;
            if (own) st_nxt = M_REL;
          end else if (own) begin
            st_nxt = M_S0;
          end else if (cpu_wait && !cpu_retry_ok) begin
            done_nxt   = 1'b1;                     // deadlock rule, no retry allowed
            status_nxt = nc30_pkg::ST_TRYAGAIN;
          end else begin
            br_nxt = 1'b0;
            st_nxt = M_BR;
          end
        end
      end

      M_BR: begin
        if (cpu_wait && !cpu_retry_ok) begin
          br_nxt     = 1'b1;                       // withdraw (UM 7.7.1)
          done_nxt   = 1'b1;
          status_nxt = nc30_pkg::ST_TRYAGAIN;
          st_nxt     = M_IDLE;
        end else if (!bg_n_i && as_n_i && dsack_n_i == 2'b11 && sterm_n_i && bgack_n_i) begin
          bgack_nxt = 1'b0;                        // UM 7.7.3
          br_nxt    = 1'b1;
          own_nxt   = 1'b1;
          st_nxt    = M_GO;
        end
      end

      M_GO: begin
        st_nxt = M_S0;
      end

      M_S0: begin
        a_nxt      = {req_addr[31:2], off};
        siz_nxt    = rem[1:0];                     // UM table 7-2: 4 bytes = 00
        rw_nxt     = req_rw;
        as_nxt     = 1'b1;
        ds_nxt     = 1'b1;
        mst_oe_nxt = 1'b1;
        st_nxt     = M_S1;
      end

      M_S1: begin
        as_nxt = 1'b0;
        if (req_rw) ds_nxt = 1'b0;
        else begin
          d_nxt    = wmux(rem, off, req_wdata);
          d_oe_nxt = 1'b1;
        end
        st_nxt = M_S2;
      end

      M_S2: begin
        ds_nxt = 1'b0;                             // a write's DS, one clock after AS
        wd_nxt = wd + 10'd1;
        if (term_now) begin
          capture_term = 1'b1;
          st_nxt       = M_S3;
        end else if (wd == WD_LAST) begin
          // Nobody answers: give up as a bus error, rather than hold the bus.
          as_nxt     = 1'b1;
          ds_nxt     = 1'b1;
          d_oe_nxt   = 1'b0;
          done_nxt   = 1'b1;
          status_nxt = nc30_pkg::ST_ERROR;
          st_nxt     = M_REL;
        end
      end

      M_S3: begin
        // d_cap was latched at the falling edge just past; BERR/HALT may also
        // arrive late, a clock after DSACK (UM 7.5.1).
        as_nxt   = 1'b1;
        ds_nxt   = 1'b1;
        d_oe_nxt = 1'b0;
        if ((t_berr || !berr_n_i) && (t_halt || !halt_n_i)) begin
          st_nxt = M_RETRY;
        end else if (t_berr || !berr_n_i || (EXT_XCVR && port != 3'd4)) begin
          done_nxt   = 1'b1;
          status_nxt = nc30_pkg::ST_ERROR;
          if (req_lock) st_nxt = M_IDLE;
          else          st_nxt = M_REL;
        end else begin
          lanes_nxt = lanes_rd;
          off_nxt   = off + step[1:0];
          rem_nxt   = rem - step;
          if (rem == step) begin
            done_nxt   = 1'b1;
            status_nxt = nc30_pkg::ST_COMPLETE;
            if (req_lock) st_nxt = M_IDLE;
            else          st_nxt = M_REL;
          end else begin
            st_nxt = M_S0;
          end
        end
      end

      M_RETRY: begin
        if (halt_n_i) st_nxt = M_S0;              // UM 7.5.2
      end

      M_REL: begin
        mst_oe_nxt = 1'b0;
        bgack_nxt  = 1'b1;
        own_nxt    = 1'b0;
        st_nxt     = M_IDLE;
      end

      default: st_nxt = M_IDLE;
    endcase
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      st         <= M_IDLE;
      own        <= 1'b0;
      off        <= '0;
      rem        <= 3'd4;
      lanes      <= '0;
      wd         <= '0;
      t_dsack    <= 2'b11;
      t_sterm    <= 1'b0;
      t_berr     <= 1'b0;
      t_halt     <= 1'b0;
      a_o        <= '0;
      fc_o       <= nc30_pkg::FC_SUPER_DATA;
      siz_o      <= '0;
      rw_o       <= 1'b1;
      as_n_o     <= 1'b1;
      ds_n_o     <= 1'b1;
      mst_oe     <= 1'b0;
      d_o        <= '0;
      d_oe       <= 1'b0;
      br_n_o     <= 1'b1;
      bgack_n_o  <= 1'b1;
      done       <= 1'b0;
      rsp_status <= nc30_pkg::ST_COMPLETE;
    end else begin
      st         <= st_nxt;
      own        <= own_nxt;
      off        <= off_nxt;
      rem        <= rem_nxt;
      lanes      <= lanes_nxt;
      wd         <= wd_nxt;
      if (capture_term) begin
        t_dsack <= dsack_n_i;
        t_sterm <= ~sterm_n_i;
        t_berr  <= ~berr_n_i;
        t_halt  <= ~halt_n_i;
      end
      a_o        <= a_nxt;
      fc_o       <= nc30_pkg::FC_SUPER_DATA;
      siz_o      <= siz_nxt;
      rw_o       <= rw_nxt;
      as_n_o     <= as_nxt;
      ds_n_o     <= ds_nxt;
      mst_oe     <= mst_oe_nxt;
      d_o        <= d_nxt;
      d_oe       <= d_oe_nxt;
      br_n_o     <= br_nxt;
      bgack_n_o  <= bgack_nxt;
      done       <= done_nxt;
      rsp_status <= status_nxt;
    end
  end

  always_ff @(negedge clk or negedge rst_n) begin
    if (!rst_n) begin
      d_cap     <= '0;
      x_clkab_d <= 1'b0;
    end else begin
      if (st == M_S3) d_cap <= d_i;
      x_clkab_d <= (st == M_S3) & req_rw;
    end
  end

  assign rsp_rdata = lanes;
  assign bus_owned = own;
  // While contending, any CPU cycle held waiting for NuBus is retried.
  assign retry_req = (st == M_BR) & cpu_wait & cpu_retry_ok;

endmodule
