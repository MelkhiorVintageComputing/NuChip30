// SPDX-License-Identifier: CERN-OHL-S-2.0
// Copyright 2026 Romain Dolbeau
// Source location: https://github.com/MelkhiorVintageComputing/NuChip30

// NuChip30 - MC68030 to NuBus host bridge
//
// Toggle request/acknowledge handshake between two asynchronous clock domains,
// for a bundle of data held stable by its owner (bundled data):
//
//   side A pulses a_req with its request registers already loaded, and keeps
//   them unchanged until a_done pulses;
//   side B sees b_req pulse two or three clk_b edges later, reads the request
//   registers (stable for at least one whole clk_b period by then), does the work,
//   loads its response registers and pulses b_done, keeping them unchanged until
//   the next b_req;
//   side A sees a_done two or three clk_a edges later and reads the response.
//
// Only the two toggles cross through synchronisers; the data never do.

module nc30_hs (
    input  logic clk_a,
    input  logic rst_a_n,
    input  logic a_req,       // pulse: request registers are loaded
    output logic a_done,      // pulse: response registers are valid

    input  logic clk_b,
    input  logic rst_b_n,
    output logic b_req,       // pulse: a request is waiting
    input  logic b_done       // pulse: response registers are loaded
);

  logic req_tgl, ack_tgl;
  logic req_b, ack_a;
  logic req_seen, ack_seen;

  always_ff @(posedge clk_a or negedge rst_a_n) begin
    if (!rst_a_n) req_tgl <= 1'b0;
    else if (a_req) req_tgl <= ~req_tgl;
  end

  nc30_sync u_req_sync (.clk(clk_b), .rst_n(rst_b_n), .d(req_tgl), .q(req_b));

  always_ff @(posedge clk_b or negedge rst_b_n) begin
    if (!rst_b_n) begin
      req_seen <= 1'b0;
      ack_tgl  <= 1'b0;
    end else begin
      req_seen <= req_b;
      if (b_done) ack_tgl <= ~ack_tgl;
    end
  end

  assign b_req = req_b ^ req_seen;

  nc30_sync u_ack_sync (.clk(clk_a), .rst_n(rst_a_n), .d(ack_tgl), .q(ack_a));

  always_ff @(posedge clk_a or negedge rst_a_n) begin
    if (!rst_a_n) ack_seen <= 1'b0;
    else          ack_seen <= ack_a;
  end

  assign a_done = ack_a ^ ack_seen;

endmodule
