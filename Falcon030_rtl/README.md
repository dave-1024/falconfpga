# Falcon030_rtl

RTL for the **Atari Falcon030** core on a Sipeed Tang Console 138K. This folder is self-contained: the WF68K30L
CPU, reused ST peripherals, board support, helper HDL, and a copy of the helper firmware source all live here.
The ST core in `Atarist_030_wip/` is retired for now and is left untouched, and now sits in the archive zip in [`Historic_retired_workbench/`](../Historic_retired_workbench/README.md); if something
else is needed from it later, the module is copied in.

Build and flash from **main**. Project overview and credits: the root [`README.md`](../README.md).
Other branches are in-flight development and are not for building. How the core got here:
[`docs/FALCON_HISTORY.md`](../docs/FALCON_HISTORY.md).

**To build and flash it, follow [BUILD.md](BUILD.md)** (what you need, the FPGA build, the helper build,
flashing, and SD card setup). Lessons and every bug found, including Falcon-era items:
[docs/FALCON_LESSONS.md](docs/FALCON_LESSONS.md). Design note: [docs/DESIGN.md](docs/DESIGN.md).

## Status (12 Dec 2026): P162, the current build

Main now builds **P162**: PR29 (below) plus further 68030 speed and timing improvements (write posting and 2-clock ADDX/SUBX), a faster blitter-to-memory connection (`hdl/bus/falcon_blt_port.v`), a general 68030 fix, and a timing clean-up. The new placement of the design renumbered some post-synthesis `falcon_bus` LUT names, so `GROUP grp_din` in `hdl/dsp/dsp_region.cst` was refreshed (119 cells). Gowin V1.9.12.03 (Gaming-Laptop): setup and hold TNS 0.000 on all 56 clock rows, `timing_pairs` passes on every pair, clk_cpu030 **17.189 MHz**, clk32_core **35.593 MHz**, clk_sd80 **102.492 MHz**; 77,578 LUT and 7,409 ALU. The bitstream is `falcon_P162.fs` (40,345,269 bytes), md5 `254b19b4c2f04cd114666fa0affd41d6`; the `.bin` ends at `0x4CD320` and the programmer reported the end at `0x4CD400`. The helper is unchanged (**falcon3+usbh7**, md5 `a9c7d17d5a9b4bf1c21a19964c1cbb09`). The ready-to-flash zip in [`../falcon_built/`](../falcon_built/) holds this pair and replaced the PR29 zip.

- Board results (11 Dec 2026, Tang Console 138K), GEMBENCH 6.31 against a stock Falcon030 (TOS 4.04, ST medium 640×200×4, blitter on, caches on, ST-RAM): Display **102%** (PR29: 97%), CPU **111%**, average **106%** (PR29: 104%), blitting **2.070 s / 104%** (PR29: 2.520 s / 85%), VDI Scroll **6.000 s / 103%** (PR29: 6.675 s / 93%), RAM Access **16.910 s / 111%**. FrontBench **2166** lastcount (PR29: 2155).
- Sonolumineszenz ran cleanly from start to finish (about 6.7 minutes, through to the diver picture), with no visible glitches, no clipped samples and no audio dropouts.
- **68030 `(An)+` bug, found with the Hmmm demo.** For `ADDA` / `CMPA` / `SUBA (An)+`, the address-register post-increment could be taken from the acknowledge of the previous instruction's still-pending overlapped write instead of from the instruction's own operand read. An was then incremented before the read, the read used An+size, and An ended up incremented twice. Fix: the increment now waits for the instruction's own completed read (and does not happen if that read ends in a bus error). On the board, Hmmm now unpacks with no bombs. A second Hmmm problem, a silent hang at the very start of the demo around the DSP upload and VBL handover, is still being investigated.
- Timing: a reset signal into the SDRAM controller's clock that the tools had merged with an unrelated register, which left a negative (report-only) slack on the PR29 and combined builds, is now kept as its own register, so the builds meet timing cleanly. Unused debug logic is being removed to give later builds more spare timing, without changing cycle counts.

## Status (11 Dec 2026): PR29, the previous build

Main now builds **PR29**: the VBLFIX build below plus **laoo's timing fix (pull request #29, merged 11 Dec 2026)**. Two paths inside the 68030 that the timing tools counted but that the design never actually uses were taken out of the timing check (`DR_DNZ` / `DR_DEC` now select the register with `DR_SEL_ADH_2` instead of `DR_SEL_RD_2`, and `STORE_DISPL` for MOVEP memory to register comes from `MOVEP_M2R_GO` instead of `NEXT_FETCH_STATE`); the CPU behaviour is unchanged. The PR adds two test programs, `sim/romtest/dbcc_bfins.S` and `sim/romtest/movep_bcc.S`. Because the PR renumbered some post-synthesis `falcon_bus` LUT names, `GROUP grp_din` in `hdl/dsp/dsp_region.cst` was refreshed in the merge (117 cells, was 112; the box is unchanged), so main builds out of the box. Gowin V1.9.12.03 (Gaming-Laptop): the timing gate passed, clk_cpu030 **16.891 MHz** (VBLFIX 16.012 MHz), clk32_core **35.795 MHz**, clk_sd80 **108.9 MHz**, levels 25, `sdram/cpu_q -> din_r` +5.543 ns; the only negative row is the accepted report-only `u_tos_mnt/hold_s -> sdram/rst_s` (-0.343 ns). 77,872 LUT and 7,394 ALU. The bitstream is `falcon_PR29.fs` (40,705,631 bytes), md5 `5b88c57e21a41d89b7beb1800ef5918c`; the `.bin` ends at `0x4D8256` and the programmer reported the end at `0x4D8300`. The helper is unchanged (**falcon3+usbh7**, md5 `a9c7d17d5a9b4bf1c21a19964c1cbb09`). The ready-to-flash zip in [`../falcon_built/`](../falcon_built/) holds this pair and replaced the VBLFIX zip.

**Checked on the board (11 Dec 2026, Tang Console 138K).** GEMBENCH 6.31 (TOS 4.04, ST medium 640×200×4, blitter on, D+I cache on, ST-RAM): Display **156%**, CPU **283%**, average **210%**. FrontBench: **2155** lastcount. Sonolumineszenz ran from start to finish with clean stereo audio. No freezes or visible glitches.

**Demo timing (11 Dec 2026).** The Sonolumineszenz 3D intro runs a fixed number of rendered frames (about 1,063, set per scene as 190 / 238 / 288) with a triple-buffered flip and no VBL wait, so its length follows the frame rate. Hatari renders it at about 31 fps (an earlier "~8 updates/s" came from Hatari's AVI saving every 6th VBL), the board at about 15 fps. About 50% of the frame time is in one ST-RAM loop at `$1757FA` (`move.l` / `addx.l` / `adda.l` / `dbf`) and about 16-20% in polling the DSP host port (`$FFFFA202`). Hatari runs that loop in 16 clocks; a real Falcon should take about 22-26; the board measures 27-28. So most of the 2x gap is Hatari being too fast, and the board is about 10-25% behind real hardware. Under investigation: `addx` / `adda.l` at 4 clocks against 2, overlapped/posted long writes, and the DSP host-port wait share.

### Status (11 Dec 2026, earlier): VBLFIX

The build before PR29, **VBLFIX**: the SONO build below plus (1) **the VBL interrupt request is latched until the level-4 interrupt is acknowledged** (the Falcon's COMBEL / ST GLUE behaviour; the core could lose a request when the CPU answered late, and Sonolumineszenz then held striped frames for 0.3 to 1.4 s), (2) a few memory-access speed-ups (a speculative SDRAM read for byte and word reads that have a word buffer to check, taking an ST-RAM word read from 5 to 4 clocks; an early post of aligned long ST-RAM writes; a MOVE fast path that loads the write address from An sooner); these add to the earlier bus work in main: the ST-RAM early-DSACK four-clock read, and the optional TT-RAM five-clock long read with a burst for cache-line fills, and (3) a small placement group for the bus read-data register and its last two mux levels next to the SDRAM controller's read registers, which is what let this build meet its timing. Gowin V1.9.12.03: Gowin's timing report is met on every clock, clk_cpu030 **16.01 MHz** (16 MHz floor), clk32_core **32.01 MHz**; 76,712 LUT and 7,391 ALU. The margins are tiny (the worst setup slack is 0.015 ns on clk32_core, 0.025 ns on clk_cpu030), so the next source change can easily miss timing. The bitstream is `falcon_VBLFIX.fs` (40,450,655 bytes), md5 `59317e0f0277b117d6cec8e2a0d56347`, and ends at about `0x4D0650` (worked out from the file size). The helper is unchanged (**falcon3+usbh7**, md5 `a9c7d17d5a9b4bf1c21a19964c1cbb09`). The ready-to-flash zip in [`../falcon_built/`](../falcon_built/) held exactly this pair and replaced the SONO zip, until it was replaced by the PR29 zip later on 11 Dec 2026.

**Checked on the board (11 Dec 2026).** Sonolumineszenz (Avena) runs from start to the END picture with its music and was compared side by side with a Hatari 2.5.0 recording: the music matches (waveform correlation 0.965, level within 0.2 dB, same pitch, no dropouts), the pictures match closely, and the multi-frame striped freezes are gone (4 single striped frames remain in the whole run). Still open: the 3D intro scenes (landscape, dolphins, particles, head) last about twice as long as in Hatari (later on 11 Dec 2026 this was traced to the board drawing those frames at about half Hatari's rate; see the PR29 status above); the Avena logo shows its fade-out but not Hatari's fade-in and hold; 8 white-border frames (the pinned 100 Hz VGA letterboxing); beetle flicker and magenta line not re-checked. Also done today: the 68030 cycle profile ([`../MC68030_CYCLE_PROFILE.md`](../MC68030_CYCLE_PROFILE.md), 616 variants of 106 instructions, 52% matching or beating the MC68030 manual).

**In flight:** DSP bug-hunting and demo timing against Hatari; the 68030's remaining slower instructions (traps and exceptions first) and odd-word STERM corner cases; 800×600 screen modes; Jaguar-style joypad ports from a USB gamepad; more timing margin. On hold: 100 Hz VGA letterboxing on HDMI, and the 68882 FPU (until a stable release).

### Status (9 Dec 2026): SONO

Main now builds **SONO**: the FDSND build below, with the Sonolumineszenz fixes (crash fixes, scrolling words, letterbox) and the hard-disk fixes. Gowin V1.9.12.03: timing met on every clock, clk_cpu030 **16.40 MHz**. The bitstream is `falcon_SONO.fs`, md5 `4fb585ee18afab268e49fdcbed6044f7`, and ends at about `0x4F3F00` (worked out from the file size). The helper is unchanged (**falcon3+usbh7**, md5 `a9c7d17d5a9b4bf1c21a19964c1cbb09`). The ready-to-flash zip in [`../falcon_built/`](../falcon_built/) held exactly this pair until it was replaced by the VBLFIX zip on 11 Dec 2026. Sonolumineszenz works through to its END picture; still being worked on: the missing Avena logo, a flicker on the beetle scene, short frames that flash as vertical bars, and a magenta line (see [docs/DSP.md](docs/DSP.md)).

### Status (8 Dec 2026): FDSND

The build before it, **FDSND**: the DSP46 build (below) plus the optional **floppy drive sound** (BLI-70, suggested by
Łukasz Jokiel). The floppy drive makes a short click in the HDMI sound each time its head steps. It is switched
on in the F12 menu (Settings > **Floppy sound**: On/Off, helper option `E`) and is off after power-on. The click is a
10 ms, 250 Hz square wave mixed into the HDMI audio (`hdl/misc/floppy_click.v`). On the board (8 Dec) the clicks were
heard with the option on, with silence when it was off.
Gowin V1.9.12.03: timing met on every clock, clk_cpu030 **16.46 MHz** (16 MHz floor). The bitstream is
`falcon_FDSND.fs`, md5 `31dacbd3f4693c90a58f9e2b2c259ab9`, and ends at `0x4FBC00` (about 1 MB below the helper at
`0x600000`). The helper is unchanged: **falcon3+usbh7**, md5 `a9c7d17d5a9b4bf1c21a19964c1cbb09`. The FDSND zip was replaced on 9 Dec 2026 by the SONO zip, that on 11 Dec 2026 by the VBLFIX zip, and that later on 11 Dec 2026 by the PR29 zip, in
[`../falcon_built/`](../falcon_built/), which is the only prebuilt download kept in the
repository (a DSP-free core can still be built from main with `FALCON_DSP=0`).

Also checked on the board: **ACE Tracker 2** (New Beat's Falcon tracker) loads, takes mouse clicks and played a song
all the way through with sound (7 Dec). **Sonolumineszenz** (Avena) now runs all the way through on the board, to its
END picture, and does not crash (9 Dec). Fixes for the broken scrolling words and the letterboxed picture are now in
the source on main. The remaining differences (missing Avena logo, beetle-scene flicker, short frames that flash as vertical bars, a magenta line) are still being worked on. **hmmm** (Avena), the next demo after it, is being worked on now (see the 12 Dec 2026 status above). See [docs/DSP.md](docs/DSP.md).

**DSP placement area (note, 8 Dec 2026).** The DSP placement box in `hdl/dsp/dsp_region.cst` (R26-100 C106-178) sits on
top of the 68030, so the tools could not honour it and quietly dropped it. The placement is being corrected (David approved the fix on 8 Dec): a new box (R2-62 C2-80) is in progress on a local
branch and has not reached main yet, so the description in this file and in [BUILD.md](BUILD.md) still shows the old one.

## Status (7 Dec 2026): the DSP is in main (DSP46)

*This was the status of the DSP46 build, which FDSND (above) extends; the numbers below are DSP46's.*

Main now has the **DSP56001** (the Falcon's DSP), build **DSP46**, together with the USB host below.
It is our own design, written from scratch for this project from the Motorola manuals, not a port
of an existing core. Its 24×24 multiplier uses two of the FPGA's on-chip hard DSP blocks (one
MULT27X36 on the GW5AST; the add that finishes a MAC is ordinary logic).
It is built in by default: `build_falcon.tcl` uses `place_option 1` and a DSP placement area
(`hdl/dsp/dsp_region.cst`); `FALCON_DSP=0` builds without the DSP. Gowin V1.9.12.03: timing met on every clock including hold, clk32_core **32.945 MHz**,
clk_cpu030 **16.295 MHz** (16 MHz floor), USB 102.0 MHz, DDR3 52.0 MHz. Booted from flash on the board with the
`falcon3+usbh7` helper: TOS 4.04 desktop, our DSP self-test **DSPT1 passes**, our DSP sound-DMA test (DMA2DSP) runs
without hanging, a tone from the DSP is heard on the HDMI sound, Steven Tattersall's (Avena) 3K Fish demo runs,
**Maggie 26's DSP-rendered 3D intro now displays correctly** (it used to stay black), a **DSP-mixed MOD player
plays music** on the board, and **Binliner's DSP plasma effect** runs. The bitstream ends at `0x4F7D00`,
about 1 MB below the `0x600000` limit (the helper firmware). **Still being worked on:** we are testing demanding demos that
push the system, and DSP bug-hunting continues. A DSP tone kept playing after our test ended. Some
VGA-only demos appear letterboxed on HDMI (the demo itself runs; the cause is still being looked into).
On this DSP build, mouse clicks worked in ACE Tracker 2 (checked 7 Dec); a USB keyboard, hubs and gamepads have not been re-checked on it yet. Everything about the DSP is on the page
[docs/DSP.md](docs/DSP.md).

## Status (6 Dec 2026)

Main now has laoo's **full-speed USB host with hub support** (PR 28): the **left** USB-A socket takes low- and full-speed keyboards, mice and gamepads, directly or through hubs; the **right** socket keeps the old low-speed host. The host engine is in `hdl/usbh/` and the USB stack (TinyUSB, MIT) is in the helper, which now identifies itself as `falcon3+usbh7`; the core and the helper must be updated together. Build setting then: `place_option 3` in `build_falcon.tcl` (now only used with `FALCON_DSP=0`; the default DSP build uses `place_option 1`) (Gowin V1.9.12.03: clk_cpu030 Fmax **16.65 MHz**, `timing_pairs` rc=0, TNS=0; `place_option 0` gave 15.15 MHz on this tool version and misses the 16 MHz floor). Booted on the board with the usbh7 helper; this was build USB1 (bitstream md5 `dd6f2f60ab2896211ced778512615dfc`); the ready-to-flash zip in [`../falcon_built/`](../falcon_built/) was the USB1 core then, and now holds the current FDSND build, which has the same USB host (the USB1 zip itself was removed on 8 Dec 2026). User guide: [docs/USB.md](docs/USB.md); design and tests: [docs/USB_HOST.md](docs/USB_HOST.md).

Main now includes the optional, **experimental 16 MB TT-RAM** (falcon `c4fd38b`, core build **TT8c**),
off by default: switch it on with F12 > Settings > TT-RAM (exp) and restart. User notes:
[../docs/TT-RAM.md](../docs/TT-RAM.md). It also has the HDMI audio fix (the sound sample changes only
at the clk_audio falling edge, which removed single-sample clicks). On the board: FreeMiNT with XaAES
and TeraDesk boots with TT-RAM on and shows it as free memory; the TT8TEST stress test (code, stacks,
file reads and program loading in TT-RAM, caches on) passes with no errors; TOS 4.04 boots to the
desktop with TT-RAM off. The 030 cache line fill from TT-RAM is a burst (TT6b), and the bus holds AS/DS
through the burst like a real 68030 (TT8), with no burst during PMMU table walks (TT8c). Merged-main
build **falcon_MAINTT**: Gowin V1.9.12.03, 0 errors, `timing_pairs` rc=0, TNS=0 on every clock, clk_cpu030 Fmax **16.655 MHz** (16 MHz floor), bitstream md5 `a55a58d9afdd2b0d58aa8964649de930`; loaded into SRAM and tested on the board, not flashed.
Main also has the register-driven picture placement and screen-mode work (falcon `5a62f5c`, board
build **falcon_TIP1**): the Videl border registers place the picture on the HDMI screen, pictures
wider than 640 columns (or line-doubled and taller than 480 rows) are shrunk to fit the 640x480 HDMI picture, other taller pictures are cropped to the centre, and the screen base is reloaded at the picture start,
as on a real Falcon, which fixed Llamazap's flickering logo. Build: Gowin V1.9.12.03, 0 errors,
`timing_pairs` rc=0, TNS=0 on every clock, clk_cpu030 Fmax **16.176 MHz** (16 MHz floor), bitstream
md5 `ab0b26b0c052c8bc9a51a34cf8f3d4e7`; loaded into SRAM and tested on the board (TOS 4.04 desktop,
a nine-mode test program, Llamazap), not flashed. The shrink-to-fit change (falcon `ad19f9f`, board build **falcon_FIT1**): Gowin V1.9.12.03, 0 errors, `timing_pairs` rc=0, TNS=0, clk_cpu030 Fmax **16.768 MHz**, bitstream md5 `c7ae945094d8db36a3441c50f29f9780`; loaded into SRAM and tested on the board (nine-mode test, TOS 4.04 desktop, Llamazap), not flashed. A real 800x600 HDMI output did not work on the board, so the HDMI picture stays 640x480. Not in main yet, in progress: a USB-gamepad joypad port at `$FF9200` / `$FF9202` (Jaguar-style pads). The sections below are older status entries, newest first.

## Status (3 Dec 2026)

Flash 0 then held **SCSI1b** (falcon `ce60a66`, 3 Dec 2026; the board has moved on since, see the status at the top): IDE1 plus the Falcon SCSI-2 port
(an NCR 5380 reached through the floppy DMA chip, `hdl/peri/falcon_scsi.v`). Up to seven
disk images, SCSI IDs 0-6 (the Falcon itself is ID 7). INQUIRY vendor/product/revision
come from `falcon.ini` (`scsi0_vendor=` and friends). The register-level behaviour was
checked against EmuTOS `bios/scsi.c` and Hatari `src/ncr5380.c`. `$FF8780` (the TT 5380)
bus-errors, as on a real Falcon. EmuTOS 1.4 UK, with SCSI ID 0 (`/sd/scsi0_48m.img`) and
IDE0 both mounted, listed D: next to C:, read README.TXT, and copied a file from C: to D:
(byte-exact when read back from the image; still there after a cold boot from flash).
TOS 4.04 boots with SCSI present; HDX / HDDRIVER has not been tried yet. User guides:
[docs/IDE.md](docs/IDE.md), [docs/SCSI.md](docs/SCSI.md). The helper in flash then was
**falcon3** (it identifies itself as `falcon3, Dec  3 2026 07:14:22`): `mount scsi0`..`scsi6`,
`eject`, `scsi`, plus falcon2's IDE mount, `mount tos` and `zfill`. Written 3 Dec 2026,
07:53-07:56 UK with op 53 (start `0x000000`, end `0x049EB00`, `< 0x500000`, no bulk erase),
verified with op 66 ("Verify Flash successfully"). Bitstream `falcon_SCSI1b.fs`, md5
`6b518f8264a0be12dcedabb33584becc`, helper md5 `1aacc876a40a2ae4ca5dbaa19e503178`,
Gowin V1.9.12.03, 0 errors, `timing_pairs` rc=0, TNS=0. clk_cpu030 Fmax **16.801 MHz**
(16 MHz floor). CPU cycle counts are unchanged. Previous flash 0 was IDE1.

Earlier status: flash 0 held **IDE1** (falcon `d70111a`, 3 Dec 2026): DMA1b plus the Falcon IDE
interface at `$FFF00000` (`hdl/peri/falcon_ide.v`). EmuTOS 1.4 UK listed C:, read README.TXT,
and copied a file to C:. Helper **falcon2** (`falcon2, Dec  2 2026 23:15:10`). Written 3 Dec
2026, 00:11-00:14 UK with op 53 (end `0x0488200`), verified with op 66. Bitstream
`falcon_IDE1.fs`, md5 `fd5bf70dc94ec76ca021549bd7b9d0f9`, clk_cpu030 Fmax **16.302 MHz**.

Earlier status: flash 0 held **DMA1b** (falcon `b675cab`, 2 Dec 2026): YM1 plus Falcon DMA sound (`$FF8900-$FF8925`)
and the sound crossbar/codec registers (`$FF8930-$FF8943`), in `hdl/peri/falcon_dmasnd.v` on clk_32.
STE-compatible rates are the real Falcon ones (25.175 MHz / 256 / 2, 4, 8 = 49170 / 24585 / 12292 Hz;
6.25 kHz still mutes). DMA playback mixes with the YM2149 into HDMI. The helper in flash was
**falcon1c** (`72ea3d8`; it identifies itself as `falcon1c, Dec  2 2026 11:38:23`). Written 2 Dec 2026,
17:13-17:16 UK with op 53 (start `0x000000`, end `0x0497A00`, `< 0x500000`, no bulk erase), verified
with op 66 ("Verify Flash successfully"). HDMI sound was checked on the board: an isolation test
(YM 300 Hz + DMA 1200 Hz, then swapped, then each alone) was clean; Paula 2.4 plays MODs at the
correct tempo and pitch at 25 kHz; 50 kHz with interpolation overloads the 16 MHz 030 (expected);
PSG digi (`psgdigi3`) at 8 kHz and 16 kHz was clean, with pitch within about 0.1% of Hatari. Bitstream
`falcon_DMA1b.fs`, md5 `b5dec0914827cabbc52c3103f3b66763`, Gowin V1.9.12.03, 0 errors,
`timing_pairs` rc=0, no negative slack on any clock. clk_cpu030 Fmax **16.056 MHz** (16 MHz floor).
CPU cycle counts are unchanged. Previous flash 0 was YM1.

Earlier still: flash 0 held **YM1** (falcon `02cf186`, 2 Dec 2026): SD1 plus YM2149 sound over HDMI (JT49 at
`$FF8800`, run-time Sound out Off / HDMI switch, helper option A / `falcon.ini` `var A=0|1`,
default HDMI / `var A=1` in the ready-to-flash `falcon.ini`). Off keeps the `hdmi_640` DVI stream bit-identical to `DVI_OUTPUT(1)`; HDMI adds
data islands and 48 kHz YM audio. I2S is left silent (analogue later). If a monitor or HDMI-to-DVI
adapter/cable shows no picture, set Sound out Off or `var A=0`. The helper in flash is
**falcon1c** (`72ea3d8`; it identifies itself as `falcon1c, Dec  2 2026 11:38:23`). It keeps
falcon1b's `mdown`/`mup` and takes `sdc_image_open()` from FPGA-Companion (laoo PR #26 /
MiSTle-Dev `a367ab6`) so fragmented floppy images mount reliably. Written 2 Dec 2026, 12:26-12:28
UK with op 53 (start `0x000000`, end `0x048B500`, `< 0x500000`, no bulk erase), verified with
op 66 ("Verify Flash successfully"). A cold boot with `var A=1` reaches the desktop with HDMI sound on (picture still fine on the
capture device; if a DVI-only monitor or HDMI-to-DVI adapter/cable shows no picture, use Off /
`var A=0`). HDMI sound was checked on the board with `ymtest.st` (C-major scale) and earlier
with FrontBench. Bitstream `falcon_YM1.fs`, md5 `fca166f2eae47df02d0cca00436db01f`, Gowin
V1.9.12.03, 0 errors, `timing_pairs` rc=0, no negative slack on any clock. clk_cpu030 Fmax
**16.811 MHz** (16 MHz floor), clk32_core 35.328 MHz, clk_sd80 103.419 MHz, clk_hdmi640_pix
76.572 MHz. CPU cycle counts are unchanged. Previous flash 0 was SD1.

Earlier status: flash 0 held **SD1** (falcon `075f0e1`, 2 Dec 2026): M1f plus the ST core's SD write hardening
(`WRITE_FIX(1)`, `HARDEN(1)` and `DEBUG_LOG(1)` on the `sd_card` instance in `falcon_top.sv`;
`sd_err` was already wired to the FDC). Helper/MCU writes no longer jam in CMD24 (state 13).
The helper then was **falcon1b** (`784b1ab`; console `mdown`/`mup`; `falcon1b, Dec  2 2026 08:39:00`).
Written 2 Dec 2026, 10:02-10:04 UK with op 53 (start
`0x000000`, end `0x0487700`, `< 0x500000`, no bulk erase), verified with op 66 ("Verify Flash
successfully"). A cold boot reached the desktop, and a helper upload including sector 739521
(the one that had failed all morning) succeeded with 0 WERR, give-ups, timeouts or bad tokens.
The GEM desktop was then used in 320×200 true colour. Bitstream `falcon_SD1.fs`, md5
`01753cef74b0829b9526f0496453b2df`, Gowin V1.9.12.03, 0 errors, `timing_pairs` rc=0, no negative
slack on any clock. clk_cpu030 Fmax **16.556 MHz** (16 MHz floor), clk32_core 35.178 MHz,
clk_sd80 123.757 MHz, clk_hdmi640_pix 69.104 MHz. CPU cycle counts are unchanged (the CPU sources
are the same as M1f). Previous flash 0 was M1f.

Earlier status: flash 0 held **M1f** (modes `95dafea`, 2 Dec 2026): all the standard Falcon screen modes work on the RGB and
the VGA monitor setting (18 RGB and 16 VGA modes in the MODETEST run, see
[docs/screen_modes_plan.md](docs/screen_modes_plan.md)). M1f is M1e plus the debug readout rows switched off
(`DBG_HUD = 0` in `falcon_soc.v`; set it to 1 to draw them again). Written 2 Dec 2026, 06:56-06:59 UK with op 53
(start `0x000000`, end `0x04AB000`, `< 0x500000`, no bulk erase), verified with op 66 ("Verify Flash
successfully"), cold boot to the desktop and alerts checked. Bitstream `falcon_M1f.fs`, md5
`210dea44eb359bbc767f3733b6c82ef8`, Gowin V1.9.12.03, 0 errors, `timing_pairs` rc=0, no negative slack on any
clock (clk_cpu030 setup TNS 0). clk_cpu030 Fmax **16.318 MHz** (16 MHz floor), clk32_core 32.535 MHz, clk_sd80
118.839 MHz, clk_hdmi640_pix 69.143 MHz. CPU cycle counts identical to the base (the CPU sources are
byte-identical to M1e, whose speed run matched). M1e (`falcon_M1e.fs` md5 `c908075a9b1ae1e0bd29c12fffa5cf71`,
Fmax 17.269 MHz) measured FrontBench **1970** / 1963 from flash; M1f was not re-run (it changes only the debug
overlay). Previous flash 0 was M1e.

Earlier still: flash 0 held **F1b** (`58945a8`, 1 Dec 2026): the HDMI frame buffer in RGB-monitor mode lives in
**DDR3** (`falcon_ddr3_fb`) instead of the 640x240x12 block-RAM `u_fb`, and the WF68K30L core has the
T10/T10b timing fix. Written 1 Dec 2026, 18:20-18:23 UK with op 53 (start `0x000000`, end
`0x0483900`, `< 0x500000`, no bulk erase) and verified with op 66 ("Verify Flash successfully").
Bitstream `falcon_F1b.fs`, md5 `6dce60e91893f949f53170cd5d795961`, Gowin V1.9.12.03. `timing_pairs`
passes with no exemptions. clk_cpu030 Fmax **17.350 MHz** (16 MHz floor), clk32_core 37.157 MHz,
clk_sd80 140.691 MHz. Block RAM use is **64 of 340** (it was 185). Instruction cycle counts are
unchanged (the simulation regression and the speed run are identical to before). The build from
`main` makes exactly this bitstream. Previous flash 0 was AX2b (`84f068f`, md5 `85de0bc4...`).

FrontBench on F1b (RGB mode, full run, DDR3 frame buffer): first pass lastcount **1956**, end-of-run
screen **1945 Frames / 1945 lastcount** (`docs/img/frontbench_result_F1b.png`, shown in [docs/FALCON_HISTORY.md](../docs/FALCON_HISTORY.md); the front page shows the later 11 Dec 2026 run of the speed-up build now in main, `frontbench_result_DEC12.png`, 2166 lastcount);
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
- DDR3 HDMI frame buffer, the CPU timing fixes, all standard RGB and VGA screen modes, the SD write fix, YM2149 and DMA sound are in flash (DMA1b).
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
  in ST-RAM, SDRAM at 80 MHz, SD card reads and writes (SD1), EmuTOS 1.4 512 KB, FreeMiNT 1.19
  (MMU memory-protection test passed with zero failures). A 320×200 true-colour GEM desktop has
  been used on the board.
- Being checked: S8 once bombed on the first boot after it was written to flash (bus error at
  `$E80000` on the TOS cold path); 5 forced cold boots of S8f from SRAM were clean. With S8 in
  flash 0 the USB debugger once stayed away until FPGA recovery mode was used (unproven lead).
- Done (1-2 Dec 2026): the other Falcon screen modes through DDR3 and the SDRAM line-fetch port: 8-word bursts into a
  2-bank line buffer with the next line prefetched (about 10 MB/s to over 35 MB/s). A waiting CPU request goes
  ahead of any screen burst that has not started, and a burst in progress stops at the next word for it; CPU cycle
  counts are identical. All standard RGB and VGA modes work (M1f, still in SCSI1b). Overscan and custom resolutions were still open then; they are done now (register-driven picture placement, in main).
- Done (YM1): YM2149 sound over HDMI with a Sound out Off / HDMI switch (`var A`, F12 Settings).
- Done (DMA1b): Falcon DMA sound and the sound crossbar (`falcon_dmasnd.v`), mixed with the YM into HDMI,
  at the Falcon rates 49170 / 24585 / 12292 Hz; YM sample playback also checked on the board.
  See [docs/DMA_SOUND_PLAN.md](docs/DMA_SOUND_PLAN.md).
- Sound decisions (2 Dec 2026): analogue (I2S/headphone) output and 48 kHz resampling are parked
  (sound is HDMI only; revisit 48 kHz only if a display has problems). Next after the TRAKPLAY
  crash investigation: recording with a built-in test tone (500 Hz / 1 kHz, one per channel,
  F12 option to swap left/right); the Tang Console has no audio input. Record/ADC remains a stub for now.
- Done (IDE1): Falcon IDE at `$F00000` (`falcon_ide.v`), EmuTOS + FAT image checked on the board.
  TOS 4.04 + HDX/AHDI/HDDRIVER is still to be tried. See [docs/IDE.md](docs/IDE.md).
- Done (SCSI1b): Falcon SCSI-2 (NCR 5380 behind the DMA chip), up to seven disk images,
  SCSI IDs 0-6. EmuTOS + FAT image checked on the board (HDX / HDDRIVER pending).
  See [docs/SCSI.md](docs/SCSI.md) and [docs/SCSI_PLAN.md](docs/SCSI_PLAN.md).
- Not yet: recording (planned as above), Linux (the Atari bootstrap starts, then returns
  to the TOS 4.04 desktop), the F12 menu's Reset option. Analogue output is parked. The
  Falcon has no ACSI port.

The timing goal is the MC68030 manual's cycle counts against zero-wait-state memory. If a count cannot match
exactly, slightly faster is better than slower. No Fmax chasing beyond keeping clk_cpu030 at or above 16 MHz.

## Layout

- `hdl/top`, `hdl/bus`, `hdl/video`, `hdl/peri` — Falcon-native RTL
- `hdl/cpu030` — WF68K30L (local copy)
- `hdl/atarist`, `hdl/fdc1772`, `hdl/ikbd`, `hdl/hdmi`, `hdl/misc`, `hdl/tang`,
  `hdl/helper` — local copies of the modules the Falcon build uses
- `hdl/usbh` — USB host engine for low and full speed (hubs; keyboards, mice and gamepads). The host stack
  is in the helper. See [docs/USB.md](docs/USB.md) and [docs/USB_HOST.md](docs/USB_HOST.md).
- `hdl/jt49`, `hdl/gstmcu` — YM2149 (JT49 wired in YM1 at $FF8800) and a copy of STE DMA sound (unused; Falcon DMA is `hdl/peri/falcon_dmasnd.v`)
- `osd/falcon.xml`, `osd/falcon_xml.hex` — Falcon OSD menu used by the build
- `helper/` — the AE350 helper firmware source ("falcon3+usbh7", Falcon-only), plus `helper/osd/`.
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
README, [What doesn't work (yet)](../README.md#what-doesnt-work-yet-and-whats-next)):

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
(playback done). IDE is in IDE1 and SCSI-2 is in SCSI1b (EmuTOS tested; TOS 4.04 + HDX /
HDDRIVER not yet).

**Serial port and Wi-Fi modem (planned):** bring the Falcon's serial port out to spare pins on the
board's header, so an ESP32 running WiModem firmware can be wired straight on as a Wi-Fi "modem" for
terminal programs and BBSes. Both sides use 3.3 V, so the wires go straight across (TX to RX, RX to TX,
ground to ground) with no RS-232 level-shifter chip, such as a MAX232, which would damage both boards.

**Sound (YM2149 over HDMI works in YM1, 2 Dec 2026, task BLI-35).**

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
**falcon3+usbh7** (6 Dec 2026), which keeps all of those and adds the USB host stack; FDSND uses the same helper.
The F12 menu's Reset option still does not work.

## Known issues

See the root README section [What doesn't work yet, and what's next](../README.md#what-doesnt-work-yet-and-whats-next),
and [docs/FALCON_LESSONS.md](docs/FALCON_LESSONS.md).

Open CPU/helper items still relevant here: some user-mode prefetch bus-fault frames on the
board lack the FC/FB bits (not reproduced in simulation); turning on instruction tracing (T1) from
supervisor mode just before a `BSR` can loop forever; a stale bus-fault flag on a chained late BERR
is an open corner; the serial port can stall after one kind of blitter operation. The F12 menu's
Reset option does not work yet. SD card writes and helper serial uploads, which could jam the card
in CMD24 (state 13), were fixed in SD1 (`075f0e1`, flashed 2 Dec 2026).

**TRAKPLAY** (TCB's module player) crashes or hangs with the 030 CPU caches on. It copies its
own replay code and runs it without flushing the cache. It plays fine with the caches off
(tested on the board, 2 Dec 2026). It was previously only tested in Hatari, which mostly ignores
the 030 caches, so a real Falcon would likely behave the same. Marked for possible further
investigation. One small difference from a real 030 is also worth checking later: our instruction
cache stores only half a 4-byte block when a run of code starts mid-block, whereas a real 030
fills the whole block.

Video caveats still open: a few leftover pixels can appear on HDMI line 0, above the Falcon picture (cosmetic, also
present on the old block-RAM buffer); the picture size and position still come from the standard mode list rather
than from every Videl timing register (true when this was written, 2 Dec 2026; overscan and custom resolutions have been done since, see "Register-driven picture geometry" under Planned); the debug HUD is off by default since M1f (`DBG_HUD` in `falcon_soc.v`). All standard Videl modes now
work (M1f, 2 Dec 2026; see [docs/screen_modes_plan.md](docs/screen_modes_plan.md)). The HDMI frame buffer in
RGB-monitor mode lives in DDR3 (first flashed in F1b, 1 Dec 2026), and the 18-bit palette and RGB565 true colour
reach HDMI unrounded. Writes use the 2-dummy-beat workaround for lane 4; reads are 64-beat bursts. BSRAM use fell
from 185 to 64 of 340. VGA-monitor modes use a small ping-pong line buffer (`u_rgb`) fed by the faster SDRAM line
fetch. The CPU timing paths that blocked this (RETRY to ADR_EFF_I in F1b, the T10b latch path in M1e) are fixed in
the WF68K30L core, cycle counts unchanged.

In this tree, `sim/tb_bus_sdram` failed after the folder was made self-contained; the bus logic was
not changed in that commit, and the failure is still to be checked.
