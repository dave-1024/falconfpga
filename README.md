# FalconFPGA

This project is a recreation of the Atari Falcon home computer, running on a small FPGA board
(a Sipeed Tang Console 138K). An FPGA is a chip you can rewire by loading a file into it. Here,
that file turns the board into a Falcon.

You can boot the original Atari operating system (TOS 4.04), use the GEM desktop, plug in a USB
keyboard and mouse, and run period software from a floppy image on an SD card. The picture and
the sound come out over HDMI.

This is a personal workbench, not a finished product. Please read [This is not a product](#this-is-not-a-product)
before you buy any hardware because of this repository. Please also read the [Credits](#credits):
this work stands on cores and tools written by other people.

## Where we are as of 30 December 2026

**Update, 30 December 2026: Bad Mood runs, VIDEL fixes, and on-screen drive activity lights.**
*Bad Mood*, the Falcon Doom engine, now runs on the core with smooth gameplay and perfect music
and sound effects (which use the DSP). Two small video (VIDEL) fixes and a new on-screen drive
indicator went onto **main** on that day:

- **Bad Mood's status bar** now draws correctly. Bad Mood switches the screen to a separate
  status-bar picture partway down each frame, a real Falcon feature the core didn't support yet.
  (The Hatari emulator doesn't support it either, which is why Bad Mood ships a separate Hatari
  version.)
- **Atari's *Mouse Accelerator 3*** (in the AUTO folder of the Falcon language disk) no longer
  crashes with two bombs at start-up. It checks for a video register that a real Falcon answers
  but the core used to reject.
- **On-screen drive activity lights.** Three small tiles — **F** (floppy), **I** (IDE) and **S**
  (SCSI) — now sit in the bottom-left corner of the HDMI picture, lighting **green on read** and
  **red on write**. They are **on by default**, and can be turned off in **F12 → Settings → Drive
  LEDs**. Tested on the live board with both **TOS 4.04** and **EmuTOS** (including floppy, IDE
  and SCSI reads and writes).
- **100 Hz VGA screen modes over HDMI.** 100 Hz VGA screen modes (as used by e.g. the Binliner
  VGA version) now run at their true ~100 Hz vertical rate through the DDR3 triple buffer and fill
  the HDMI picture properly at full speed instead of showing a squashed letterboxed strip. Verified
  on the live board with the Binliner VGA versions (`FREAKY` and `LANDSCAPE`) and our three-mode
  `VGA100T` test program, with VGA 60 Hz, RGB 50 Hz and Sonolumineszenz unchanged.
- **Comfortable timing margin on full DSP+FPU builds.** The core now clears every clock with
  comfortable headroom — the 68030 CPU clock reaches about **17.4 MHz** against the 16 MHz needed
  (+4.98 ns spare), the main 32 MHz clock reaches about **32.5 MHz** (+0.48 ns spare), the SD card
  clock reaches about **85.3 MHz** against 80 MHz needed, and the HDMI pixel clock reaches about
  **26.5 MHz** against 25.2 MHz needed — with **0 added clock cycles** (all 616 simulated 68030
  instruction variants and all 196 DSP56001 tests are identical to the previous build). A
  perturbed robustness re-build also passed every timing gate cleanly.
- **Sound-recording pathway with built-in test tone (merged on `main`).** The Falcon's DMA
  sound-recording path is now implemented: the record modes (16-bit stereo, 8-bit stereo, 8-bit
  mono, 1–4 tracks), sample rates, input gain, clip flags and end-of-frame interrupts all work, so
  Falcon recording software can run. There is **no physical microphone or line input** (no ADC
  hardware on the board); instead, a built-in test tone feeds the input — **500 Hz** on the left
  and **1 kHz** on the right — swappable live in **F12 → Settings → Audio in L/R**. This is the
  pathway without a physical input: it proves that a real ADC would work, and for now the core
  provides the endpoint for one. *(Note: this is on `main` and verified on the live full-DSP
  board, but is not yet packaged in the `falconfpga_tang138k_2026-12-30.zip` download below.)*

The updated 30 December build passed every timing check (`clk_cpu030` 17.385 MHz, `clk32_core`
32.496 MHz, `clk_sd80` 85.263 MHz, `clk_hdmi640_pix` 26.473 MHz, 0.000 setup/hold TNS,
`timing_pairs.py` rc=0, `falcon.bin` 5,256,906 bytes), and is now the ready-to-flash download in
[`falcon_built/`](falcon_built/) (`falconfpga_tang138k_2026-12-30.zip`). On the live board, this
build passed the release test list: **TOS 4.04** (VGA 60 Hz and RGB 50 Hz, *Mouse Accelerator 3*
with 0 bombs), **EmuTOS** (IDE and SCSI copy), **NetBSD 11.1/atari** all the way to `login:`,
user-space commands (`uname -a`, `uptime`) and clean shutdown, **FalconLinux** with 16 MB TT-RAM
to the BusyBox prompt, **GEMBench 6.31** (identical to the millisecond: Display 103%, CPU 110%,
Average 106%, VDI Graphics 97% / 10.965 s), **Bad Mood** (E1M1 status bar), **Hmmm**,
**Sonolumineszenz v1.2**, **Binliner VGA** (`FREAKY` and `LANDSCAPE`), **`VGA100T`**,
**on-screen drive lights**, and **F12 menu / Reset**.

![Bad Mood running E1M1 on the FalconFPGA Falcon030 core, with the status bar showing ammo, health, arms, face and armour](docs/img/badmood_e1m1_DEC30.png)

*Bad Mood (Ultimate Doom, E1M1) on the live Tang Console 138K board, 30 December 2026, with the
status bar drawing correctly after the 30 December fix.*

![On-screen F/I/S drive activity lights in the bottom-left corner under EmuTOS: I glowing green while reading IDE drive C: and S glowing red while writing SCSI drive D:](docs/img/drive_lights_DEC30.png)

*On-screen drive activity lights on the live Tang Console 138K board, 30 December 2026: **I**
(IDE) glowing green and **S** (SCSI) glowing red at the same time while copying a file from IDE
drive C: to SCSI drive D: under EmuTOS.*

![Binliner FREAKY in 100 Hz VGA mode over HDMI before (200-row letterbox at 60 Hz) and after (full 400-row height at 100 Hz)](docs/img/vga100_binliner_DEC30.png)

*100 Hz VGA over HDMI on the live Tang Console 138K board, 30 December 2026: Binliner's VGA
`FREAKY` part before (letterboxed at 60 Hz) and after (full height at full 100 Hz speed).*

### The 29 December 2026 release

The **29 December 2026** release, which the 30 December release builds on, brought
together a new full release bitstream (with the **DSP56001** and **MC68882 FPU** built in,
closing five phases of 68030 instruction timing gaps) and the **`falcon4+usbh7` helper firmware**:

> **Important: flash the new helper firmware (`falcon4+usbh7`) alongside the new bitstream.**
> This release updates both the Falcon core (`falcon.fs`) and the board's support processor
> (`helper_companion_falcon4_usbh7.bin`). Flash the new helper to **`0x600000`** (op 56)
> **without bulk-erasing SPI flash** and without touching the BL616 USB chip. Both must be updated
> together so persistent NVRAM, the fixed F12 Reset, and the new serial commands all work. See the
> full **[Helper & Serial Link Guide](docs/HELPER_GUIDE.md)** for step-by-step instructions.

Highlights verified on the live Tang Console 138K board on 29 December 2026:

- **68030 instruction speed-ups (Phases 1–5):** closed most of the remaining 68030 cycle-count
  gaps — building on Phases 1–4 (exceptions, branches, shifts/rotates, address-register math, and
  memory read-modify-write) with Phase 5 improvements across multiplies, divides, bitfields,
  complex/memory-indirect addressing modes, `MOVE` / `MOVEP` / `CMPM` / `ADDX` / `SUBX`,
  `JMP` / `JSR` / `LEA` / `LINK`, exception refill, and MMU/special instructions. Verified on
  the live board with TOS 4.04, GEMBench 6.31 in ST Medium (Display 103%, CPU 110%, Average 106%,
  VDI Graphics 97% at 10.965 s — up from 95% on 28 December), DSP demos (*Hmmm* and
  *Sonolumineszenz*), FalconLinux 6.18.60, and NetBSD 11.1/atari.

- **FalconLinux (Linux 6.12.123 LTS)** boots cleanly via EmuTOS to its colour framebuffer console
  and `falcon login:` prompt (with `atari-falcon-ide`, keyboard/mouse, and Xorg/JWM/xterm
  support; see the live screenshots below).
- **VIDEL display fix (`HDE=$008D`):** fixed right-edge clipping in 320×240 high-colour Linux
  framebuffer mode so text and graphics reach the right edge cleanly.
- **Persistent Falcon NVRAM:** Falcon settings (language, keyboard, video mode, boot preferences)
  are now automatically saved to **`/sd/nvram.bin`** on the SD card and reloaded at boot,
  so they survive cold resets and a full power-off of the board.
- **Fixed F12 OSD System Reset:** choosing **Reset** in the F12 on-screen menu now performs a
  true cold reset, clearing warm-boot memory and reloading TOS cleanly while keeping NVRAM intact.
- **New `falcon4+usbh7` helper features:** adds SD card file management (`rm`/`del`, `mv`, `df`),
  safe general-purpose high-speed binary uploads (`bput` up to 3.125 Mbaud, with built-in
  protection for `falcon.ini` and `atarist.ini`), and `nvram load|save|dump`, on top of disk
  mounting, USB hub/gamepad support, F12 menu control, and remote keyboard/mouse input. Full
  command list: **[Helper & Serial Link Guide](docs/HELPER_GUIDE.md)**.
- **NetBSD 11.1/atari** boots cleanly on the full DSP + FPU build, runs the monochrome **X11
  desktop** (`twm`, `xterm`, `xeyes`, `oclock`, `xcalc`), and has **GCC and g++ 12.5.0**
  verified running cleanly (note: compiling full C++ programs needs more RAM than the 10.6 MB
  available in the ST-RAM-only NetBSD image; NetBSD still needs the optional TT-RAM switched off
  because of an upstream NetBSD bug).

**TOS 4.04**, **EmuTOS**, **FreeMiNT**, the **DSP56001**, the **MC68882 FPU**, **IDE and SCSI-2
hard disks**, full-speed **USB host with hub support**, and floppy drive sound all continue to
work. GEMBENCH 6.31 scores Display 103%, CPU 110% and average 106% against its stock Falcon030
reference, so the core is about as fast as a stock Falcon overall. The design is nearly full and
the spare timing is very small, so a build that fails its timing check must not be flashed. Full
release notes, with dates and details, are in the [changelog](docs/CHANGELOG.md).

### Coming up next

- **Stamina test against a real Atari ST:** the POV-Ray raytracer will render the same scene,
  from an identical disk image, on the core and on a real Atari ST. This version of POV-Ray
  doesn't use the FPU and runs fine on a real ST. A render can take more than a day, so it's a
  good long-running stability test. The two output images will then be compared pixel by
  pixel; any difference would point to a CPU or memory bug.

Screenshots of the comparison will follow.

## What you need, and how to get started

You need a Sipeed Tang Console with the 138K module, one Tang SDRAM module in slot **J9** (the
plug-in board, not the DDR3 soldered on the module), a microSD card, an HDMI screen, and a USB
keyboard and mouse (with a USB hub if you want more than two devices, or a gamepad as well;
see [the USB guide](Falcon030_rtl/docs/USB.md)). You also need your own TOS 4.04 image.

**To try it without building:** start with the [ready-to-flash build](falcon_built/),
`falconfpga_tang138k_2026-12-30.zip`. It holds the 30 December 2026 bitstream (`falcon.fs`, md5
`9e40e835d5ff0a6f127c9f32ebac4eef`), the **`falcon4+usbh7`** helper
(`helper_companion_falcon4_usbh7.bin`, md5 `acbd766bebb9d882af766f71206e633e`, SHA-256
`07031621a63c50b85193c041ac9150e26fe245247cd7cdae0239f634c18085bb`), a known-working
`falcon.ini`, and a README with flashing instructions and SD card setup. **Flash both the
core and the `falcon4+usbh7` helper** (helper at `0x600000`, no bulk erase; if you already
flashed `falcon4+usbh7` from the 23, 28 or 29 December build, only `falcon.fs` changed). The
core must end below the helper at `0x600000`; this build ends at about `0x503700` (`falcon.bin`
5,256,906 bytes).

**To build from source:** use Gowin EDA version V1.9.12.03, and clone **main** — that is the mostly
verified, semi-stable source. Other branches in this repository are in-flight development and are
not for building.

```
git clone https://github.com/dave-1024/falconfpga.git
cd falconfpga
```

The step-by-step guide — what to install, how to build the FPGA design, how to build the helper,
how to flash the board, and how to set up the SD card — is
**[Falcon030_rtl/BUILD.md](Falcon030_rtl/BUILD.md)**. Never use a bulk erase, and never reflash the
board's BL616 USB chip.

A build takes a while: often around 15 to 40 minutes, and sometimes longer. The timing margins
are tight, so whether the timing is met can depend on how the tools place the design on the chip
for that build. The same source can meet its timing on one placement and miss it on another.
If the timing check fails, do not flash that build.

## Screenshots

![FalconLinux (Linux 6.12.123 LTS) booting on the live Tang Console 138K board with the Tux penguin logo and 80x30 colour framebuffer](docs/img/falconlinux_612_boot_DEC23.png)

**FalconLinux (Linux 6.12.123 LTS)** booting live on the Tang Console 138K (23 December 2026
release build, booted via EmuTOS), showing the Linux Tux logo on the 80×30 colour framebuffer,
the `atari-falcon-ide` hard-disk controller, and the Atari keyboard and mouse drivers.

![FalconLinux (Linux 6.12.123 LTS, 68030/68882, musl) at the falcon login prompt on the live Tang Console 138K board](docs/img/falconlinux_612_login_DEC23.png)

FalconLinux (68030/68882, musl, Linux 6.12 LTS) at the `falcon login:` prompt on the live board
(23 December 2026), with the `HDE=$008D` VIDEL fix eliminating right-edge clipping in 320×240
high-colour framebuffer mode.

![FalconLinux (Linux 6.12.123 LTS) running Xorg, JWM, and a terminal window on the live Tang Console 138K board](docs/img/falconlinux_612_xorg_jwm_DEC23.png)

FalconLinux (Linux 6.12.123 LTS) running the Xorg graphical desktop with JWM and a terminal window
on the live Tang Console 138K board, showing the 6.12.123 kernel, memory, and 127 MB IDE swap
partition (`/dev/sda3`).

![NetBSD 11.1/atari running the X11 desktop on the FalconFPGA Falcon030 core, with twm, xterm, xeyes, oclock and the Calculator](docs/img/netbsd_x11_DEC21.png)

NetBSD 11.1/atari running the black-and-white X11 desktop, with the `twm` window manager, an
`xterm` window titled "NetBSD 11.1/atari Falcon X11 (Mono)", `xeyes`, `oclock` and the
Calculator (`xcalc`). Taken from the HDMI output on 21 December 2026, on the board with a full
build of the current main sources (DSP and FPU included) and the optional TT-RAM switched off.

> **NetBSD and TT-RAM.** NetBSD 11.1/atari boots and runs X11 on this core, but only with the
> optional 16 MB of TT-RAM switched **off** (14 MB of normal Falcon memory). With TT-RAM switched
> **on**, NetBSD stops while it starts up. **This is a bug in NetBSD itself, not in the FalconFPGA
> core.** When NetBSD starts, it draws up a map of the memory it can use. With 14 MB of normal
> memory plus 16 MB of TT-RAM (30 MB in total), two parts of that map overlap, and NetBSD fails
> (the problem is in NetBSD's `pmap_bootstrap` code). With more TT-RAM the overlap does not happen:
> in the Hatari emulator, for example, NetBSD works when it is set up with 32 MB of TT-RAM
> (46 MB in total). If a future feature adds more TT-RAM, for example with a second SDRAM module,
> NetBSD with TT-RAM would probably work. See [TT-RAM](docs/TT-RAM.md).

![Linux/m68k booted on the FalconFPGA Falcon030 core, at the BusyBox shell prompt](docs/img/linux_falcon_LX1_DEC18.png)

Linux/m68k (Linux 6.18.60) at the BusyBox `#` shell prompt, booted from a hard-disk image on the IDE
port with EmuTOS and the optional 16 MB TT-RAM switched on. The start-up text shows the 68030 and its
memory manager (MMU), the 68882 FPU, the TT-RAM, and the Falcon's video chip, SCSI port and DSP.
Taken from the HDMI output on 18 December 2026, on the LX1 build.

![Sonolumineszenz's girl picture, Hatari on the left and the FalconFPGA board on the right](docs/img/sonolumineszenz_vs_hatari_DEC11.png)

Sonolumineszenz (Avena), Hatari (an Atari emulator) on the left and the FalconFPGA board on the right,
at the same point in the demo, 11 December 2026.

![Maggie 26's DSP-rendered 3D intro running on the core](docs/img/maggie26_DSP46.jpg)

Maggie 26's diskmag intro, with the DSP-rendered 3D view running on the core (7 December 2026).
The same picture used to stay black.

![DSPT1, our DSP self-test, printing DSPT1 RESULT PASS on the board](docs/img/dspt1_pass_DSP39.jpg)

DSPT1, our own DSP self-test, passing on the board with the DSP running from flash (7 December 2026).

![The Falcon core's GEM desktop in 320x200 true colour, with a window showing a colour grid](docs/img/falcon_truecolour_desktop.png)

The GEM desktop in 320×200 true colour (65,536 colours), 2 December 2026.

![Treasure Island Dizzy (Codemasters, 1989) running via GameX](docs/img/dizzy_gamex.png)

Treasure Island Dizzy (Codemasters, 1989), running via GameX, 2 December 2026.

![Spot check of the standard screen modes on the Falcon core (RGB and VGA)](docs/img/screen_modes_M1f.png)

Spot check of the standard Falcon screen modes in RGB and VGA timing (6 December 2026).

![FreeMiNT with XaAES and the TeraDesk desktop on the Falcon core](docs/img/freemint_teradesk.png)

FreeMiNT with XaAES and the TeraDesk desktop, booted from an IDE hard-disk image, 3 December 2026.

![FrontBench on the P162 build: 2166 Frames, 2166 lastcount](docs/img/frontbench_result_DEC12.png)

FrontBench on the P162 build: **2166 lastcount**, the highest we have measured. The FPU1 build scored
2165, so adding the FPU cost no speed.

![GEMBench 6.31 on the FPU2 build: Float Math 103%, Integer Division 99%, Average 106%; the System panel shows LineF FPU inst.](docs/img/gembench_FPU2_DEC15.png)

GEMBench 6.31 on the FPU2 build, against GEMBench's stock Falcon030 reference: Float Math 103%,
Integer Division 99%, average 106%. The System panel shows the FPU ("LineF FPU inst.").

## What works now

- **TOS 4.04 and EmuTOS** boot to the GEM desktop. TOS is loaded from the SD card (`TOS404.IMG`); you
  supply your own copy. **FreeMiNT** boots too, including with XaAES and TeraDesk from an IDE hard-disk image.
- **FalconLinux (Linux 6.12.123 LTS)** boots via EmuTOS from an IDE hard-disk image to the colour
  framebuffer console and `falcon login:` prompt (with Xorg/JWM/xterm support), alongside the
  earlier **Linux 6.18.60** BusyBox image.
- **NetBSD 11.1/atari** boots to its login prompt, runs the monochrome **X11 desktop** (see the
  screenshot above), and runs **GCC and g++ 12.5.0** cleanly (C compiles and runs; full C++
  compiles need more RAM than the 10.6 MB available in the ST-RAM-only image). NetBSD needs the
  optional TT-RAM switched off because of an upstream NetBSD bug (see the note above).
- **Persistent Falcon NVRAM** is automatically saved to **`/sd/nvram.bin`** on the SD card when
  changed and reloaded at boot, so they survive cold resets and a full power-off of the board.
- **Fixed F12 OSD System Reset:** the **Reset** button in the F12 on-screen menu performs a true
  cold reset, clearing warm-boot memory and reloading TOS cleanly while preserving NVRAM.
- **Helper firmware (`falcon4+usbh7`) & USB-serial console:** manages the F12 menu, disk/ROM
  mounting (floppy A:, IDE 0/1, SCSI 0–6, TOS), USB hubs/keyboards/mice/gamepads, persistent
  NVRAM (`nvram load|save|dump`), SD card file management (`ls`, `df`, `rm`/`del`, `mv`, `crc`,
  `scrc`, `get`, `zfill`), high-speed binary uploads (`bput` up to 3.125 Mbaud with built-in
  protection for `falcon.ini` and `atarist.ini`), warm/cold resets (`w`/`c`), and remote
  keyboard/mouse/OSD control. See the **[Helper & Serial Link Guide](docs/HELPER_GUIDE.md)**.
- **The MC68882 FPU**, our own design, built in and found by TOS at boot. Details: [changelog](docs/CHANGELOG.md#what-works-now).
- **The DSP56001**, our own design from the Motorola manuals. It runs real DSP software, including
  Sonolumineszenz, Hmmm and Electric Night. Details: [DSP page](Falcon030_rtl/docs/DSP.md).
- **Jaguar/enhanced joypad ports** now work from a USB gamepad in the left USB socket. Button mapping: d-pad/stick for directions, A/B as A/B, X or Y as C, Select as Option, Start as Pause, and a second pad as pad B. Tested on the board with simulated pad presses (Llamazap); a real-pad test is still to come. Pads the helper doesn't recognise may put Select and Start on other buttons.
- **USB keyboard and mouse**, plus **USB hubs, full-speed devices and gamepads** on the left socket
  (written by **laoo**). The right socket keeps the original low-speed host. The core and the helper
  must be updated together. Guide: [Using USB keyboards, mice and gamepads](Falcon030_rtl/docs/USB.md).
- **HDMI picture** at 640×480, with Falcon **VGA 60 Hz** or **RGB 50 Hz** timing, and **all the standard
  Falcon screen modes**, including a true-colour GEM desktop and the **VIDEL `HDE=$008D` fix**
  (eliminating right-edge clipping in 320×240 high-colour Linux framebuffer mode). Custom and
  overscan sizes are placed as a real Falcon places them and shrunk to fit if too big.
- **Sound over HDMI**: the **YM2149** and the Falcon's own **DMA sound** with the sound crossbar, on by
  default, plus optional **floppy drive sound** (suggested by **Łukasz Jokiel**).
- **Sound-recording pathway (test-tone input)**: the Falcon's DMA recording path works (record
  modes, sample rates, gain, clip flags and interrupts), so recording software can run. There is
  no real microphone or line input (no ADC hardware); instead, a built-in **500 Hz / 1 kHz**
  stereo test tone feeds the input, swappable live via **F12 → Settings → Audio in L/R**. It
  provides the working endpoint for an ADC and proves a real one could be connected later.
- **IDE** and **SCSI-2** hard-disk images on the SD card, working with EmuTOS. Guides:
  [IDE](Falcon030_rtl/docs/IDE.md) and [SCSI](Falcon030_rtl/docs/SCSI.md). Very heavy writes have
  been tested: thousands of files copied in one go from a SCSI drive to an IDE drive.
- **On-screen drive activity lights** (**F** floppy, **I** IDE, **S** SCSI) in the bottom-left
  corner of the HDMI picture — green on read, red on write, on by default, and switchable in
  **F12 → Settings → Drive LEDs**.
- **Reading and writing the SD card**, the blitter, and 14 MB of main memory (ST-RAM).
- **Optional, experimental 16 MB of TT-RAM**, off by default: [TT-RAM](docs/TT-RAM.md).
- **GEMBENCH, FrontBench** and period software such as Treasure Island Dizzy, Paula 2.5 and ACE Tracker 2.

## Known gaps at a glance

This is a map of the work, not a timetable. More detail is in the [changelog](docs/CHANGELOG.md#what-doesnt-work-yet-and-whats-next).

- **Linux** has no network and no sound yet; the 6.18.60 BusyBox image needs TT-RAM on, while
  FalconLinux 6.12 LTS boots via EmuTOS on ST-RAM (with swap on IDE).
- **Hmmm** runs through; one rare restart back to the desktop, an older issue, is being investigated.
- **VDI Graphics** is now up to 97% in GEMBENCH (up from 95% on 28 December and 90–92% before the December 68030 speed-ups),
  and is the only test still below 99%. The remaining 68030 instruction timing gaps are tracked in the
  [68030 CPU timing audit](#68030-cpu-timing-audit) below.
- The **FPU** is not proven bit-for-bit identical to a real 68882.
- Some **Sonolumineszenz** differences from Hatari remain (see the [DSP page](Falcon030_rtl/docs/DSP.md)).
- A real **800×600 HDMI output** does not work yet; large modes are shown shrunk to fit 640×480.
- **No physical microphone or line-in audio hardware (no ADC)**: the Falcon DMA sound-recording
  pathway is implemented and works with recording software, fed by a built-in 500 Hz / 1 kHz test
  tone (swappable in **F12 → Settings → Audio in L/R**), providing the endpoint for a real ADC
  later.
- **No MIDI, no DSP external audio port, no floppy drive hardware** (images only), and **no cartridge
  port**.

## Road to beta

Here is where the project stands on the way to a first beta release (**14 of 15** done; still
open: a single-file flash):

- [x] 68030 CPU with MMU (boots NetBSD 11.1 and Linux)
- [x] 68030 instruction timing close to the real chip
- [x] 68882 FPU
- [x] DSP56001
- [x] TT-RAM
- [x] IDE hard disk
- [x] Settings (NVRAM) saved to the SD card
- [x] A plain-language install and flashing guide
- [x] Audio recording input (DMA recording pathway implemented with built-in 500 Hz / 1 kHz test-tone input, swappable in F12 Settings; no physical microphone/line-in ADC hardware — provides the endpoint and proves an ADC would work)
- [x] Jaguar joypads from a USB gamepad. The Jaguar/enhanced joypad ports now work from a USB gamepad in the left USB socket. Mapping: d-pad/stick for directions, A/B as A/B, X or Y as C, Select as Option, Start as Pause, and a second pad as pad B. Tested on the board with simulated pad presses (Llamazap); a real-pad test is still to come. Pads the helper doesn't recognise may put Select and Start on other buttons.
- [x] 100 Hz VGA modes shown properly over HDMI
- [x] Builds that meet timing reliably with comfortable margin (CPU clock ~17.4 MHz achievable against 16 MHz needed, 32 MHz main clock ~32.5 MHz, SD clock ~85.3 MHz against 80 MHz needed)
- [x] A written [test list](docs/RELEASE_TESTS.md) every release must pass (TOS desktop, GEMBench, NetBSD to login, Linux, a fixed set of demos, settings surviving a power-off)
- [x] A [known-issues list](docs/KNOWN_ISSUES.md)
- [ ] A single-file flash option (core plus helper in one go)

## 68030 CPU timing audit

We benchmark 616 variations of 106 Motorola 68030 instructions in simulation against the official
MC68030 User's Manual (Cache Case, 614 comparable variants). As of the **29 December 2026**
release (Phases 1–5), **567 of 614 variants (92.3%, ~92%)** now match or beat a real 68030 —
up from **320 (52.1%)** on 11 December and **489 (79.6%)** on 28 December — cutting the
slower-than-manual list from **294 down to 47**. On the live board, GEMBench 6.31 **VDI Graphics**
rose from **90–91%** before these fixes to **95%** on 28 December and **97%** (10.965 s) on
29 December (Display 103%, CPU 110%, Average 106%). See
[MC68030_CYCLE_PROFILE.md](MC68030_CYCLE_PROFILE.md) for the measurement method.

**Closed across Phases 1–5 (11–29 December 2026):**

- **Exceptions and `RTE`:** cut the big entry/return overheads and shortened exception handler
  pipeline refill across `TRAP`, `ILLEGAL`, `A-line`, `F-line`, and `RTE`.
- **Control flow and branches:** sped up `BRA`, `Bcc`, `DBcc`, `BSR`, `JMP`, `JSR`,
  `RTS`, `RTR`, `RTD`, `LINK`, and `UNLK`.
- **Shifts and rotates:** cleared all 77 slower variants across `ASL`/`ASR`/`LSL`/`LSR`/
  `ROL`/`ROR`/`ROXL`/`ROXR`.
- **Address-register and memory read-modify-write ops:** closed `MOVEA`, `ADDA`, `SUBA`,
  `ADDQ`/`SUBQ` to `An`, `LEA`, `PEA`, and memory-destination ALU/immediate/bit ops
  (`ADD`, `SUB`, `AND`, `OR`, `EOR`, `NOT`, `NEG`, `CLR`, `TST`, `TAS`,
  `BCHG`, `BCLR`, `BSET`).
- **Multiplies, divides, bitfields, complex addressing, and special/MMU ops:** brought word/long
  multiplies and divides (`MULU`, `MULS`, `DIVU`, `DIVS`), all bitfield instructions
  (`BF*`), `MOVEP`, `MOVE` / `CMPM` / `ADDX` / `SUBX`, memory-indirect addressing,
  and `MOVEC` / `MOVE SR` / `CCR` / `USP` / `PFLUSH` / `PMOVE` / `PTEST` into line
  with the manual.

**What is still to do:**

- **47 instruction variants still slightly slower than a real 68030** (mostly by 1–2 clocks):
  - *ALU ops with 32-bit absolute or memory-indirect addressing, plus `CMPM` (12 variants):*
    `ADD`/`SUB`/`AND`/`OR`/`CMP` with `(xxx).L` or `([bd,An])` (+1 clock) and
    `CMPM.B`/`.L` (+2 clocks).
  - *Control flow (10 variants):* `BSR`/`JSR`+`RTS` pairs (+1 to +2.5 clocks),
    `JMP (xxx).L` (+1.5), `LINK.W` (+1), `PEA+RTS` (+0.5), `RTR` (+2), and `UNLK` (+1).
  - *Exception entry and `RTE` (9 variants):* `RTE` and `TRAP`/`TRAPT`/`TRAPV`+`RTE`
    (+0.5 to +2.5 clocks), plus `ILLEGAL`/`A-line`/`F-line` (+7.5 clocks).
  - *Complex and PC-relative EA fetches (8 variants):* `MOVE.L` from `(d16,PC)`, `(xxx).L`,
    `(d8,PC,Xn)`, and memory-indirect `([bd,An],...)` (+1 to +2 clocks).
  - *Small tail (8 variants):* memory `ADDX.L`/`SUBX.L` (2), `TST.L` on `(xxx).L` /
    `(d16,PC)` (2), 32-bit `BRA.L`/`Bcc.L` taken (2), double memory-indirect `MOVE.L` (1),
    and `MOVE Dn,SR` (1).
- **The last ~3% of VDI Graphics (97% → 100%):** believed to be mostly bus and system timing —
  ST-RAM wait states, cache fills, VIDEL screen fetches, and Blitter handover — rather than
  68030 instruction counts. This has not been measured yet.
- **FPGA timing margin:** the 29 December release met all clocks with zero violations, but
  `clk32_core` cleared its 32.000 MHz target with only **about 0.035 ns of slack** and the first build
  attempt failed routing before placement region adjustments. Improving placement and timing
  headroom remains a key goal before beta.

## Plain-English glossary

- **FPGA**: a reconfigurable chip that acts as the Falcon's hardware once you load the bitstream file.
- **Bitstream (`.fs`)**: the file produced by the Gowin tools and flashed into the board.
- **68000 / 68030**: the Motorola processor family inside the Atari ST (68000) and the Falcon (68030).
  The Atari TT and the Falcon (1992) used a 68030.
- **TOS**: the Atari operating system, with the GEM desktop. **EmuTOS** is a free replacement.
- **Cache**: a small fast memory inside the processor that keeps recently used code and data.
- **Blitter**: a chip that copies and draws blocks of graphics so the processor does not have to.
- **VIDEL**: the Falcon's video chip.
- **DSP**: the Falcon's digital signal processor, used for sound and heavy maths.
- **FPU**: a floating-point unit, a maths co-processor for decimal-point numbers. The Falcon has a
  socket for a **68882**; here it is built into the FPGA. **Line-F** is the 68030's name for the
  instruction range it sends to a co-processor.
- **IDE**: the Falcon's internal hard-disk port. **SCSI-2** is its external SCSI port. The Falcon
  has no ACSI (that was an ST interface).
- **Helper**: a small extra processor on the board. It looks after the SD card, floppy and hard-disk
  images, USB keyboards, mice and gamepads, persistent NVRAM, the on-screen menu, and the USB-serial
  console ([Helper & Serial Link Guide](docs/HELPER_GUIDE.md)).
- **NVRAM**: the Falcon's 64 bytes of settings memory (language, keyboard, video mode, boot options),
  saved automatically to `/sd/nvram.bin` on the SD card.
- **YM2149**: the sound chip the Falcon shares with the ST. **DMA sound** is the Falcon's own
  sample playback, mixed by the **sound crossbar**.
- **GEMBENCH / FrontBench**: well-known Atari speed tests.

## Reporting a problem

If you think something doesn't behave like a real Falcon, please tell us with the
[problem report form](https://github.com/dave-1024/falconfpga/issues/new?template=bug_report.yml).
It asks for the details we need to repeat the problem. We only act on reports that are properly
described and repeatable, and a difference from Hatari, or odd-looking output, is a reason to look
rather than proof of a bug. Questions and feature requests can go on the
[question or feature request form](https://github.com/dave-1024/falconfpga/issues/new?template=other.yml);
feature requests are logged, but they won't be acted on until after the R1 release.

## Credits

**Please take a moment to read this section.** None of this would exist
without the people below. They wrote the cores, designs and tools that this
bench is built from, and they deserve full credit for that work. Licences stay
in `NOTICE.md` and in their files. Nothing here assigns their work to David.

- **Wolfgang Foerster** (Inventronik): wf68k30L, the 68030 core this project started from
- **Stephen J. Leary** (TerribleFire): the TF534 accelerator, whose bus design the 68030-to-ST bridge in `Atarist_030_wip/` is modelled on. This phase of the work would have been much more difficult without him. See the credits at the top of `Atarist_030_wip/README.md` (in the archive).
- **Karl Stenerud**: Musashi, the hybrid guest CPU
- **Jorge Cwik**: fx68k, the 68000 in MiSTeryNano
- **Till Harbaum** and **MiSTle-Dev**: MiSTeryNano and FPGA-Companion on the Tang boards
- **laoo**: thanks for help with the SD card fix (from MiSTle-Dev's original code); and for the full-speed USB host with hub support (the host engine in the FPGA and the USB driver in the helper), its tests and its user guide; and for the 68030 timing fix that takes two false paths off the `clk_cpu030` clock (pull request #29), with its two new test programs
- **Steven Tattersall** (Avena): his Falcon demos (3K Fish, Maggie 26, Binliner, Sonolumineszenz and more, at
  [clarets.org/steve/demos](https://clarets.org/steve/demos/index.html)), their published source code, and his DSP
  MOD player are used as test material for the DSP. The demos stay his work; they are not in this repository.
- **Motorola**: the DSP56000 / DSP56001 manuals the DSP was written from, and the MC68881 / MC68882 manual the FPU was written from
- **Lyndon Amsdon**: read out the Falcon's U44 gate chip (the equations behind the DSP host port)
- **Ha Thach** and the TinyUSB contributors: TinyUSB (MIT licence), the USB host stack inside the helper
- **nand2mario**, based on work by **hi631**: usb_hid_host, the original low-speed USB host that still runs the right USB socket
- **György Szombathelyi** (gyurco) and the MiSTery authors: the STE FPGA core the Nano ports come from
- **José Tejada** (jotego): JT49, the YM2149 sound chip
- **Sameer Puri**: hdl-util/hdmi, the HDMI/DVI encoder
- **The EmuTOS developers**: the optional GPL TOS image
- **The Hatari developers**: the hybrid debug method (state saves and disassembly)
- The IDE register model follows `reference/Hybrid030/hybrid_musashi/falcon_ide.c` (in the archive; the earlier
  hybrid Falcon), cross-checked against Hatari and EmuTOS
- The SCSI port was checked against EmuTOS `bios/scsi.c` and Hatari `src/ncr5380.c` (register-level
  behaviour; nothing was copied from those files)
- **Łukasz Jokiel** (Lukas): requested the floppy drive sound feature
- **Sipeed**: the Tang Console 138K board and documentation

If anything is missing a credit or an attribution, please open an issue and it
will be fixed.

## Licence

Original work is GPL-3.0-or-later ([`LICENSE`](LICENSE), [`LICENSE-ORIGINAL.md`](LICENSE-ORIGINAL.md)). Third-party
parts keep their own licences (CERN OHL v1.2, GPL-2, MIT-style and others); the map is [`NOTICE.md`](NOTICE.md) and
the header in each file wins.

## More detail

- [docs/HELPER_GUIDE.md](docs/HELPER_GUIDE.md): **Helper (`falcon4+usbh7`) & USB-serial console guide** — flashing, all commands, high-speed `bput`, persistent NVRAM, and F12 menu.
- [docs/CHANGELOG.md](docs/CHANGELOG.md): release notes, recent fixes, speed work, and how the design was fitted on the chip.
- [docs/RELEASE_TESTS.md](docs/RELEASE_TESTS.md): the release test list, the checks every release must pass.
- [docs/KNOWN_ISSUES.md](docs/KNOWN_ISSUES.md): known issues, current as of 30 December 2026.
- [Falcon030_rtl/BUILD.md](Falcon030_rtl/BUILD.md): the step-by-step build and flash guide.
- [Falcon030_rtl/README.md](Falcon030_rtl/README.md): technical status of the Falcon core.
- [docs/README.md](docs/README.md): index of all the documentation.
- [docs/FALCON_HISTORY.md](docs/FALCON_HISTORY.md): how the project got here, including older screenshots.
- [MC68030_CYCLE_PROFILE.md](MC68030_CYCLE_PROFILE.md): how each 68030 instruction's speed compares with the real chip.
- [Historic_retired_workbench/](Historic_retired_workbench/README.md): the retired ST/STE core, older reference trees and history notes, kept in one zip. Its old front page is the [archive](docs/README_ST_core_archive.md).

### This is not a product

**Read this before you buy a Tang Console, an SDRAM module, or anything else because of this repository.**

This is a **personal workbench**, published so other people can follow along if they want to. It is not a product. It is not a promise of a product. It is not a promise that a Falcon, an ST desktop, or any particular game will ever work on your board.

- Do **not** buy hardware expecting a finished core you can plug in and use.
- David will **not** provide technical support to get “X” working on your machine.
- Issues are for repeatable problem reports, sent with the [problem report form](https://github.com/dave-1024/falconfpga/issues/new?template=bug_report.yml). Mail and “it doesn’t boot” tickets are not a support channel.
- Feature requests are welcome, but they wait until the R1 release.
- Dates, checklists, and “where it is headed” are a map of *this* bench. They are not a delivery schedule.

If you clone this anyway, you are on your own — same as any other public FPGA notebook.
