// SPDX-License-Identifier: CERN-OHL-S-2.0
// Copyright 2026 Romain Dolbeau
// Source location: https://github.com/MelkhiorVintageComputing/NuChip30

// NuChip30 - MC68030 to NuBus host bridge
//
// The NuBus distributed arbitration logic -- IEEE 3.1.6.4.3 (fig 11), DCDMF p100
// (fig 4-2). All logical (1 = asserted). A contender drives its ID on ARB3-0 and
// stops driving each lower bit while the bus shows a higher bit it does not have:
//
//   ARB3 = ID3 & arb
//   ARB2 = ID2 & arb & (ID3 | ~ARB3)
//   ARB1 = ID1 & arb & (ID3 | ~ARB3) & (ID2 | ~ARB2)
//   ARB0 = ID0 & arb & (ID3 | ~ARB3) & (ID2 | ~ARB2) & (ID1 | ~ARB1)
//
// where the ARB on the right are the BUS lines (doc/spec.md 4 explains the
// reading). After the two-clock contest the bus carries the highest contending ID,
// and GRANT -- this module's ID is on the bus -- is sampled by the master on the
// settling sample edge.
//
// This is deliberately combinational through the bus: it is the one NuBus output
// that does not come from a flip-flop (coding standard). Only arb, the enable,
// is registered, by the master.

module nc30_arbiter (
    input  logic [3:0] id,        // this module's slot ID, logical
    input  logic       arb,       // contending
    input  logic [3:0] arb_bus,   // ARB3-0 as seen on the bus, logical
    output logic [3:0] arb_drv,   // ARB3-0 this module pulls, logical
    output logic       grant
);

  logic ok3, ok2, ok1;            // no higher bus bit this module lacks

  assign ok3 = id[3] | ~arb_bus[3];
  assign ok2 = ok3 & (id[2] | ~arb_bus[2]);
  assign ok1 = ok2 & (id[1] | ~arb_bus[1]);

  assign arb_drv[3] = arb & id[3];
  assign arb_drv[2] = arb & id[2] & ok3;
  assign arb_drv[1] = arb & id[1] & ok2;
  assign arb_drv[0] = arb & id[0] & ok1;

  assign grant = (arb_bus == id);

endmodule
