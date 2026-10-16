// SPDX-License-Identifier: CERN-OHL-S-2.0
// Copyright 2026 Romain Dolbeau
// Source location: https://github.com/MelkhiorVintageComputing/NuChip30

// m68030_tables.svh -- MC68030 data-path tables, `include inside a module.

// UM table 7-5 (transcribed from the page image, section 7 p7-11): which
// remaining-operand byte OPn the CPU drives on each of D31:24, D23:16, D15:8,
// D7:0 for a write. opv packs OP0..OP3 (OPk in opv[8k+:8]); for s remaining
// bytes the valid ones are OP(4-s)..OP3. 8'hEE marks the bytes the table stars
// ("output but never used").
function automatic logic [31:0] m68030_wmux(input int s, input int o, input logic [31:0] opv);
  logic [7:0] b3, b2, b1, b0;
  logic [7:0] op [0:3];
  for (int i = 0; i < 4; i++) op[i] = opv[8 * i +: 8];
  case (s)
    1: begin b3 = op[3]; b2 = op[3]; b1 = op[3]; b0 = op[3]; end
    2: if (o % 2 == 0) begin b3 = op[2]; b2 = op[3]; b1 = op[2]; b0 = op[3]; end
       else            begin b3 = op[2]; b2 = op[2]; b1 = op[3]; b0 = op[2]; end
    3: case (o)
         0: begin b3 = op[1]; b2 = op[2]; b1 = op[3]; b0 = 8'hEE; end
         1: begin b3 = op[1]; b2 = op[1]; b1 = op[2]; b0 = op[3]; end
         2: begin b3 = op[1]; b2 = op[2]; b1 = op[1]; b0 = op[2]; end
         default: begin b3 = op[1]; b2 = op[1]; b1 = 8'hEE; b0 = op[1]; end
       endcase
    default: case (o)
         0: begin b3 = op[0]; b2 = op[1]; b1 = op[2]; b0 = op[3]; end
         1: begin b3 = op[0]; b2 = op[0]; b1 = op[1]; b0 = op[2]; end
         2: begin b3 = op[0]; b2 = op[1]; b1 = op[0]; b0 = op[1]; end
         default: begin b3 = op[0]; b2 = op[0]; b1 = 8'hEE; b0 = op[0]; end
       endcase
  endcase
  return {b3, b2, b1, b0};
endfunction

// Where the CPU reads the byte at address a from, for a port of the given width
// (UM table 7-4, fig 7-4): a 32-bit port puts offset k on D[31-8k -: 8]; a 16-bit
// port uses D31:16 (even address on D31:24); an 8-bit port uses D31:24.
// Only A1:A0 matter; taking them as logic keeps a $Fxxx_xxxx address from
// becoming a negative int.
function automatic logic [7:0] m68030_rbyte(input int port, input logic [31:0] a, input logic [31:0] d);
  if (port == 4)      return d[8 * (3 - a[1:0]) +: 8];
  else if (port == 2) return (a[0] == 1'b0) ? d[31:24] : d[23:16];
  else                return d[31:24];
endfunction
