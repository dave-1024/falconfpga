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

**Where it stands (12 Dec 2026).** **The Falcon's DSP (the DSP56001 sound and maths chip) is in
the core and running real software**, and it is in main. The current build is **PR29**, a
ready-to-flash build made on 11 December: the VBLFIX build (the SONO build with a fix for striped, frozen frames in demos, plus a few
small memory-speed gains for the processor) plus a timing improvement contributed by **laoo** (pull request #29).
That improvement does not change what the Falcon does; it gives the design more spare timing, so the
processor clock now has comfortable room above its 16 MHz minimum (it measures 16.89 MHz, where VBLFIX
had 16.01 MHz). This build was checked on the board today with GEMBENCH, FrontBench and Sonolumineszenz,
and all three ran cleanly. The DSP is our own design, written from
scratch for this project, and its multiplier uses two of the FPGA's built-in DSP blocks. It passes our own DSP self-test, runs our
DSP sound-DMA test, and runs real software that uses it: the 3K Fish demo by Steven Tattersall /
Avena; **Maggie 26's DSP-rendered 3D intro**, which now displays correctly (it used to stay black);
a **DSP-mixed MOD player**, which plays music on the board; and **Binliner's DSP plasma effect** (also Avena).
**Sonolumineszenz** (Avena) now runs cleanly from start to END picture on the board, with its music, and
**looks and sounds very close to Hatari** in a side-by-side check made today: the music is the same tune at the same pitch and loudness,
the pictures match closely, and the striped frames that used to hang on the screen for a second or more are gone.
What is left is timing: the 3D scenes at the start of the demo last about twice as long on the board as in Hatari, so the demo runs
behind Hatari for the first few minutes before catching up. We found out why today: those scenes draw a fixed
number of pictures and do not wait for the screen, so how long they last depends on how fast each picture is
drawn. The board draws them at about half the rate Hatari does. Most of that gap is Hatari drawing them faster
than a real Falcon would; compared with a real Falcon, the board looks to be only about 10 to 25 percent slower.
We are now looking at a few processor and memory timings that could close that remaining gap. The details, with what has and has not been checked,
are on the [DSP page](Falcon030_rtl/docs/DSP.md).

**Newer speed work, tested on the board but not in main yet (11–12 Dec 2026).** Since the PR29 build, we have
put together further 68030 speed and timing improvements and a faster connection between the blitter and the
Falcon's main memory, and tested the combined build on the board. Against a stock Falcon030 it scores
GEMBENCH 6.31 Display 102% (was 97%), CPU 111%, average 106% (was 104%), and the blitting test now runs at 104%
(was 85%), about 18% faster. FrontBench reaches **2166 lastcount**, a new high (was 2155). Sonolumineszenz runs
cleanly from start to finish (about 6.7 minutes, through to the diver picture), with no visible glitches and no
clipped or dropped sound. While testing the **Hmmm** demo we also found and fixed a general 68030 bug, which is
described under [Fixed recently](#fixed-recently). This work is not in main yet, and the ready-to-flash download
is still the PR29 build. Where the text below says "the current build", it means
PR29, unless it says otherwise. We will put it into main once it has been through the rest of our board checks, and the docs and the
download will be updated then.

**What we are working on now (12 Dec 2026).**
- **Getting the new speed work into main.** The combined 68030 and blitter speed-ups described above are tested on
  the board, together with the Hmmm processor fix and a timing clean-up. We are finishing the remaining board
  checks before they go into main.
- **The Hmmm demo.** Hmmm now unpacks and starts without crashing, thanks to the 68030 fix. It then stops
  silently at the very start of the demo, around the point where it hands work to the DSP. We are investigating
  that second problem now.
- **68030 speed.** The list of instructions that are still slower than a real 68030 is the
  [68030 cycle profile](MC68030_CYCLE_PROFILE.md).
- **Timing margin and cleanup.** We are removing unused debug logic and giving the design more spare timing, so that
  new changes build and meet their timing check more reliably, without making the Falcon any slower. Freeing up
  routed connections matters more here than saving logic space.
- **DSP bug-hunting and demo polish.** We are continuing to track down the remaining visual, audio and DSP edge
  cases, comparing demos side by side with Hatari (see the [DSP page](Falcon030_rtl/docs/DSP.md)).

Also in progress: 800×600 screen modes, and the Falcon's Jaguar-style joypad ports driven from a USB gamepad. The
100 Hz VGA letterboxing on HDMI (white bars in some VGA-only demos) is known and on hold until that work is done.
The maths co-processor (68882 FPU) is on hold until there is a stable release. Kept for after a stable
release are a look at adding a 68882, the 100 Hz VGA letterboxing, and a possible future external SCSI connection
and a Falcon-shaped motherboard.

**Done recently (see [What works now](#what-works-now)).** The DSP and USB host are in main together; the floppy drive click sound is in; the video-interrupt fix that removed the striped frozen frames is in; we **profiled the 68030 against Motorola's manual** ([68030 cycle profile](MC68030_CYCLE_PROFILE.md), [`mc68030_profile.csv`](mc68030_profile.csv)); and we did **bus speed work** on ST-RAM and TT-RAM reads and writes (see [Speed work](#speed-work-done-on-the-processor-and-the-memory-bus)).

**New (8 Dec 2026): floppy drive sound.** The floppy drive makes a short click in the HDMI sound
each time its head steps. You can switch it on or off in the on-screen menu (press **F12**, then
Settings > **Floppy sound**). It is off after power-on. Requested by **Łukasz Jokiel**.

The rest, as before: TOS 4.04 boots to the GEM desktop. Keyboard, mouse, floppy images
and HDMI video work. The **left** USB socket is a new full-speed USB host with hub support (written
by **laoo**): it takes USB hubs, wireless dongles, full-speed keyboards and mice, and gamepads.
The **right** socket keeps the original low-speed host (one keyboard or mouse, no hub). This needs
the matching helper, **falcon3+usbh7**. The on-screen menu appears when you press **F12** (its
Reset option does not work yet). All the standard Falcon screen modes work, including a true-colour
GEM desktop. Screen modes that games and demos set up themselves (overscan and custom sizes) are
now placed on the HDMI picture the way a real Falcon places them, and a picture too big for the
screen is shrunk to fit it. This also fixed the **flickering logo in Llamazap**.
**YM2149 sound** and the Falcon's own **DMA sound** (with the sound crossbar) play over HDMI, and
sound is on by default. EmuTOS and FreeMiNT also boot, and FreeMiNT with the TeraDesk desktop runs
from an IDE hard-disk image. There is an **optional, experimental 16 MB of TT-RAM** (off unless you
switch it on, see [TT-RAM](docs/TT-RAM.md)) that FreeMiNT also runs with, and a fix for the occasional
**crackle in the HDMI sound**. Usual tests such as GEMBENCH and FrontBench run, as do period
programs such as Treasure Island Dizzy (through GameX), Paula 2.5 and ACE Tracker 2. The processor runs at 16 MHz
(the current build, PR29, measures 16.89 MHz, which we keep at or above 16 MHz). **IDE** and **SCSI-2**
hard disks work with EmuTOS and a FAT image on the SD card (checked on the board). Łukasz has used Atari hard-disk tools successfully under TOS 4.04; we have not tried them
ourselves yet, though we see no reason they should not work after the hard-disk bugfix.

**[Download a ready-to-flash build](falcon_built/)** — the PR29 bitstream (the VBLFIX build plus laoo's timing improvement from pull request #29: the Sonolumineszenz and hard-disk fixes, the striped-frame fix, floppy drive sound, USB host and DSP), the falcon3+usbh7 helper, a
known-working config file, and a README with flashing instructions, SD card setup, a
[USB guide](Falcon030_rtl/docs/USB.md), an [IDE user guide](Falcon030_rtl/docs/IDE.md), a
[SCSI user guide](Falcon030_rtl/docs/SCSI.md) and credits. You still need to supply your own TOS 4.04
image. This ready-made zip is the 11 December 2026 board build of main, and it replaces the VBLFIX zip made earlier the same day. It has everything the earlier zip had (the Sonolumineszenz fixes, the fix for copying larger files between IDE and SCSI, the floppy drive sound,
the DSP, the USB host, the optional TT-RAM, the sound crackle fix, the screen-mode work and the fix for striped frames that hung on the screen in some demos), plus laoo's timing improvement. The core and the helper in it go
together: flash both. The DSP core must stay below the helper firmware at `0x600000`; this build ends a little over 1 MB
below it, so follow the flashing steps exactly. To build it yourself, build from **main** (see
[below](#what-you-need-and-how-to-get-started)). Builds take a while and their timing is tight (see the build notes below): a build that misses its timing check must not be flashed.

> **If your screen has no picture:** sound is on over HDMI by default. Some monitors, and some
> HDMI-to-DVI adapters or cables, cannot show a picture when sound is included (this happened on a
> Dell DVI monitor). If that happens, press **F12**, open Settings, and set **Sound out** to **Off**,
> or put `var A=0` in `falcon.ini`.

> **Build only with Gowin EDA V1.9.12.03.** A later version (V1.9.12.04) has been seen to give a
> black screen with no picture, even when the build itself succeeds. Thanks to **Łukasz Jokiel**
> for finding and reporting this. The same problem was also reported for the stock MiSTeryNano and
> NanoMig cores. Details are in the [build guide](Falcon030_rtl/BUILD.md).

## Screenshots

![Sonolumineszenz's girl picture, Hatari on the left and the FalconFPGA board on the right](docs/img/sonolumineszenz_vs_hatari_DEC11.png)

The girl picture from Sonolumineszenz (Avena), Hatari (an Atari emulator) on the left and the
FalconFPGA board on the right, both taken at the same point in the demo. Board capture from the HDMI
output on 11 December 2026. The two pictures line up exactly; the board's dark areas are a little
darker, which may come from the capture device.

![Maggie 26's DSP-rendered 3D intro running on the core](docs/img/maggie26_DSP46.jpg)

Maggie 26's diskmag intro, with the DSP-rendered 3D view running on the core. Taken from the HDMI
output on 7 December 2026, with the core running from flash. The same picture used to stay black.

![DSPT1, our DSP self-test, printing DSPT1 RESULT PASS on the board](docs/img/dspt1_pass_DSP39.jpg)

DSPT1, our own DSP self-test, passing on the board with the DSP core running from flash. It boots
the DSP, sends eight words through its host port and gets them back right, then plays a 4 second
tone from the DSP. Taken from the HDMI output on 7 December 2026.

![The Falcon core's GEM desktop in 320x200 true colour, with a window showing a colour grid](docs/img/falcon_truecolour_desktop.png)

The Falcon core's GEM desktop, running in 320×200 true colour (65,536 colours), with a window
showing a colour grid. Taken from the HDMI output on 2 December 2026. This first appeared on the
SD1 build and looks the same on later builds, including the current one.

![Treasure Island Dizzy (Codemasters, 1989) running via GameX](docs/img/dizzy_gamex.png)

Treasure Island Dizzy (Codemasters, 1989), running via GameX on the core. Taken from the HDMI
output on 2 December 2026 (YM2149 and DMA sound over HDMI, still in the current build).

![Spot check of the standard screen modes on the Falcon core (RGB and VGA)](docs/img/screen_modes_M1f.png)

A spot check of the standard Falcon screen modes, taken from the HDMI output with a small test
program (MODETEST). The top two rows are RGB-monitor modes; the rest are VGA-monitor modes. In
some VGA frames the on-screen settings menu is still open on top of the test pattern. All of these
modes are in the current main build. The earlier full run (all 18 RGB and 16 VGA modes) is in
[the screen-mode plan](Falcon030_rtl/docs/screen_modes_plan.md).

![All 21 RGB screen modes EmuTOS offers on the Falcon core](docs/img/etos_modes_rgb.png)

Real capture from the board's HDMI output, 3 Dec 2026: all 21 RGB modes EmuTOS offers on the
Falcon core, all working.

![All 19 VGA screen modes EmuTOS offers on the Falcon core](docs/img/etos_modes_vga.png)

Real capture from the board's HDMI output, 3 Dec 2026: all 19 VGA modes EmuTOS offers on the
Falcon core, all working.

![TeraDesk running under FreeMiNT and XaAES on the Falcon core](docs/img/freemint_teradesk.png)

Real capture from the board's HDMI output, 3 Dec 2026: FreeMiNT with XaAES and the TeraDesk
desktop, booted from a hard-disk image on the IDE port, with memory protection on. Tested working.

![FrontBench on the new combined 68030 and blitter speed-up build: 2166 Frames, 2166 lastcount](docs/img/frontbench_result_DEC12.png)

FrontBench on the new combined 68030 and blitter speed-up build (tested on the board, not in main yet):
**2166 lastcount** (2166 Frames). Taken from the HDMI output on 11 December 2026. The current main build, PR29,
scored 2155, and an earlier build, YM1, scored 1963.

![GEMBENCH 6.31 on the new combined 68030 and blitter speed-up build, compared with a stock Falcon 68030: Display 102%, CPU 111%, Average 106%](docs/img/gembench_falcon_baseline_DEC12.png)

GEMBENCH 6.31 on the new combined 68030 and blitter speed-up build (tested on the board, not in main yet), compared
with a **stock Falcon030** (the "Reference" column on the left; the board is the "System" column on the right). Both
run TOS 4.04 in ST medium (640×200, 4 colours), with the blitter on, the processor's caches on, and from the
Falcon's main memory (ST-RAM). Against a stock Falcon the board scores Display 102%, CPU 111% and average 106%.
The blitting test takes 2.070 seconds, 104% of a stock Falcon's speed; on the current main build (PR29) it took
2.520 seconds, 85%. VDI Scroll takes 6.000 seconds, 103% (was 6.675 seconds, 93%), and RAM Access takes
16.910 seconds, 111%.

## What works now

- **The DSP (DSP56001).** In main from 7 Dec 2026 (in the current build, **PR29**). This is our own design,
  written from scratch for FalconFPGA from the Motorola manuals, not a port of someone else's
  core. Its 24×24 multiplier uses two of the FPGA's on-chip hard DSP blocks (the GW5AST's
  built-in multipliers). Hatari is our second reference. On the board it boots, passes our DSP self-test
  (DSPT1), runs our DSP sound-DMA test (DMA2DSP) without hanging, and plays a tone from the DSP out of
  the HDMI sound. It also runs real DSP software: Steven Tattersall's 3K Fish demo; **Maggie 26's
  DSP-rendered 3D intro**, which now displays correctly; a **DSP-mixed MOD player**, which plays
  music on the board; and **Binliner's DSP plasma effect**. **Sonolumineszenz** (Avena) runs from
  start to END picture on the board without crashing, with its music, and looks and sounds very close to
  Hatari (checked on 11 December 2026: same tune, pitch and loudness, matching pictures, and no more
  striped frames that hang on the screen; run again on the PR29 build the same day, start to finish
  with clean stereo sound). Still being worked on: the 3D scenes at the start run about
  twice as long as in Hatari (they draw a fixed number of pictures, and the board draws each one more slowly), the Avena logo shows only its fade-out, and a few white-border frames (the
  100 Hz VGA letterboxing, on hold). A beetle-scene flicker and a magenta line seen on earlier builds have
  not been re-checked. What was and was not checked is on the [DSP page](Falcon030_rtl/docs/DSP.md).
- **TOS 4.04** boots to the GEM desktop. You put the TOS image on the SD card (as `TOS404.IMG`).
  It is not stored in the board's flash, and it is not in this repository; you supply your own copy.
- **TOS alert boxes** (the small message boxes with buttons, such as "Save Desktop?") show their
  text and buttons correctly.
- **EmuTOS** (the free replacement for TOS) 1.4, 512 KB version, boots to the desktop, and its
  alert boxes work too. It has been tested in every screen mode it offers (RGB and VGA, 2 colours
  to true colour, including the ST-compatible modes).
- A **USB keyboard and mouse**, the on-screen menu (press **F12**), and **floppy disk images** from
  the SD card. The menu's Reset option does not work yet.
- **USB hubs, full-speed devices and gamepads** (new, 6 Dec 2026, written by **laoo**). The **left**
  USB-A socket is a new full-speed USB host: it takes keyboards, mice, wireless dongles (including
  keyboard-and-mouse combo dongles) and gamepads, directly or through a USB hub. A bus-powered hub
  (one with no power supply of its own) has also been used successfully in short tests, and so have
  cheap wired keyboards and mice. Several keyboards and mice can be used at once. The first gamepad
  is the joystick in port 1. The **right** socket keeps the original low-speed host (one keyboard or
  mouse, no hub). USB memory sticks and other non-input devices are not supported. **The core and
  the helper must be updated together**: a new core with an old helper leaves the left socket dead.
  Which devices have been tried, and what to do if one does not work:
  [Using USB keyboards, mice and gamepads](Falcon030_rtl/docs/USB.md). Short test runs only so far,
  no long run.
- A **Falcon-only helper** (**falcon3+usbh7**), the small program that looks after the SD card, the
  menu, and USB keyboards, mice and gamepads. Floppy images that are split into many pieces on the
  card still mount reliably (a fix taken from the FPGA-Companion project). It can also attach a
  hard-disk image to the IDE port or to the SCSI-2 port (up to seven SCSI disks, IDs 0 to 6).
- **HDMI** picture at 640x480, 60 times a second, so ordinary monitors can display it. The core
  can run in Falcon **VGA 60 Hz** or **RGB 50 Hz** timing. You can switch from the on-screen menu
  (Settings > Monitor). An occasional torn frame is accepted.
- **All the standard Falcon screen modes.** Every mode TOS offers through "Set Video" works on
  HDMI, in both monitor settings: 2, 4, 16 and 256 colours and 16-bit true colour, in the usual
  widths and heights (including the 400-line interlaced modes), and the ST low / medium / high
  modes. The GEM desktop itself has been used in 320×200 true colour.
- **Reading and writing the SD card** both work.
- **IDE hard disk.** A hard-disk image on the SD card is presented as a real IDE drive (the
  Falcon's internal IDE port). EmuTOS sees it as drive C:, can list it, read a file, and write a
  file (checked on the board, 3 December 2026, with EmuTOS 1.4 UK and a FAT16 image). TOS 4.04
  sees the hardware; Łukasz has used Atari hard-disk tools successfully under TOS 4.04, and while
  we have not tried them ourselves yet, we see no reason they should not work after the hard-disk
  bugfix. You can set the drive name in `falcon.ini`, because some of those tools expect a
  particular name. A short guide: [Using a hard-disk image (IDE)](Falcon030_rtl/docs/IDE.md).
- **SCSI-2 hard disk.** A hard-disk image on the SD card is presented as a real SCSI disk (the
  Falcon's SCSI-2 port, an NCR 5380 reached through the DMA chip). Up to seven drives can be
  attached, with SCSI IDs 0 to 6 (the Falcon itself is ID 7). EmuTOS sees a SCSI disk as drive
  D: next to the IDE drive C:, can list it, read a file, and write a file that is still there
  after a cold boot (checked on the board, 3 December 2026, with EmuTOS 1.4 UK and a FAT16
  image). **Łukasz Jokiel** found a bug: on EmuTOS 1.4, copying larger files from an IDE
  disk to a SCSI disk on the desktop could fail, sometimes with "Your output device is not
  receiving data." That bug is fixed. On the board on 9 December 2026, a 1.5 MB file and a
  256 KB file both copied from IDE to SCSI with no alert, and both copies matched the
  originals. This fix is in main and in the ready-to-flash zips from 9 December on (SONO, VBLFIX, and the current PR29), not in the 8 December FDSND zip.
  Łukasz has used Atari hard-disk tools (including AHDI 6.06) successfully under TOS 4.04; we have
  not tried them ourselves yet, though we see no reason they should not work after the hard-disk
  bugfix. You can set the name the drive
  reports (the SCSI INQUIRY strings) in `falcon.ini`. A short guide:
  [Using a hard-disk image (SCSI)](Falcon030_rtl/docs/SCSI.md).
- **FreeMiNT** 1.19 boots from a floppy image. The processor's memory protection works.
- **FreeMiNT with XaAES and the TeraDesk desktop** boots from a hard-disk image on the IDE port,
  with memory protection on, and has been tested working (menus, windows and the hard disk,
  including writing to it). Checked on the board, 3 December 2026.
- **16 MB TT-RAM (optional and EXPERIMENTAL, off by default).** 16 MB of extra memory at `$01000000`
  that only the 68030 can reach. Switch it on in the F12 menu (Settings > TT-RAM) and restart; with
  it off the core behaves like a normal Falcon. FreeMiNT with XaAES and TeraDesk boots with it on and
  shows the TT-RAM as free memory, and a TT-RAM stress test (TT8TEST) passes with no errors
  (checked on the board on 5 December 2026 with the merged main build, after first passing on 4 December 2026). Some programs don't work with TT-RAM on, the same
  as on a real Falcon with a fast-RAM board. How to use it, and what to expect:
  [TT-RAM: an optional 16 MB add-on](docs/TT-RAM.md).
- **YM2149 sound over HDMI.** The sound chip the Falcon shares with the ST (beeps, key clicks and
  most game and demo music) plays through the HDMI socket. Digital audio played through the YM2149
  volume registers (PSG digi) also works, at the right pitch.
- **DMA sound and the sound crossbar.** Falcon games, demos and trackers that play samples and
  music through the Falcon's own sound system work over HDMI, mixed with the YM2149. A real MOD
  player plays at the correct speed and pitch at the Falcon's usual 25 kHz rate. Playing at 50 kHz
  with interpolation is too much work for a 16 MHz 68030 (that is expected on a real unaccelerated
  Falcon too).
- **Sound out.** A setting in the F12 menu (Settings), or `var A` in `falcon.ini`, chooses
  **HDMI sound** (the default, `var A=1`) or **Off** (`var A=0`: the picture is sent as a plain
  DVI stream, with no sound). See the note at the top if your screen has no picture. Analogue
  sound from the headphone socket is parked for now; sound is HDMI only.
- **Floppy drive sound.** The floppy drive makes a short click in the HDMI sound each time its
  head steps, like a real drive. It can be switched on or off in the on-screen menu (F12,
  Settings > **Floppy sound**: On/Off). It is off after power-on. Checked on the board, 8 December
  2026. Requested by **Łukasz Jokiel**.
- **14 MB** of the Falcon's main memory (ST-RAM). The processor's instruction and data caches are
  on, as on a real Falcon. The memory chips (the Tang SDRAM module in slot J9) run at 80 MHz.
- The **blitter**, the floppy drive, the keyboard, and the clock/settings memory (NVRAM). On the current main
  build (PR29) the blitter is a little slower than a stock Falcon's (85% in GEMBENCH 6.31's blitting test). On the
  new speed-up build tested on the board, which is not in main yet, the blitting test runs at 104%.
- **GEMBENCH** and **FrontBench** both run. Compared with a stock Falcon030, GEMBENCH 6.31 on the current main
  build (PR29) scores Display 97%, CPU 111%, average 104%, so the core is about as fast as a stock Falcon overall,
  and a bit faster on processor work. The new speed-up build tested on the board, not in main yet, scores Display
  102%, CPU 111%, average 106%, and FrontBench 2166 lastcount (see the [screenshots above](#screenshots)). Period software such as Treasure Island Dizzy (through
  GameX) has been used on the board, and Paula 2.5 (a MOD player) plays with sound at 25 kHz
  (checked on the board).
- **ACE Tracker 2** (New Beat's Falcon music tracker) runs on the board: it loads, takes mouse
  clicks, and played the song "Thats a First" by Skuggemannen all the way through with sound
  (checked on the board, 7 December 2026).

### Speed work done on the processor and the memory bus

- **We profiled the 68030 processor core against Motorola's manual.** We timed 616 variants of 106
  instructions in simulation and compared each with the cycle counts in the MC68030 manual: 52% match the manual
  or beat it, and most of the rest are a tick or two slower, with traps and exceptions the slowest. The
  write-up is the [68030 cycle profile](MC68030_CYCLE_PROFILE.md), and the full table is
  [`mc68030_profile.csv`](mc68030_profile.csv). It is now the to-do list for making the core as fast as a
  real 68030.
- **Faster ST-RAM and bus cycles.** The Falcon's main memory (ST-RAM, the Tang SDRAM module at 80 MHz) now
  answers a read early, as the Falcon's own memory controller does, so a read takes four clocks. A word read that has a
  word buffer to check now starts its memory read one clock sooner (five clocks became four), aligned long writes
  are posted early so the processor carries on while they finish, and a copy from memory to an address held in a register skips a wasted clock.
- **Faster TT-RAM (the optional 16 MB).** A long read from TT-RAM now takes five clocks instead of six, and the
  processor's cache-line fills from TT-RAM use a memory burst. TT-RAM is still experimental and off by default.

The speed work is in main, and the 11 December builds carry it. It runs on the board.

### Fixed recently

*These fixes are tested on the board in the new speed-up build. They are not in main or the ready-to-flash
download yet.*

- **A general 68030 bug found while testing the Hmmm demo (11 Dec 2026).** When an `ADDA`, `CMPA` or `SUBA`
  instruction read its value from memory and stepped the address register on afterwards (`(An)+`), and the
  instruction just before it was still finishing a write to memory, the address register could be stepped on too
  early, before the instruction had read its own value. It then read from the wrong address and stepped on again,
  so programs got the wrong data. This is what made Hmmm crash with two bombs while unpacking. The processor now
  waits for its own read before stepping the register on. Hmmm now unpacks cleanly with no bombs (checked on the
  board). This can affect any program that uses these instructions, not just Hmmm.
- **68030 and blitter speed-ups (11 Dec 2026).** Further 68030 speed and timing improvements, and a faster
  connection between the blitter and the Falcon's main memory, were tested together on the board. GEMBENCH 6.31
  blitting went from 85% to 104% of a stock Falcon's speed, and FrontBench from 2155 to 2166 lastcount (see the
  [screenshots](#screenshots)).
- **Sonolumineszenz on the speed-up build (11 Dec 2026).** The demo runs cleanly from start to finish, about
  6.7 minutes through to the diver picture, with no visible glitches and no clipped or dropped sound.
- **Timing clean-up (11–12 Dec 2026).** A reset signal that the timing check still flagged between two clocks has
  been fixed, so builds now meet their timing check cleanly on every clock. We are also removing unused debug
  connections to give future builds more spare timing, without making the Falcon any slower.

- **More spare timing (11 Dec 2026, pull request #29 by laoo).** Two paths inside the 68030 that the
  timing tools counted but that the design never actually uses were taken out of the timing check.
  The Falcon runs exactly as before, but the processor clock now has much more room: the build
  measures 16.89 MHz against a 16 MHz minimum, where the previous build had 16.01 MHz, and the
  other clocks gained room too. In main, and in the current ready-to-flash build.

- **Striped frames that hung on the screen (11 Dec 2026).** On a real Falcon, the video chip's "new
  frame" interrupt stays raised until the processor answers it. In our core it could be missed in some
  timing situations, and a demo such as Sonolumineszenz would then hold a striped, half-drawn picture
  for a second or more. The interrupt is now kept raised until it is answered, and the long striped
  holds are gone (checked on the board). This is in main and in the 11 December ready-to-flash build.
- **Small speed-ups to the processor's memory accesses (11 Dec 2026).** A few reads and writes of the
  Falcon's main memory now finish a clock sooner, as on a real Falcon. In main.
- **Crackle in the HDMI sound.** A rare clash inside the HDMI sound path could put a one-sample
  click in the music (we heard it in FrontBench's music on one build). The sound now changes only
  at a safe moment, and the clicks are gone. This is in main.
- **FreeMiNT crashing with TT-RAM on.** With TT-RAM on, FreeMiNT used to hang or crash in several
  ways (stale cache data, and the processor's memory-protection tables being read in the wrong way
  from TT-RAM). These are fixed, and FreeMiNT with TeraDesk now boots with TT-RAM on. This is in main.
- **Llamazap's flickering logo, and custom screen sizes.** The picture is now placed on the screen
  from the Falcon's video border registers, as a real Falcon does, so the standard modes stay exactly
  where they are while custom and overscan modes sit in the right place. Pictures taller or wider
  than the HDMI picture are shrunk to fit the screen instead of going wrong or black (a little
  detail is lost, and very tall ones are still cropped). The screen start
  address is now picked up at the right moment, which fixes the **flickering Llamazap logo**.
  Checked on the board in short runs (TOS 4.04 desktop, a test program that steps through nine
  modes, and Llamazap's title screen); none has had a long run. This is in main.

  ![Llamazap's title screen, captured on the board from the HDMI output](docs/img/llamazap_title_screenmodes.jpg)

  Llamazap's title screen, captured from the HDMI output on 5 December 2026. The logo no longer
  flickers. The copy of Llamazap used so far has no sound.

The long-term aim is that each instruction takes the same number of clock ticks as a real 68030.
Where an exact match is not possible, slightly faster is preferred to slower. The detailed timing
list is in the [Falcon README](Falcon030_rtl/README.md).

## What doesn't work yet, and what's next

This is a map of the work, not a timetable.

**Known gaps at a glance (12 Dec 2026):**
- The **blitter** on the current main build (PR29) is a little slower than a stock Falcon's (85% in GEMBENCH 6.31's
  blitting test). The faster blitter tested on the board (104%) is not in main yet.
- The **Hmmm** demo: the first bug (a 68030 bug that made it crash with two bombs while unpacking) is fixed on the
  board, but the fix is not in main yet. A second problem, a silent stop at the very start of the demo, around the
  point where it hands work to the DSP, is being investigated.
- A few **DSP and demo edge cases** are still being fixed: the slower 3D scenes at the start of Sonolumineszenz,
  the Avena logo showing only its fade-out, and a beetle-scene flicker and magenta line seen earlier that have not
  been re-checked.
- **100 Hz VGA letterboxing on HDMI** (white bars in some VGA-only demos), on hold until the current DSP and
  screen-mode work is done.
- A real **800×600 HDMI output** does not work yet; large modes are shown shrunk to fit 640×480.
- The **Jaguar-style joypad ports** from a USB gamepad pass simulation but have not been tried on the board.
- **TOS 4.04 with the Atari hard-disk tools** (HDX / AHDI / HDDRIVER): Łukasz has used them successfully,
  though we have not tried them ourselves yet (we see no reason they should not work after the hard-disk
  bugfix; both IDE and SCSI work with EmuTOS).
- There is **no maths co-processor (68882 FPU)**, on hold until there is a stable release.
- The on-screen menu's **Reset** option does not work yet.

More detail on each item is below.

### In progress

Some of these are not in main yet; each item says so where that is the case. Where a board test is mentioned, it has been a
short run only.

- **68030 cycle profile (done, now the to-do list).** The processor core's instructions (616 variants of 106 instructions) have been timed in simulation and
  compared with Motorola's MC68030 manual: see the [68030 cycle profile](MC68030_CYCLE_PROFILE.md)
  (with the full table as [`mc68030_profile.csv`](mc68030_profile.csv)). 52% match the manual or beat it. The remaining slower ones,
  starting with traps and exceptions, and a few odd-word memory-access corner cases, are being worked down.

- **Timing margin and cleanup.** The core was running with very little spare timing, so a small change
  could make a build miss its timing or fail to route. This was becoming a real block on development.
  Some of the slowest paths have been reworked and are already in main, and **laoo**'s pull request #29
  (merged 11 December 2026) gave the processor clock much more spare timing. More work can still be done to
  give future builds spare timing. The aim is that small changes stop
  breaking builds.

- **DSP bug-hunting and demo timing.** The DSP is in main and runs real software, including Maggie 26's 3D intro,
  DSP-mixed music, and Binliner's plasma effect. **Sonolumineszenz** (Avena) now runs from start to END picture on the board
  and looks and sounds very close to Hatari (side-by-side check, 11 December 2026). Open from that check: the 3D scenes at the
  start last about twice as long on the board as in Hatari. These scenes draw a fixed number of pictures without
  waiting for the screen, and the board draws each of those pictures more slowly (about 15 a second, against about
  31 in Hatari); most of that gap is Hatari being faster than a real Falcon, and the board looks to be about
  10 to 25 percent behind a real Falcon, so the board runs behind Hatari until later scenes catch up; the Avena logo shows
  only its fade-out; and a few white-border frames (the 100 Hz VGA letterboxing below). A beetle-scene flicker and a magenta
  line seen earlier have not been re-checked. Also open: a DSP tone that kept playing after our test program had ended (we do
  not yet know whether the test or the core is at fault). See the [DSP page](Falcon030_rtl/docs/DSP.md). ACE Tracker 2 (a Falcon
  music tracker) took mouse clicks on the board and played a song (checked 7 December); a USB keyboard has not yet been
  re-checked on this DSP build.
- **A real 800×600 HDMI output.** Some custom screen modes are bigger than a 640×480 HDMI picture.
  They are now shown shrunk to fit the 640×480 picture (checked on the board), which is in main.
  Making the HDMI picture itself switch up to 800×600 did not work on the board, so for now
  every mode stays at 640×480. A true-colour picture 800 pixels wide is also still too much work
  for the video loader, so those stay cropped. Some demos made only for a VGA monitor
  (Binliner, for example) currently appear letterboxed on HDMI, with bars above and below the
  picture. The demo itself runs; we are still working out the cause, and it is not the DSP.
- **The Falcon's Jaguar-style joypad ports.** A USB gamepad already works as the ordinary joystick
  in port 1 (see [the USB guide](Falcon030_rtl/docs/USB.md)). The Falcon's two enhanced joypad
  ports, as used by Jaguar-style pads (games such as Llamazap), are being driven from a normal USB
  gamepad: d-pad, A, B, C, Option and Pause. That part passes simulation. It has not been tried on
  the board or played yet.
- **HDX / HDDRIVER test** on TOS 4.04, for both **IDE** and **SCSI**, to confirm that original
  Atari hard-disk tools work with the new ports (drive names are settable in `falcon.ini`). Łukasz has used
  Atari hard-disk tools, including the AHDI 6.06 driver, successfully under TOS 4.04; we have not tried them
  ourselves yet.
- **TT-RAM follow-up.** Testing the three AUTO-folder tools together under TOS 4.04 on the Falcon
  core (see [TT-RAM](docs/TT-RAM.md)).
- **Recording test tone.** The Tang Console has no audio input (that would need an add-on, such
  as a Pmod). The plan is a built-in test tone on the record path — 500 Hz on one channel and
  1 kHz on the other, with an F12 menu option to swap left and right — so a record-then-playback
  check proves it works, and programs that record do not hang.
- **TRAKPLAY.** TCB's TRAKPLAY module player crashes or hangs when the processor's caches are
  on, and plays with them off (checked on the board, 2 December 2026). It is very old pre-STE
  code, so this may or may not be a core bug; it needs testing on a real Falcon.
- **More demos for a standard Falcon.** Sonolumineszenz now runs all the way through and is being compared scene by scene with Hatari.
  **Hmmm** (Avena) is being worked on now (see above). After it come other well-known demos made for a standard 16 MHz Falcon that use
  the DSP, such as **Electric Night** (Dune), **Beams** (tSCc), **Lost Blubb** (Lazer) and the
  Doom-style game **BadMooD**. Each will be compared with the Hatari emulator.

**Parked:** analogue (headphone / line) output, and 48 kHz conversion into HDMI. Sound is HDMI
only. Current displays and capture devices play the Falcon's own rates fine, so 48 kHz is only
worth revisiting if a display has problems.

The Falcon has no ACSI port (that was an ST interface).

- The on-screen menu's **Reset** option does not work yet (the rest of the F12 menu does).
- **Overscan** and **custom resolutions** (for example BlowUP / ScreenBlaster, or games and demos
  that program the video registers directly) now show, placed from the video registers and shrunk
  to fit the 640×480 HDMI picture when they are wider than it (very tall ones are still cropped to
  the middle, and the picture is slightly squeezed, with a little fine detail lost). The standard
  modes all work. A few leftover pixels can appear on the very top HDMI line, above the picture, in some modes;
  that is only cosmetic.
- **Linux.** A Linux disk image was tried: the loader starts and shows its banner, then returns to
  the TOS 4.04 desktop. The kernel does not start.
- A few **processor bugs** are still open (rare crash reports, a trace mode that can loop, and a
  serial-port stall after one kind of blitter operation). Details are in the
  [Falcon README](Falcon030_rtl/README.md). There is **no maths co-processor (FPU)**; a 68882 is on hold until there is a stable release. A real stock
  Falcon has none either.
- Making the processor **as fast as a real 68030** is still going on. The list is in the
  [Falcon README](Falcon030_rtl/README.md#planned), and the instruction-by-instruction comparison with
  the MC68030 manual is in the [68030 cycle profile](MC68030_CYCLE_PROFILE.md).

Later: more EmuTOS testing, and using NetBSD as another processor test.

## What you need, and how to get started

You need a Sipeed Tang Console with the 138K module, one Tang SDRAM module in slot **J9** (the
plug-in board, not the DDR3 soldered on the module), a microSD card, an HDMI screen, and a USB
keyboard and mouse (with a USB hub if you want more than two devices, or a gamepad as well;
see [the USB guide](Falcon030_rtl/docs/USB.md)). You also need your own TOS 4.04 image.

If you want to try the core without building it yourself, start with the
[ready-to-flash build](falcon_built/) in this repository (bitstream, helper, a known-working
config file, and instructions).

To build from source, use Gowin EDA version V1.9.12.03, and clone **main** — that is the mostly
verified, semi-stable source. Other branches in this repository are in-flight development and are
not for building.

The step-by-step guide — what to install, how to build the FPGA design, how to build the helper,
how to flash the board, and how to set up the SD card — is
**[Falcon030_rtl/BUILD.md](Falcon030_rtl/BUILD.md)**.

```
git clone https://github.com/dave-1024/falconfpga.git
cd falconfpga
```

Then follow that guide. Never use a bulk erase, and never reflash the board's BL616 USB chip.

A build takes a while: often around 15 to 40 minutes, and sometimes longer. The timing margins
are tight, so whether the timing is met can depend on how the tools place the design on the chip
for that build. The same source can meet its timing on one placement and miss it on another.
If the timing check fails, do not flash that build.

The ST/STE core in `Atarist_030_wip/` is retired for now. It, the older reference trees and the
history notes are kept in one zip in [`Historic_retired_workbench/`](Historic_retired_workbench/README.md). Its old front page is the
[archive](docs/README_ST_core_archive.md).

## Glossary

- **FPGA**: a chip you can rewire by loading a file (a **bitstream**) into it. Here it becomes an Atari.
- **Atari ST / STE / TT / Falcon**: Atari home computers. The ST and STE used a 68000 processor.
  The TT and the Falcon (1992) used a 68030.
- **TOS**: the Atari operating system, with the GEM desktop. **EmuTOS** is a free replacement.
- **Cache**: a small fast memory inside the processor that keeps recently used code and data.
- **Blitter**: a chip that copies and draws blocks of graphics so the processor does not have to.
- **VIDEL**: the Falcon's video chip.
- **DSP**: the Falcon's digital signal processor, used for sound and heavy maths.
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
- **Motorola**: the DSP56000 / DSP56001 manuals the DSP was written from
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

The step-by-step build and flash guide is [Falcon030_rtl/BUILD.md](Falcon030_rtl/BUILD.md).
Technical status is in the [Falcon README](Falcon030_rtl/README.md). How each 68030 instruction's speed compares with the real chip is in the
[68030 cycle profile](MC68030_CYCLE_PROFILE.md). How the project got here,
including older screenshots, is in [docs/FALCON_HISTORY.md](docs/FALCON_HISTORY.md). The previous
ST/STE front page is kept as a record: [ST core front page (archive)](docs/README_ST_core_archive.md).

| Path | What it is |
|---|---|
| [`Falcon030_rtl/`](Falcon030_rtl/) | The Falcon core. See its [README](Falcon030_rtl/README.md) and [BUILD.md](Falcon030_rtl/BUILD.md). |
| [`falcon_built/`](falcon_built/) | A [ready-to-flash build](falcon_built/) of the core, helper and a known-working config, with flashing and SD card instructions. |
| [`Historic_retired_workbench/`](Historic_retired_workbench/) | **Retired, kept for the record** (one zip and a short [README](Historic_retired_workbench/README.md)): the ST/STE 68030 core (`Atarist_030_wip/`), the older reference trees (`reference/`) and the history notes (`docs/history/`). Old ST front page: [archive](docs/README_ST_core_archive.md). |
| [`MC68030_CYCLE_PROFILE.md`](MC68030_CYCLE_PROFILE.md) | The 68030 cycle profile: processor-core instructions timed and compared with the MC68030 manual (data in [`mc68030_profile.csv`](mc68030_profile.csv)). |
| [`docs/`](docs/) | Project-wide docs ([index](docs/README.md)), images, [history](docs/FALCON_HISTORY.md), and the [ST front-page archive](docs/README_ST_core_archive.md). |
| [`CONTEXT.md`](CONTEXT.md) | The project's current state, for people and tools picking the work up. Older engineering notes are in the archive above. |
| [`tools/`](tools/) | Small board scripts. |
| `LICENSE`, `NOTICE.md`, `LICENSE-ORIGINAL.md` | Licences. |

### This is not a product

**Read this before you buy a Tang Console, an SDRAM module, or anything else because of this repository.**

This is a **personal workbench**, published so other people can follow along if they want to. It is not a product. It is not a promise of a product. It is not a promise that a Falcon, an ST desktop, or any particular game will ever work on your board.

- Do **not** buy hardware expecting a finished core you can plug in and use.
- David will **not** provide technical support to get “X” working on your machine.
- Issues, mail, and “it doesn’t boot” tickets are not a support channel.
- Dates, checklists, and “where it is headed” are a map of *this* bench. They are not a delivery schedule.

If you clone this anyway, you are on your own — same as any other public FPGA notebook.
