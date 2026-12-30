# FalconFPGA ready-to-flash build (30 December 2026: 100 Hz VGA over HDMI, Bad Mood status bar & MACCEL34 VIDEL fixes, F/I/S drive activity lights, 68030 Phases 1–5 speed-ups, FalconLinux, persistent NVRAM, helper falcon4+usbh7, built-in MC68882 FPU, DSP56001, USB host, IDE and SCSI-2)

This is a ready-to-flash build of the **FalconFPGA** core for a **Sipeed Tang Console 138K**. Loading these files into the board turns it into a recreation of the Atari Falcon home computer.

It is a personal workbench, not a finished product. Please read the [project page](https://github.com/dave-1024/falconfpga) before you buy any hardware because of this. The work stands on cores and tools written by other people — please read the [Credits](#credits) below.

## What is in this build (30 December 2026)

This zip is the **30 December 2026 board build of the current main**, flashed into the development board and booted there from flash: the Falcon core with **100 Hz VGA over HDMI**, the 30 December VIDEL fixes and on-screen drive activity lights on top of the 68030 Phases 1–5 speed-ups, the **`falcon4+usbh7` helper firmware**, and a known-working `falcon.ini`. It replaces the previous ready-to-flash build (29 December 2026). **Make sure your board is running the `falcon4+usbh7` helper** (flashed to `0x600000`, without bulk-erasing SPI flash; if you already flashed `falcon4+usbh7` from the 23, 28 or 29 December build, only `falcon.fs` changed). Gowin's timing report for this build met its timing on every clock with comfortable margin, for both setup and hold, with 0 unrouted nets and `timing_pairs.py` rc=0 (`clk_cpu030` 17.385 MHz, `clk32_core` 32.496 MHz, `clk_sd80` 85.263 MHz, `clk_hdmi640_pix` 26.473 MHz, 0.000 setup/hold TNS, `falcon.bin` 5,256,906 bytes; 0 added cycles across all 616 simulated 68030 variants and identical DSP56001 sim; board-verified on NetBSD 11.1 to login/user space, FalconLinux with TT-RAM, GEMBench 6.31 identical at 103%/110%/106% & VDI Graphics 97% / 10.965 s, Bad Mood E1M1, Hmmm, Sonolumineszenz v1.2, Binliner VGA, `VGA100T`, TOS 4.04, EmuTOS, drive LEDs, and F12 Reset). Never flash a custom build that fails its timing checks.

- **What is new since 29 December 2026:**
  - **Bad Mood status bar (VIDEL live video counter fix).** The core now supports live writes to the video address counter partway down a frame, like a real Falcon, so *Bad Mood*'s status bar draws cleanly.
  - **Mouse Accelerator 3 (unused VIDEL register fix).** The unused VIDEL registers `$FF8268`–`$FF827F` now answer like a real Falcon instead of causing a bus error, so Atari's *Mouse Accelerator 3* (`MACCEL34`) in the Falcon language disk AUTO folder installs cleanly with no bombs.
  - **On-screen drive activity lights (F/I/S).** Three small bottom-left tiles — **F** (floppy), **I** (IDE) and **S** (SCSI) — light **green on read** and **red on write**. They are **on by default**, and can be turned off in **F12 → Settings → Drive LEDs**.
  - **100 Hz VGA screen modes over HDMI.** 100 Hz VGA screen modes (as used by e.g. the Binliner VGA version) now run free-running at their programmed ~100 Hz rate through the DDR3 triple buffer and fill the HDMI picture at full speed with no letterboxing.
  - **Board testing note:** this build was tested on the live Tang Console 138K board with **TOS 4.04** (VGA 60 Hz and RGB 50 Hz desktops), **Binliner VGA** (`FREAKY` and `LANDSCAPE`, full height and full speed), our three-mode **`VGA100T`** test program (99–100 Hz across all three modes), and **Sonolumineszenz v1.2** in RGB 50 Hz (in addition to the earlier 30 December EmuTOS and Bad Mood checks). **NetBSD 11.1/atari was not re-run for this build** (it last passed on the 29 December build).

- **68030 instruction timing speed-ups — Phase 5 (29 December 2026).** Closed most of the remaining 68030 cycle-count gaps across multiplies, divides, bitfields, complex/memory-indirect addressing modes, `MOVE`/`MOVEP`/`CMPM`/`ADDX`/`SUBX`, `JMP`/`JSR`/`LEA`/`LINK`, exception refill, and MMU/special instructions. Verified on the live Tang Console 138K board with TOS 4.04, GEMBench 6.31 in ST Medium (Display 103%, CPU 110%, Average 106%, VDI Graphics 97% at 10.965 s — up from 95% on 28 December), DSP demos (*Hmmm* and *Sonolumineszenz*), FalconLinux 6.18.60, and NetBSD 11.1/atari.
- **68030 instruction timing speed-ups — Phases 1–4 (28 December 2026).** Closed remaining cycle-count gaps across exception entry and `RTE` (Phase 1), branches and control flow (Phase 2), shifts and rotates (Phase 3), and address-register moves/arithmetic (`MOVEA`, `ADDA`, `SUBA`, `ADDQ` to `An`) plus memory read-modify-write instructions (Phase 4). Verified on the live Tang Console 138K board with TOS 4.04, GEMBench 6.31 in ST Medium (Display 102%, CPU 110%, Average 106%, VDI Graphics 95%), DSP demos (*Hmmm* and *Sonolumineszenz*), FalconLinux 6.18.60, and NetBSD 11.1/atari.

- **FalconLinux (Linux 6.12.123 LTS) & VIDEL `HDE=$008D` fix (23 December 2026).** Fixed right-edge clipping in 320×240 high-colour Linux framebuffer mode (`falcon_videl_geom.v`). On the live board, FalconLinux (Linux 6.12.123 LTS, booted via EmuTOS) boots cleanly to its colour framebuffer console and `falcon login:` prompt (with `atari-falcon-ide`, keyboard/mouse, and Xorg/JWM/xterm support).
- **Persistent Falcon NVRAM (23 December 2026).** The Falcon's 64-byte settings memory is now automatically saved to `/sd/nvram.bin` on the SD card whenever TOS or software changes it, and reloaded automatically at boot, so settings survive cold resets and a full power-off of the board.
- **Fixed F12 OSD System Reset (23 December 2026).** Selecting **Reset** in the F12 on-screen menu now performs a true cold reset (`R=3`), clearing warm-boot memory and reloading TOS cleanly while keeping NVRAM intact.
- **New `falcon4+usbh7` helper firmware (23 December 2026).** Adds SD card file management (`rm`/`del`, `mv`, `df`), safe general-purpose high-speed binary uploads (`bput` up to 3.125 Mbaud, with built-in protection for `falcon.ini` and `atarist.ini`), and `nvram load|save|dump`. See [docs/HELPER_GUIDE.md](../docs/HELPER_GUIDE.md) for the full command reference.
- **NetBSD 11.1/atari GCC and g++ 12.5.0 verified (23 December 2026).** Both `gcc` and `g++` 12.5.0 run cleanly on NetBSD 11.1/atari (C compiles and runs; full C++ compiles need more RAM than the 10.6 MB ST-RAM-only image).

- **NetBSD 11.1/atari boots (21 December 2026).** Testing NetBSD 11.1/atari on the board uncovered several general 68030 memory-manager (MMU) and exception-handling bugs, and a timing problem in the HDMI picture path. All of them are fixed in this build, and they are general hardware corrections, not tricks for NetBSD. On the board, NetBSD 11.1 booted cleanly to its `login:` prompt, compiled and ran C programs with its own GCC 12.5.0 compiler, and ran the black-and-white **X11 desktop** (`twm`, `xterm`, `xeyes`, `oclock` and `xcalc`). NetBSD needs the optional 16 MB of TT-RAM switched **off**, because of a bug in NetBSD itself: with 14 MB of normal memory plus 16 MB of TT-RAM, two parts of the memory map NetBSD builds overlap. NetBSD is slow at 16 MHz (about half an hour to the login prompt).
- **ROM and vector-table write fix (21 December 2026).** On a real Falcon, writing to the ROM, or to the copy of the exception vectors that the hardware shows at the very start of memory (`$000000`–`$000007`), is not allowed and causes a bus error. The core used to accept such writes quietly; it now reports a bus error, like the real machine. The stock, unpatched `atari-bootstrap` loader that starts Linux/m68k relies on this: when the write did not fail, it decided the machine was an Afterburner040 (a 68040 accelerator card) instead of a plain Falcon 030. On the board, the unpatched loader now reports `Model: Falcon`. TOS 4.04 still boots to the GEM desktop.
- **Linux/m68k now boots (LX1, 18 December 2026).** A small Linux/m68k system (Linux 6.18.60 with a BusyBox command-line shell) now starts from a hard-disk image on the IDE port and reaches its `#` prompt. Before, the loader started and then dropped back to the TOS desktop. Linux uses the 68030's built-in memory manager (MMU), the 68882 FPU and the optional 16 MB of TT-RAM (switched on in the F12 menu). Four general 68030 corrections made this possible: the label saying what kind of access a block (burst) read of instructions is now stays the same for the whole block, so it can no longer be mistaken for an FPU access; some bit-field instructions could read the wrong register or read one too early; and after a memory write that failed and had to be retried, the processor could start the next instruction too early or change an address register or the stack pointer for an instruction that had not really run. To keep the build fitting and meeting its timing, the DSP's area on the chip was made a little wider and the HDMI picture timing was given a stricter check. On the board, the same untouched Linux image reached the `#` prompt on 3 cold boots in a row, and simple shell commands worked. TOS 4.04 still boots to the GEM desktop. Linux is an early test: a text shell in memory, with no network and no sound, and it needs the optional 16 MB of TT-RAM switched on. The Linux disk image is not included in this zip.
- **DSP loop fix (16 December 2026).** The **Electric Night** demo now plays all the way through to its credits, where it used to freeze. The Falcon's DSP can repeat a block of its program a set number of times (a "DO loop"). When a short subroutine call or a short conditional jump was the last instruction of such a loop, the DSP could save the wrong return address or leave the loop early; it now handles these cases correctly. This is a general DSP correction, not a trick for one demo. On the board, Sonolumineszenz still runs cleanly through to its diver end picture, and our two FPU test programs pass with no failures.
- **Main clock settings (16 December 2026, earlier the same day).** The main clock now uses its calibrated settings, for extra stability.
- **Faster FPU and faster divides (FPU2, 15 December 2026).** Two small speed-ups, both general corrections rather than tricks for one program. (1) **FPU instructions are faster.** Every exchange between the 68030 and the FPU was taking one clock longer than it should, because the bus logic waited a clock before passing on the FPU's "done" answer. That wasted clock is gone, so each FPU instruction is about two clocks quicker. GEMBENCH's Float Math test went from **96% to 103%**, which is now a touch faster than a real Falcon with a 68882. (2) **Word-sized divides are 2 clocks faster.** `DIVU.W` and `DIVS.W` were taking two clocks longer than the 68030 manual says; they now match it, and GEMBENCH's Integer Division went from **95% to 99%**. The GEMBENCH average went from **104% to 106%**. **VDI Graphics (92%) is the next score we will look at.**
- **A built-in maths co-processor (FPU1, 15 December 2026).** The core has an **MC68882 FPU** (floating-point unit), our own design, connected to the 68030 the way it is on a Falcon with an FPU fitted. TOS finds it by itself at boot (it sets the `_FPU` cookie), so software that checks for an FPU finds one, and GEMBENCH's System panel shows "LineF FPU inst.". Our own FPU test programs pass on the board, covering every kind of FPU instruction including saving and restoring its state and the traps. Basic operations give exactly the right answers, and the transcendental functions (sine, logarithm, exponent and so on) are within 1 ulp (the last digit) of the reference. We cannot prove a bit-for-bit match with a real 68882 without one to compare against. If you do not want the FPU, a core without it can be built from **main** with `FALCON_FPU=0` (every FPU instruction then gives the usual line-F error, as on a Falcon without one).
- **GEMBENCH and FrontBench.** GEMBENCH 6.31 (ST medium 640×200, 4 colours, TOS 4.04) scored Display 102%, CPU 110% and average 106% on the FPU2 build (15 December 2026) against its stock Falcon030 reference. On the 29 December 2026 release, which this build includes, it scored Display 103%, CPU 110%, Average 106% and VDI Graphics 97%. Its Float Math test runs on the FPU, at 103% of a real Falcon030 with FPU (96% on FPU1); earlier builds had no FPU, so GEMBENCH skipped that test, and the CPU figure now includes it (it was 111% without). The blitting test takes 2.070 seconds (104%) and VDI Scroll 5.995 seconds (103%). FrontBench reached **2165 lastcount** on FPU1 (P162 reached 2166, so adding the FPU cost no speed); we have not re-run it since.
- **The Hmmm demo (Avena) runs** all the way through, with its music. Two bugs were holding it back, and both are fixed: a general **68030 bug** (an `ADDA`, `CMPA` or `SUBA` instruction that reads from memory and steps an address register on afterwards, `(An)+`, could step it on too early while an earlier write was still finishing, and then read the wrong value; fixed in P162), and a hand-over problem between the processor and the DSP that made the demo stop silently at the very start (when the processor and the DSP touched the DSP's host port on the same clock tick, a word could be lost or sent twice; transfers now wait one tick in that case). One rare restart back to the desktop, part-way through a run, is still being investigated. It is an older issue: it was also seen before the DSP loop fix.
- **Fitting it on the chip.** This build took a lot of work to fit: the design was nearly full and routing was chaotic, so we added a bus fix, regenerated placement group names, a core clean-up that freed logic without slowing any instruction, and a new placement area for the co-processor sequencer (see the [project front page](https://github.com/dave-1024/falconfpga/blob/main/docs/CHANGELOG.md#squeezing-it-all-in-the-routing-and-timing-problems-we-overcame)). The helper and `falcon.ini` are unchanged.

**Also in this build, from earlier work.** The core keeps the 68030 and blitter speed-ups of P162 (the blitting test went from 85% to 104%), and keeps **laoo's timing improvement (pull request #29)**, which gives the design much more spare timing without changing how the Falcon runs. It keeps the fix for the striped frames that used to hang on the screen in demos: on a real Falcon, the "new frame" interrupt from the video chip stays raised until the processor has answered it, and our core now does the same. It keeps the bus speed work on the processor's memory accesses: ST-RAM reads answer early, as on a real Falcon, some word reads and aligned long writes finish a clock sooner, and the optional TT-RAM long read takes five clocks instead of six. We have also **profiled the 68030 core against Motorola's manual** (616 variants of 106 instructions; 52% matched or beat it when the profile was written on 11 December 2026, and 567 of 614 variants, 92.3%, matched or beat a real 68030 by the 29 December 2026 release; see the [68030 cycle profile](https://github.com/dave-1024/falconfpga/blob/main/MC68030_CYCLE_PROFILE.md) and the [table](https://github.com/dave-1024/falconfpga/blob/main/mc68030_profile.csv)). That profile is the to-do list for making the core as fast as a real 68030. Everything else is included too, such as the floppy drive sound (press **F12**, then Settings > **Floppy sound**: On/Off; it is off after power-on; requested by **Łukasz Jokiel**), the DSP and the USB host.

**Sonolumineszenz (Avena demo): what works, and what we are working on.** We run this demo on the board and compare it with Hatari, an Atari emulator that shows what the demo should look like. On 11 December 2026 we recorded the whole demo on the build before this one and compared it side by side with a Hatari recording; on 15 and 16 December 2026 it ran cleanly from start to finish again.

*What works (checked on the development board, 11 and 15 December 2026):*

- It runs all the way through to the END picture and does not crash.
- The picture and the sound match Hatari very closely. The music is the same tune at the same pitch and loudness, with no dropouts or clipping, and the picture content matches closely on the scenes we lined up.
- The vertical-bar freezes are gone: every frame now changes smoothly, with no long holds.
- The scrolling words are readable, and the 3D scenes fill the screen.

*What is still being worked on:*

- **Timing of the 3D intro.** The intro scenes (landscape, dolphins, particles, head) each last about twice as long on the board as in Hatari, so the demo is behind Hatari by the end of the intro. We found the reason on 11 December 2026: these scenes draw a fixed number of pictures without waiting for the screen, and the board draws each of those pictures more slowly (about 15 a second, against about 31 in Hatari). Most of that gap is Hatari drawing them faster than a real Falcon would; compared with a real Falcon, the board looks to be about 10 to 25 percent slower, and we are checking a few processor and memory timings that could close that. The demo catches most of the time back up later, and the music ends a little later than in Hatari.
- **The Avena logo** fades in and out.
- **Some white borders** showed on a few frames on earlier builds (general 100 Hz VGA screen modes over HDMI are fixed in this build; Sonolumineszenz white-border frames have not been re-audited frame-by-frame since).
- A screen flicker on the beetle / insect scene and a magenta line across some frames were seen on earlier builds; we have not re-checked them yet.

We are investigating these as possible bugs in the core. More detail is on the [DSP page](https://github.com/dave-1024/falconfpga/blob/main/Falcon030_rtl/docs/DSP.md).

**The Falcon's DSP.** The DSP56001, the Falcon's sound and maths chip, is in the core. On the development board it passes our own DSP self-test (DSPT1), runs our DSP sound-DMA test (DMA2DSP) without hanging, and plays a tone from the DSP out of the HDMI sound. It also runs real DSP software: Steven Tattersall's (Avena) 3K Fish demo; **Maggie 26's DSP-rendered 3D intro**, which now displays correctly (it used to stay black); a **DSP-mixed MOD player**, which plays music on the board; and **Binliner's DSP plasma effect**. **Hmmm** (Avena) and **Electric Night** (Dune) now run through (see above). The DSP now runs several demanding demos, and we keep testing more of them and tracking down the remaining issues. The DSP page, [Falcon030_rtl/docs/DSP.md](https://github.com/dave-1024/falconfpga/blob/main/Falcon030_rtl/docs/DSP.md), says what was and was not checked. **ACE Tracker 2** (a Falcon music tracker) also works on the board: it takes mouse clicks and played a song all the way through (checked 7 December 2026). The USB host and helper are the same as in the 6 December 2026 build that came before the DSP; a USB keyboard, hubs and gamepads have not yet been re-checked on this DSP build.

The USB host in it (added on 6 December 2026, unchanged since) is the **full-speed USB host with hub support** written by **laoo**: the **left** USB socket now takes keyboards, mice, wireless dongles (including keyboard-and-mouse combo dongles) and gamepads, directly or through a USB hub. A bus-powered hub (one with no power supply of its own) has also been used successfully in short tests. The right socket keeps the original low-speed host. The core and the helper in this zip belong together: **flash both** (see below). The helper is unchanged since 23 December 2026, so if your board already prints `falcon4+usbh7`, you do not need to flash it again. The build also carries everything else that has gone into main since the SCSI1b build of 3 December 2026: the **optional, experimental 16 MB TT-RAM** (off unless you switch it on), the fix for the occasional crackle in the HDMI sound, and the screen-mode work (custom and overscan screen sizes are placed on the HDMI picture the way a real Falcon places them, pictures too big for the screen are shrunk to fit, and the flickering logo in Llamazap is fixed). As before: TOS 4.04 boots to the GEM desktop, including in 320×200 true colour, the usual screen modes work on HDMI, reading and writing the SD card both work, and the on-screen menu opens with **F12** (its Reset option does a true cold reset, fixed on 23 December 2026). **YM2149 sound and the Falcon's own DMA sound work over HDMI and are on by default** (`falcon.ini` `var A=1`, or the F12 **Sound out** setting). **IDE and SCSI-2 hard disks work with EmuTOS** and a FAT-formatted image on the SD card. FreeMiNT boots. Łukasz Jokiel has used Atari hard-disk tools under TOS 4.04 successfully on his own board; we have not tried them ourselves yet.

> **If your screen has no picture:** sound is on over HDMI by default. Some monitors, and some HDMI-to-DVI adapters or cables, cannot show a picture when sound is included (this happened on a Dell DVI monitor). If that happens, press **F12**, open Settings, and set **Sound out** to **Off**, or put `var A=0` in `falcon.ini`.

Source: [dave-1024/falconfpga](https://github.com/dave-1024/falconfpga) on branch `main`. The core and the helper in this zip are built from the same source as main of 30 December 2026. To build them yourself, build from **main**.

Only this latest build is kept here. If the DSP or the FPU gives you trouble, a core without the DSP can be built from **main** with `FALCON_DSP=0`, and one without the FPU with `FALCON_FPU=0` (see [BUILD.md](https://github.com/dave-1024/falconfpga/blob/main/Falcon030_rtl/BUILD.md)); flash it the same way, with the same helper.

## Contents

Check the files with `md5sum` (or an equivalent) before you flash them. These are the expected checksums:

| File | What it is | Size | MD5 |
|---|---|---|---|
| `falcon.fs` | The FPGA design (the Falcon core, with 100 Hz VGA over HDMI, the Bad Mood & MACCEL34 VIDEL fixes, F/I/S on-screen drive activity lights, 68030 Phases 1–5 cycle-gap speed-ups, VIDEL HDE fix, persistent NVRAM, fixed F12 Reset, NetBSD 11.1/atari MMU and exception fixes, ROM and vector-table write fix, Linux fixes, MC68882 FPU, DSP56001, blitter speed-ups, floppy drive sound, IDE and SCSI-2, and USB host) | 42,129,407 bytes | `9e40e835d5ff0a6f127c9f32ebac4eef` |
| `helper_companion_falcon4_usbh7.bin` | The helper program (SD card, USB keyboards, mice and gamepads through the new USB host, on-screen menu, IDE and SCSI images) | 317,480 bytes | `acbd766bebb9d882af766f71206e633e` |
| `falcon.ini` | A known-working helper config, with Sound out defaulting to HDMI (`var A=1`) and commented IDE and SCSI lines | 1,273 bytes | `ec823ae994e8390992f0b411358dd347` |
| `README.md` | These instructions | | |

The helper in this zip identifies itself on its console as `FPGA-Companion for the AE350 (falcon4+usbh7, Dec 22/23 2026)`. It contains the new USB host driver (the TinyUSB stack, see the credits) on top of everything the earlier falcon3 helper did: the fragmented-image fix taken from the FPGA-Companion project, IDE image mount (`mount ide0|ide1`, F12 **IDE 0:** / **IDE 1:**), SCSI image mount (`mount scsi0`..`scsi6`, F12 **SCSI 0:** .. **SCSI 6:**), `mount tos`, `zfill`, and the console commands `uh` and `uh log`, which show what the USB host sees. **The core and the helper must be updated together.** A new core with an older helper leaves the left USB socket dead (the right one still works); a new helper with an older core says `USB host: this core has no host engine` and behaves like the old helper. When you flash the core, the programmer reports an end address; it must be below `0x600000`, where the helper starts. For this core it should be about `0x503700` (`falcon.bin` is 5,256,906 bytes), nearly 1 MB below that limit. What to plug in where, and which devices have been tried: [Using USB keyboards, mice and gamepads](https://github.com/dave-1024/falconfpga/blob/main/Falcon030_rtl/docs/USB.md).

This zip does **not** include TOS 4.04 or any floppy images. You must supply your own TOS image. Atari TOS is not part of this project and must not be redistributed with it.

## What you need

- A **Sipeed Tang Console** with the **138K** module (device name `GW5AST-138C`)
- A **Tang SDRAM module** plugged into slot **J9** (the plug-in board, not the DDR3 soldered on the module)
- A **microSD card** formatted as **FAT**
- An **HDMI** screen, and a **USB keyboard and mouse** (plug them into the **left** USB socket; a USB hub or a wireless dongle also goes there)
- Your own **TOS 4.04** image, 512 KB, named exactly `TOS404.IMG`
- The **Gowin Programmer** (the Education edition is fine). Use the one from **Gowin EDA V1.9.12.03**. Later Gowin versions have been seen to build a picture-less bitstream from source; for flashing this already-built file, using the V1.9.12.03 programmer is still the safe choice.

**Two safety rules, please take these seriously:**

1. **Never reflash or update the BL616.** That is the board's own USB chip (the USB JTAG and serial bridge). This kit never needs it. Do not open any BL616 / USB-chip update tool against this board.
2. **Never use "bulk erase"** (and never Programmer operations 10, 14, 47, 52 or 64). A bulk erase wipes the whole flash chip. You only need to write two areas: the core at the start of flash, and the helper at `0x600000`.

## Where things go in flash

| Address | What goes there |
|---|---|
| `0x000000` | the FPGA design (`falcon.fs`). It may grow up to the helper at `0x600000`, so it must end **below** `0x600000`. **This core ends at about `0x503700`, nearly 1 MB below that limit.** If the programmer reports an end address at or above `0x600000`, something is wrong: do not use that result. |
| `0x600000` | the helper (`helper_companion_falcon4_usbh7.bin`). Type this carefully: `0x600000`, not `0x6000000`, and **never** `0x500000`. |
| *(old ST TOS slot `0x500000`)* | **Not used by the Falcon core.** The old ST core kept a TOS image here. TOS 4.04 is loaded from the SD card (`TOS404.IMG` / `drive4=` in `falcon.ini`), not from flash. This area is no longer reserved: the core may grow into it. Never flash the helper or a TOS image here. |

## Flashing with Gowin Programmer

Flash from a **fresh power-cycle**. Once the core has been running, it can leave the flash chip in a mode the programmer cannot talk to, and you may see "can't find SPI flash". If that happens, power-cycle the board and try again. Never bulk-erase to "fix" it.

Close the Gowin Programmer graphical window first, because it holds the cable. Plug the board's USB-C debug port into the PC and power the board on. Check that no other `programmer_cli` is already running.

On Windows the command is `programmer_cli.exe` in:

`C:\Gowin\Gowin_V1.9.12.03_x64\Programmer\bin`

On Linux it is `./programmer_cli` in the Programmer `bin` folder (often `/opt/gowin/Programmer/bin`). On Linux you typically need `sudo`, and you may need udev rules for the cable.

### 1. Find the board

Do this every time. The location number changes from one PC and USB port to another:

```
programmer_cli --scan-cables
```

Note the "location" number it prints. If you see two, use the first (lower) one. In the commands below, replace `LOC` with that number.

### 2. Flash the helper (needed for this build)

The helper is the small program that runs the SD card, the on-screen menu and the USB keyboard, mouse and gamepad. It lives in its own place in the flash, separate from the core. **This build needs the new helper**: with an older helper the left USB socket will not work. Write it first:

```
programmer_cli -d GW5AST-138C --location LOC --run 56 --mcuFile helper_companion_falcon4_usbh7.bin --spiaddr 0x600000
```

Wait for it to say the program and verify succeeded. The helper belongs only at `0x600000`. (If you already have a helper that prints `falcon4+usbh7` on its console, you can skip this step. Otherwise, do it.)

### 3. Flash the Falcon core

This takes a few minutes (often around two or three):

```
programmer_cli -d GW5AST-138C --location LOC --run 53 --fsFile falcon.fs
```

Wait for "Program Flash finished". The end address it prints must stay **below** `0x600000` (this file should end at about `0x503700`).

You can optionally check the core was written correctly:

```
programmer_cli -d GW5AST-138C --location LOC --run 66 --fsFile falcon.fs
```

That should report "Verify Flash successfully".

### 4. Start from flash

If you wrote the helper after the core, flash the core once more (step 3) so the FPGA comes up cleanly. Remember the core and the helper go together: if one of them is not the new one, the left USB socket will not work. Then either power-cycle the board, or reload from flash:

```
programmer_cli -d GW5AST-138C --location LOC --run 1
```

The helper starts after the core has loaded.

**Linux only:** the programmer can disconnect the helper's console port. Bring it back with:

```
sudo modprobe ftdi_sio
```

If the USB cable vanishes after a hang, unplug and replug it, then scan for cables again.

A more detailed build-and-flash guide, including how to build these files from source, is in [Falcon030_rtl/BUILD.md](https://github.com/dave-1024/falconfpga/blob/main/Falcon030_rtl/BUILD.md).

## SD card setup

Format the card as **FAT**. Put these files in the **root** of the card (not in a subfolder):

1. **`TOS404.IMG`** — your own 512 KB TOS 4.04 image, with exactly that file name.
2. **`falcon.ini`** — the config file from this zip.
3. Optional **floppy images** (`.st` files). You can mount them from the on-screen menu (Disk A:) or from the helper's text console.
4. Optional **hard-disk images** (for example `hd0.img` for IDE, `scsi0.img` for SCSI). See [Using a hard-disk image (IDE)](https://github.com/dave-1024/falconfpga/blob/main/Falcon030_rtl/docs/IDE.md) and [Using a hard-disk image (SCSI)](https://github.com/dave-1024/falconfpga/blob/main/Falcon030_rtl/docs/SCSI.md). Copy them to the card as new files; do not overwrite files already there. The `falcon.ini` in this zip has commented `ide0=` and `scsi0=` lines you can turn on.

The `falcon.ini` in this zip is a copy of the file the development board boots with. It was taken from the card, not created with the on-screen "Save settings" item (please do not use "Save settings" or the console `save` command unless you intend to overwrite this file).

These are the lines it contains:

```
; Sound defaults ON over HDMI (var A=1). If your monitor or an HDMI-to-DVI adapter/cable shows no picture, set Sound out to Off in F12 or put var A=0 below.
drive4=/sd/TOS404.IMG   ; TOS image (required, or TOS isn't mounted)
drive0=/sd/gb608.ST      ; floppy A: to mount at start-up (optional)
var V=1                 ; Monitor: 0 = VGA 60 Hz (default), 1 = RGB 50 Hz
var A=1                 ; Sound out: 1 = HDMI sound (default). DVI-only monitors: use Off / var A=0.
option hotkey=69        ; menu hotkey as a USB HID key code, in DECIMAL (69 = F12, the default)
option led=0            ; LED: 0 = blink (default), 1 = on, 2 = off
; ide0=/sd/hd0.img          ; optional IDE master image (raw sectors). See the IDE guide.
; ide0_model=QUANTUM FIREBALL
; ide0_swap=0
; scsi0=/sd/scsi0.img       ; optional SCSI ID 0 image (raw sectors). See the SCSI guide.
; scsi0_vendor=QUANTUM
; scsi0_product=LPS240S
; scsi0_rev=SCS1
; scsi0_wp=0
```

- **`drive4=`** is required. TOS is only mounted when this line is present. The on-screen menu's default name alone is not enough.
- **`drive0=`** is optional. On the development board it mounts a floppy image called `gb608.ST` at start-up. That image is not in this zip. If you do not have that file, comment the line out (put a `;` at the start) or change it to one of your own `.st` images. You can also leave it and mount a floppy later from the menu.
- **`var V=1`** selects the RGB 50 Hz monitor setting (the development board is left on this). If you omit the line, the default is VGA 60 Hz. You can also switch this from the on-screen menu (Settings > Monitor); the change takes effect at the next reset. A menu change is temporary until it is saved — please do not use "Save settings" unless you mean to overwrite `falcon.ini`.
- **`var A=1`** or **`var A=0`** is the **Sound out** setting. **`1` is the default in this zip** (HDMI sound, for TVs, HDMI monitors with speakers, and HDMI capture devices). `0` sends a plain DVI picture with no sound, which works on every screen, including monitors with only a DVI input. If you omit the line, the helper itself also starts at Off until this file is read — keep `var A=1` in the file if you want sound on at boot. You can also switch this from the on-screen menu (Settings > Sound out). A menu change is temporary until it is saved — please do not use "Save settings" unless you mean to overwrite `falcon.ini`.

  **If your screen has no picture:** some monitors, and some HDMI-to-DVI adapters or cables, cannot show a picture when HDMI sound is included (this happened on a Dell DVI monitor). Set **Sound out** to **Off** in F12, or put `var A=0` in this file.
- **`option hotkey=`** must be a **decimal** number. A hex value such as `0x45` is read as 0, and the menu can then no longer be opened. 69 is F12.
- **`ide0=`** / **`ide1=`** (optional, commented out in this file) attach an IDE hard-disk image at start-up. **`ide0_model=`** is the name a disk tool sees (some original Atari tools, such as HDX, check it). **`ide0_swap=0`** uses the file bytes as they are. A short guide is [Falcon030_rtl/docs/IDE.md](https://github.com/dave-1024/falconfpga/blob/main/Falcon030_rtl/docs/IDE.md).
- **`scsi0=`** .. **`scsi6=`** (optional, commented out in this file) attach a SCSI hard-disk image at start-up as that SCSI ID (0 to 6; the Falcon itself is ID 7). **`scsi0_vendor=`**, **`scsi0_product=`** and **`scsi0_rev=`** are the name a disk tool sees (the SCSI INQUIRY strings). **`scsi0_wp=1`** write-protects the image. A short guide is [Falcon030_rtl/docs/SCSI.md](https://github.com/dave-1024/falconfpga/blob/main/Falcon030_rtl/docs/SCSI.md).
- Everything after a `;` is a comment. A missing line keeps the default.

Do not put an `atarist.ini` on this card; that file belongs to the retired ST core. Do not delete or overwrite other images already on the card. The helper console can delete (`rm`/`del`) and rename or move (`mv`) files, but has no `mkdir` command; to create folders or otherwise reorganise the card, take it out with the board off and do it on a PC. Do not remove the SD card while the board is powered.

## First boot

1. Put the SD card in the board, connect HDMI, keyboard and mouse (in the **left** USB socket), and power on.
2. You should get a picture at 640×480. After TOS has been copied from the card, the GEM desktop should appear. The first boot can take a little while.
3. Press **F12** for the on-screen menu (Disk A:, TOS ROM, IDE, SCSI, Settings, Reset).
4. The helper also has a text console on the USB serial port (Linux often `/dev/ttyUSB1`, 115200 8N1). Type `help` for the list of commands (including `ls`, `df`, `rm`/`del`, `mv`, `bput`, `nvram load|save|dump`, disk mounting, and resets) — full reference in [docs/HELPER_GUIDE.md](../docs/HELPER_GUIDE.md) (`mount ide0`, `ide`, `mount scsi0`, `scsi`, `mount tos` and `zfill` are in this helper). The first line it prints should say `falcon4+usbh7`; if it does not, the helper is an older one. `uh` shows what the USB host sees if a keyboard, mouse or gamepad does nothing.

If the picture is missing after a flash, try a power-cycle, or reload with `--run 1`. If you just flashed, a second reload sometimes brings HDMI up. If TOS never starts, check that `TOS404.IMG` is in the root of the SD card and that `falcon.ini` contains `drive4=/sd/TOS404.IMG`.

## Known limitations

This is not a finished product. In this build:

- **USB (by laoo; new since 6 December 2026, same in this build).** The **left** USB socket takes low-speed and full-speed keyboards, mice and gamepads, wireless dongles (also keyboard-and-mouse combo dongles), directly or through a USB hub. A bus-powered hub (one with no power supply of its own) has also been used successfully in short tests. Several keyboards and mice can be connected at once. The **right** socket is the original low-speed host: one keyboard or mouse, no hub. The first gamepad is the joystick in port 1; a gamepad must be in its HID (DInput) mode, not XInput. USB memory sticks and other non-input devices are not supported. The Falcon's two joypad ports are not connected to USB gamepads yet. This exact build had a short boot test on the development board; the devices in the [USB guide](https://github.com/dave-1024/falconfpga/blob/main/Falcon030_rtl/docs/USB.md) were tried on laoo's build of the same code, and none of it has had a long run.
- **DSP (in this build).** See the note at the top and the [DSP page](https://github.com/dave-1024/falconfpga/blob/main/Falcon030_rtl/docs/DSP.md). Maggie 26's DSP-rendered 3D intro now displays correctly. Known remaining issues: a tone played by the DSP kept playing after our test program finished, until the core was reloaded (we do not yet know whether the test or the core is at fault); 100 Hz VGA screen modes (as used by e.g. the Binliner VGA version) are fixed in this build and fill the HDMI picture at full speed. Real Falcon software that uses the DSP may still fail. **Sonolumineszenz** (Avena) runs all the way through on the board in this build; what still differs from Hatari is listed near the top of this page. **Hmmm** (Avena) and **Electric Night** (Dune) run through on this build (see above).
- **16 MB TT-RAM is in this build, but experimental and off by default.** Switch it on in the F12 menu (Settings > TT-RAM) and restart. With it off the core behaves like a normal Falcon. See [TT-RAM](https://github.com/dave-1024/falconfpga/blob/main/docs/TT-RAM.md).
- **YM2149 sound works over HDMI and is on by default** (`var A=1`). Use the F12 menu (Settings > Sound out) or `var A` in `falcon.ini`. If your monitor or an HDMI-to-DVI adapter or cable shows no picture, set Sound out to Off or put `var A=0`. **The Falcon's own DMA sound and the sound crossbar also work** in this build (games, demos and trackers that use DMA playback can be heard, mixed with the YM, over HDMI). Analogue sound from the headphone socket is parked for now; sound is HDMI only.
- **IDE and SCSI-2 hard disks work with EmuTOS** and a FAT image on the SD card (checked on the board, 3 December 2026; a SCSI write was still there after a cold boot). Up to seven SCSI drives can be attached, IDs 0 to 6. Łukasz Jokiel has used Atari hard-disk tools under TOS 4.04 successfully on his own board; we have not tried them ourselves yet. The Falcon has no ACSI port (that was an ST interface).
- **Overscan** and **custom resolutions** (for example BlowUP / ScreenBlaster, or games and demos that program the video registers directly) now show, placed on the HDMI picture from the video registers the way a real Falcon places them. Pictures wider or taller than the 640×480 HDMI picture are shrunk to fit it (a little fine detail is lost, and very tall ones are still cropped to the middle). This was checked in short runs only. All the **standard** Falcon screen modes work, on both the RGB and VGA monitor settings: 2, 4, 16 and 256 colours and 16-bit true colour, in the usual widths and heights, including the 400-line interlaced modes, and the ST low / medium / high modes. The GEM desktop itself has been used in 320×200 true colour.
- A few leftover pixels can appear on the very top HDMI line, above the picture, in some modes. That is only cosmetic.
- **Reading and writing the SD card both work** in this build (a write fault that could jam the card was fixed in SD1 and is still in this build). The helper also lets floppy images that are split into many pieces on the card mount reliably (a fix taken from the FPGA-Companion project), and can attach IDE and SCSI hard-disk images. Helper file uploads have been checked on the board. A large image is much faster to copy onto the card from a PC than to send over the helper console (see the IDE and SCSI guides).
- The on-screen menu's **Reset** option now performs a true cold reset (clearing warm-boot memory and reloading TOS cleanly while keeping NVRAM intact).
- **TRAKPLAY** (TCB's module player) crashes or hangs when the processor's caches are on. It plays fine with the caches off (checked on the board, 2 December 2026). It had only been tried in Hatari before, which mostly ignores the 68030 caches, so a real Falcon would likely do the same. This is marked for possible further investigation.
- **Linux:** both **FalconLinux (Linux 6.12.123 LTS)** (booted via EmuTOS to its colour framebuffer console and `falcon login:`, with Xorg/JWM/xterm support) and the earlier **Linux 6.18.60** BusyBox image boot on the board. Network and Linux audio are not wired up yet.
- A few rare processor bugs are still open. The FPU is our own design and is not proven bit-for-bit identical to a real 68882 (see above), and the fixed time the processor spends handing each FPU instruction over is not yet as short as it could be; both are being looked at. The `Hmmm` demo runs through; one rare restart back to the desktop, part-way through a run, is an older issue and is being investigated.
- The long-term aim is that each instruction takes the same number of clock ticks as a real 68030. That work is still going on. In this build the processor runs at 16 MHz and the build measures 16.01 MHz, so it stays above that floor.

More status, including what works and what is planned, is on the [project front page](https://github.com/dave-1024/falconfpga).

## Credits

**Please take a moment to read this section.** None of this would exist without the people below. They wrote the cores, designs and tools that this bench is built from, and they deserve full credit for that work. Licences stay in `NOTICE.md` in the repository and in their files. Nothing here assigns their work to David.

- **Wolfgang Foerster** (Inventronik): wf68k30L, the 68030 core this project started from
- **Stephen J. Leary** (TerribleFire): the TF534 accelerator, whose bus design the 68030-to-ST bridge in `Atarist_030_wip/` (now in the archive zip in `Historic_retired_workbench/`) is modelled on. This phase of the work would have been much more difficult without him.
- **Karl Stenerud**: Musashi, the hybrid guest CPU
- **Jorge Cwik**: fx68k, the 68000 in MiSTeryNano
- **Till Harbaum** and **MiSTle-Dev**: MiSTeryNano and FPGA-Companion on the Tang boards
- **laoo**: thanks for help with the SD card fix (from MiSTle-Dev's original code); and for the full-speed USB host with hub support (the host engine in the FPGA and the USB driver in the helper), its tests and its user guide; and for the 68030 timing improvement that gives the design more spare timing (pull request #29), with its two new test programs
- **Steven Tattersall** (Avena): his Falcon demos (3K Fish, Maggie 26, Binliner, Sonolumineszenz and more, at [clarets.org/steve/demos](https://clarets.org/steve/demos/index.html)), their published source code, and his DSP MOD player are used as test material for the DSP. The demos stay his work and are not in this zip
- **Motorola**: the DSP56000 / DSP56001 manuals the DSP was written from, and the MC68881 / MC68882 manual the FPU was written from
- **Lyndon Amsdon**: read out the Falcon's U44 gate chip (the equations behind the DSP host port)
- **Ha Thach** and the TinyUSB contributors: TinyUSB (MIT), the USB host stack inside the helper
- **nand2mario**, based on work by **hi631**: usb_hid_host, the original low-speed USB host that still runs the right USB socket
- **György Szombathelyi** (gyurco) and the MiSTery authors: the STE FPGA core the Nano ports come from
- **José Tejada** (jotego): JT49, the YM2149 sound chip
- **Sameer Puri**: hdl-util/hdmi, the HDMI/DVI encoder
- **The EmuTOS developers**: the optional GPL TOS image
- **The Hatari developers**: the hybrid debug method (state saves and disassembly)
- The IDE register model follows `reference/Hybrid030/hybrid_musashi/falcon_ide.c` (the earlier hybrid Falcon), cross-checked against Hatari and EmuTOS
- The SCSI port was checked against EmuTOS `bios/scsi.c` and Hatari `src/ncr5380.c` (register-level behaviour; nothing was copied from those files)
- **Aeon & Chris of AURA**: "Atari Falcon Hardware Registers" (version 0.4, 11 April 1993), used as a cross-check for the video chip
- **Individual Computers**: the ACA1230-55N used as the real-030 instruction oracle
- **exxos**: GEMBENCH and the ST536 TOS 2.06 images used as test references
- **agranlund**: `tftools` (fastram, maprom, blitfix) referenced for the ST536/TF536 TOS notes
- **Łukasz Jokiel**: bug testing on his own Tang Console 138K, finding that Gowin V1.9.12.04 builds give no HDMI sync, finding the bug where the TOS 2.06 menu bar text was squashed up (stacked), finding that unpacking the Andes toolchain with Midnight Commander corrupts it (`Bad fd number`; use `tar xf`), inviting David into the Discord where the SD card fix was found, which led directly to that fix, suggesting floppy drive sounds, and finding the EmuTOS bug where copying larger files from an IDE disk to a SCSI disk could fail (fixed 9 December 2026)

If a name is missing or something is credited wrongly, please say so and it will be fixed.

## Licence

Original work is GPL-3.0-or-later. Third-party parts keep their own licences (CERN OHL v1.2, GPL-2, MIT-style and others). The map is in [`NOTICE.md`](https://github.com/dave-1024/falconfpga/blob/main/NOTICE.md) in the repository, and the header in each source file wins.

TOS 4.04 is not included and is not covered by those licences. You must use a copy you are entitled to use.
