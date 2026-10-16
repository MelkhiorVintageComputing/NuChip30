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

## FPGA top level

`nc30_top_fpga` joins the split pins into pads (`oe ? o : 'z`, open collector
`o_n ? 'z : 0`), exports `nub_ad_dir` / `cpu_d_dir` for the external 5 V transceivers,
and with `USE_CLKGEN = 1` instantiates `nc30_clkgen` to be the backplane's `/CLK` and
`/RESET` source from a 40 MHz clock (the core then runs from the generated clock; the
constraints declare it as a generated clock). Pin locations and I/O delays wait for a
board.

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

`make sweep` runs the two end-to-end testbenches at 16, 20, 25, 33 and 50 MHz and two
unrelated periods; `make stress` runs `stress_tb` over 8 seeds × 4 clock periods. Each behaviour above was mutation-checked: removing it makes a
testbench fail.
