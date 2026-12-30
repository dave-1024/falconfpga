# Falcon030_rtl

RTL for the **Atari Falcon030** core on a Sipeed Tang Console 138K. This folder is self-contained: the WF68K30L
CPU, reused ST peripherals, board support, helper HDL, and a copy of the helper firmware source all live here.
The ST core in `Atarist_030_wip/` is retired, left untouched, and now sits in the archive zip in [`Historic_retired_workbench/`](../Historic_retired_workbench/README.md); if something
else is needed from it later, the module is copied in.

Build and flash from **main**. Project overview and credits: the root [`README.md`](../README.md).
Other branches are in-flight development and are not for building. How the core got here:
[`docs/FALCON_HISTORY.md`](../docs/FALCON_HISTORY.md).

**To build and flash it, follow [BUILD.md](BUILD.md)** (what you need, the FPGA build, the helper build,
flashing, and SD card setup). Lessons and every bug found, including Falcon-era items:
[docs/FALCON_LESSONS.md](docs/FALCON_LESSONS.md). Design note: [docs/DESIGN.md](docs/DESIGN.md).

## Current status (30 Dec 2026): 100 Hz VGA over HDMI, Bad Mood and Mouse Accelerator 3 VIDEL fixes, and on-screen drive activity lights

Main now holds the updated **30 December 2026** release. It adds **100 Hz VGA screen modes over HDMI** (free-running ~100 Hz `VFT` beam through the DDR3 triple buffer with vertical 4× scaling when line-doubled, so e.g. Binliner's VGA versions fill the HDMI picture at full speed), two video (VIDEL) fixes (live video counter writes for *Bad Mood*'s status bar, and unused VIDEL registers `$FF8268`–`$FF827F` answering like a real Falcon so Atari's *Mouse Accelerator 3* installs with no bombs), and **on-screen drive activity lights** (**F** floppy, **I** IDE, **S** SCSI in the bottom-left corner, green on read, red on write, switchable in F12 → Settings → **Drive LEDs**). It builds on the 29 December 2026 release, which merged Phases 1–5 of the 68030 instruction timing fixes. Release build: 0 unrouted nets, 0.000 setup/hold TNS, `timing_pairs.py` rc=0, `clk_cpu030` **16.281 MHz**, `clk32_core` **32.040 MHz**, `clk_sd80` **87.722 MHz**, `clk_hdmi640_pix` **26.664 MHz**, `falcon.bin` 5,212,052 bytes (ends at about `0x4F8800`, `falcon.fs` MD5 `b72ff77cb27c41d602a1f1acaa7b3418`). The ready-to-flash zip in [`../falcon_built/`](../falcon_built/) is `falconfpga_tang138k_2026-12-30.zip`, with the **`falcon4+usbh7`** helper. On the board, this build was tested with TOS 4.04 (VGA 60 Hz and RGB 50 Hz), Binliner VGA (`FREAKY` and `LANDSCAPE`), `VGA100T` (all three modes), and Sonolumineszenz v1.2 in RGB 50 Hz (with EmuTOS and Bad Mood checked earlier the same day); NetBSD 11.1/atari was not re-run for this build.

### Earlier (23 Dec 2026): FalconLinux 6.12 LTS, persistent NVRAM, fixed F12 Reset, and `falcon4+usbh7` helper

The **23 December 2026** verified release added the VIDEL `HDE=$008D` fix (`falcon_videl_geom.v`, eliminating right-edge clipping in 320×240 high-colour Linux framebuffer mode so **FalconLinux / Linux 6.12.123 LTS** boots cleanly via EmuTOS), **persistent Falcon NVRAM** (`/sd/nvram.bin`), **fixed F12 OSD System Reset** (true cold reset `R=3` preserving NVRAM), and the new **`falcon4+usbh7`** helper firmware (`rm`/`del`, `mv`, `df`, safe general `bput` up to 3.125 Mbaud, `nvram load|save|dump`; see [docs/HELPER_GUIDE.md](../docs/HELPER_GUIDE.md)). That release build: 0 unrouted nets, 0.000 setup/hold TNS, `timing_pairs.py` rc=0, `clk_cpu030` **16.014 MHz**, `clk32_core` **32.124 MHz**, `clk_sd80` **91.569 MHz**, `clk_hdmi640_pix` **26.756 MHz**, `falcon.bin` ends at `0x4FEE00` (then shipped as `falconfpga_tang138k_2026-12-23.zip`).

### Earlier (21 Dec 2026): NetBSD 11.1/atari boots on main

Main gained the 21 December 2026 fixes (commit `3e7faec`): general 68030 memory-manager (MMU), exception-handling and HDMI timing corrections found while bringing up NetBSD. On the board, a full build with the DSP and the FPU passed the timing checks (clk_cpu030 16.15 MHz), TOS 4.04 reached the GEM desktop, and NetBSD 11.1/atari booted cleanly to `login:`, compiled and ran C programs with GCC 12.5.0, and ran the X11 desktop. NetBSD needs the optional TT-RAM switched off, because of a bug in NetBSD itself. The list of fixes is in the [changelog](../docs/CHANGELOG.md). Main also has the 21 December 2026 ROM and vector-table (`$000000`–`$000007`) write fix: such writes now give a bus error, as on a real Falcon, so the stock unpatched `atari-bootstrap` loader detects a plain Falcon 030 instead of an Afterburner040. The ready-to-flash zip in [`../falcon_built/`](../falcon_built/) was then the 21 December 2026 build of main, with these fixes.

LX1 (18 December 2026), which these fixes build on, was: the FPU2 build described below (with the calibrated main clock settings and the DSP loop fix of 16 December 2026) plus the Linux fixes of 18 December 2026:

- **Linux/m68k now boots (18 Dec 2026).** A small Linux/m68k system (Linux 6.18.60 with a BusyBox shell) starts from an IDE hard-disk image and reaches its `#` prompt, using the 68030 MMU, the 68882 FPU and the optional 16 MB TT-RAM. Four general 68030 corrections made this possible:
  - Instruction-burst function code (`hdl/cpu030/wf68k30L_bus_interface.vhd`): the function code on the pins is now held for the whole of an instruction-cache burst, like the address, SIZE, AS and CBREQ (MC68030UM 7.3.7). Before, after the first long the function code fell back to the last data access, which could be CPU space (7) after an FPU CIR access, so a TT-RAM instruction burst could be decoded as an FPU access.
  - Bit-field instructions (`hdl/cpu030/wf68k30L_control.vhd`): bit-field instructions now wait at START_OP while a data register they read is still in use, and the dynamic bit-field instructions (`BFCHG`, `BFCLR`, `BFEXTS`, `BFEXTU`, `BFFFO`, `BFSET`, `BFTST`) with a register offset now select the offset register from bits 8 to 6 of the extension word.
  - Pending write fault, next instruction (`hdl/cpu030/wf68k30L_control.vhd`): no new opword is issued while a data write fault is pending.
  - Pending write fault, address registers (`hdl/cpu030/wf68k30L_control.vhd`): on a data write fault, `AR_INC`, `AR_DEC` and `SP_ADD_DISPL` are held off, so an aborted following instruction cannot change an address register or the stack pointer.
  To fit and meet timing, the DSP placement region was widened to `R[26:100]C[96:178]` (`hdl/dsp/dsp_region.cst`) and `hdl/top/falcon.sdc` adds a 17.0 ns setup clock uncertainty on `clk_hdmi640_pix`, a timing-only constraint that makes the placer and router work harder on the HDMI pixel clock. On the board, the untouched stock Linux image reached `#` on 3 of 3 cold boots, and TOS 4.04 still boots to the GEM desktop.

Build (Gowin V1.9.12.03): setup and hold TNS 0.000, nothing unrouted, `timing_pairs` passes on every pair, clk_cpu030 **16.03 MHz**, clk32_core **32.09 MHz**, clk_sd80 **83.15 MHz**, HDMI pixel clock **44.13 MHz** (measured from the worst path, because the reported figure includes the 17.0 ns uncertainty). The bitstream is `falcon_LX1.fs` (41,769,045 bytes), md5 `3ea673e798f2406d1f75b06b3b80101f`; the programmer reports the end at about `0x4F8800`. The helper is unchanged (**falcon3+usbh7**). The ready-to-flash zip in [`../falcon_built/`](../falcon_built/) held this pair (it replaced the FPU2 zip of 16 December 2026) until the 21 December 2026 build replaced it.

The FPU2 build of 16 December 2026 was the FPU2 of 15 December 2026 plus two later changes of 16 December 2026:

- **DSP loop fix (16 Dec 2026, `hdl/dsp/dsp56_core.v`).** The DSP can repeat a block of its program a set number of times (a "DO loop"), and the last instruction of that block is the loop's end. Two cases went wrong when a short (one-word) instruction sat at that end. A short subroutine call saved the address just after the loop's end as its return address, instead of the start of the loop, so the loop ran only once and then fell out. A short conditional jump or call that was not taken carried on after the loop's end, instead of going back to the start of the loop, so it left the loop early. Both now behave like the longer (two-word) versions that were already handled correctly: they go back to the start of the loop, except on the loop's last pass, when the loop ends normally. The extra check is done one step ahead, so it adds very little to the slowest timing paths. Found with **Electric Night**, which now runs through to its credits on the board. Sonolumineszenz and our FPU test programs still pass, and the DSP simulation tests pass with unchanged timing.
- **Main clock settings (16 Dec 2026).** The main clock PLL now uses the loop settings worked out by Gowin's startup calibration, as the other PLLs already did, for extra stability.

FPU2 (15 Dec 2026) was the FPU1 build (below) plus two small speed-ups, both general corrections:

- **A faster CPU-to-FPU hand-over** (`hdl/bus/falcon_bus.v`, `hdl/fpu/fpu68882_top.v`, `hdl/top/falcon_core.v`).
  The bus logic used to wait a clock before passing on the FPU's "done" answer and then registered it
  a second time, so every exchange with the FPU took one clock too long. It now passes the answer on
  in the same clock (the data still follows a clock later, as on a real 030 bus). Other bus cycles are
  untouched. FPU instructions are about two clocks quicker (checked against simulation on the board);
  GEMBENCH Float Math goes from 96% to 103%.
- **Word divides 2 clocks faster** (`hdl/cpu030/wf68k30L_alu.vhd`). `DIVU.W` and `DIVS.W` now take the
  clock counts in the 68030 manual (44 and 56 for the register forms; the memory forms one clock
  less than before); the long divides were already right. Results are unchanged (104 test cases,
  old against new). GEMBENCH Integer Division goes from 95% to 99%.

The average goes from 104% to 106%. The placement constraints that match this bitstream are in
`hdl/dsp/dsp_region.cst` (group names regenerated for the new bus signals; `grp_cpseq` at rows 40 to
100, columns 36 to 99). VDI Graphics (92%) is the next score to look at.

FPU1 was the previous P162 build plus:

- **A built-in MC68882 FPU** (`hdl/fpu/`, our own design written from the Motorola MC68881/MC68882
  manual) and a **co-processor sequencer** in the 68030 core (`hdl/cpu030/wf68k30L_cpseq.vhd`). The
  sequencer runs the real 68030 co-processor dialogue for the line-F instructions, so software
  sees the FPU as it would on a Falcon with a 68882 fitted. TOS finds it by itself at boot and sets
  the `_FPU` cookie, so software that checks for an FPU finds it, and GEMBENCH
  reports "LineF FPU inst.", and FSAVE / FRESTORE, FTRAPcc and the FPU traps work. `FALCON_FPU=0`
  in the environment builds the core without it (see [BUILD.md](BUILD.md)); every FPU instruction
  then takes the usual line-F error.
- **Hmmm now runs through.** The DSP host-port hand-over fix (`hdl/dsp/`): when the 68030 read or
  wrote the DSP's host port on the same clock tick as the DSP moved a word through it, a word could
  be lost or sent twice; transfers now wait one tick in that case. Together with the P162 `(An)+`
  fix below, Hmmm plays all the way through.
- **Routing and timing fixes that made it all fit** (see the front page,
  [Squeezing it all in](../docs/CHANGELOG.md#squeezing-it-all-in-the-routing-and-timing-problems-we-overcame)):
  the memory bus's next-state logic is worked out ahead of time for both possible "done" answers
  (`hdl/bus/falcon_bus.v`, same behaviour, checked clock for clock against the old logic); the
  placement group names in `hdl/dsp/dsp_region.cst` are regenerated from each build's own result
  after every change; a clean-up of the 68030 core freed about 6,000 pieces of logic without making
  any instruction slower (checked by lockstep simulation against the unchanged core); and the
  co-processor sequencer's placement region was widened (`grp_cpseq`, columns 40 to 99; FPU2 uses 36 to 99).

FPU2 build (Gowin V1.9.12.03): setup and hold TNS 0.000, nothing unrouted, `timing_pairs` passes on every
pair, clk_cpu030 **16.20 MHz**, clk32_core **32.01 MHz**, clk_sd80 **85.64 MHz**, HDMI pixel clock
**46.33 MHz**. The tightest clock has about 0.006 ns to spare. The FPU2 bitstream was `falcon_FPU2.fs` (41,364,479 bytes), md5
`c434daff047cecf55b92af7353190f74`; the programmer reported the end at
about `0x4EC300`. The helper is unchanged (**falcon3+usbh7**, md5 `a9c7d17d5a9b4bf1c21a19964c1cbb09`). The
ready-to-flash zip in [`../falcon_built/`](../falcon_built/) held this pair until LX1 replaced it on 18 December 2026.

- **Board results** (FPU2, 15 Dec 2026, Tang Console 138K). GEMBENCH 6.31 against its stock Falcon030
  reference (TOS 4.04, ST medium 640×200×4, blitter on, caches on, ST-RAM): Display **102%**, CPU
  **110%**, average **106%**. Float Math runs on the FPU (**103%**; 96% on FPU1) and is included in the CPU
  figure; earlier builds skipped it because they had no FPU. Integer Division **99%** (95% on FPU1). The other tests are as on P162
  (blitting 2.070 s / 104%, VDI Scroll 5.995 s / 103%, RAM Access 16.910 s / 111%). FrontBench
  **2165** lastcount (P162: 2166). Sonolumineszenz runs cleanly start to finish.
- **FPU tests on the board.** Our own FPU test programs (every instruction kind, FSAVE / FRESTORE,
  traps, privilege and divide-by-zero) pass with no failures. Basic operations give exactly the
  right answer; the transcendental functions are within 1 ulp of the reference. A bit-for-bit match
  with a real 68882 cannot be shown without one. A burst of FMUL.L instructions through the line-F
  interface ran about five times quicker than the same work through a software dialog route.
- **Hmmm.** Runs all the way through with its music. One rare restart back to the desktop, part-way
  through a run, is an older issue and is being investigated.
- **Timing margin.** The design is nearly full and routing is chaotic: a small change can fail to
  route. Every build must pass four checks before it is flashed (see the front page).

**In progress:** FPU follow-ups (a faster tangent, and trimming the fixed hand-over time for each FPU
instruction); the rare Hmmm restart; DSP bug-hunting and demo timing against Hatari;
the 68030's remaining slower instructions (traps and exceptions first) and odd-word STERM corner
cases; 800×600 screen modes; Jaguar-style joypad ports from a USB gamepad; more timing margin.
Done on 30 December 2026: 100 Hz VGA screen modes (as used by e.g. the Binliner VGA version) now display properly over HDMI at full height and full speed via the DDR3 triple buffer.

## Recent milestones and history (newest first)

- **12 Dec 2026, P162 (a previous ready-to-flash build).** The 11 December build plus further 68030
  speed and timing improvements (write posting and 2-clock ADDX/SUBX), a faster connection between the
  blitter and the Falcon's main memory (`hdl/bus/falcon_blt_port.v`), a general 68030 fix found with the
  Hmmm demo, and a timing clean-up (a reset signal into the SDRAM controller's clock that the tools
  had merged with an unrelated register is now kept as its own register). clk_cpu030 **17.189 MHz**;
  77,578 LUT; bitstream `falcon_P162.fs`, md5 `254b19b4c2f04cd114666fa0affd41d6`. On the board
  (11 Dec 2026): GEMBENCH 6.31 Display **102%** (previous build: 97%), CPU **111%** (no FPU, so Float
  Math was skipped), average **106%**, blitting **2.070 s / 104%** (previous build: 85%), VDI Scroll
  **6.000 s / 103%**, RAM Access **16.910 s / 111%**; FrontBench **2166** lastcount (previous
  build: 2155); Sonolumineszenz ran cleanly from start to finish.
- **68030 `(An)+` bug, found with the Hmmm demo (fixed in P162).** For `ADDA` /
  `CMPA` / `SUBA (An)+`, the address-register post-increment could be taken
  from the acknowledge of the previous instruction's still-pending overlapped write instead of
  from the instruction's own operand read. An was then incremented before the read, the read used
  An+size, and An ended up incremented twice. Fix: the increment now waits for the instruction's
  own completed read (and does not happen if that read ends in a bus error).
- **11 Dec 2026, PR29.** Added **laoo's timing fix (pull request
  #29)**: two paths inside the 68030 that the timing tools counted but that the design never
  actually uses were taken out of the timing check (`DR_DNZ` / `DR_DEC` now
  select the register with `DR_SEL_ADH_2` instead of `DR_SEL_RD_2`, and
  `STORE_DISPL` for MOVEP memory to register comes from `MOVEP_M2R_GO` instead
  of `NEXT_FETCH_STATE`). CPU behaviour is unchanged. The PR adds two test programs,
  `sim/romtest/dbcc_bfins.S` and `sim/romtest/movep_bcc.S`. Because the PR
  renumbered some post-synthesis `falcon_bus` LUT names, `GROUP grp_din` was
  refreshed in the merge. clk_cpu030 **16.891 MHz** (16.012 MHz before). Bitstream
  `falcon_PR29.fs`, md5 `5b88c57e21a41d89b7beb1800ef5918c`. On the board:
  FrontBench **2155** lastcount, and Sonolumineszenz ran from start to finish with clean stereo
  audio. GEMBENCH 6.31 on this build read Display **156%**, CPU **283%**, average **210%**, but
  those figures are **not** on the stock-Falcon baseline used for the P162 results, so they
  should not be compared with them.

  *Demo timing, found 11 Dec 2026:* the Sonolumineszenz 3D intro runs a fixed number of rendered
  frames (about 1,063, set per scene as 190 / 238 / 288) with a triple-buffered flip and no VBL
  wait, so its length follows the frame rate. Hatari renders it at about 31 fps, the board at
  about 15 fps. About 50% of the frame time is in one ST-RAM loop at `$1757FA`
  (`move.l` / `addx.l` / `adda.l` / `dbf`) and about
  16-20% in polling the DSP host port (`$FFFFA202`). Hatari runs that loop in 16
  clocks; a real Falcon should take about 22-26; the board measures 27-28. So most of the 2x gap
  is Hatari being too fast, and the board is about 10-25% behind real hardware.
- **11 Dec 2026, earlier (VBLFIX).** (1) **The VBL interrupt request is latched until the level-4
  interrupt is acknowledged** (the Falcon's COMBEL / ST GLUE behaviour; the core could lose a
  request when the CPU answered late, and Sonolumineszenz then held striped frames for 0.3 to
  1.4 s). (2) A few memory-access speed-ups: a speculative SDRAM read for byte and word reads that
  have a word buffer to check (an ST-RAM word read went from 5 to 4 clocks), an early post of
  aligned long ST-RAM writes, and a MOVE fast path that loads the write address from An sooner.
  These add to the earlier bus work: the ST-RAM early-DSACK four-clock read, and the optional
  TT-RAM five-clock long read with a burst for cache-line fills. (3) A small placement group for
  the bus read-data register and its last two mux levels next to the SDRAM controller's read
  registers, which let this build meet its timing. clk_cpu030 **16.01 MHz**; the margins were tiny.
  A side-by-side check of Sonolumineszenz against a Hatari 2.5.0 recording found matching music
  (waveform correlation 0.965, level within 0.2 dB, same pitch, no dropouts), closely matching
  pictures, and no multi-frame striped freezes. The **68030 cycle profile**
  ([`../MC68030_CYCLE_PROFILE.md`](../MC68030_CYCLE_PROFILE.md)) was also done: 616
  variants of 106 instructions, 52% matching or beating the MC68030 manual at that time
  (11 December 2026).
- **9 Dec 2026 (SONO).** Sonolumineszenz fixes (crash fixes, scrolling words, letterbox) and the
  hard-disk fixes, including the fix for copying larger files from an IDE disk to a SCSI disk on
  EmuTOS, found by Łukasz Jokiel. clk_cpu030 **16.40 MHz**. Sonolumineszenz worked through to its
  END picture.
- **8 Dec 2026 (FDSND).** Optional **floppy drive sound**, suggested by Łukasz Jokiel: a short
  click in the HDMI sound each time the head steps, switched on in the F12 menu (Settings >
  **Floppy sound**: On/Off, helper option `E`), off after power-on. The click is a 10 ms,
  250 Hz square wave mixed into the HDMI audio (`hdl/misc/floppy_click.v`). Also checked
  on the board: **ACE Tracker 2** loads, takes mouse clicks and played a song all the way through
  with sound (7 Dec).
- **7 Dec 2026: the DSP is in main (DSP46).** Our own **DSP56001**, written from scratch from the
  Motorola manuals. Its 24×24 multiplier uses two of the FPGA's on-chip hard DSP blocks (one
  MULT27X36 on the GW5AST; the add that finishes a MAC is ordinary logic). It is built in by
  default (`place_option 1` and the DSP placement area in
  `hdl/dsp/dsp_region.cst`); `FALCON_DSP=0` builds without the DSP. On the
  board with the `falcon3+usbh7` helper: DSPT1 passes, DMA2DSP runs without hanging, a
  DSP tone is heard on HDMI, and 3K Fish, Maggie 26's DSP-rendered 3D intro, a DSP-mixed MOD
  player and Binliner's DSP plasma effect run. Details: [docs/DSP.md](docs/DSP.md).
- **6 Dec 2026: USB host (USB1).** laoo's **full-speed USB host with hub support** (PR 28): the
  **left** USB-A socket takes low- and full-speed keyboards, mice and gamepads, directly or
  through hubs; the **right** socket keeps the old low-speed host. The host engine is in
  `hdl/usbh/` and the USB stack (TinyUSB, MIT) is in the helper, which identifies itself
  as `falcon3+usbh7`; the core and the helper must be updated together. Guides:
  [docs/USB.md](docs/USB.md), [docs/USB_HOST.md](docs/USB_HOST.md). Also in main by then: the
  optional, **experimental 16 MB TT-RAM** (off by default, F12 > Settings > TT-RAM; see
  [../docs/TT-RAM.md](../docs/TT-RAM.md)), the HDMI audio fix for single-sample clicks, and the
  register-driven picture placement and shrink-to-fit for custom and overscan modes, which fixed
  Llamazap's flickering logo. A real 800x600 HDMI output did not work on the board, so the HDMI
  picture stays 640x480.
- **3 Dec 2026: IDE (IDE1) and SCSI-2 (SCSI1b).** Falcon IDE at `$FFF00000`
  (`hdl/peri/falcon_ide.v`), and the Falcon SCSI-2 port (an NCR 5380 reached through the
  floppy DMA chip, `hdl/peri/falcon_scsi.v`), up to seven disk images, SCSI IDs 0-6.
  EmuTOS 1.4 UK listed, read and wrote files on both (checked on the board). User guides:
  [docs/IDE.md](docs/IDE.md), [docs/SCSI.md](docs/SCSI.md).
- **2 Dec 2026: screen modes, SD writes and sound.** All standard Falcon RGB and VGA screen modes
  (M1f), the SD write hardening (SD1), YM2149 sound over HDMI with the Sound out switch (YM1), and
  Falcon DMA sound with the sound crossbar (DMA1b).
- **1 Dec 2026 (F1b).** The HDMI frame buffer in RGB-monitor mode moved to **DDR3**, with a 68030
  timing fix. FrontBench on F1b: **1945** lastcount
  (`docs/img/frontbench_result_F1b.png`, shown in
  [docs/FALCON_HISTORY.md](../docs/FALCON_HISTORY.md); the front page shows the P162 run,
  2166 lastcount).

Older history is in [docs/FALCON_HISTORY.md](../docs/FALCON_HISTORY.md).

**Board features carried by the current build:** TOS 4.04 from the SD card (`TOS404.IMG`)
boots to the GEM desktop. HDMI output is 640x480@60; the core runs native Falcon VGA 60 Hz or RGB
50 Hz timing, switched from the OSD (Settings > Monitor) or with `var V=1` in
`falcon.ini`. TOS is mounted only if `falcon.ini` contains
`drive4=/sd/TOS404.IMG` (see [BUILD.md](BUILD.md)). The SDRAM runs at 80 MHz
(`falcon_sdram_fast.v`). Working: VIDEL modes, blitter, MFP, keyboard ACIA and IKBD,
floppy A:, NVRAM/RTC, 14 MB ST-RAM, the instruction and data caches, SD card reads and writes,
EmuTOS 1.4, FreeMiNT 1.19, YM2149 and DMA sound over HDMI, IDE, SCSI-2, the USB host, TT-RAM
(optional) and the DSP. FalconLinux (Linux 6.12.123 LTS) and Linux 6.18.60 BusyBox boot on the board, NetBSD 11.1/atari boots and runs X11 + GCC/g++ 12.5.0, NVRAM persists to `/sd/nvram.bin`, and F12 OSD Reset performs a true cold reset (23 Dec 2026). The on-screen drive activity lights (F/I/S) were added on
30 December 2026. Not yet: recording (planned, see below). Analogue output is parked. The
Falcon has no ACSI port.

The timing goal is the MC68030 manual's cycle counts against zero-wait-state memory. If a count cannot match
exactly, slightly faster is better than slower. No Fmax chasing beyond keeping clk_cpu030 at or above 16 MHz.

## Layout

- `hdl/top`, `hdl/bus`, `hdl/video`, `hdl/peri` — Falcon-native RTL
- `hdl/cpu030` — WF68K30L (local copy)
- `hdl/fpu` — the built-in MC68882 FPU (`fpu68882_*`; its microcode and constants are the `.hex` files). The 68030-side co-processor sequencer is `hdl/cpu030/wf68k30L_cpseq.vhd`
- `hdl/atarist`, `hdl/fdc1772`, `hdl/ikbd`, `hdl/hdmi`, `hdl/misc`, `hdl/tang`,
  `hdl/helper` — local copies of the modules the Falcon build uses
- `hdl/usbh` — USB host engine for low and full speed (hubs; keyboards, mice and gamepads). The host stack
  is in the helper. See [docs/USB.md](docs/USB.md) and [docs/USB_HOST.md](docs/USB_HOST.md).
- `hdl/jt49`, `hdl/gstmcu` — YM2149 (JT49 wired in YM1 at $FF8800) and a copy of STE DMA sound (unused; Falcon DMA is `hdl/peri/falcon_dmasnd.v`)
- `osd/falcon.xml`, `osd/falcon_xml.hex` — Falcon OSD menu used by the build
- `helper/` — the AE350 helper firmware source ("falcon4+usbh7", Falcon-only; see [docs/HELPER_GUIDE.md](../docs/HELPER_GUIDE.md)), plus `helper/osd/`.
  Build scripts: `helper/companion/build_companion.sh` (Linux) and `build_companion.bat` (Windows).
  See [BUILD.md](BUILD.md) and [helper/README.md](helper/README.md). Flash at 0x600000 (op 56).
- `sim/` — GHDL/iverilog benches (bus, video/timing, blitter, TOS loader, alias, IDE, SCSI).
  The blitter suite is `sim/blit/run.sh`.
- `docs/DESIGN.md` — v1 design note. Some blocks have moved on since it was written:
  the blitter and the keyboard ACIA/IKBD are real, not stubs; YM2149 (YM1), DMA sound /
  the crossbar (DMA1b), IDE (IDE1) and SCSI-2 (SCSI1b) are also real.
- `docs/DMA_SOUND_PLAN.md` — DMA sound and the sound crossbar (what is implemented, board results, what is next).
- `docs/IDE.md` / `docs/SCSI.md` — short user guides for hard-disk images on the IDE and SCSI ports.
- `docs/USB.md` — user guide for USB keyboards, mice, gamepads and hubs. `docs/USB_HOST.md` — how the USB host
  is built, its tests, and the build timing notes.
- `docs/FALCON_LESSONS.md` — lessons and bugs found (ST-era list plus Falcon-era findings).
- `BUILD.md` — step-by-step build, flash and SD card guide.

No ROM images in git: TOS 4.04 comes from the SD card.

## Planned

In rough order, and not a schedule. The SDRAM now runs at 80 MHz (below); next is using it for
the heavier Videl modes.

**CPU cycle counts.** The fuller comparison is the [68030 cycle profile](../MC68030_CYCLE_PROFILE.md)
(616 variants of 106 instructions, 52% matching or beating the MC68030 manual when it was written,
11 December 2026). By the 29 December 2026 release, 567 of 614 variants (92.3%) matched or beat a
real 68030; see the [68030 CPU timing audit](../README.md#68030-cpu-timing-audit). The earlier list below is
from the ST-era 98-instruction survey of this 68030 core, F172 vC1, 24 Nov 2026 (1243 clocks on the board/DSACK model against the manual's 1059). The biggest remaining gaps, in the
order they were listed:

1. Remaining memory-operand MOVE gap (`d16,d16` 12 against 8; `Dn,d16` 7 against 4).
2. Large `MOVEM` lists (board/DSACK, 8 registers: 69 against 58). A 2-clock synchronous MOVEM push
   write buffer is a later item and needs Fmax work first. `LINK`/`UNLK` is 14 against 9.
3. Calls and returns (`JSR`/`BSR`/`RTS`): still about 2 to 4 clocks over the manual (the odd-address
   case was fixed earlier).
4. `RTE`.
5. Small register and branch gaps: `MOVE.L Dn,Dn` 3 against 2, `ADDA.L` 4 against 2, shifts by a
   number 6 against 4, `BRA.S` 7 against 6, a taken word-size branch 9 against 6.

Other leftover CPU timing: a `DBF` loop of 8 passes is 59.5 against 54; some memory-indirect and CAS2
forms still have idle clocks inside the sequence.

**Faster memory** (this also matters for the heavier Videl modes; see the root
README, [What doesn't work (yet)](../docs/CHANGELOG.md#what-doesnt-work-yet-and-whats-next)):

- Done (SDR-1): the SDRAM controller runs at 80 MHz (`hdl/bus/falcon_sdram_fast.v`, sim
  `sim/tb_sdram_fast.v`); an idle CPU word or long read is 2 clk_cpu faster than at 32 MHz.
- Next: use the extra bandwidth for the heavier Videl modes (a 640-pixel 8-plane line needed 40 µs
  at 32 MHz, longer than one 31.8 µs HDMI line), and shorten the CPU's ST-RAM read further.

**Register-driven picture geometry** (done, in main): the picture is placed from the Videl
border registers, and pictures too big for the 640×480 HDMI screen are shrunk to fit (very
tall ones are still cropped). A true 800×600 HDMI output did not work on the board, so the
HDMI picture stays 640×480. Leftover work: a few leftover pixels on the top HDMI line in
some modes, and true-colour pictures 800 pixels wide, which are still cropped.

**Falcon hardware still to add:** recording with a built-in test tone (see Sound below). The DSP
(the DSP56001 sound and maths chip) is now in and being debugged: [docs/DSP.md](docs/DSP.md).
The Falcon has no ACSI port. Analogue output and 48 kHz resampling are parked
(2 Dec 2026). YM2149 over HDMI is in YM1. DMA sound and the sound crossbar are in DMA1b
(playback done). IDE is in IDE1 and SCSI-2 is in SCSI1b (both checked with EmuTOS; Łukasz Jokiel has
used Atari hard-disk tools under TOS 4.04 successfully on his own board, which we have
not tried ourselves yet).

**Serial port and Wi-Fi modem (planned):** bring the Falcon's serial port out to spare pins on the
board's header, so an ESP32 running WiModem firmware can be wired straight on as a Wi-Fi "modem" for
terminal programs and BBSes. Both sides use 3.3 V, so the wires go straight across (TX to RX, RX to TX,
ground to ground) with no RS-232 level-shifter chip, such as a MAX232, which would damage both boards.

**Sound (YM2149 over HDMI, added 2 Dec 2026).**

- *YM2149 first (done).* The stub in `hdl/peri/falcon_ym_stub.v` (registers only, no sound) was replaced by
  José Tejada's JT49 (`hdl/jt49`, the same copy the ST core in `Atarist_030_wip/` uses) at
  `$FFFF8800-$FFFF88FF`, keeping the stub's register mirroring and port A outputs (floppy select,
  DSP reset). Its output feeds the HDMI audio path; the I2S path is still silent (analogue parked for now).
- *Output switch (done).* `var A=0|1` in `falcon.ini`, and a "Sound out" item in the F12 Settings menu, sent
  to the core as helper option A. The ready-to-flash `falcon.ini` and the development board default
  to `1` / HDMI. If a monitor or an HDMI-to-DVI adapter or cable shows no picture, use `0` / Off.
  - `off`: `hdmi_640` runs in its DVI 1.0 mode, exactly as today: video and control periods only, no
    data islands, preambles or guard bands, CTL0-3 = 0. The TMDS stream must be bit-identical to the
    current builds.
  - `hdmi`: full HDMI 1.4a (Sameer Puri's encoder, `hdl/hdmi`): AVI/SPD/audio InfoFrames, audio clock
    regeneration and 48 kHz 16-bit stereo sample packets in the data islands.
  - Analogue output on the Console's headphone socket (the I2S DAC) is parked for now; sound is HDMI only.
- *Why a switch.* The ST core found that HDMI data islands make a DVI-only sink drop the picture:
  David's Dell monitor on its DVI input showed nothing with `DVI_OUTPUT = 0` (see
  `Atarist_030_wip/README.md`, "Video output: HDMI or DVI"). The ST core chose DVI or HDMI at compile
  time; the Falcon core makes it a run-time setting so one bitstream serves both kinds of screen.
- *Test plan.* With `off`, the picture must look unchanged on the capture device. With `hdmi`, record
  the capture device's audio while a YM test program plays.
- *DMA sound and the sound crossbar (done, DMA1b, 2 Dec 2026).* Falcon games, demos and trackers
  use DMA playback (`$FFFF8900`). The crossbar routes DMA playback (and, since 7 Dec 2026, the DSP; later the
  sound inputs) to the output, mixed with the YM, over HDMI. Board checks: isolation test clean;
  MODs play at the correct tempo and pitch at 25 kHz; 50 kHz with interpolation overloads the
  16 MHz 030 (expected); rates match a real Falcon; PSG digi at 8/16 kHz was clean, pitch within
  about 0.1% of Hatari. Details: [docs/DMA_SOUND_PLAN.md](docs/DMA_SOUND_PLAN.md).
- *Next (decisions, 2 Dec 2026).* Analogue output (headphone / line, I2S DAC) and 48 kHz
  resampling into HDMI are parked. Sound is HDMI only. 48 kHz is not critical, because current
  displays and capture devices play the native Falcon rates fine; revisit only if a display
  has problems. Recording is planned next after the TRAKPLAY crash investigation: a built-in
  test tone on the record path (500 Hz on one channel, 1 kHz on the other, with an F12 menu
  option to swap left/right), because the Tang Console has no audio input (a real input would
  need an add-on such as a Pmod). That lets a record-then-playback check prove the path works,
  and keeps software that uses recording from hanging.

**Helper cleanup.** falcon1 (F12 menu, Falcon-only options), falcon1b (`mdown`/`mup`),
falcon1c (fragmented-image fix from FPGA-Companion / laoo PR #26), falcon2 (IDE image
mount, `mount tos`, `zfill`) and falcon3 (SCSI image mount, IDs 0-6) came first. The current helper is
**falcon4+usbh7** (23 Dec 2026), which keeps all of those and adds persistent NVRAM (`/sd/nvram.bin`), `rm`/`del`, `mv`, `df`, and safe general `bput` (up to 3.125 Mbaud). The F12 menu's Reset option now performs a true cold reset (`R=3`) while preserving NVRAM.

## Known issues

See the root README section [What doesn't work yet, and what's next](../docs/CHANGELOG.md#what-doesnt-work-yet-and-whats-next),
and [docs/FALCON_LESSONS.md](docs/FALCON_LESSONS.md).

Open CPU/helper items still relevant here: some user-mode prefetch bus-fault frames on the
board lack the FC/FB bits (not reproduced in simulation); turning on instruction tracing (T1) from
supervisor mode just before a `BSR` can loop forever; a stale bus-fault flag on a chained late BERR
is an open corner; the serial port can stall after one kind of blitter operation. The F12 menu's
Reset option now performs a true cold reset (fixed 23 Dec 2026). SD card writes and helper serial uploads, which could jam the card
in CMD24 (state 13), were fixed in SD1 (`075f0e1`, flashed 2 Dec 2026).

**TRAKPLAY** (TCB's module player) crashes or hangs with the 030 CPU caches on. It copies its
own replay code and runs it without flushing the cache. It plays fine with the caches off
(tested on the board, 2 Dec 2026). It was previously only tested in Hatari, which mostly ignores
the 030 caches, so a real Falcon would likely behave the same. Marked for possible further
investigation. One small difference from a real 030 is also worth checking later: our instruction
cache stores only half a 4-byte block when a run of code starts mid-block, whereas a real 030
fills the whole block.

Video caveats still open: a few leftover pixels can appear on HDMI line 0, above the Falcon picture (cosmetic, also
present on the old block-RAM buffer); the debug HUD is off by default since M1f (`DBG_HUD` in `falcon_soc.v`). All standard Videl modes now
work (M1f, 2 Dec 2026; see [docs/screen_modes_plan.md](docs/screen_modes_plan.md)). The HDMI frame buffer in
RGB-monitor mode lives in DDR3 (first flashed in F1b, 1 Dec 2026), and the 18-bit palette and RGB565 true colour
reach HDMI unrounded. Writes use the 2-dummy-beat workaround for lane 4; reads are 64-beat bursts. BSRAM use fell
from 185 to 64 of 340. VGA-monitor modes use a small ping-pong line buffer (`u_rgb`) fed by the faster SDRAM line
fetch. The CPU timing paths that blocked this (RETRY to ADR_EFF_I in F1b, the T10b latch path in M1e) are fixed in
the WF68K30L core, cycle counts unchanged.
