# Falcon core: how it got here

This page keeps history and technical notes that used to live on the
[front page](../README.md). The front page is the short, current view. Nothing
here is needed to build or flash the core; for that, use the
[ready-to-flash build](../falcon_built/) or [Falcon030_rtl/BUILD.md](../Falcon030_rtl/BUILD.md).

Build and flash from **main** only. Other branches are in-flight development and are not for
building.

The ST core, the older reference trees and the older history notes named below (`Atarist_030_wip/`,
`reference/`, `docs/history/`) were archived on 8 Dec 2026 in one zip, in
[`Historic_retired_workbench/`](../Historic_retired_workbench/README.md), with a short README that
lists the stages from the first scaffold to retirement. Those paths mean the same path inside the zip.

## Why an STE first, before the Falcon?

The Falcon's DSP and its other chips expect the 68030 to behave exactly like the real one, down to
the clock cycle. Getting that right is easier on a simpler, well-understood machine first. The
Atari ST/STE was that machine: there is a proven open-source ST/STE core to build on (MiSTeryNano),
lots of known software and benchmarks to test against, and real STEs and 68030 accelerator boards
(TerribleFire) to compare with. So the 68030 was first made cycle-exact on the ST bus, as a test
bed. The same CPU now lives on the Falcon core. That ST core, in `Atarist_030_wip/`, is retired
for now. Its old front page is the [ST core archive](README_ST_core_archive.md).

## Where it started

The project began as a **hybrid scaffold**: fabric on the FPGA plus C modules on the board’s
**Andes AE350** RISC-V processor. The guest CPU in that scaffold was **Musashi**. That hybrid was
accurate enough to:

- boot **Atari TOS 4.04** from an SD image the user supplies
- run ST games on the Falcon model (Robocop, Treasure Island Dizzy, Frontier) through a GAMEX wrapper
- accept Atari legacy HD tools and GEM partitions on IDE images
- survive a 36-hour POV-Ray soak whose output file matched the same POV-Ray version on a real Atari STE

Archive: **`reference/Hybrid030/`**. Compile notes: `reference/Hybrid030/hybrid_musashi/FIRST_TIME.md`.
Do not install AndeSight. **No Tang SDRAM module** is used by that tree.

**GUI build of that HDL fails until two boxes are ticked.** Configuration → Place & Route →
Dual-Purpose Pin: tick **Use MSPI as regular IO** and **Use CPU as regular IO**. Leave JTAG, SSPI,
READY and DONE unticked. Steps: `reference/Hybrid030/hybrid_falcon030/GUI.md`.
The CLI script `build_hybrid.tcl` sets them.

A longer note on the reference trees (Hybrid030, rigsdram, MiSTeryNano) is in
`reference/README.md`, and the stages are summarised in the archive's
[README](../Historic_retired_workbench/README.md).

## The CPU

The guest CPU started from the public **wf68k30L** core. That stock core was **heavily re-engineered**
here — initialisers, exception frames, MOVEM/abort, NBCD, RTD, SFC/DFC reset, and a pile of smaller
bus and privilege fixes. It was also **heavily audited for CPU instruction errors** against a real
68030 (an Amiga A1200 with an ACA1230-55N): opcode by opcode, including cases where the tests passed
and the silicon still disagreed. It is not a Musashi rewrite and it is not fx68k. Change history:
`Atarist_030_wip/docs/HISTORY.md`; lessons and every bug found:
`Atarist_030_wip/docs/FALCON_LESSONS.md` (both in the archive), with a living
copy (including later Falcon findings) in
[`Falcon030_rtl/docs/FALCON_LESSONS.md`](../Falcon030_rtl/docs/FALCON_LESSONS.md). The Falcon build
keeps its own copy of this core in `Falcon030_rtl/hdl/cpu030/`.

## Methods

- **Silicon first.** A passing build log is not a passing board.
- **Instruction audit against a real 030** (A1200 + ACA1230-55N). Tests that pass can still be wrong;
  the Amiga was allowed to overrule them.
- **Gowin on this SOM:** device Version **C**.
- **No double-reset as a product.** AUTO_WARM is a board workaround, not a core fix.

## AI assistance

This bench is **one person**. An AI assistant is used for engineering help: HDL drafts and review,
documentation, and git plumbing. That is how a single workbench produces this much writing.

It does not replace the board, the real 68030, or the decision of what is known-good. Silicon
results and the instruction audit are David’s. Commit volume is not a team. The cores listed under
Credits on the [front page](../README.md#credits) were written by the people named there, not by the
assistant.

## Hardware notes

- The **Tang SDRAM module** is the plug-in board in **J9**, not the DDR3 soldered on the 138K module.
  The Falcon core, the retired ST core, and the reference trees `rigsdram` and `misterynano_tc138k`
  all need it; only `reference/Hybrid030/` does not.
- The Falcon and ST cores use a helper program on the board's AE350. Falcon helper source is copied
  in `Falcon030_rtl/helper/`. The BL616 stays the USB JTAG/serial bridge and is never reflashed.
- Flash map for the **Falcon** core: the FPGA design goes at address 0. TOS 4.04 comes from the SD
  card. The helper already on the board sits at 0x600000. See the
  [build guide](../Falcon030_rtl/BUILD.md). Those flash addresses still apply in
  principle, except that the core may now grow up to the helper at `0x600000` (the old TOS slot at
  `0x500000` is no longer reserved). The ready-to-flash pair is now the **30 December 2026** build (Bad Mood status bar and Mouse Accelerator 3 VIDEL fixes, and on-screen drive activity lights), with the helper **falcon4+usbh7**; see the [front page](../README.md) and [`falcon_built/`](../falcon_built/). Before it came the 29 December 2026 release (68030 instruction timing Phase 5) and the 28 December 2026 release (Phases 1–4). Before those, it was the **23 December 2026** build (FalconLinux 6.12 LTS and the VIDEL `HDE=$008D` fix, persistent NVRAM, fixed F12 Reset, plus the 21 December NetBSD 11.1/atari fixes), then the **21 December 2026** build (NetBSD 11.1/atari boots, with the ROM and vector-table write bus-error fix). Before that, it was **LX1** (18 Dec 2026, which boots Linux/m68k). Before that, it was **FPU2** (15 Dec 2026: FPU1 plus a faster CPU-to-FPU hand-over and 2-clock-faster word divides; updated on 16 Dec 2026 with the calibrated main clock settings and the DSP loop fix that lets Electric Night run through). (On 2 December 2026 the flashed pair was **DMA1b**, ending at `0x0497A00`, and helper **falcon1c**.)
  Before FPU2, the ready-to-flash pair was **FPU1** (15 Dec 2026, earlier the same day: P162 plus the built-in MC68882 FPU, the Hmmm DSP host-port fix and the routing fixes that made it fit). Before that it was **P162** (12 Dec 2026: the 11 December build plus the 68030 and blitter speed-ups, the 68030 `(An)+` fix and a timing clean-up). Before that it was the 11 December build, which added laoo's timing fix (pull request #29) and, earlier that day, the video-interrupt fix that removed the long striped frames in demos. The 9 December build before that added the Sonolumineszenz and hard-disk fixes to the 8 December build, which had added the floppy drive sound to the DSP build.
- Flash map for the retired **ST** core: FPGA design at 0, TOS at 0x500000, helper at 0x600000.

## SOM DDR3 faults

Faults in the **Gowin DDR3 IP** on this 138K SOM, used with the Andes AE350, were measured here in
July 2026. As of September 2026 they were not in Gowin's IP notes, not in Sipeed's board
documentation, and not in Sipeed's public repositories. They were not found described anywhere else
on the public web either.

The full write-up is `reference/Hybrid030/AE350_ERRATA.md`.
In short: the upper half of a 64-bit DDR3 read is dead (lanes were cut to 32-bit); the upper 32 bits
of Extended AHB `HWDATA` are dead; shared DDR3 **write lane 4** was thought dead, then re-measured
on 1 Dec 2026 on the Falcon core — it **does** work, but the IP **throws away the first 2 beats of
every write burst**. The workaround is to send 2 dummy beats first and ask for 2 extra (burstcount
n+2), and wait for `wr_done` after every burst. Then every word lands, at about 90 MB/s, also while
lane 5 reads at the same time (reads about 110 MB/s). Sending data before go wedges the port.

These faults do **not** apply to `reference/misterynano_tc138k/` or `reference/rigsdram/`. Those
trees do not use this IP. The live Falcon core uses the external SDRAM module in J9 for main memory,
and this DDR3 IP for the HDMI picture buffer in RGB-monitor mode, with the write-lane workaround
above.

## Older screenshots

These were on the front page while the HDMI picture buffer and the first FrontBench runs were being
checked. They are kept here so that record is not lost.

![Test pattern drawn on HDMI straight from the board's DDR3 memory (test build D3P10, 1 Dec 2026)](img/ddr3_testpattern_D3P10.png)

The first picture shown on HDMI straight from the board's **DDR3 memory** (test build D3P10,
1 Dec 2026). It is a test pattern (grid, frame counter, moving block and colour ramp), written into
DDR3 and read back out live at 60 frames a second, with no dropped lines or read failures over two
minutes. This was the first step towards using DDR3 as the Falcon's picture buffer. It was a test
build, not the build in flash.

![FrontBench on HDMI through the board's DDR3 memory (build F1, 1 Dec 2026)](img/ddr3_frontbench_F1.png)

The Falcon desktop and FrontBench display through the board's **DDR3 memory** as the picture
buffer. This frame (test build F1, 1 Dec 2026) shows FrontBench's starfield over the FRONTIER logo,
with the split across the logo correct. Moving the picture out of the FPGA's on-chip memory frees
most of those blocks (185 down to 64 of the 340 available). This later went into the flashed F1b
build (1 Dec 2026), which also carried a processor timing fix.

![FrontBench's end-of-run result screen on the flashed F1b build: 1945 Frames, 1945 lastcount](img/frontbench_result_F1b.png)

FrontBench's result screen at the end of a full run on the flashed **F1b** build (1 Dec 2026, RGB
monitor mode, picture buffer in DDR3): **1945 Frames / 1945 lastcount**. The first pass scored a
lastcount of 1956. That is the same speed as before the move to DDR3 (build S8f scored 1954), so the
new picture buffer costs no speed. The coloured panel at the bottom is the debug overlay; it was
taken off the picture in build M1f. The front page later showed a later run (YM1) with a higher
lastcount, 1963, and now shows the P162 run, 2166 lastcount.

## What was finished on the way (1–2 Dec 2026)

This list used to sit under “Work in progress” on the front page once the work had already landed.
It is all in DMA1b and later builds, including the current one, unless noted.

- **DDR3 frame buffer (F1b).** The GEM desktop, TOS alert boxes and FrontBench all display through
  it, with FrontBench's logo split correct. On-chip picture memory went from 185 blocks to 64 of 340.
  In RGB-monitor mode the picture is stored as 12-bit (4 bits each for red, green and blue).
  VGA-monitor modes never needed this buffer: they already run at about 60 Hz with 640x480 timing,
  close to what HDMI expects, so they go to HDMI more or less directly through a small line buffer.
  A few leftover pixels can appear on the very top HDMI line, above the Falcon picture; they are
  only cosmetic, they were already there with the old buffer, and they are pinned for later.
- **Faster screen reads from SDRAM.** The video side reads in bigger bursts and fetches the next line
  while the current one is drawn: from about 10 MB/s to over 35 MB/s. The processor always goes ahead
  of a screen read that has not started and a read in progress pauses for it, so the processor never
  waits longer than before. The number of clock ticks per instruction is unchanged.
- **All the standard RGB and VGA screen modes** (M1b to M1f): 2/4/16/256 colours, 16-bit true colour,
  interlaced 400-line modes, ST low / medium / high, on both monitor settings. Fixed on the way: wrong
  height of interlaced modes, the VGA setting showing a stale picture, and the line-doubled 240-line VGA
  modes showing every second row wrong. First flashed in M1f, still in later builds.
- **Processor timing fixes (F1b, M1e):** one slow path inside the processor core that got worse when
  the DDR3 picture buffer was added was fixed, and a second slow path that appeared with the faster
  screen reads was removed in M1e. The processor clock stays above the 16 MHz floor (17.35 MHz in F1b,
  16.3 MHz in M1f, **16.056 MHz** in DMA1b), and every instruction still takes
  exactly the same number of clock ticks as before, MOVEM included. The fix is in the WF68K30L core.
- **DDR3 write-port workaround:** two dummy words first, about 90 MB/s writes, even while reads run
  at the same time (see [SOM DDR3 faults](#som-ddr3-faults) above).
- **Debug overlay taken off the picture** (M1f).
- **SD card writes** (SD1): helper file uploads no longer jam the card. The same write hardening
  the earlier ST core already used is now on in the Falcon core. A later helper fix (falcon1c)
  also lets floppy images that are split into many pieces on the card mount reliably (taken from
  the FPGA-Companion project).
- **Helper falcon1b:** console commands to hold and release the left mouse button, used to open
  GEM popups reliably while making the true-colour desktop screenshot.
- **YM2149 sound over HDMI** (YM1): JT49 at the usual $FF8800 ports, with the Sound out Off / HDMI
  switch. Checked on the board with a test tune and with FrontBench (Sound out Off still gives a
  normal DVI picture).
- **Helper falcon1c:** the fragmented-image fix from FPGA-Companion, then the helper in flash (later replaced by falcon3, falcon3+usbh7, and falcon4+usbh7).
- **DMA sound and the sound crossbar** (DMA1b): see
  [Falcon030_rtl/docs/DMA_SOUND_PLAN.md](../Falcon030_rtl/docs/DMA_SOUND_PLAN.md). An earlier report
  of gaps in the sound was a fault in the recording script, not in the core.

TOS alert boxes were fixed on 1 Dec 2026 in build AX2b: a timing slip inside the processor core
made it read the wrong letter of the message. The helper was never the cause.

An S8 bomb seen once on the first boot after writing it to flash was still being checked as of 2 Dec 2026 (this page has no later report of it).

FrontBench lastcount figures gathered along the way (run-to-run noise is a few tens of frames):
S8 1612 (a different set-up; C5 was 1317 in that same set-up); S8f 1954; F1b first pass 1956,
end-of-run 1945; M1b 1983 and 1968 from flash; M1e 1970 / 1963; YM1 end-of-run **1963** (once the
screenshot on the front page).

## Where it was headed (snapshot)

1. ~~An ST/STE test bed with a 68030, caches, TT-RAM and the PMMU~~ (done, October 2026).
2. The Falcon core, which is what `main` now holds. See the front page for what works and what's
   next.
