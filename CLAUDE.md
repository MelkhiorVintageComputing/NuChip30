# NuChip30 — SystemVerilog MC68030 ↔ NuBus host bridge

A from-scratch SystemVerilog bridge between an MC68030 processor bus and NuBus (IEEE
1196-1987, the original NuBus — not NuBus'90). Modelled on what Apple's **NuChip 30** does
in the Macintosh IIci (DCDMF ch.1): it is the *host* side of NuBus.

- CPU → NuBus: 68030 accesses to `$6000_0000`–`$FFFF_FFFF` become NuBus transactions.
- NuBus → host: cards master into host RAM (and ROM) through 68030 BR/BG/BGACK.
- The chassis bus timeout (256 cycles).
- Locking: CPU RMC → attention-resource-lock / bus lock / attention-null; a card's
  resource-locked tenure → processor bus held.
- Optional `/CLK` and `/RESET` generation in a separate module.
- A second build (`EXT_XCVR = 1`, top `nc30_top_fpga_xcvr`) in which four inverting
  74ACT16651 transceivers carry A23–2 and D31–0 to `/AD`, and the FPGA only steers
  them (doc/design.md "External transceivers"). Its Xilinx 7-series top
  `rtl/xc7/nc30_top_xc7_xcvr.sv` deskews the 68030 clock with an MMCM and makes the
  NuBus clock with a second one; `rtl/xc7/` is vendor-only, outside `make lint`.

Short-term target: FPGA, Artix-7 first.

## Hard rules

### `Inputs/` is immutable

Nothing under `Inputs/` may be modified, ever. `../RD68021` and `../RD68031` (the
author's 68020/68030 cores) may be read and copied from (same licence, CERN-OHL-S-2.0)
but never modified.

### The documents are the reference

`Inputs/NuBusFPGA/` is a working NuBus *card* (Migen); it is useful but not a golden
model, and it is a card, not a host. The arbiter of behaviour is the documentation:

| Need | Read |
|---|---|
| NuBus protocol | `Inputs/doc/ieee-standard-for-a-simple-32bit-backplane-bus-nubus.pdf` (IEEE; PDF page = printed + 2). Table 1 is OCR-damaged: use DCDMF table 3-1 |
| The Mac's NuBus, the NuChip, byte lanes, locking, nonaligned accesses | `Inputs/doc/Designing_Cards_and_Drivers_for_the_Macintosh_Family_3rd_Edition_1992.pdf` (DCDMF; PDF page = printed + 41). Ch.1 p31–35, ch.2–4 p37–105, ch.7 p131–139 |
| 68030 bus | `Inputs/MC68030_Doc_More_Readable/MC68030UM_split/09-section-07-bus-operation.pdf` (UM §7) |
| 68030 signals | `.../MC68030UM_split/07-section-05-signal-description.pdf` |
| 68030 AC timing | `Inputs/MC68030_Doc_More_Readable/MC68030EC_split/` (`ac-electrical-specifications.csv`) |
| External transceivers | `Inputs/doc/74act16651.pdf` (used), `Inputs/doc/sn74abt16652.pdf` (its non-inverting sibling) |

`doc/spec.md` distils every fact the RTL relies on, with its citation, and records each
**Decision** made where the documents are silent. Update it when you learn something.
Read PDFs with `pdftotext -layout -f N -l M file -`.

### No initialisation outside reset; split I/O; portable SystemVerilog

See `doc/coding-standard.md` (inherited from RD68021). Short version: the RTL must
elaborate under iverilog, Verilator, yosys, Vivado, Quartus and Questa; yosys is the
strictest; no `import`, no interfaces, no `initial`, no register initialisers; every
three-state pin is `_i`/`_o`/`_oe`, every open-collector pin `_n_i`/`_n_o`
(`doc/pinout.md`); bus pins come from flip-flops.

### Clock domains

`clk_cpu` (the 68030 CLK) and `nub_clk` (the NuBus `/CLK` pin: rising edge drives,
falling edge samples). Nothing crosses except through `nc30_sync` or `nc30_hs`.

## Layout

| Path | What |
|---|---|
| `rtl/` | the bridge, one module per file, prefix `nc30_` |
| `sim/tb/` | testbenches, `*_tb.sv`, each prints `PASS` or `FAIL` |
| `sim/models/` | bus-functional models: 68030 master, host RAM, NuBus cards, backplane, TI transceivers |
| `scripts/` | Vivado / Quartus / Questa wrappers and constraints |
| `tools/` | `src_lint.py` (portability rules the free tools miss) |
| `doc/` | `spec.md`, `design.md`, `pinout.md`, `coding-standard.md` |

## Building and checking

```sh
make lint          # source rules + iverilog + Verilator + yosys
make sim           # every testbench (TBS="x_tb" for one)
make sim-ext       # the end-to-end testbenches on the external-transceiver variant
make sim-xc7       # ... on the Xilinx top, with Vivado's MMCM/BUFG/ODDR models
                   # (XC7_CPU_PERIOD=20.0 for 50 MHz; not in check: needs Vivado)
make check         # the gate: lint + sim + sim-ext
make sweep         # end-to-end testbenches at every 68030 clock grade
make stress        # random concurrent traffic, 8 seeds x 4 clocks
                   # make sweep EXT=1 / make stress EXT=1: the external-transceiver variant
make synth         # Vivado synthesis (xc7a100tcsg324-1); TOP=nc30_top_fpga for the padded top,
                   # TOP=nc30_top_fpga_xcvr for the external-transceiver one
make impl          # Vivado place and route: nc30_core out of context, a *top_fpga* top in
                   # context (placer-chosen pins); XPART=xc7s6csga225-1 for a small Spartan-7
                   # GENERICS="USE_CLKGEN=1" passes generics to both (EXT_XCVR=1 for the core)
make lint-quartus  # Quartus analysis and synthesis
make lint-questa   # Questa vlog + vopt (no vsim licence on this machine)
```

Tools: iverilog 12, Verilator 5.032, yosys 0.52, Vivado 2025.2
(`/opt/Xilinx/2025.2/Vivado/settings64.sh`), Quartus Lite (`/opt/Altera/quartus`),
Questa FSE (`/opt/Altera/questa_fse`). No gtkwave: read VCDs as text.
