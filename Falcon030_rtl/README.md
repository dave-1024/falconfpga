# Falcon030_rtl

RTL for the **Atari Falcon030** core on a Sipeed Tang Console 138K. This folder is self-contained: the WF68K30L
CPU, reused ST peripherals, board support, helper HDL, and a copy of the helper firmware source all live here.
The ST core in [`Atarist_030_wip/`](../Atarist_030_wip/) is retired for now and is left untouched; if something
else is needed from it later, the module is copied in.

Live branch: `falcon`. Project overview and credits: the root [`README.md`](../README.md).

**To build and flash it, follow [BUILD.md](BUILD.md)** (what you need, the FPGA build, the helper build,
flashing, and SD card setup). Lessons and every bug found, including Falcon-era items:
[docs/FALCON_LESSONS.md](docs/FALCON_LESSONS.md). Design note: [docs/DESIGN.md](docs/DESIGN.md).

## Status (1 Dec 2026)

Flash 0 holds **F1b** (`58945a8`, 1 Dec 2026): the HDMI frame buffer in RGB-monitor mode lives in
**DDR3** (`falcon_ddr3_fb`) instead of the 640x240x12 block-RAM `u_fb`, and the WF68K30L core has the
T10/T10b timing fix. Written 1 Dec 2026, 18:20-18:23 UK with op 53 (start `0x000000`, end
`0x0483900`, `< 0x500000`, no bulk erase) and verified with op 66 ("Verify Flash successfully").
Bitstream `falcon_F1b.fs`, md5 `6dce60e91893f949f53170cd5d795961`, Gowin V1.9.12.03. `timing_pairs`
passes with no exemptions. clk_cpu030 Fmax **17.350 MHz** (16 MHz floor), clk32_core 37.157 MHz,
clk_sd80 140.691 MHz. Block RAM use is **64 of 340** (it was 185). Instruction cycle counts are
unchanged (the simulation regression and the speed run are identical to before). The build from
`main` makes exactly this bitstream. Previous flash 0 was AX2b (`84f068f`, md5 `85de0bc4...`).

FrontBench on F1b (RGB mode, full run, DDR3 frame buffer): first pass lastcount **1956**, end-of-run
screen **1945 Frames / 1945 lastcount** (`docs/img/frontbench_result_F1b.png` on the front page);
S8f scored 1954 on the same test.

**Done in F1b**
- **DDR3 frame buffer:** the GEM desktop, TOS alert boxes and FrontBench display through DDR3,
  including FrontBench's Timer B split (screenshots on the front page). Colour is stored as 12-bit
  packed in 16 bits.
- **CPU timing fix:** the RETRY → ADR_EFF_I path (about −3.5 ns) is gone: T10b latches ALU_BSY_M so
  RETRY no longer feeds ALU_TRIG / ADR_EFF_I. Cycle counts unchanged.
- **DDR3 write-port workaround:** lane 4 drops the first 2 beats of every burst, so each burst is
  sent with `go`, enable and the first data on one clock, two dummy beats, burst count n+2, and a wait
  for `wr_done`. Writes measure 90.5 MB/s, with lane-5 reads at 92.6 MB/s at the same time. Reads are
  64-beat bursts (160-beat bursts time out).

- TOS 4.04 from the SD card (`TOS404.IMG`) boots to the GEM desktop. Default monitor is VGA.
- DDR3 HDMI frame buffer (RGB-monitor mode) and the CPU timing fix are in flash (F1b).
- HDMI output is 640x480@60. The core runs native Falcon VGA 60 Hz or RGB 50 Hz timing (RGB is forced to a
  313-line 50 Hz beam). An occasional torn frame is accepted. Switch from the OSD (Settings > Monitor), or
  with `var V=1` in `falcon.ini`. TOS is mounted only if `falcon.ini` contains `drive4=/sd/TOS404.IMG`
  (see [BUILD.md](BUILD.md)).
- **80 MHz SDRAM** (SDR-1): `falcon_sdram_fast` replaces the old 32 MHz arbiter and controller.
  The SDRAM clock is 80 MHz, with an 80 MHz pad clock at 306°. Floppy DMA and the blitter use a
  4-phase handshake; the blitter reaches the controller through clk_cpu registers (see
  [docs/FALCON_LESSONS.md](docs/FALCON_LESSONS.md)).
- FrontBench (`FRNTBNCH.PRG`, ST-RAM), measured on **S8** (same SDRAM controller as S8f): lastcount
  **1612** (C5 1317 in the same set-up, +22%).
- GEMBENCH 6.31 (ST medium, against a blitter STE), measured on **S8**: Display **147%**, CPU
  **278%**, average **202%** (C5 120/237/169). ROM Access 37.175 s (C5 48.355 s).
- Working: VIDEL boot modes, blitter, MFP, keyboard ACIA and IKBD, floppy A:, NVRAM/RTC, 14 MB ST-RAM,
  the instruction cache (ROM and ST-RAM) and the full data cache (ROM and ST-RAM) with write-allocate
  in ST-RAM, SDRAM at 80 MHz.
- Being checked: S8 once bombed on the first boot after it was written to flash (bus error at
  `$E80000` on the TOS cold path); 5 forced cold boots of S8f from SRAM were clean. With S8 in
  flash 0 the USB debugger once stayed away until FPGA recovery mode was used (unproven lead).
- Work in progress (started 1 Dec 2026): the other Falcon screen modes through DDR3: full colour
  depth (16-bit true colour, 24-bit palette), double buffering, the remaining RGB modes, then the
  heavier VGA modes (VGA modes never used a frame buffer: their ~60 Hz 640x480 timing is close to
  HDMI's, so they go out through a small ping-pong line buffer, `u_rgb`; their limit is SDRAM read speed).
  Currently working on: faster screen reads from SDRAM for the video side (bigger bursts plus reading
  the next line ahead, from about 10 MB/s to 35 MB/s or more), which the heavier modes need
  (640-wide 256 colours, true colour, VGA 640x480).
  Also: the CPU must never wait longer for SDRAM than before while the faster screen reads run. A waiting
  CPU request goes ahead of any screen burst that has not started, and a burst in progress stops at the next
  word for it; CPU cycle counts stay identical.
- Not yet: DSP 56001, YM2149 / DMA sound and codec (JT49 and STE DMA sound are copied in but not wired),
  SCSI-2 and IDE, EmuTOS, helper firmware cleanup.

The timing goal is the MC68030 manual's cycle counts against zero-wait-state memory. If a count cannot match
exactly, slightly faster is better than slower. No Fmax chasing beyond keeping clk_cpu030 at or above 16 MHz.

## Layout

- `hdl/top`, `hdl/bus`, `hdl/video`, `hdl/peri` — Falcon-native RTL
- `hdl/cpu030` — WF68K30L (local copy)
- `hdl/atarist`, `hdl/fdc1772`, `hdl/ikbd`, `hdl/hdmi`, `hdl/misc`, `hdl/tang`,
  `hdl/helper` — local copies of the modules the Falcon build uses
- `hdl/jt49`, `hdl/gstmcu` — YM2149 and STE DMA sound (copied, not wired yet)
- `osd/falcon.xml`, `osd/falcon_xml.hex` — Falcon OSD menu used by the build
- `helper/` — the AE350 helper firmware source ("falcon1", Falcon-only), plus `helper/osd/`.
  Build scripts: `helper/companion/build_companion.sh` (Linux) and `build_companion.bat` (Windows).
  See [BUILD.md](BUILD.md) and [helper/README.md](helper/README.md). Flash at 0x600000 (op 56).
- `sim/` — GHDL/iverilog benches (bus, video/timing, blitter, TOS loader, alias).
  The blitter suite is `sim/blit/run.sh`.
- `docs/DESIGN.md` — v1 design note. Some blocks have moved on since it was written:
  the blitter and the keyboard ACIA/IKBD are real, not stubs.
- `docs/FALCON_LESSONS.md` — lessons and bugs found (ST-era list plus Falcon-era findings).
- `BUILD.md` — step-by-step build, flash and SD card guide.

No ROM images in git: TOS 4.04 comes from the SD card.

## Planned

In rough order, and not a schedule. The SDRAM now runs at 80 MHz (below); next is using it for
the heavier Videl modes.

**CPU cycle counts** (from the ST-era 98-instruction survey of this 68030 core, F172 vC1, 24 Nov 2026:
1243 clocks on the board/DSACK model against the manual's 1059). The biggest remaining gaps, in the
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
README, [What doesn't work (yet)](../README.md#what-doesnt-work-yet)):

- Done (SDR-1): the SDRAM controller runs at 80 MHz (`hdl/bus/falcon_sdram_fast.v`, sim
  `sim/tb_sdram_fast.v`); an idle CPU word or long read is 2 clk_cpu faster than at 32 MHz.
- Next: use the extra bandwidth for the heavier Videl modes (a 640-pixel 8-plane line needed 40 µs
  at 32 MHz, longer than one 31.8 µs HDMI line), and shorten the CPU's ST-RAM read further.

**Register-driven picture geometry** (groundwork for overscan and custom resolutions): the scanout
geometry is to come from the real Videl timing registers (HHT/HBB/HBE/HDB/HDE/HSS, VFT/VBB/VBE/VDB/VDE/VSS,
VCO/VMODE, line width/offset), following Hybrid030 first and cross-checked against the AURA "Falcon Hardware
Registers" document, instead of fixed per-mode values. The groundwork goes in now, with the standard modes.
Overscan and custom-resolution tuning (games, demos, BlowUP / ScreenBlaster style modes) comes after sound,
IDE and SCSI, but stays on the list. Today only VDB/VDE/VFT, VMODE bit 0, VWRAP and SPSHIFT are used; the beam timing is fixed per monitor
type (see `docs/screen_modes_plan.md`).

**Falcon hardware still to add:** wire the YM2149 (the JT49 copy already in the tree), then the
Falcon's own DMA sound and codec, then SCSI-2 and IDE, then the DSP 56001.

**Helper cleanup**, when that work is started. The firmware on the board is left as it is until then.

## Known issues

See the root README sections [What doesn't work (yet)](../README.md#what-doesnt-work-yet) and
[Planned](../README.md#planned), and [docs/FALCON_LESSONS.md](docs/FALCON_LESSONS.md).

Open CPU/helper items still relevant here: SD card writes can corrupt images; helper serial uploads
can stick until a half-finished transfer is closed; some user-mode prefetch bus-fault frames on the
board lack the FC/FB bits (not reproduced in simulation); turning on instruction tracing (T1) from
supervisor mode just before a `BSR` can loop forever; a stale bus-fault flag on a chained late BERR
is an open corner; the serial port can stall after one kind of blitter operation.

Video caveats still open: a single-buffer artefact on VGA around HDMI row 375; the RGB frame buffer
stores 4 bits per colour packed in 16 bits (the Falcon palette is 6; 16/24-bit colour is planned);
RGB modes taller than 240 lines have not been finished or tested on the new buffer and can still
roll; a debug HUD is still on the picture; a few leftover pixels can appear on HDMI line 0, above
the Falcon picture (cosmetic, and also present on the old block-RAM buffer). Heavier Videl modes (a
640-pixel 256-colour line, and other high-colour, true-colour and larger-resolution modes) are
work in progress (Dec 2026). The HDMI frame buffer in RGB-monitor mode now lives in DDR3 and is in
the flashed build F1b (1 Dec 2026): the GEM desktop, TOS alerts and FrontBench all display through
it, including FrontBench's Timer B split (screenshots on the front page). Writes use the 2-dummy-beat
workaround for lane 4; reads are 64-beat bursts. BSRAM use fell from 185 to 64 of 340. VGA-monitor
modes never used that frame buffer: they already run at about 60 Hz with 640x480 timing, so the
picture goes to HDMI more or less directly through a small ping-pong line buffer (`u_rgb`); their
limit is the SDRAM read speed, which is being fixed now. The CPU timing path that blocked this
(RETRY → ADR_EFF_I) is fixed in the WF68K30L core (clk_cpu030 17.35 MHz, cycle counts unchanged).
Next: double buffering and 16/24-bit colour, then the new RGB modes, then the heavier VGA modes. The
stray top-line pixels are cosmetic and pinned for later.

In this tree, `sim/tb_bus_sdram` failed after the folder was made self-contained; the bus logic was
not changed in that commit, and the failure is still to be checked.
