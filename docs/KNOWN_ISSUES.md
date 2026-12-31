# Known issues

Current as of **30 December 2026**. This page lists what does not work yet, what has limits, and
what is planned. The checks a release must pass are in the [release test list](RELEASE_TESTS.md).

## Reporting a problem

If you find something that may not behave like a real Falcon, please use the
[problem report form](https://github.com/dave-1024/falconfpga/issues/new?template=bug_report.yml).
We only act on reports that are properly described and can be repeated; a difference from Hatari,
or output that looks wrong, is a reason to investigate, not proof of a bug, and a report is only
called a bug once it is traced to the core behaving differently from the documented Falcon hardware.
Feature requests are not bugs: they can go on the
[question or feature request form](https://github.com/dave-1024/falconfpga/issues/new?template=other.yml),
and they are logged, but they won't be acted on until after the R1 release.

## Hardware and core

- **Small FPGA timing margin.** Timing is how fast the signals inside the FPGA can travel. The
  design is nearly full, and the spare timing is small, so a build can fail to route or miss its
  timing even when the change looks harmless. A build that fails its checks must not be flashed
  (see the [release test list](RELEASE_TESTS.md)). The 29 December 2026 release cleared the main
  32 MHz clock with only about 0.035 ns of slack. The 30 December 2026 timing-margin update improved this substantially: `clk_cpu030` now clears at 17.385 MHz (+4.982 ns), `clk32_core` at 32.496 MHz (+0.477 ns), and `clk_sd80` at 85.263 MHz (+0.772 ns), with a perturbed re-build also passing every gate — though the chip is still nearly full, so always check the timing report before flashing a custom build.
- **68030 instruction timing.** 47 of the 614 audited 68030 instruction variants are still
  slightly slower than a real 68030, mostly by 1 to 2 clocks. See the
  [68030 CPU timing audit](../README.md#68030-cpu-timing-audit).
- **GEMBench VDI Graphics.** This score is **97%** of a real Falcon, and it is the only GEMBench
  test still below 99%. The last 3% or so is believed to come from bus and system timing rather
  than from the processor instructions. This has not been measured yet.
- **The right USB-A socket** still uses the original low-speed USB host. It takes **one
  low-speed keyboard or mouse**, and **no hub**. Some cheap keyboards may drop out on this
  socket, and then need replugging and a reset of the board. Use the **left** socket instead:
  it is the full-speed host with hub support, so a hub there can take the keyboard, mouse and
  gamepad together. See [Using USB keyboards, mice and gamepads](../Falcon030_rtl/docs/USB.md).

## Software compatibility

- **NetBSD 11.1/atari needs the optional TT-RAM switched off.** With TT-RAM on, NetBSD stops
  while it starts up. This is a bug in NetBSD itself (in its `pmap_bootstrap` code), not in the
  core. See [TT-RAM](TT-RAM.md).
- **Compiling full C++ programs on NetBSD** needs more RAM than the ST-RAM-only NetBSD image
  has (about 10.6 MB). C programs compile and run.
- **The Hmmm demo** runs through, but one rare restart back to the desktop, part-way through a
  run, is an older issue that is still being investigated.
- **Some Sonolumineszenz differences** from the Hatari emulator remain. See the
  [DSP page](../Falcon030_rtl/docs/DSP.md).
- **The FPU** is not proven bit-for-bit identical to a real 68882.
- **Linux** has no network and no sound yet. The Linux 6.18.60 BusyBox image needs TT-RAM
  switched on; FalconLinux 6.12 LTS boots through EmuTOS on normal Falcon memory.

## Tools and helper

- **High-speed SD uploads can fall back to a slow speed.** `bput` uploads at up to
  3.125 Mbaud, but when it is run through Linux's `ftdi_sio` serial driver it can silently fall
  back to 115,200 baud (the FT2232C serial chip has a limit above 3 Mbaud). The transfer still
  completes correctly, just slowly. See the [Helper & Serial Link Guide](HELPER_GUIDE.md).

## Not yet implemented

- **Physical microphone / line-in audio input (ADC hardware).** The Falcon's DMA sound-recording
  pathway is now implemented on `main` (record modes, sample rates, gain, clip flags and
  interrupts all work, so recording software can run), fed by a built-in **500 Hz / 1 kHz** test
  tone swappable in **F12 → Settings → Audio in L/R**. There is no physical microphone or line
  input (no ADC hardware) connected to the board: this is the pathway without a physical input,
  proving that a real ADC would work and providing the endpoint for one.
- **A real 800×600 HDMI output.** Large modes are shown shrunk to fit 640×480.
- **Single-file flash** (core and helper in one go). A proof of concept works, but it currently
  needs two steps, so flashing the core and the helper separately is still the method.
- **No MIDI, no DSP external audio port, no floppy drive hardware** (floppy images only), and
  **no cartridge port**.

## Recently fixed and added (30 December 2026, on main)

- **Jaguar/enhanced joypad ports from a USB gamepad.** The Jaguar/enhanced joypad ports now work from a USB gamepad in the left USB socket. Button mapping: d-pad/stick for directions, A/B as A/B, X or Y as C, Select as Option, Start as Pause, and a second pad as pad B. Tested on the board with simulated pad presses (Llamazap); a real-pad test is still to come. Pads the helper doesn't recognise may put Select and Start on other buttons. A USB gamepad still works as the ordinary joystick in port 1. *(On `main`; not yet in the `falconfpga_tang138k_2026-12-30.zip` release download.)*

- **Bad Mood status bar.** Bad Mood switches the screen to a separate status-bar picture partway
  down each frame. The core now supports these live video counter writes, like a real Falcon, so
  the status bar draws correctly.
- **Mouse Accelerator 3 two bombs.** Atari's *Mouse Accelerator 3*, in the AUTO folder of the
  Falcon language disk, used to crash with two bombs at start-up. The unused video registers
  `$FF8268`–`$FF827F` now answer like a real Falcon instead of causing a bus error.
- **On-screen drive activity lights.** Added **F** (floppy), **I** (IDE) and **S** (SCSI) tiles
  in the bottom-left corner of the HDMI picture — green on read, red on write, on by default,
  with **F12 → Settings → Drive LEDs** to turn them off. Tested on the live board with TOS 4.04
  and EmuTOS.
- **100 Hz VGA screen modes over HDMI.** 100 Hz VGA screen modes (as used by e.g. the Binliner
  VGA version) now run free-running at their programmed ~100 Hz rate through the DDR3 triple buffer
  and fill the HDMI picture at full speed with no letterboxing. Verified on the live board with
  Binliner VGA (`FREAKY` and `LANDSCAPE`), our three-mode `VGA100T` test program, and unchanged
  VGA 60 Hz / RGB 50 Hz desktops and Sonolumineszenz.
- **Falcon sound-recording pathway (test-tone input).** Implemented the Falcon's DMA recording
  path (16-bit stereo, 8-bit stereo, 8-bit mono, 1–4 tracks, Falcon sample rates, input gain,
  clip flags and end-of-frame interrupts) fed by a built-in **500 Hz (left) / 1 kHz (right)**
  test tone, swappable live via **F12 → Settings → Audio in L/R**. Verified on the live full-DSP
  board with `AUDTEST.PRG`, GEMBench 6.31 (unchanged), Sonolumineszenz v1.2 and Hmmm. There is no
  real microphone or line-in ADC hardware on the board; this provides the working endpoint and
  proves an ADC would work. *(On `main`; not yet in the `falconfpga_tang138k_2026-12-30.zip`
  release download.)*
