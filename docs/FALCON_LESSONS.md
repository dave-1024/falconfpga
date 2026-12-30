> **Historical (ST-era PMMU/FreeMiNT work, late October 2026).** This short file is only the
> pad-timing and placement lessons from that work. The living lessons and bug list for the Falcon
> core are [`Falcon030_rtl/docs/FALCON_LESSONS.md`](../Falcon030_rtl/docs/FALCON_LESSONS.md). The
> original ST-era lessons file is `Atarist_030_wip/docs/FALCON_LESSONS.md` (in the archive zip in `Historic_retired_workbench/`).

## Untimed SDRAM/flash pads: a different failure on every build (branch pmmu, F102-F104, 30 Oct 2026)
**Symptom:** the same MiNT image failed in a new way after each rebuild, while every build passed timing: an XaAES MEMORY VIOLATION,
a hang after reading xaaes.cnf, a kernel Bus Error, or a black screen with TOS word 0 read as $80B8 instead of $602E (one flash SCK late).
Builds with identical logic counts (f99a and f101u) still failed differently, so the cause was placement, not logic.
**What was wrong:** the SDC had no input/output delays at all, so the tools never checked the SDRAM or flash pads.
**What we found:** the flash input register (`dspi_in_r`) was already in the pin cell (IOB93); the earlier "fabric register" guess from its name was wrong.
The flash SCK pin is L12 = CCLK, a configuration pin with no IOLOGIC, so an ODDR there fails to place (PR1125).
The SCK leaves through a fabric LUT mux, and STA treats a port clock as ideal, so that delay was never analysed.
SDRAM address/bank registers stay in the fabric even with `syn_useioff`, probably because they have clock enables; `sd_cmd` (written every clock) does pack.
**Fix:** F102 adds generated clocks for the SDRAM clock (PLL out 2, 338.4 deg) and SCK (PLL out 4, 22.5 deg) on their pins, SDRAM in/out delays,
flash input delays and the multicycles, plus reports for the new pairs. F103 pins the SCK mux LUT (`mspi_clk_d_s`) at R101C175 next to the CCLK pad
with INS_LOC, so its route is the same in every build. Result (f103b): 5/5 reloads to the TOS desktop with the helper up, no panics (f102b: 1 of 5 panicked),
and mint030c.hd now gets through the kernel to XaAES (it stops at "Fcntl(KM_RUN) failed, error 64") instead of the early Bus Error. F104 (`syn_useioff` on sd_addr/sd_ba) had no effect and was dropped.
**Still open:** the SDRAM data/byte-mask outputs are combinational (not constrained), and the SDRAM data inputs go through about 7 ns of fabric routing.
**Lesson:** "timing passes" means nothing for pins without I/O constraints. When a failure moves around with each build, check the pads first.
For a pin that cannot hold a register (a configuration pin), fix the location of the logic that drives it.

## Flash left in continuous-read mode across a JTAG reconfigure: helper silent after every reload (branch pmmu, F70)
**Symptom:** after any FPGA reload without a power cycle (op 53 + op 1, op 1 alone, or an SRAM load), the AE350 helper printed nothing and
never answered on U15. TOS still booted. A replug always fixed it, and so did a programmer flash op (verify, op 66) before the load.
**Cause:** flash_dspi.v (the ST's TOS reader) runs the SPI NOR in dual-I/O 0xBB **continuous read** (mode bits M5:4 = 10). The flash then
takes every CS# cycle as address + mode bits with no command. A JTAG reconfigure resets the FPGA but not the flash, so the AE350 boot loader's
read of 0x600000 was misread, the helper image was garbage, and the helper never came up. The ST reader re-inits the flash for itself, so TOS was fine.
PLLs were ruled out on the board: a no-PLL "alive" bitstream and a one-PLL variant both talked, and the PLL locked.
**Fix (F70):** `flash_unstick.v`. After por, while the AE350 is in reset, the fabric sends a mode-bit exit (CS# low, 16 SCK with IO0 = IO1 = 1),
then 0x66 and 0x99 (reset), and waits 40 µs. st_helper_ctrl releases the AE350 only after that (`fu_done`). Sim: `sim/tb_flash_unstick.v`.
**Lesson:** a design that leaves an external chip in a sticky mode must put it back at its own start-up, not rely on power-up. JTAG reloads
do not reset the board.

## MFP serial transmit never interrupts: XaAES hangs writing to AUX (branch pmmu, F111-F112, 30 Oct 2026)
**Symptom:** with the SDRAM fixed (F110), MiNT booted cleanly but XaAES stopped right after "Loading config ... xaaes.cnf". Hatari went on to load the moose ADI.
**How we found it:** F111 sampled the CPU PC every 2^19 clocks and read it out over the helper SD debug commands. Every sample was inside EmuTOS ROM $E0AEEC-$E0AF14:
the MFP RS-232 Bconout (BIOS device 1, AUX) waiting for room in its 256-byte output buffer. That buffer is only emptied by the MFP "transmit buffer empty" interrupt.
**What was wrong:** the core's MFP modelled the transmitter as a 16-byte fifo read by the io controller (BL616). The TX interrupt was the level `!fifo_full`, and the
interrupt pending bit is set on a rising edge, so it never fired per byte. TBE (TSR bit 7) also depended on the fifo, so it would stay low once the fifo filled.
A second bug: io_fifo's `full` compared a 4-bit pointer with a 32-bit `writeP + 1`, so `full` never asserted at the pointer wrap and the fifo silently overwrote.
EmuTOS writes the first byte straight to UDR; the next one is queued while the byte time runs, and with no interrupt the queue never drains. Hatari's MFP always shifts out.
**Fix (F112, no switch):** like a real MFP, the byte-time timer alone drives TBE and the TX interrupt (set when the byte has been shifted out), whether or not anyone listens.
The io-controller fifo is now only a tap: bytes are dropped when it is full. io_fifo `full` uses a 4-bit compare.
**General rule:** a peripheral must keep its own timing even when the host side of a bridge is absent; never derive a CPU-visible status or interrupt from whether an
external consumer happens to read. Check each interrupt source is an edge where the latch expects an edge. A small bench (write UDR 40 times, poll TSR, check IPR bit 10) shows both bugs.

## F116: MULS/MULU result not forwarded to a following full-format EA index (2026-10-31)
- Symptom: MiNT + XaAES with TT-RAM rebooted in a loop right after `xaaes.cnf`; kernel faulted in strcpy/strlen
  on garbage pointers (e.g. AA=$3F97DDA). F115 fault freeze showed XaAES building the pointer with
  `muls.w #n,d3 ; pea (bd.l,d3.l)`.
- Cause: F97's IDX_TRK detected that the index Dn of a full-format EA had a write-back pending, but only waited
  for single-clock writers (lsl/add). A multi-clock MULS/MULU result arrived after the EA was formed, so the EA
  used Dn from before the multiply.
- Fix: `wf68k30L_address_registers.vhd` drives AR_IN_USE while IDX_TRK is set, so the control unit holds the EA
  calculation until INDEX has the written value. Regression: sim/rtl/prog_pea.s (expect_pea.txt), WS 0/1/3/7.
- Result: f116a (timing_pairs 0 fail, cpu030 20.76 MHz, 44670 LUT) boots MiNT + XaAES to the desktop with TT-RAM on.

## F121: immediate operand taken as the EA extension word -> RMW read at a stale index (2026-10-31)
- Symptom: MiNT + XaAES + TeraDesk desktop froze as soon as the Desk menu was hovered/clicked; MiNT then showed
  "PROCESS desktop KILLED: MEMORY VIOLATION ... Addr 13F600D0" in an alert loop.
- Cause: in `wf68k30L_control.vhd` state FETCH_EXWORD_1 the Dn/An test for the brief-format index used BIW_1(15).
  BIW_1 is the extension word only for plain EA ops; for ORI/ANDI/EORI/ADDI/SUBI/CMPI it is the immediate (for
  MULx.L/DIVx.L/bitfield/CHK2/CAS the register word, for MOVE phase 2 the source extension). An immediate with bit 15
  set (`andi.w #-129,(8,a4,d0.l)`, XaAES menu de-select after `muls.w #24,d0`) skipped the DR_IN_USE wait: the RMW
  read went to a4+8+old d0, the write to the right address with (wrong word & imm). XaAES then took an MMU fault.
- Fix: use EXT_WORD(15) (the word actually being decoded) in FETCH_EXWORD_1. Regression: sim/rtl/prog_madda.s
  (expect_madda.txt): 13 cases, ORI/ANDI/EORI/ADDI/SUBI/CMPI .w/.l with bit-15 immediates after MULS/MULU .w/.l and
  DIVU/DIVS .w/.l writers, .l and .w index; fails before, passes after (WS 0/1/3/7). prog_mrmw passed all along
  because its immediate ($0080) had bit 15 clear: the exact condition is "immediate bit 15 = 1", not the writer.
- Wrong turns (cost ~10 builds): (1) TeraDesk looked like the first process to die (alert named "desktop", user
  branch traces into TeraDesk) - it was only the process context; TeraDesk sat in evnt_multi. (2) The fixed TeraDesk
  load address ($A2100 from one alert) changes per boot ($2A100 on others): range filters on a guessed load address
  captured nothing. (3) The garbage a4=$13F600E0 at $01F5FA06 was a secondary fault in XaAES cleanup, not the cause.
  (4) The freeze trigger fc_hit3 required fault address >= $02000000, so it skipped the first fault and froze on the
  later one; triggering on any vector-2 fault (fc_hit, armed after the desktop) caught the real site in one run.
- Rule: when a hazard check reads "the extension word", check which word each opcode class actually has in BIW_1.
  Test decode-dependent hazards with immediates of both signs.
