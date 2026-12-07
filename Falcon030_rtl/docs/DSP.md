# The DSP (DSP56001): what is in, what has been tried, what is still wrong

*Status as of 7 December 2026. Build: **DSP39**, in main.*

The Atari Falcon has a Motorola DSP56001 digital signal processor. It is the Falcon's sound and
maths chip. Programs hand it a small DSP program over the "host port", and then talk to it
through that port. Many Falcon demos, music players and games depend on it.

This core now has a DSP56001 built in. It is **our own design**, written from scratch for
FalconFPGA from the Motorola manuals (the DSP56000 / DSP56001 User's Manual and the DSP56001
data sheet), with **no third-party code**. It is not a port of an existing DSP core. The Motorola
manuals are the reference for what each instruction must do, and the Hatari emulator is the
second reference.

The DSP's 24×24 multiplier uses two of the FPGA's on-chip hard DSP blocks (the GW5AST's built-in
multipliers). In the DSP39 build this maps to one MULT27X36, which the tools count as two of the
chip's 298 DSP blocks. The add that finishes a multiply-accumulate is done in ordinary logic next
to that multiplier.

**This is new and still being debugged.** It runs real Falcon software, but it has bugs. The
list is at the end of this page.

## What is in

- The DSP core itself (`hdl/dsp/dsp56_core.v` and friends): the instruction set, the address
  units, loops (`DO`, `REP`), the stack, interrupts, the on-chip X and Y memory and ROM tables,
  the host port, the serial ports (SSI and SCI) and the Port A bus. The 24×24 multiplier is
  implemented with two of the FPGA's hard DSP blocks, as above.
- The Falcon's glue around it: the host port at `$FFA200` to `$FFA23F`, built from the equations of
  the Falcon's U44 gate chip (`hdl/dsp/dsp56_u44.v`), and the DSP reset line on YM2149 port A.
- The sound link. The DSP's serial output (SSI) goes into the sound crossbar, and from there to
  the HDMI sound. The DMA sound channel can feed the DSP, using the same handshake lines a real
  Falcon uses (the DSP's port C pins PC4 and PC5).
- A testbench that runs the whole thing in simulation: `sim/dsp_soc/`.

## It is in by default

The build script (`build_falcon.tcl`) now builds the DSP in. `FALCON_DSP=0` in the environment
builds the Falcon without it. A build with the DSP uses `place_option 1` and a placement
constraint that gives the DSP its own area of the chip (`hdl/dsp/dsp_region.cst`, rows 26 to 100,
columns 106 to 178). Without that area the design did not route. The build is still done with
Gowin V1.9.12.03 only; see [BUILD.md](../BUILD.md).

Build numbers for DSP39 (Gowin V1.9.12.03, all clocks meet timing including hold):

| Clock | Result |
|---|---|
| `clk32_core` | 32.622 MHz (target 32) |
| `clk_cpu030` | 16.312 MHz (we keep this at or above 16 MHz) |
| USB (`clk_usb48`) | 96.1 MHz |
| DDR3 (`ddr3_rw`) | 51.3 MHz |

The bitstream is 5,241,034 bytes and ends at `0x04FF900` in flash. The core must stay below
`0x500000`, so there are only about 1.8 KB to spare. Any more logic means something else has to
shrink first.

## What has been tried on the board

All of this was done on a Tang Console 138K, with the core running from flash and the **falcon3+usbh7**
helper, on 7 December 2026.

- **Boots.** The helper's banner shows, and TOS 4.04 reaches the desktop from a cold start.
- **DSPT1, our own DSP self-test, passes.** It loads a small program into the DSP, sends eight
  test words through the host port and checks what comes back, then plays a 4 second tone from the
  DSP out of the sound output. All eight words came back right and the test printed `DSPT1 RESULT PASS`.
  The tone was recorded from the HDMI output and was loud and clean (the test reports a square wave of about 439 Hz).

  ![DSPT1 passing on the board](../../docs/img/dspt1_pass_DSP39.jpg)

  DSPT1's result screen, captured from the HDMI output on 7 December 2026 with the core running
  from flash.
- **DMA2DSP runs.** Our own test that plays sound through the DMA channel into the DSP runs with
  an animated bar and no hang. An earlier build hung here.
- **3K Fish runs.** Steven Tattersall's (Avena) 3K Fish demo ran for the whole 50 seconds we
  recorded, with no hang or glitch, and looked the same as in Hatari. It has no music.

Not tried yet on this build: a USB keyboard and mouse. The USB host is the same as in the earlier USB1 build
(and the helper starts its USB stack), but no keyboard or mouse was plugged in during the DSP tests.

## What is being worked on now: bug-hunting with real demos

We are using real Falcon demos as test material, because they use the DSP in ways our own tests
do not. The demos are by Steven Tattersall (Avena) and their source code is published, which makes
it possible to see what they ask the DSP to do:
[clarets.org/steve/demos](https://clarets.org/steve/demos/index.html).

- **Maggie 26** (an Avena intro). The scroller at the bottom runs, but the 3D view in the middle,
  which the DSP draws, stays black. That is a real DSP bug and is the one we are chasing first. The
  plan is to run the same DSP program in the simulation and compare it with Hatari step by step, to
  find the first place where they differ.
- **Sonolumineszenz** and others have not been run on the board yet. The first attempt at a disk image of
  Sonolumineszenz did not start in Hatari either, so it needs more setting up.
- Later: more demos from the same page.

## Known problems

- The DSP's 3D drawing in Maggie 26 does not show (above).
- After DSPT1 finished and returned to the desktop, the DSP's tone kept playing until the core was
  reloaded. It may be that the test does not switch the DSP's sound off, or that the core does not
  stop it when a program ends. This has not been compared with Hatari yet.
- The DSP is only as good as the test programs we have: we have not yet run a wide range of real software.
- Fitting the DSP in was hard. Several builds with smaller placement areas did not route, and the
  flash image has very little room left (see above).

## Where the tests are

The files in `sim/dsp_soc/` are the SoC testbench (`tb_dsp_soc.v`, run with `run.sh`) and the DSP
programs it runs, as `.hex` files. The assembler and the individual instruction tests that were
used to write the core are not in this repository yet.
