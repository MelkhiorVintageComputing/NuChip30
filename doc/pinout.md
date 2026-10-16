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
