# The DSP (DSP56001): what is in, what has been tried, what is still wrong

*Status as of 30 December 2026. The current release on main is the 30 December 2026 release (Bad Mood status bar and Mouse Accelerator 3 VIDEL fixes, and on-screen drive activity lights), and the ready-to-flash zip is `falcon_built/falconfpga_tang138k_2026-12-30.zip`, with the `falcon4+usbh7` helper. *Bad Mood*'s music and sound effects, which use the DSP, play correctly on it. Earlier releases are named below where a result was measured on them: the 23 December 2026 release (FalconLinux 6.12 LTS, persistent NVRAM, fixed F12 Reset), the 21 December 2026 build (NetBSD 11.1/atari fixes and the ROM and vector-table write bus-error fix), **LX1** of 18 December 2026 (Linux/m68k boots; the 16 December 2026 **FPU2** build plus four general 68030 corrections, clk_cpu030 16.03 MHz), and FPU2 (P162 plus the built-in MC68882 FPU, the DSP host-port hand-over fix that lets the Hmmm demo run through, routing fixes, a faster CPU-to-FPU hand-over and word divides, the calibrated main clock settings and the DSP loop fix that lets the Electric Night demo run through; clk_cpu030 16.20 MHz). On the FPU1 build, FrontBench scored 2165 lastcount, and Sonolumineszenz runs cleanly from start to finish. The numbers and test results below were measured on DSP46; the VBLFIX build met timing too (clk_cpu030 16.01 MHz, bitstream ended at about `0x4D0650`). Dated release details are in the [changelog](../../docs/CHANGELOG.md).**LX1** of 18 December 2026 (Linux/m68k now boots on it; it is the 16 December 2026 **FPU2** build plus four general 68030 corrections, clk_cpu030 16.03 MHz). FPU2 was P162 plus the built-in MC68882 FPU, the DSP host-port hand-over fix that lets the Hmmm demo run through, routing fixes, a faster CPU-to-FPU hand-over and word divides, the calibrated main clock settings and the DSP loop fix that lets the Electric Night demo run through; clk_cpu030 16.20 MHz, and it was in main and in the ready-to-flash zip until LX1 replaced it. LX1 was in main from 18 December 2026 and was the ready-to-flash zip until 21 December 2026. On the FPU1 build it scored FrontBench 2165 lastcount, and Sonolumineszenz runs cleanly from start to finish. Earlier DSP builds are named below where a result was measured on them. The numbers and test results below were measured on DSP46; the VBLFIX build met timing too (clk_cpu030 16.01 MHz, bitstream ended at about `0x4D0650`).*

The Atari Falcon has a Motorola DSP56001 digital signal processor. It is the Falcon's sound and
maths chip. Programs hand it a small DSP program over the "host port", and then talk to it
through that port. Many Falcon demos, music players and games depend on it.

This core now has a DSP56001 built in. It is **our own design**, written from scratch for
FalconFPGA from the Motorola manuals (the DSP56000 / DSP56001 User's Manual and the DSP56001
data sheet), with **no third-party code**. It is not a port of an existing DSP core. The Motorola
manuals are the reference for what each instruction must do, and the Hatari emulator is the
second reference.

The DSP's 24×24 multiplier uses two of the FPGA's on-chip hard DSP blocks (the GW5AST's built-in
multipliers). In the DSP46 build this maps to one MULT27X36, which the tools count as two of the
chip's 298 DSP blocks. The add that finishes a multiply-accumulate is done in ordinary logic next
to that multiplier.

**The DSP is still fairly new.** It runs real Falcon software, including demos with 3D
and DSP-mixed music, but a few issues are still open. We are testing demanding demos that push the system.
The open list is at the end of this page.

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
columns 106 to 178). Without that area the design did not route. (Note, 8 December 2026: that box overlaps the 68030's own area, so the tools silently drop it. The DSP still builds and runs; this page describes main as it is.) The build is still done with
Gowin V1.9.12.03 only; see [BUILD.md](../BUILD.md).

Build numbers for DSP46 (Gowin V1.9.12.03, all clocks meet timing including hold):

| Clock | Result |
|---|---|
| `clk32_core` | 32.945 MHz (target 32) |
| `clk_cpu030` | 16.295 MHz (we keep this at or above 16 MHz) |
| USB (`clk_usb48`) | 102.0 MHz |
| DDR3 (`ddr3_rw`) | 52.0 MHz |

The bitstream ends at `0x4F7D00` in flash (about 5,209,290 bytes programmed). The core must stay
below the helper firmware at `0x600000`, so there is about 1 MB to spare.

## What has been tried on the board

All of this was done on a Tang Console 138K, with the core running from flash and the **falcon3+usbh7**
helper, on 7 December 2026.

- **Boots.** The helper's banner shows, and TOS 4.04 reaches the desktop from a cold start. The SD
  card mounts as usual.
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
- **Maggie 26's 3D intro now displays correctly.** In the first public DSP build the scroller at
  the bottom ran, but the 3D view in the middle, which the DSP draws, stayed black. That was a
  real DSP bug: a long subroutine call placed one instruction before the end of a DSP hardware
  loop must return to the start of the loop, and the core was returning to the wrong address.
  That is fixed in DSP46, and the 3D picture now matches what Hatari shows.

  ![Maggie 26's DSP-rendered 3D intro running on the core](../../docs/img/maggie26_DSP46.jpg)

  Maggie 26's diskmag intro, with the DSP-rendered 3D view running on the core. Captured from the
  HDMI output on 7 December 2026 with the core running from flash.
- **DSP-mixed music plays.** A DSP MOD player (also by Steven Tattersall) mixes four channels on
  the DSP and plays them through the Falcon's DMA sound. On the board this is real music, with a
  beat and harmonics, not a buzz, at a similar level to the same disk in Hatari.
- **Binliner's FREAKY part runs.** This Avena preview's DSP plasma effect animates on the board
  and matches Hatari. It has no music. This part is made for a VGA monitor, and on our test board
  (set to an RGB monitor at the time) it appears letterboxed on HDMI, with bars above and below
  the picture. That is a screen-mode issue we are still looking into, not the DSP. The LAND part of the same preview also starts and sits on its text screen, as in Hatari.

**ACE Tracker 2** (a Falcon music tracker) also runs on the board: it takes mouse clicks and played a song all the way through (checked 7 December 2026).

Not re-checked yet on this build: a USB keyboard, hubs and gamepads. The USB host is the same as in the 6 December 2026 build that came before the DSP (and the helper starts its USB stack), but no keyboard was plugged in during the DSP tests.

## What is being worked on now: testing demos that push the system

We are using real Falcon demos as test material, because they use the DSP in ways our own tests
do not. The demos are by Steven Tattersall (Avena) and their source code is published, which makes
it possible to see what they ask the DSP to do:
[clarets.org/steve/demos](https://clarets.org/steve/demos/index.html).

Maggie 26's missing 3D picture was the first of these and is now fixed. We are continuing to run
demanding demos, and to compare the DSP against Hatari, to find whatever is still wrong.

- **Sonolumineszenz** (Avena) now runs from start to END picture on the board, with its music, and
  does not crash (9 December 2026; checked again on the VBLFIX build on 11 December 2026). A first
  look beside Hatari (9 December) found two problems, the scrolling words coming out as streaks and the
  picture being letterboxed; both were fixed (SONO build). On 11 December we recorded the whole demo on
  the VBLFIX build and compared it with a Hatari recording:
  - **Music:** the same tune at the same pitch and level (waveform match 0.965, level within 0.2 dB),
    with no dropouts or clipping. The board plays 15 parts per million slower than Hatari, which is
    a constant clock difference seen on earlier builds too.
  - **Pictures:** the scenes match Hatari closely (the girl picture lines up with no shift; the board's
    darkest areas are a little darker, which may come from the capture device).
  - **Striped frames:** the long striped holds seen on earlier builds are gone. They came from the
    video "new frame" interrupt being lost when the processor answered it late; the core now keeps it
    raised until it is answered (see the front page). Only four single striped frames remain in the
    whole run.
  - **Still open, timing:** the 3D intro scenes (landscape, dolphins, particles, head) each last
    about twice as long on the board as in Hatari, so the board runs up to about 38 seconds behind
    by the end of the intro, then catches up in later scenes. We found the reason later on
    11 December 2026: these scenes draw a fixed number of pictures (about 1,063 in all) without
    waiting for the screen, so how long they last depends on how fast each picture is drawn. The
    board draws them at about 15 pictures a second, Hatari at about 31 (an earlier impression that
    the board updated as often came from Hatari's recording, which saved only every sixth frame).
    About half of each picture's time goes into one loop in the Falcon's main memory. Hatari runs
    that loop faster than a real Falcon would, so most of the gap to Hatari is Hatari being too
    fast; compared with a real Falcon, the board looks to be about 10 to 25 percent slower. We are
    now looking at a few processor and memory timings that could close that remaining gap.
  - **Still open, small:** some white-border frames (the 100 Hz VGA letterboxing; showing these modes properly is planned and not available yet). A flicker on the beetle / insect
    3D scene and a magenta line, seen on earlier builds, have not been re-checked.
  Earlier, the picture stopped on the first
  3D landscape while the music carried on, and later it could freeze on the rocks and light-cone
  scene. A replay of the DSP's work through the first scene had matched Hatari exactly (519,559
  DSP operations, checked 8 December 2026). The fixes that stopped the crashes are in the source
  on main and in the ready-to-flash zip.
- **hmmm** (Avena) now works (15 Dec 2026). Two bugs were holding it back, and both are fixed. A general 68030 bug made it crash with two bombs while unpacking (fixed in P162). Then it hung silently at the very start, around the point where it hands work to the DSP: when the 68030 and the DSP touched the DSP's host port on the same clock tick, a word could be lost or sent twice, and transfers now wait one tick in that case (a general DSP host-port fix, in FPU1). On the board it runs all the way through with its music. One rare restart back to the desktop, part-way through a run, is an older issue and is being investigated.
- **Electric Night** (Dune) now runs (16 Dec 2026). It used to freeze part-way through. The cause was in the DSP's DO loops: when a one-word subroutine call or conditional jump was the last instruction of a loop, the DSP could save the wrong return address or leave the loop early. With that fixed, the demo plays through to its credits and back to the desktop, like Hatari. Other demos from the same page have not been run on the board yet.
- Later: more demos from the same page.

## Known problems

- After DSPT1 finished and returned to the desktop, the DSP's tone kept playing until the core was
  reloaded. It may be that the test does not switch the DSP's sound off, or that the core does not
  stop it when a program ends. This has not been compared with Hatari yet.
- Binliner's VGA-only part shows letterboxed on HDMI (see above); the cause is still being looked into. The demo itself runs.
- The DSP is only as good as the test programs we have: we have not yet run a wide range of real software.
- Fitting the DSP in was hard. Several builds with smaller placement areas did not route. The
  flash image must stay below `0x600000` (see above).

## Where the tests are

The files in `sim/dsp_soc/` are the SoC testbench (`tb_dsp_soc.v`, run with `run.sh`) and the DSP
programs it runs, as `.hex` files. The assembler and the individual instruction tests that were
used to write the core are not in this repository yet.
