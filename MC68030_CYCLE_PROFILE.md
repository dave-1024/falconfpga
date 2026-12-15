# MC68030 cycle profile of the WF68K30L core (falconfpga)

**In plain words:** every instruction takes a set number of clock ticks on a real Motorola 68030, and Motorola published those numbers in the chip's manual. We ran 616 variations of 106 instructions through the FalconFPGA processor core in simulation and compared each one with the manual. About half match the manual or beat it, and about half are slower, mostly by 1 or 2 ticks. The slowest areas are exceptions (traps and similar jumps into the system), some shifts and a few addressing modes. These numbers are a to-do list for making the core run at real 68030 speed. The profile also turned up two core bugs, noted below for later. Neither is known to show on the board.

This page is a technical reference. You do not need it to use FalconFPGA.

Generated 11 Dec 2026 (UK time) by Blitter. Data: [`mc68030_profile.csv`](mc68030_profile.csv) (one row per variant).

## What was measured

- **Core**: The 68030 CPU core in this repository (`Falcon030_rtl/hdl/cpu030`), in its current development version, slightly ahead of `main` (profiled commit `d666113`, last CPU change `cc78465`). The core RTL was not changed for this profile.
- **Reference**: Motorola *MC68030 Enhanced 32-Bit Microprocessor User's Manual*, MC68030UM/AD 3rd ed., Section 11 (11.6.1–11.6.18 instruction/EA tables, 11.7 examples). Every UM figure in the CSV carries its section and page (column `um_source`). No UM value was guessed: rows with no UM entry are marked `no UM value`.
- **Conditions (UM 11.6 assumptions)**: 32-bit bus, 2-clock bus cycles, no wait states, long-aligned operands, data cache off. Simulated in GHDL under the same bus assumptions: 2-clock STERM data cycles, and 2-clock DSACK for program fetches, the vector table and misaligned accesses (needed because of the STERM-path bugs noted below).
- **Primary result = Cache Case (CC)**, I-cache ON (CACR=9), loop fits the 256-byte I-cache. Secondary = I-cache OFF vs UM *No-Cache Case* (NCC average).
- **Method**: `top: marker; K copies; dbf d7,top`, timed on the 2nd (warm) pass; per-copy clocks = (T(K) − T(K/2)) / (K/2), which cancels the marker and DBF. K = min(16, 230/body bytes). Where a test needs scaffolding (e.g. `lea` before `jmp`) a reference body is measured and subtracted (`ref` column).
- **Comparison**: delta = core − UM CC; ratio = core / UM CC. `exact` = within 0.5 clock of UM CC, or of UM CC − min(head, tail) (the UM back-to-back overlap figure, UM 11.3). `within max` = faster than a UM *maximum* entry (MUL/DIV, CMP2, CHK2, CAS2 are maxima).

## Summary

| | Count |
|---|---|
| Mnemonics covered | 106 |
| Variants measured | 616 |
| exact | 176 |
| faster | 135 |
| faster (overlap) | 2 |
| within max | 7 |
| slower | 294 |
| no UM value | 2 |

**320 of 614** comparable variants (52%) are as fast as the manual or faster; **294** (48%) are slower. Most "slower" rows are 1–2 clocks: the biggest groups are register shifts/rotates (count-dependent), ADDX/SUBX, ADDA/SUBA/ADDQ/SUBQ to an address register, and exception entry/RTE.

Delta distribution (CC, comparable rows):

| Delta (clocks) | Variants |
|---|---|
| ≤ −4 | 39 |
| −3.5 … −0.5 | 123 |
| 0 (±0.5) | 158 |
| +0.5 … +1 | 151 |
| +1.5 … +3 | 109 |
| +3.5 … +8 | 23 |
| > +8 | 11 |

## Worst offenders

### By delta (clocks slower than UM CC)

| Variant | Category | Core CC | UM CC | Delta | Ratio | Class |
|---|---|---|---|---|---|---|
| `ILLEGAL + handler` | exception | 69.5 | 43 | 26.5 | 1.62 | slower |
| `A-line + handler` | exception | 69.5 | 43 | 26.5 | 1.62 | slower |
| `F-line + handler` | exception | 69.5 | 43 | 26.5 | 1.62 | slower |
| `trap #0 + rte` | exception | 55.5 | 36 | 19.5 | 1.54 | slower |
| `trapt + rte` | exception | 59.5 | 40 | 19.5 | 1.49 | slower |
| `trapv (trap) + rte` | exception | 58.5 | 40 | 18.5 | 1.46 | slower |
| `trapt.w + rte` | exception | 58 | 42 | 16 | 1.38 | slower |
| `trapt.l + rte` | exception | 59.5 | 44 | 15.5 | 1.35 | slower |
| `chk (exception) + rte` | exception | 60.5 | 46 | 14.5 | 1.32 | slower |
| `movep.l 8(a0),d0` | special | 27 | 14 | 13 | 1.93 | slower |
| `rte (4-word frame)` | exception | 47 | 36 | 11 | 1.31 | slower |
| `rte (4-word) net` | exception | 26 | 18 | 8 | 1.44 | slower |
| `movep.l d0,8(a4)` | special | 21 | 14 | 7 | 1.50 | slower |
| `rtr` | control | 28 | 22 | 6 | 1.27 | slower |
| `chk2 (exception) + rte` | exception | 67 | 61 | 6 | 1.10 | slower |
| `move.l ([8,a0]),([8,a0],d4.l)` | move | 25 | 20 | 5 | 1.25 | slower |
| `movep.w 8(a0),d0` | special | 15 | 10 | 5 | 1.50 | slower |
| `jsr 2(a3) + rts` | control | 22 | 17 | 5 | 1.29 | slower |
| `jsr (sub).l + rts` | control | 20 | 15 | 5 | 1.33 | slower |
| `jmp (xxx).L` | control | 11 | 6 | 5 | 1.83 | slower |

### By ratio

| Variant | Category | Core CC | UM CC | Delta | Ratio | Class |
|---|---|---|---|---|---|---|
| `adda.l d1,a6` | alu | 4 | 2 | 2 | 2.00 | slower |
| `suba.l d1,a6` | alu | 4 | 2 | 2 | 2.00 | slower |
| `addq.l #1,a6` | imm | 4 | 2 | 2 | 2.00 | slower |
| `subq.w #1,a6` | imm | 4 | 2 | 2 | 2.00 | slower |
| `addx.b d1,d0` | bcd_x | 4 | 2 | 2 | 2.00 | slower |
| `addx.w d1,d0` | bcd_x | 4 | 2 | 2 | 2.00 | slower |
| `addx.l d1,d0` | bcd_x | 4 | 2 | 2 | 2.00 | slower |
| `subx.b d1,d0` | bcd_x | 4 | 2 | 2 | 2.00 | slower |
| `subx.w d1,d0` | bcd_x | 4 | 2 | 2 | 2.00 | slower |
| `subx.l d1,d0` | bcd_x | 4 | 2 | 2 | 2.00 | slower |
| `movep.l 8(a0),d0` | special | 27 | 14 | 13 | 1.93 | slower |
| `jmp (xxx).L` | control | 11 | 6 | 5 | 1.83 | slower |
| `link.w a6,#-8` | control | 7 | 4 | 3 | 1.75 | slower |
| `bra.l (taken)` | branch | 10 | 6 | 4 | 1.67 | slower |
| `ILLEGAL + handler` | exception | 69.5 | 43 | 26.5 | 1.62 | slower |

### Fastest relative to the UM

| Variant | Category | Core CC | UM CC | Delta | Ratio | Class |
|---|---|---|---|---|---|---|
| `reset` | exception | 8 | 518 | -510 | 0.02 | faster |
| `movem.l (a6),d0-d6/a0-a6 n=14` | movem | 51 | 66 | -15 | 0.77 | faster |
| `movem push+pop n=8` | movem | 53 | 66 | -13 | 0.80 | faster |
| `cmp2.l 0(a5),d1` | alu | 12 | 24 | -12 | 0.50 | within max |
| `movem.l (a1)+,d0-d6/a6 n=8` | movem | 33 | 44 | -11 | 0.75 | faster |
| `cmp2.l (a5),d1` | alu | 12 | 23 | -11 | 0.52 | within max |
| `cmp2.w (a5),d1` | alu | 12 | 23 | -11 | 0.52 | within max |
| `cmp2.l (a5),a6` | alu | 12 | 23 | -11 | 0.52 | within max |
| `movem.l (a6),d0-d6/a6 n=8` | movem | 33 | 42 | -9 | 0.79 | faster |
| `movem.l (a6),d0-d6 n=7` | movem | 30 | 38 | -8 | 0.79 | faster |
| `bfchg (a4){4:8}` | bitfield | 8 | 16 | -8 | 0.50 | faster |
| `bfclr (a4){4:8}` | bitfield | 8 | 16 | -8 | 0.50 | faster |

Notes on the fast end: `reset` measures 8 clocks against 518 — the core's RESET output timer does run for 512 clocks, but code already in the I-cache keeps executing while it runs (a real 68030 finishes the instruction only after the pulse). That is a behaviour difference, logged below as an observation. MOVEM is faster than the UM in every case (23/23), and CMP2 rows are faster than the UM maxima.

## Per category

| Category | Variants | Exact | Faster / within max | Slower | Mean delta | Mean ratio |
|---|---|---|---|---|---|---|
| alu | 102 | 47 | 10 | 45 | +0.16 | 1.08 |
| shift | 80 | 3 | 0 | 77 | +1.30 | 1.20 |
| imm | 61 | 37 | 6 | 18 | -0.02 | 1.04 |
| single | 52 | 25 | 8 | 18 | +0.00 | 1.01 |
| control | 51 | 8 | 16 | 27 | +0.37 | 1.07 |
| special | 38 | 11 | 15 | 12 | +0.54 | 1.05 |
| move | 35 | 10 | 12 | 13 | +0.11 | 1.05 |
| muldiv | 32 | 14 | 0 | 18 | +1.12 | 1.03 |
| bitfield | 27 | 3 | 11 | 13 | -1.30 | 0.93 |
| ea_fetch | 24 | 6 | 5 | 13 | +0.75 | 1.12 |
| bit | 24 | 2 | 16 | 6 | -0.58 | 0.94 |
| movem | 23 | 0 | 23 | 0 | -4.35 | 0.85 |
| mmu | 20 | 1 | 10 | 9 | -1.35 | 0.89 |
| exception | 18 | 2 | 3 | 12 | -18.00 | 1.22 |
| bcd_x | 16 | 4 | 4 | 8 | +0.50 | 1.34 |
| branch | 13 | 3 | 5 | 5 | +0.15 | 1.03 |

(The exception category mean is pulled down by `reset`; without it the exception rows average about +13 clocks.)

## No-cache case (I-cache OFF, secondary)

614 rows: 72 within 0.5 of UM NCC, 330 slower, 212 faster; mean delta -0.42. The UM NCC column is an *average* that assumes aligned long prefetches, so it is only a rough guide. Two core effects dominate: (1) the core issues odd-word long prefetches (A=…2/…6/…A/…E), which on a 32-bit port need two bus cycles where a real 68030 needs one aligned fetch, e.g. NOP NCC 2.5 vs 2; (2) with the cache off the core sometimes overlaps fetches better than the UM average, so many longer instructions come out faster.

## Core bugs noted for later

Found while building the profile. **Noted only, not fixed** (as David asked). The core RTL was not changed. Each item is kept separate. None of them is known to show on the board today.

| ID | What | Status | Reachable on the board? |
|---|---|---|---|
| **B1** | **Odd-word long instruction fetch on STERM is not split.** The core fetches a long at a word-odd address (e.g. `$0100A00A`). On an STERM (32-bit synchronous) cycle it takes the aligned long and never runs the second cycle for the remaining word, so the opcode stream is wrong. In the test this gave a line-F exception at `$0100A012`. With DSACK termination the same fetch is split correctly (long, then word at A+2). | Confirmed with the fixed harness (SYNC=1). | Latent: falcon_bus asserts STERM only for aligned TT burst fills. |
| **B3** | **Misaligned operand reads and writes on STERM are not split.** Examples: `pea (a0)` after a word push writes the long at `…FA` in one cycle, and the second portion (`…FC`) is never written. An exception frame's PC long at SP+2 loses its second half, so RTE returns into the vector table (383 address errors). `move.l 2(a0),d1` reads only `…02`, leaving the low word stale (`3344xxxx` instead of `33445566`). | Confirmed (tb generic `BUGT=2`). | Latent, for the same reason as B1. |
| B1/B3 link | Both look like one STERM path that skips the dynamic-bus-sizing split. | **Not proven.** Kept separate. | — |
| **O1** | **Odd-word long prefetch.** A real 68030 prefetches aligned longs. The core's odd-word longs cost two bus cycles on a 32-bit port, which inflates no-cache timings (NOP NCC 2.5 vs 2). | Timing deviation, not a functional bug. | Yes: it affects cache-off/uncached speed. |
| **O2** | **RESET does not hold execution.** RESET measures 8 clocks against UM 518. The 512-clock reset output timer runs, but cached code keeps executing during it. | Observation. Needs a check against the UM 7.x RESET description before calling it a bug. | Possibly (TOS uses RESET at boot). |
| B2 | Vector read on STERM jumping to the vector address. | **Withdrawn.** Not reproduced after the harness fix (run-1 artefact). | — |
| B4 | CHK.W (An),Dn taking a false exception. | **Withdrawn.** Harness artefact: Dn was $C7, above the bound (see below). | — |

**Harness note (not a core bug).** In the first sweep, `.balign 4` padded the code with `0000`. The CPU correctly ran that as `ori.b #$31C7,d0` followed by `move.w d0,d2`, which corrupted D0 and D2 at loop entry. That one fault explained the indexed JSR/JMP odd-PC errors and the "CHK.W" exception. The padding is now NOP (`.balignw 4,0x4e71`), and all 616 variants were re-measured (run 2, this report). The first-run data was discarded.

## Fast results spot-checked

Memory bit-field writes on fields inside one word take 8 clocks against UM 14–16. One spot check (`bfset (a4){4:8}` on zeroed memory) found the core does a word read-modify-write and writes the correct value (`0FF0`), so this is a genuine speed-up, not a skipped write. The other large "faster" rows (MOVEM, CMP2/CHK2 against UM maxima, MMU register moves) were not checked for correct function beyond the test running without exceptions.

## Gaps (not measured)

- **BKPT, STOP, trace exceptions, interrupt latency, privilege-violation and bus/address-error exception timing.** They need external stimulus, or they stop the loop.
- **MMU:** PLOAD/PTEST only at level 0 with translation off, and PMOVE with translation off. Table-walk timing is not profiled.
- **Divides (FPU2, 15 Dec 2026):** `DIVU.W` and `DIVS.W` (register forms) are now 2 clocks faster and the memory forms one clock faster than in the table below, matching the UM; the table was not re-measured.
- **FPU / coprocessor instructions:** this profile was measured before the FPU was added, so it has no 68882 in the core (F-line traps are measured as exceptions); the FPU1 build's co-processor timing is not in this table. CALLM/RTM do not exist on the 68030.
- **No UM value:** `nbcd (a4)` (no memory-form NBCD entry) and `divu #0` (zero-divide exception time is not tabulated). Both are measured but not compared.
- **UM maxima:** MUL/DIV, CMP2, CHK2 and CAS2 UM figures are worst-case. Faster core values there are `within max`, not "faster".
- **Data cache:** off throughout (UM 11.6 assumption). D-cache-hit timings are not profiled.
- **Operand-dependent times:** shifts are measured at the stated counts. MUL/DIV use one operand pair each, plus a max-case row where the UM gives one.

## Files

The full data is in [`mc68030_profile.csv`](mc68030_profile.csv) (one row per variant, with UM section and page citations). The measurement scripts and the progress log live with the profile workbench and are not checked into this repository.

