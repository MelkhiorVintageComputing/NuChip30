# NuChip30 — core pins (`nc30_core`)

Conventions (coding standard):

- **Three-state pins** are split into `x_i` (what the pad sees), `x_o` (what the core
  would drive) and an `_oe` (active high: the core drives). Several pins may share one
  `_oe`, listed below.
- **Open-collector pins** are `x_n_i` / `x_n_o`: `x_n_o == 0` pulls the line low,
  `x_n_o == 1` releases it (the wrapper drives `'z`). There is no `_oe`.
- `_n` means active low *at the pin*. Inside the core NuBus signals are logical
  (1 = asserted); the inversion is at the port.
- Because `x_i` is the pad, it includes the core's own drive: the core sees its own
  `/ACK` from the timeout, its own `/START`, and so on, exactly as the bus does.

## Common

| Pin | Dir | Function |
|---|---|---|
| `rst_n` | in | initialisation (not a bus pin); asynchronous assert, released per domain by `nc30_rst_sync` |

## MC68030 side (domain `clk_cpu`)

| Pin(s) | Dir | Kind | Function |
|---|---|---|---|
| `clk_cpu` | in | clock | the MC68030 CLK |
| `a_i`/`a_o` [31:0] | io | 3-state, `mst_oe` | address |
| `fc_i`/`fc_o` [2:0] | io | 3-state, `mst_oe` | function code |
| `siz_i`/`siz_o` [1:0] | io | 3-state, `mst_oe` | transfer size |
| `rw_i`/`rw_o` | io | 3-state, `mst_oe` | R/W (1 = read) |
| `as_n_i`/`as_n_o` | io | 3-state, `mst_oe` | address strobe |
| `ds_n_i`/`ds_n_o` | io | 3-state, `mst_oe` | data strobe |
| `mst_oe` | out | | the bridge masters the processor bus (for a NuBus card) |
| `d_i`/`d_o` [31:0], `d_oe` | io | 3-state | data |
| `rmc_n_i` | in | | read-modify-write cycle |
| `dsack_n_i`/`dsack_n_o` [1:0] | io | 3-state, `dsack_oe` | DSACK1/0 (in: as master; out: as slave) |
| `ciin_n_o` | out | 3-state, `dsack_oe` | cache inhibit in — asserted on every cycle the bridge answers |
| `dsack_oe` | out | | the bridge answers a CPU cycle |
| `sterm_n_i` | in | | synchronous termination, when the bridge is master |
| `berr_n_i`/`berr_n_o` | io | open collector | bus error |
| `halt_n_i`/`halt_n_o` | io | open collector | halt (retry when with BERR) |
| `br_n_o` | out | open collector | bus request |
| `bg_n_i` | in | | bus grant |
| `bgack_n_i`/`bgack_n_o` | io | open collector | bus grant acknowledge |

## NuBus side (domain `nub_clk`)

| Pin(s) | Dir | Kind | Function |
|---|---|---|---|
| `nub_clk` | in | clock | `/CLK` — rising edge drives, falling edge samples |
| `nub_reset_n_i` | in | | `/RESET` |
| `nub_id_n_i` [3:0] | in | strap | `/ID3–0` of the bridge's slot (0 on a Mac: all high) |
| `nub_ad_n_i`/`nub_ad_n_o` [31:0], `nub_ad_oe` | io | 3-state | `/AD31–0` |
| `nub_tm_n_i`/`nub_tm_n_o` [1:0], `nub_tm_oe` | io | 3-state | `/TM1–0` |
| `nub_start_n_i`/`nub_start_n_o`, `nub_start_oe` | io | 3-state | `/START` |
| `nub_ack_n_i`/`nub_ack_n_o`, `nub_ack_oe` | io | 3-state | `/ACK` |
| `nub_rqst_n_i`/`nub_rqst_n_o` | io | open collector | `/RQST` |
| `nub_arb_n_i`/`nub_arb_n_o` [3:0] | io | open collector | `/ARB3–0` |

`/SP`, `/SPV`, `/NMRQ`, `/PFW` are not connected (doc/spec.md §1–2).

## External transceivers (`EXT_XCVR = 1`; unused otherwise)

The controls of the four 74ACT16651s of the external-transceiver variant (doc/design.md
"External transceivers", doc/spec.md §8). Suffix `_a`: the address pair (A23–2 ↔
`/AD23–2`); `_d`: the data pair (D31–0 ↔ `/AD31–0`). All come from flip-flops, except
the two `x_clkba_*`, each the XOR of a falling- and a rising-edge flop (`nc30_capwin`).

| Pin | Domain | Drives the transceivers' | When |
|---|---|---|---|
| `x_oeab_a` | `nub_clk` | OEAB (high: B, NuBus, driven) | the master's start cycle |
| `x_oeab_d` | `nub_clk` | OEAB | a write's data cycles; the slave's read ack cycle |
| `x_clkba_a` | `nub_clk` | CLKBA: load `/AD` | every sample edge while the slave is idle with nothing in flight |
| `x_clkba_d` | `nub_clk` | CLKBA | the master's read, cycle 2 to the ack cycle; a card write's data sample edge |
| `x_sab_a` | — | SAB | always 1 (stored) |
| `x_sab_d` | `nub_clk` | SAB | 0 (real time: CPU D → `/AD`) in the master's write data cycles, else 1 |
| `x_oeba_a_n` | `clk_cpu` | OEBA (low: A, 68030, driven) | the bridge masters the processor bus (`= ~mst_oe`) |
| `x_oeba_d_n` | `clk_cpu` | OEBA | the bridge would drive D31–0 (`= ~d_oe`) |
| `x_clkab_a` | `clk_cpu` | CLKAB: load A23–2 | the clock after a CPU cycle to NuBus is latched |
| `x_clkab_d` | `clk_cpu` | CLKAB: load D31–0 | the falling edge at which a card read's data are taken |
| `x_sba_a`, `x_sba_d` | — | SBA | always 1 (stored) |

# `nc30_top_fpga_xcvr` — FPGA pins of the external-transceiver variant

Everything as in `nc30_top_fpga` (pads joined, `USE_CLKGEN`), except:

| Pin(s) | Dir | Replaces |
|---|---|---|
| `a_hi` [7:0], `a_lo` [1:0] | io | `a` [31:0]: only A31–24 and A1–0 |
| — | | `d` [31:0] and `cpu_d_dir`: D31–0 does not reach the FPGA |
| `nub_ad_hi_n` [7:0], `nub_ad_lo_n` [1:0] | io | `nub_ad_n` [31:0]: only `/AD31–24` and `/AD1–0` |
| `nub_ad23_n` | in | `/AD23`, for the ROM window decode |
| — | | `nub_ad_dir` |
| the twelve `x_*` above | out | |

The I/O window is not available (cards reach 32-bit host ports only).

## Board wiring

| Chip | Group | A side (68030) | B side (NuBus) | Controls |
|---|---|---|---|---|
| U_A0 | 1 | A23–16 | `/AD23–16` | `_a` |
| U_A0 | 2 | A15–8 | `/AD15–8` | `_a` |
| U_A1 | 1 | A7–2, 2 spare | `/AD7–2`, 2 spare | `_a` |
| U_A1 | 2 | unused | unused | held off |
| U_D0 | 1 | D31–24 | `/AD7–0` | `_d` |
| U_D0 | 2 | D23–16 | `/AD15–8` | `_d` |
| U_D1 | 1 | D15–8 | `/AD23–16` | `_d` |
| U_D1 | 2 | D7–0 | `/AD31–24` | `_d` |

Bit order within a lane is preserved (D31 ↔ `/AD7`, D24 ↔ `/AD0`; DCDMF Fig 1-8). The
'651 inverts, which makes the active-low `/AD` right. Unused transceiver inputs are
tied high or low (SCAS449A p6, note 3); OEBA is pulled up and OEAB pulled down, so that
every transceiver is off until the FPGA is configured. `sim/tb/xcvr_board.svh` is
this table in SystemVerilog.
