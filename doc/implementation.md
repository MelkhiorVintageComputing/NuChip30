# NuChip30 — implementation results

Measured on 2026-10-16 with Vivado 2025.2 and Quartus Prime Lite. Numbers from place
and route vary by about a nanosecond between runs (coding standard, "Two cautions");
treat the slack as a margin, not a frequency.

## Artix-7 (xc7a100tcsg324-1), `nc30_core`, out of context, routed (`make impl`)

| Clock | Constraint | Routed WNS | WHS |
|---|---|---|---|
| `clk_cpu` | 20 ns (50 MHz, the fastest 68030 grade) | +6.9 ns | +0.10 ns |
| `nub_clk` | 100 ns, 75 ns high / 25 ns low | +15.7 ns | +0.10 ns |

`nub_clk`'s tightest paths are the falling-edge input registers feeding the rising-edge
state machines: 25 ns of budget, about 9 ns used.

Utilisation: 476 slice LUTs, 559 registers (under 1 % of the part); no block RAM.

## Artix-7, `nc30_top_fpga` (pads), in context, synthesis (`make synth TOP=nc30_top_fpga`)

| Variant | LUT | FF | Post-synthesis WNS |
|---|---|---|---|
| `USE_CLKGEN=0` | 616 | 559 | `clk_cpu` +7.5 ns, `nub_clk` +15.9 ns |
| `USE_CLKGEN=0`, re-run 2026-10-17 with the `EXT_XCVR` changes in the shared units | 682 | 575 | `clk_cpu` +7.5 ns, `nub_clk` +15.6 ns |
| `USE_CLKGEN=1` | 664 | 587 | `clk_cpu` +7.5 ns, `nub_gen` +15.9 ns, `clk40` +23.6 ns |

The three-state and open-collector pins are inferred as I/O buffers (130 IBUF,
121 OBUFT). Place and route of the top waits for a board: pin locations and I/O delays
are not defined yet.

## Quartus (Cyclone V 5CSEMA5F31C6), analysis and synthesis (`make lint-quartus`)

`nc30_core` and `nc30_top_fpga` both pass, with no implicit nets; 578 registers for the
core.

## Questa

`vlog` + `vopt` accept both tops.

## External-transceiver variant (`EXT_XCVR = 1`), measured 2026-10-17

`nc30_core` with `EXT_XCVR=1`, out of context, routed (`make impl GENERICS=EXT_XCVR=1`):

| Clock | Constraint | Routed WNS | WHS |
|---|---|---|---|
| `clk_cpu` | 20 ns | +7.4 ns | +0.10 ns |
| `nub_clk` | 100 ns, 75/25 | +15.5 ns | +0.10 ns |

657 LUTs, 584 registers. Out of context every core output is kept, including the
32-bit buses the variant does not use, so this overstates it; the padded top below is
the real size.

`nc30_top_fpga_xcvr`, in context, synthesis (`make synth TOP=nc30_top_fpga_xcvr`):

| Variant | LUT | FF | Post-synthesis WNS |
|---|---|---|---|
| `USE_CLKGEN=0` | 391 | 219 | `clk_cpu` +8.2 ns, `nub_clk` +15.3 ns |
| `USE_CLKGEN=1` | 439 | 247 | `clk_cpu` +8.2 ns, `nub_gen` +15.3 ns, `clk40` +23.6 ns |

68 bonded I/Os (54 IBUF, 44 OBUFT, 12 OBUF for the transceiver controls), against 133
for `nc30_top_fpga`. The data the bridge no longer carries (D31–0 and A23–2/AD23–2,
latched for both directions) account for most of the registers saved.

Quartus (`make lint-quartus TOP=nc30_top_fpga_xcvr`): passes, 232 registers, no
implicit nets. Questa (`make lint-questa`): `nc30_top_fpga_xcvr` and `nc30_core` pass.

Board timing still to be met once there is a board (doc/design.md "Board timing"):
`x_clkab_d` clock-to-out plus trace under 5 ns at 50 MHz for card reads from STERM
ports.
