# NuChip30 — design

How the bridge is built. The protocol facts it relies on are in `doc/spec.md`; this
file records the structure and the decisions.

## Structure

```
                  clk_cpu domain                       nub_clk domain
 68030 bus  ┌──────────────────┐  nc30_hs (m)  ┌────────────────────┐   NuBus
 ─────────► │ nc30_cpu_slave   │ ────────────► │ nc30_nubus_master  │ ─────────►
 (CPU→NuBus)│  + nc30_lanes    │ ◄──────────── │  + nc30_arbiter    │
            └──────────────────┘               │ nc30_timeout       │
            ┌──────────────────┐  nc30_hs (s)  │ nc30_nubus_slave   │
 ◄───────── │ nc30_cpu_master  │ ◄──────────── │                    │ ◄─────────
 (NuBus→host)└─────────────────┘ ────────────► │ nc30_nub_in        │  (cards)
                                               └────────────────────┘
                     cpu_wait / retry_ok / retry_req / bus_owned
                     (within the clk_cpu domain: slave ⇄ master)
```

`nc30_core` instantiates the CPU-side units, the two handshakes, and `nc30_nubus` (the
whole NuBus side and its pin multiplexing). Every unit corresponds to one of the four
state machines of DCDMF p32: processor bus → NuBus (`nc30_cpu_slave` +
`nc30_nubus_master`), NuBus slave (`nc30_nubus_slave`), NuBus → processor bus
(`nc30_cpu_master`), timeout (`nc30_timeout`).

## Clock-domain crossing

Two toggle handshakes (`nc30_hs`), one per direction of initiative. The requester loads
its request registers and toggles; the server sees the toggle through two flops, reads
the registers (stable for at least a whole period of its clock by then), answers into
its response registers and toggles back. Only the toggles are synchronised; the bundles
are held constant for the duration, so they need only a datapath-only maximum delay in
the constraints (phase 7).

## NuBus side

- **Sampling:** `nc30_nub_in` registers every input on the falling edge; all decisions
  are made on the rising edge from those samples (IEEE §3.1.8.1).
- **Outputs** come from rising-edge flops. The exception is `/ARB3–0`, combinational by
  definition (`nc30_arbiter`), enabled by a falling-edge flop (IEEE §3.1.6.4.2: ARB is
  driven from just after the sample edge).
- **Pin sharing:** master, slave and timeout drive AD/TM/ACK in disjoint cycles (master:
  its start/attention cycle and the next; slave: its ack cycle; timeout: cycle 256 of a
  transaction nobody answered — the slave always answers by cycle `SLAVE_LIMIT` + 1). The
  pins are an OR of enables and a select of values.
- **Owner duties** (doc/spec.md §3.8): the master drives ACK unasserted in its start
  cycle, START unasserted in the cycle after, both after an attention cycle, and ACK
  after the ack cycle while still the owner. The testbench backplane (`nub_line`) turns
  an undriven, previously-asserted line into X for one cycle, so a missed duty fails.

## CPU side

- `nc30_cpu_slave` runs on the 68030 CLK, so the CPU sees synchronous answers (UM
  §7.2.9). DSACK is actively negated for half a clock after AS negates, then released at
  the falling edge, before any other slave can answer the next cycle.
- CIIN is asserted for the whole of every cycle the bridge answers.
- `nc30_cpu_master` runs 68030-shaped cycles at a slightly relaxed pace (AS one clock
  after the address, a write's DS one clock after AS). It latches data on the falling
  edge after the termination, as the 68030 does, so DSACK and STERM slaves both work.
  It smears write data like a 68030 (UM table 7-5) and does dynamic bus sizing.
  Either termination is taken as it comes, with no configuration: the memory
  controller of the IIcx and earlier answers with DSACK, that of the IIci, IIsi and
  later with STERM (`nubus2cpu_tb` 1 and 3: both, every size, wait states, bus error,
  retry; in both builds).

## FPGA top level

`nc30_top_fpga` joins the split pins into pads (`oe ? o : 'z`, open collector
`o_n ? 'z : 0`), exports `nub_ad_dir` / `cpu_d_dir` for the external 5 V transceivers,
and with `USE_CLKGEN = 1` instantiates `nc30_clkgen` to be the backplane's `/CLK` and
`/RESET` source from a 40 MHz clock (the core then runs from the generated clock; the
constraints declare it as a generated clock). Pin locations and I/O delays wait for a
board.

## External transceivers (`EXT_XCVR = 1`, `nc30_top_fpga_xcvr`)

A build of the same core in which address and data do not pass through the FPGA. Four
inverting **74ACT16651** registered transceivers (doc/spec.md §8; inverting because
`/AD` is active low) join A23–2 to `/AD23–2` (the *address pair*) and D31–0 to
`/AD31–0` with the byte swap (the *data pair*); wiring in doc/pinout.md. This is the
arrangement of DCDMF Fig 1-8 (p33): one transceiver for the address and one for the
data on each byte lane. The FPGA keeps A31–24 and A1–0 (decode, the ROM alias
rewrite `$F08x` → `$4x`, the size), `/AD31–24`, `/AD1–0` (the start cycle's slot and
size) and `/AD23` as an input (the ROM window decode), and drives twelve transceiver
controls.

### How each transfer goes

Each transceiver register is loaded from one side and read out on the other, so the
register's side decides the clock domain: the B side (NuBus) is driven and loaded by
`nub_clk` flops, the A side (68030) by `clk_cpu` flops.

| Transfer | Path | Loaded by | Driven by |
|---|---|---|---|
| CPU address → start cycle | address A→B register | `x_clkab_a`, the clock after the cycle is latched | `x_oeab_a` in the start cycle; the FPGA drives `/AD31–24`, `/AD1–0` |
| CPU write data | data pair, **real time** (`x_sab_d = 0`) | — | `x_oeab_d` in the data cycles |
| NuBus read data → CPU | data B→A register | `x_clkba_d`, every sample edge from cycle 2 to the ack | `x_oeba_d_n`, with DSACK |
| card address → processor bus | address B→A register | `x_clkba_a`, every sample edge while idle and nothing in flight | `x_oeba_a_n` while the bridge masters the bus; the FPGA drives A31–24, A1–0 |
| card write data | data B→A register | `x_clkba_d` at the data's sample edge | `x_oeba_d_n` in the processor-bus write |
| card read data → ack cycle | data A→B register | `x_clkab_d` at the falling edge the data are taken | `x_oeab_d` in the ack cycle |

A **capture window** (`nc30_capwin`) loads at a sample edge whose meaning is only
known from that same edge's sample (is this the ack? the start addressed to us?): it
loads at every falling edge while enabled, and the rising-edge logic closes it, so the
last load is the right one. Apple's own card example latches the NuBus address the
same way (DCDMF p234). The clock-domain rule is unchanged: every register is loaded
before the toggle or level that announces it crosses.

### Who owns each register

- **Address A→B, address B→A:** one user each (the CPU's address, the card's).
  The card's address window closes while a request is in flight, including an
  abandoned one, which still runs on the processor bus (`nubus2cpu_tb` 7g).
- **Data A→B:** only card-read data, because CPU write data go through in real time.
  The price: a write starts on NuBus only while the CPU is in its cycle (`attached`, a
  synchronised level from `nc30_cpu_slave`). If the CPU is made to relinquish and
  retry, the NuBus master withdraws from arbitration, and starts once the CPU runs the
  cycle again. The level is enough: the CPU let go of its cycle before the bridge was
  granted the processor bus, so the level has crossed by the time the card's access
  is over and NuBus is free. A re-run write is picked up at its AS, before its data
  are driven (UM 7.3.2 p7-42: S2), but the data cycle is a synchroniser and a start
  cycle later.
- **Data B→A:** a CPU read's answer and a card write's data. `ba_busy`
  (`nc30_nubus`) is set at the edge after our read's ack cycle and cleared when
  `nc30_cpu_slave` says the answer is taken or dropped (the `rdel` toggle). While it
  is set no card access is passed to the processor side: a card write would overwrite
  the answer, and a card's locked tenure would keep the processor bus from the CPU
  that has to take it (`nubus2cpu_tb` 7e). The give-up timer still applies.

### Decisions

- **Cards reach 32-bit host ports only.** The lanes are wired, so the bridge cannot
  smear or move bytes for dynamic bus sizing; a 16- or 8-bit port's answer ends the
  access with a bus error. Host RAM and ROM are 32-bit on the NuChip30 Macs, and DCDMF
  p34 warns that card access to anything else is unsupported. The I/O window is off.
- **No read is held back during a card's kept tenure.** The CPU could not take its
  answer then, but a card in a resource-locked tenure holds NuBus locked ("bus
  locking always accompanies resource locking", IEEE appendix A1 p63), so no read of
  ours can run in it.
- **The address compare of a retried cycle** sees A31–24 and A1–0 only (with SIZ, R/W
  and FC); the 68030 runs exactly the same cycle again (UM 7.5.2).
- **Start → data handover on `/AD`:** the address transceivers and the FPGA turn off
  as the data transceivers turn on, at the same rising edge; they may overlap for a
  few ns, 75 ns before the sample edge.
- **A CPU abandoning a write** (a bus timer's BERR, DCDMF p352) after its NuBus
  transaction has started would leave its data cycle undriven. The bus timer (44 µs)
  is longer than the NuBus timeout (25.6 µs), so it does not happen.

### Board timing

- `x_clkab_d` for a card read from a **synchronous (STERM) port**: the 68030 only
  requires the data to stay 6 ns after CLK low at 50 MHz (EC #30; 8 ns at 25 MHz),
  and the '651 needs 1 ns of hold after its clock. The FPGA's clock-to-out plus the
  trace must therefore be under 5 ns at 50 MHz. The testbench board uses 4 ns. DSACK
  ports hold their data until DS negates, half a clock later. Measured on a Spartan-7
  xc7s6-1 (doc/implementation.md): 8.65 ns at the slow corner even with the
  flip-flop in the IOB, so this needs a deskewing PLL or an external gate. The
  Xilinx top below deskews `clk_cpu` with an MMCM and gets 2.7 ns.
- **CPU reads:** `x_oeba_d_n` is enabled with DSACK, and the '651's enable delay
  (≤ 13.9 ns) plus the FPGA's output delay must fit before the 68030 latches the data
  one and a half clocks later (30 ns at 50 MHz).
- **NuBus:** the transceivers add up to 17.8 ns to the bridge's outputs and are loaded
  just after the sample edge; NuBus allows 75 ns, and drivers hold the bus until the
  next rising edge, 25 ns after the sample.
- **Drive:** the '651 meets IEEE table 6's DC drive (24 mA); its transient
  pull-down is characterised only as 75 mA at 1.65 V against the 80 mA asked
  (doc/spec.md §8).

### Xilinx 7-series top (`rtl/xc7/nc30_top_xc7_xcvr.sv`)

A vendor top for the external-transceiver variant, with MMCM clocking. It sits outside
the portable source list, because iverilog, Verilator and yosys don't know the
primitives. Vivado builds it, and `make sim-xc7` runs the end-to-end testbenches
through it with Xilinx's own MMCM, BUFG and ODDR models. The core, the pads and the
transceiver controls are `nc30_xcvr_io`, which it shares with the portable
`nc30_top_fpga_xcvr`.

- **`clk_cpu` through MMCM 1, zero-delay feedback** (CLKFBOUT → BUFG → CLKFBIN):
  the core's CPU domain is aligned with the 68030's CLK pin instead of lagging it by
  the input buffer and global buffer, about 5 ns on a Spartan-7 -1. That is what
  `x_clkab_d` needed (board timing above): its clock-to-pad drops from 8.65 ns to
  2.7 ns. VCO = 1 GHz, so the multiplier and the divider are both the CPU period in
  ns (`CPU_PERIOD_NS`, any 68030 grade).
- **The NuBus clock from an oscillator through MMCM 2:** 40 MHz × 20 = 800 MHz,
  ÷ 80 with a duty cycle of 0.75, giving 100 ns with 75 ns high (IEEE 3.2.1.1).
  An MMCM output counts each phase in 6 bits, at most 64 VCO periods, so 1 GHz ÷ 100
  cannot make 75/25: it gave 11/25 ns. The multiplier is `OSC_PERIOD_NS × 0.8`, so
  other oscillators work too. An ODDR (D1 = 1, D2 = 0) puts the same waveform on the
  `/CLK` pin. The bridge is the backplane's clock and `/RESET` source.
- **Reset:** the core and `/RESET` are held until both MMCMs have locked, then
  `/RESET` follows `nc30_nubreset` (the power-on stretch and the 68030's RESET),
  the reset half of `nc30_clkgen`.
- **The internal NuBus clock leads `/CLK` at the pin** by the ODDR and output buffer
  delay: 3.2 to 10.2 ns. Its outputs have their own output delay, so they change 0.5
  to 5 ns after the `/CLK` rising edge at the pins, and the transceiver clocks 1.2 to
  3.7 ns after the falling edge (doc/implementation.md). The bridge samples its
  inputs up to 10 ns before the backplane's sample edge, against data that NuBus
  makes valid well before it.
- It uses both MMCMs of an xc7s6.

## Decisions

### Nonaligned accesses — doc/spec.md §6.2

Reads: always a NuBus word read unless the request is a natural transfer; always
answered as a 32-bit port. Writes: answered as a 16-bit port when nonaligned, which
splits them into exactly the byte / halfword / byte pieces of DCDMF p94.

### Block transfers from cards

Not supported by pre-Quadra Macs (DCDMF p60). Answered "complete" with no intermediate
data cycles and nothing done, the normal answer of a slave that does not do block
transfers (IEEE §3.1.4.3).

### The CPU/card deadlock — relinquish and retry

The CPU can be held in a cycle waiting for NuBus (`cpu_wait`) while a card owns NuBus
and its transaction needs the processor bus. Neither can finish. Apple does not document
the NuChip's answer. The bridge uses the 68030's own mechanism for exactly this, **relinquish
and retry** (UM §7.5.2, §7.7.4):

1. `nc30_cpu_master` asserts BR and raises `retry_req`;
2. `nc30_cpu_slave` ends the CPU's cycle with BERR+HALT, keeps HALT until the bridge has
   BGACK (`bus_owned`), so the CPU cannot re-run the cycle first;
3. the bridge does the card's access; the card sees a normal, prompt answer;
4. the CPU gets the bus back and runs **exactly the same cycle again** (same address,
   function code and size — UM §7.5.2); the slave recognises it and attaches to the NuBus
   request it left in flight. The request was never cancelled, so no cancellation has
   to cross the clock domains, and a NuBus write is done exactly once.

This also resolves the case try-again-later cannot: a card in a resource-locked tenure
keeps NuBus locked across several host accesses while the CPU waits for NuBus
(`nubus2cpu_tb` 7b).

**Fallback:** a cycle of an RMC sequence after its first may not be retried (UM §7.5.2,
and the 68030 does not grant the bus then). In that case only, the card is answered
**try-again-later** at once and BR is withdrawn (UM §7.7.1). That can only happen when
the RMC sequence's first cycle was not on NuBus (otherwise the bridge already holds a
locked NuBus tenure and no card can own the bus).

### Give-up timer

`nc30_nubus_slave` answers try-again-later if the processor bus has not answered after
`SLAVE_LIMIT` (200) cycles, so it never collides with the chassis timeout at 256. The
request still in flight is then *abandoned*: it completes on the processor bus later and
its answer is dropped; until then every new card access gets try-again-later. A write
abandoned this way still happens once, later. With the retry rule above this only
occurs if the processor bus is held by something else for 20 µs.

### CPU cycles abandoned by the CPU

If AS negates while the slave waits (a bus timer's BERR, DCDMF p352), the slave releases
DSACK and waits silently for the NuBus answer, which it then drops, so that a late DSACK
never lands on a later cycle (`cpu2nubus_tb` test 10).

### Locking

- CPU RMC touching NuBus → attention-resource-lock, the locked transactions with RQST and
  ARB held, attention-null when RMC negates (DCDMF p104).
- A card's attention-resource-lock → host accesses keep BGACK until the attention-null
  (DCDMF p104).

## Verification

| Testbench | What |
|---|---|
| `lanes_tb` | every (SIZ, A1:A0, R/W); every operand at every offset through a 68030 sizing model and a NuBus lane memory; DCDMF p93–94 examples |
| `nubus_master_tb` | the NuBus side alone on a backplane with card masters and slaves: transfers, status codes, parking, timeout (own and others'), contest order, fairness, locked tenure |
| `cpu2nubus_tb` | 68030 BFM → bridge → NuBus: all sizes and offsets, DCDMF examples on both buses, decode, BERR cases, CIIN, TAS/CAS locking, abandoned cycles |
| `nubus2cpu_tb` | cards → host memory: all sizes, 32/16/8-bit and STERM ports, ROM alias, BERR, retry, block, deadlock (retry, late re-run, locked tenure, RMC fallback), card resource lock |
| `stress_tb` | the CPU and two card masters at once, random sizes/offsets/targets, TAS and card locked RMW, against shadow memories; final memory sweep |
| `clkgen_tb` | `/CLK` period and 75/25 shape, power-on and stretched `/RESET` |
| `sn74abt16652_tb`, `sn74act16651_tb` | the transceiver models against their datasheets: function table, delays, setup/hold, pulse width |
| `make sim-xc7` | the same three on the Xilinx top (`NC30_XC7`), with Xilinx's MMCM, BUFG and ODDR models: the bridge is the NuBus clock and `/RESET` source |
| `make sim-ext` | `cpu2nubus_tb`, `nubus2cpu_tb`, `stress_tb` on the external-transceiver variant (`NC30_EXT`), the four '651 models between the bridge and the buses, outputs going X inside their switching windows |

`make sweep` runs the two end-to-end testbenches at 16, 20, 25, 33 and 50 MHz and two
unrelated periods; `make stress` runs `stress_tb` over 8 seeds × 4 clock periods; both
take `EXT=1` for the external-transceiver variant. Each behaviour above was mutation-checked: removing it makes a
testbench fail.
