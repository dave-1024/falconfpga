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

## Where it stands (21 Dec 2026)

The sources on **main** now boot **NetBSD 11.1/atari** cleanly on the Tang Console 138K, on a
full build with the DSP and the FPU. NetBSD reaches its login prompt, compiles and runs C
programs with its own **GCC 12.5.0** compiler, and runs the black-and-white **X11 desktop**
(`twm`, `xterm`, `xeyes`, `oclock` and `xcalc`; see the first screenshot below). NetBSD needs the
optional TT-RAM switched off, because of a bug in NetBSD itself (see the note under the
screenshot). **Linux/m68k**, **TOS 4.04**, **EmuTOS** and **FreeMiNT** still run, and the
**DSP56001** and the **MC68882 FPU** are still built in.

The ready-to-flash download in [`falcon_built/`](falcon_built/) is now the **21 December 2026**
build of main. It has all the 21 December 68030 memory-manager (MMU) and exception fixes that let
**NetBSD 11.1/atari** boot and run its X11 desktop, and a fix so that writing to the ROM, or to the
copy of the exception vectors at the very start of memory (`$000000`–`$000007`), gives a bus error
as it does on a real Falcon. Without that fix, the stock, unpatched `atari-bootstrap` Linux loader
mistook the core for an Afterburner040 (a 68040 accelerator) instead of a plain Falcon 030.

The core has the 68030 processor running at 16 MHz, a built-in **MC68882 maths co-processor (FPU)**, the
Falcon's **DSP56001** sound and maths chip, a full-speed **USB host** with hub support, **IDE and
SCSI-2 hard disks**, floppy drive sound, and the latest 68030 and blitter speed-ups. **Linux/m68k now
boots** to a BusyBox command-line prompt (see the Linux screenshot below). GEMBENCH 6.31 scores
Display 102%, CPU 110% and average 106% against its stock Falcon030 reference, so the core is about as
fast as a stock Falcon overall. The design is nearly full and the spare timing is very small, so a
build that fails its timing check must not be flashed. Full release notes, with dates and details,
are in the [changelog](docs/CHANGELOG.md).

## What you need, and how to get started

You need a Sipeed Tang Console with the 138K module, one Tang SDRAM module in slot **J9** (the
plug-in board, not the DDR3 soldered on the module), a microSD card, an HDMI screen, and a USB
keyboard and mouse (with a USB hub if you want more than two devices, or a gamepad as well;
see [the USB guide](Falcon030_rtl/docs/USB.md)). You also need your own TOS 4.04 image.

**To try it without building:** start with the [ready-to-flash build](falcon_built/),
`falconfpga_tang138k_2026-12-21.zip`. It holds the 21 December 2026 bitstream (`falcon.fs`, md5
`587788b0df8f0f9ef1122a064352934e`), the **falcon3+usbh7** helper, a known-working `falcon.ini`, and a
README with flashing instructions and SD card setup. The core and the helper go together: flash both.
The core must end below the helper at `0x600000`; this build ends at about `0x4F8800`.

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

A spot check of the standard Falcon screen modes (RGB-monitor modes in the top two rows, VGA-monitor
modes below), from the HDMI output.

![All 21 RGB screen modes EmuTOS offers on the Falcon core](docs/img/etos_modes_rgb.png)

All 21 RGB screen modes EmuTOS offers on the Falcon core, 3 December 2026.

![All 19 VGA screen modes EmuTOS offers on the Falcon core](docs/img/etos_modes_vga.png)

All 19 VGA screen modes EmuTOS offers on the Falcon core, 3 December 2026.

![TeraDesk running under FreeMiNT and XaAES on the Falcon core](docs/img/freemint_teradesk.png)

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
- **Linux/m68k** boots to a BusyBox text shell from an IDE hard-disk image (an early test; see
  [changelog](docs/CHANGELOG.md)).
- **NetBSD 11.1/atari** boots to its login prompt and runs the X11 desktop (see the first
  screenshot above), with the optional TT-RAM switched off. It does not work with TT-RAM switched
  on; that is a bug in NetBSD, not in this core (see the note above). The NetBSD fixes are in the
  `main` sources and in the ready-to-flash download of 21 December 2026.
- **The MC68882 FPU**, our own design, built in and found by TOS at boot. Details: [changelog](docs/CHANGELOG.md#what-works-now).
- **The DSP56001**, our own design from the Motorola manuals. It runs real DSP software, including
  Sonolumineszenz, Hmmm and Electric Night. Details: [DSP page](Falcon030_rtl/docs/DSP.md).
- **USB keyboard and mouse**, plus **USB hubs, full-speed devices and gamepads** on the left socket
  (written by **laoo**). The right socket keeps the original low-speed host. The core and the helper
  must be updated together. Guide: [Using USB keyboards, mice and gamepads](Falcon030_rtl/docs/USB.md).
- **Floppy disk images** from the SD card, and the on-screen menu (press **F12**).
- **HDMI picture** at 640×480, with Falcon **VGA 60 Hz** or **RGB 50 Hz** timing, and **all the standard
  Falcon screen modes**, including a true-colour GEM desktop. Custom and overscan sizes are placed as a
  real Falcon places them and shrunk to fit if too big.
- **Sound over HDMI**: the **YM2149** and the Falcon's own **DMA sound** with the sound crossbar, on by
  default, plus optional **floppy drive sound** (suggested by **Łukasz Jokiel**).
- **IDE** and **SCSI-2** hard-disk images on the SD card, working with EmuTOS. Guides:
  [IDE](Falcon030_rtl/docs/IDE.md) and [SCSI](Falcon030_rtl/docs/SCSI.md).
- **Reading and writing the SD card**, the blitter, 14 MB of main memory (ST-RAM), and the clock/settings memory (NVRAM).
- **Optional, experimental 16 MB of TT-RAM**, off by default: [TT-RAM](docs/TT-RAM.md).
- **GEMBENCH, FrontBench** and period software such as Treasure Island Dizzy, Paula 2.5 and ACE Tracker 2.

## Known gaps at a glance

This is a map of the work, not a timetable. More detail is in the [changelog](docs/CHANGELOG.md#what-doesnt-work-yet-and-whats-next).

- **Linux** boots to a text shell only, with no network and no sound, and needs the optional TT-RAM switched on.
- **Hmmm** runs through; one rare restart back to the desktop, an older issue, is being investigated.
- **VDI Graphics** scores 92% in GEMBENCH and is the next score to look at. Some 68030 instructions are
  still slower than a real 68030 ([cycle profile](MC68030_CYCLE_PROFILE.md)).
- The **FPU** is not proven bit-for-bit identical to a real 68882.
- Some **Sonolumineszenz** differences from Hatari remain (see the [DSP page](Falcon030_rtl/docs/DSP.md)).
- A real **800×600 HDMI output** does not work yet; large modes are shown shrunk to fit 640×480.
- The **Jaguar-style joypad ports** from a USB gamepad pass simulation but have not been tried on the board.
- The on-screen menu's **Reset** option does not work yet.
- **On hold:** the 100 Hz VGA letterboxing on HDMI (white bars in some VGA-only demos).

## Glossary

- **FPGA**: a chip you can rewire by loading a file (a **bitstream**) into it. Here it becomes an Atari.
- **Atari ST / STE / TT / Falcon**: Atari home computers. The ST and STE used a 68000 processor.
  The TT and the Falcon (1992) used a 68030.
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
- **Helper**: a small extra processor on the board. It looks after the SD card, floppy images,
  USB keyboards, mice and gamepads, and the on-screen menu.
- **YM2149**: the sound chip the Falcon shares with the ST. **DMA sound** is the Falcon's own
  sample playback, mixed by the **sound crossbar**.
- **GEMBENCH / FrontBench**: well-known Atari speed tests.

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
- **Aeon & Chris of AURA**: "Atari Falcon Hardware Registers" (version 0.4, 11 April 1993), used as a cross-check for the video chip
- **Individual Computers**: the ACA1230-55N used as the real-030 instruction oracle
- **exxos**: GEMBENCH and the ST536 TOS 2.06 images used as test references
- **agranlund**: `tftools` (fastram, maprom, blitfix) referenced for the ST536/TF536 TOS notes
- **Łukasz Jokiel**: bug testing on his own Tang Console 138K, finding that Gowin V1.9.12.04 builds give no HDMI sync,
  finding the bug where the TOS 2.06 menu bar text was squashed up (stacked), finding that unpacking
  the Andes toolchain with Midnight Commander corrupts it (`Bad fd number`; use `tar xf`), inviting
  David into the Discord where the SD card fix was found, which led directly to that fix, suggesting floppy drive sounds,
  and finding the EmuTOS bug where copying larger files from an IDE disk to a SCSI disk could fail (fixed 9 December 2026)

If a name is missing or something is credited wrongly, please say so and it
will be fixed.

## Licence

Original work is GPL-3.0-or-later ([`LICENSE`](LICENSE), [`LICENSE-ORIGINAL.md`](LICENSE-ORIGINAL.md)). Third-party
parts keep their own licences (CERN OHL v1.2, GPL-2, MIT-style and others); the map is [`NOTICE.md`](NOTICE.md) and
the header in each file wins.

## More detail

- [docs/CHANGELOG.md](docs/CHANGELOG.md): release notes, recent fixes, speed work, and how the design was fitted on the chip.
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
- Issues, mail, and “it doesn’t boot” tickets are not a support channel.
- Dates, checklists, and “where it is headed” are a map of *this* bench. They are not a delivery schedule.

If you clone this anyway, you are on your own — same as any other public FPGA notebook.
