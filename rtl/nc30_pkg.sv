// SPDX-License-Identifier: CERN-OHL-S-2.0
// Copyright 2026 Romain Dolbeau
// Source location: https://github.com/MelkhiorVintageComputing/NuChip30

// NuChip30 - MC68030 to NuBus host bridge
//
// Protocol constants, transcribed once with their citation.
//
// Every NuBus line is active low at the connector (IEEE 3.2.2.1, table 5). Inside
// the design they are carried LOGICALLY: 1 means asserted (electrically low). The
// inversion happens exactly once, at the pins, where the names carry _n. All the
// encodings below are logical, written in pin order {TM1, TM0} and {AD1, AD0}.

package nc30_pkg;

  // -------------------------------------------------------------------------
  // Start cycle -- IEEE 3.1.3.1 table 1, DCDMF p57 table 3-1.
  //
  // TM1 asserted = write, TM0 asserted = byte. With TM0 asserted AD1:AD0 is the
  // byte number. With TM0 unasserted AD1:AD0 is 00 word, 01 halfword 0,
  // 11 halfword 1, 10 block -- i.e. a halfword is addressed as (its address | 1).
  // DCDMF p225-226 works an example: halfword-0 write is /TM1 /TM0 /AD1 /AD0 =
  // L H H L, logical 1 0 0 1.
  // -------------------------------------------------------------------------
  localparam logic       TM1_WRITE   = 1'b1;
  localparam logic       TM0_BYTE    = 1'b1;
  localparam logic [1:0] AD10_WORD   = 2'b00;
  localparam logic [1:0] AD10_HALF0  = 2'b01;
  localparam logic [1:0] AD10_BLOCK  = 2'b10;
  localparam logic [1:0] AD10_HALF1  = 2'b11;

  // -------------------------------------------------------------------------
  // Ack cycle status -- IEEE 3.1.3.3 table 2, DCDMF p63 table 3-2.
  // -------------------------------------------------------------------------
  localparam logic [1:0] ST_COMPLETE = 2'b11;   // L L
  localparam logic [1:0] ST_ERROR    = 2'b10;   // L H
  localparam logic [1:0] ST_TIMEOUT  = 2'b01;   // H L
  localparam logic [1:0] ST_TRYAGAIN = 2'b00;   // H H

  // -------------------------------------------------------------------------
  // Attention cycle (START and ACK together) -- IEEE 3.1.5 table 4, DCDMF p64
  // table 3-3. HH is "attention-cache" in NuBus'90 and reserved in 1987; both
  // reserved codes restart arbitration and leave a resource lock alone (IEEE
  // 3.1.5.3).
  // -------------------------------------------------------------------------
  localparam logic [1:0] ATT_NULL    = 2'b11;   // L L
  localparam logic [1:0] ATT_RSVD_LH = 2'b10;   // L H
  localparam logic [1:0] ATT_LOCK    = 2'b01;   // H L  attention-resource-lock
  localparam logic [1:0] ATT_RSVD_HH = 2'b00;   // H H

  // -------------------------------------------------------------------------
  // Timeout -- IEEE 3.1.3.3.3: "If a period of 256 cycles have elapsed since a
  // start cycle, and there has been no corresponding ack cycle, then the bus
  // timeout logic shall assume the role of the slave". A slave must answer
  // within 255 cycles (IEEE 3.1.3.3); DCDMF p63 gives 256 periods, 25.6 us.
  // -------------------------------------------------------------------------
  localparam int TIMEOUT_CYCLES = 256;

  // -------------------------------------------------------------------------
  // Host address map -- DCDMF ch.1 p32-34, ch.7 tables 7-2..7-4.
  //
  // CPU -> NuBus: physical $6000_0000..$FFFF_FFFF is NuBus, same address.
  // $F0xx_xxxx is the main logic board's own slot space: bus error at once, no
  // NuBus transaction (DCDMF p33 note).
  //
  // NuBus -> host: $0000_0000..$3FFF_FFFF is RAM at the same address;
  // $F080_0000..$F0FF_FFFF is ROM at $4xxx_xxxx; $F000_0000..$F07F_FFFF is
  // processor-bus I/O at $5xxx_xxxx, "not intended for normal use" (DCDMF p34).
  // -------------------------------------------------------------------------
  localparam logic [3:0] CPU_NUBUS_MIN_A31_28 = 4'h6;
  localparam logic [7:0] MOTHERBOARD_SLOT_A31_24 = 8'hF0;

  // DCDMF table 7-3 p135: NuBus $F080_0000..$F0FF_FFFF is the ROM, aliased over
  // processor $4000_0000..$4FFF_FFFF; ch.1 p34 places it at $4x80_0000..$4xFF_FFFF.
  // The bridge uses the alias with x = 0. NuBus $F000_0000..$F07F_FFFF is I/O,
  // aliased over $5000_0000..$5FFF_FFFF ("do not access from a slot card").
  localparam logic [7:0] HOST_ROM_A31_24 = 8'h40;
  localparam logic [7:0] HOST_IO_A31_24  = 8'h50;

  // MC68030 function code for CPU space -- UM 4.2 / 7.1.2: never a memory access.
  localparam logic [2:0] FC_CPU_SPACE = 3'b111;
  // Function code the bridge uses when it masters the processor bus on behalf of
  // a NuBus card: supervisor data (UM table 4-1).
  localparam logic [2:0] FC_SUPER_DATA = 3'b101;

endpackage
