// SPDX-License-Identifier: CERN-OHL-S-2.0
// Copyright 2026 Romain Dolbeau
// Source location: https://github.com/MelkhiorVintageComputing/NuChip30

// NuChip30 - MC68030 to NuBus host bridge
//
// MC68030 cycle -> NuBus transfer: which NuBus transaction serves one 68030 bus
// cycle, which DSACK answers it, and the byte-lane wiring. Purely combinational.
// doc/spec.md section 6 is the specification; lanes_tb checks it exhaustively.
//
// Transfer choice (DCDMF p93-94, doc/spec.md 6.2), offset o = A1:A0, remaining
// size s (UM table 7-2: SIZ 01 = 1, 10 = 2, 11 = 3, 00 = 4):
//
//   read,  natural (byte; halfword at 0/2; word at 0)  -> that transfer,  DSACK32
//   read,  anything else                               -> word read,      DSACK32
//   write, word at 0                                   -> word write,     DSACK32
//   write, s = 1                                       -> byte o,         DSACK32
//   write, s >= 2, o even                              -> halfword o/2,   DSACK16
//   write, s >= 2, o odd                               -> byte o,         DSACK16
//
// "Nonaligned reads are mapped into NuBus word (32 bit) reads" (DCDMF p93) and
// with a 32-bit DSACK the CPU takes every byte it wanted from that word. "The
// computer-to-NuBus interface responds to off-boundary microprocessor requests
// with /DSACK signals that tell the processor that the bus is only 16 bits wide"
// (DCDMF p93), which splits a nonaligned write into exactly the byte / halfword /
// byte pieces of DCDMF p94. With a 16-bit DSACK the CPU counts 2 bytes done at an
// even address and 1 at an odd one (UM 7.2.1) -- exactly what was written.
//
// Lanes (DCDMF fig 1-8 p33, fig 7-2 p138; IEEE appendix A9): byte addresses are
// preserved. The 68030 puts the byte at offset k on D[31-8k -: 8] for a 32-bit port
// (UM fig 7-4), and smears every byte it writes so that position is always valid
// (UM table 7-5). NuBus carries byte k on lane k = AD[8k+7:8k] (IEEE 3.1.3.1).
// Hence the fixed swap D31-24 <-> AD7-0 ... D7-0 <-> AD31-24, in both directions.
//
// All NuBus values here are logical (1 = asserted); for AD that is the data or
// address bit itself.

module nc30_lanes (
    input  logic [1:0]  siz,        // SIZ1:SIZ0
    input  logic [1:0]  a10,        // A1:A0
    input  logic        rw,         // 1 = read
    output logic [1:0]  tm,         // start-cycle {TM1, TM0}, logical
    output logic [1:0]  ad10,       // start-cycle {AD1, AD0}, logical
    output logic        dsack32,    // 1: answer as a 32-bit port, 0: as a 16-bit port
    input  logic [31:0] cpu_wdata,  // D31-0 from the CPU
    output logic [31:0] nub_wdata,  // AD31-0 to NuBus
    input  logic [31:0] nub_rdata,  // AD31-0 from NuBus
    output logic [31:0] cpu_rdata   // D31-0 to the CPU
);

  // A request is "natural" when it is exactly one NuBus transfer (DCDMF p93).
  logic natural;
  logic is_byte;     // s = 1
  logic is_word;     // s = 2
  logic is_long;     // s = 4

  assign is_byte = (siz == 2'b01);
  assign is_word = (siz == 2'b10);
  assign is_long = (siz == 2'b00);
  assign natural = is_byte | (is_word & ~a10[0]) | (is_long & (a10 == 2'b00));

  always_comb begin
    tm[1]   = ~rw;                         // IEEE table 1: TM1 asserted = write
    tm[0]   = 1'b0;
    ad10    = nc30_pkg::AD10_WORD;
    dsack32 = 1'b1;
    if (rw) begin
      // Reads: always answered as a 32-bit port.
      if (natural & is_byte) begin
        tm[0] = nc30_pkg::TM0_BYTE;
        ad10  = a10;                       // byte number = offset
      end else if (natural & is_word) begin
        ad10  = a10[1] ? nc30_pkg::AD10_HALF1 : nc30_pkg::AD10_HALF0;
      end
      // else word read (natural long, or every nonaligned case)
    end else begin
      if (is_long & (a10 == 2'b00)) begin
        ad10    = nc30_pkg::AD10_WORD;
      end else if (is_byte) begin
        tm[0]   = nc30_pkg::TM0_BYTE;
        ad10    = a10;
      end else if (~a10[0]) begin
        ad10    = a10[1] ? nc30_pkg::AD10_HALF1 : nc30_pkg::AD10_HALF0;
        dsack32 = 1'b0;
      end else begin
        tm[0]   = nc30_pkg::TM0_BYTE;
        ad10    = a10;
        dsack32 = 1'b0;
      end
    end
  end

  // The fixed byte-address-preserving swap.
  assign nub_wdata = {cpu_wdata[7:0], cpu_wdata[15:8], cpu_wdata[23:16], cpu_wdata[31:24]};
  assign cpu_rdata = {nub_rdata[7:0], nub_rdata[15:8], nub_rdata[23:16], nub_rdata[31:24]};

endmodule
