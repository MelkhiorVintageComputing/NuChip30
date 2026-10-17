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

## Spartan-7 xc7s6csga225-1, `nc30_top_fpga_xcvr`, in context, routed (2026-10-17)

`make impl TOP=nc30_top_fpga_xcvr XPART=xc7s6csga225-1 [GENERICS=USE_CLKGEN=1]`. The
smallest Spartan-7. No board yet: the placer chooses the pins, every pin is
LVCMOS33, and the transceiver controls are FAST slew, 16 mA
(`scripts/nc30_top_fpga_xcvr.tcl`).

| Variant | Slice LUTs | Registers | Bonded IOB | Routed WNS |
|---|---|---|---|---|
| `USE_CLKGEN=0` | 334 (9 %) | 219 | 68 of 100 | `clk_cpu` +6.5 ns (50 MHz), `nub_clk` +15.4 ns |
| `USE_CLKGEN=1` | 369 (10 %) | 248 | 70 of 100 | `clk_cpu` +4.9 ns, `nub_gen` +15.9 ns, `clk40` +23.6 ns |

The `clk_cpu` slack of the `USE_CLKGEN=1` run moves between +4.9 and +7.5 ns from run
to run, as the placer picks different pins. Every clock input sits on the P side of
an MRCC or SRCC pair, the 7-series rule for a single-ended clock; `impl.tcl` checks
this after placement and fails otherwise:

| Variant | Clock inputs |
|---|---|
| `USE_CLKGEN=0` | `clk_cpu` R13 (IO_L12P_T1_MRCC_14), `nub_clk` P14 (IO_L11P_T1_SRCC_14) |
| `USE_CLKGEN=1` | `clk_cpu` N12 (IO_L14P_T2_SRCC_14), `clk40` P14 (IO_L11P_T1_SRCC_14) |

All hold slacks are ≥ +0.12 ns. There are no critical warnings. The only checks
left unconstrained are the pins' input and output delays, which wait for a board.

**Clock-to-pad of the transceiver controls**, from the clock pin to the pad, slow
corner / fast corner. Measured with a zero output delay on the routed `USE_CLKGEN=0`
design; the clock pin is placer-chosen.

| Pin | -1 | -2 |
|---|---|---|
| `x_clkab_d` (flip-flop in the IOB) | 8.65 / 2.77 ns | 7.71 / 2.77 ns |
| `x_clkab_a` | 11.0 / 3.4 ns | |
| `x_oeba_d_n` | 12.1 / 3.5 ns | |
| `x_clkba_d`, `x_clkba_a` | 11.9, 11.6 / 3.6, 3.5 ns | |
| `x_oeab_d` | 11.7 / 3.6 ns | |

`x_clkab_d` is the one with a hard limit: for a card read from a synchronous
(STERM) port it must stay under EC #30 less the '651's 1 ns hold. That limit is
5 ns at 50 MHz, 7 ns at 25 MHz (the IIci) and 11 ns at 20 MHz. Of its 8.65 ns,
5.2 ns are clock insertion (IBUF 1.5 ns, route to BUFG 1.9 ns, BUFG to the IOB
1.7 ns) and 3.5 ns the IOB flip-flop and the output buffer. The clock already
comes in on an MRCC P pin, so the 1.9 ns is the dedicated route to the BUFGs, not
a misplaced pin. As built, therefore,
STERM card reads meet the 68030's hold only at 20 MHz and below. DSACK memory, the
IIcx's, has no such limit. Ways to close it, none taken yet:
- an MMCM/PLL deskewing `clk_cpu` (zero-delay feedback), which removes most of the
  5.2 ns. This is a vendor primitive, so it would go in the vendor top only;
- an external gate making CLKAB of the data pair from the 68030's CLK and an enable
  from the FPGA, set up half a clock earlier.
The other controls are timed against 25 ns or more and are comfortable.

## Spartan-7 xc7s6csga225-1, `nc30_top_xc7_xcvr` (MMCM clocking), routed (2026-10-17)

`make impl TOP=nc30_top_xc7_xcvr XPART=xc7s6csga225-1 [GENERICS=CPU_PERIOD_NS=20.0]`.
Oscillator at 40 MHz. The pins are placer-chosen, with clock inputs on MRCC/SRCC P
pins (`clk_cpu` F4, IO_L11P_T1_SRCC_34; `clk_osc` N12, IO_L14P_T2_SRCC_14).

| 68030 clock | Slice LUTs | Registers | IOB | BUFG | MMCM | Routed WNS |
|---|---|---|---|---|---|---|
| 25 MHz (40 ns) | 367 | 244 | 70 | 3 | 2 of 2 | CPU +14.2 ns, NuBus +20.6 ns |
| 50 MHz (20 ns) | 368 | 244 | 70 | 3 | 2 of 2 | CPU +4.2 ns, NuBus +15.1 ns |

All hold slacks are ≥ +0.12 ns. There are no critical warnings.

`scripts/nc30_top_xc7_xcvr_post.tcl` reports, after routing (slow / fast corner):

| Output | Measured from | 25 MHz | 50 MHz |
|---|---|---|---|
| `x_clkab_d` | 68030 CLK pin, falling edge | 2.70 / 0.74 ns (limit 7 ns) | 2.71 / 0.74 ns (limit 5 ns) |
| `x_clkab_a` | CLK pin | 5.98 / 1.84 ns | 5.98 / 1.84 ns |
| `x_oeba_d_n`, `x_oeba_a_n` | CLK pin | 8.29, 7.86 / 2.4, 2.6 ns | 7.55, 7.76 / 2.4, 2.6 ns |
| `/CLK` pin | internal NuBus clock | 10.19 / 3.23 ns | same |
| `x_clkba_d`, `x_clkba_a` | `/CLK` pin, falling edge | 3.59, 3.73 / 1.2 ns | 3.70, 3.63 / 1.2 ns |
| `x_oeab_d`, `x_oeab_a`, `x_sab_d` | `/CLK` pin, rising edge | 3.96, 3.00, 3.35 / 1.1–1.4 ns | 4.14, 2.85, 3.04 / 1.0–1.4 ns |
| `/START`, `/ACK`, `/TM0`, `/AD24`, `/RQST` | `/CLK` pin, rising edge | 3.1, 3.3, 5.0, 4.0, 3.3 / 0.6–1.1 ns | 3.1, 3.4, 4.9, 3.8, 2.7 / 0.5–1.3 ns |

So `x_clkab_d` now meets EC #30 less the '651's hold at 50 MHz, with 2.3 ns left for
the board trace (it was 8.65 ns without the MMCM). The NuBus-side outputs follow the
`/CLK` edges at the pins by a few ns.

Simulation of the same top with Xilinx's models (`make sim-xc7`, and with
`XC7_CPU_PERIOD=20.0`): `cpu2nubus_tb`, `nubus2cpu_tb` and `stress_tb` pass at 25 and
50 MHz. Both MMCMs lock at 5.6 µs, `/CLK` is 100 ns with 75 ns high, and the core's
`clk_cpu` rises with the 68030's CLK pin.
