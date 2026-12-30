# Release test list

This is the list of checks a FalconFPGA build must pass before it is called a release. It covers
the timing checks made after the build, the rules for flashing the board, and the tests run on
the live Tang Console 138K board.

Tick each box as it passes, and write down the result (for example the GEMBench scores or the
clock speeds). A release only goes on **main**, and into the ready-made zip in
[`falcon_built/`](../falcon_built/), once every item passes, or once any failure is written down
in the [known-issues list](KNOWN_ISSUES.md).

## 1. Before flashing: build checks

Timing is how fast the signals inside the FPGA can travel. If a signal is too slow, the design
can misbehave on the board even though the build finished. The design is nearly full, so a build
can fail these checks even when the change looks harmless. **A build that fails any check below
must not be flashed.**

- [ ] **Fully routed.** The build report shows **0 unrouted nets** (every connection inside the
  chip was made).
- [ ] **Timing met on every clock.** The timing report's "Total Negative Slack" summary shows
  **0.000** for both setup and hold on **all** clocks.
- [ ] **Timing pairs check.** `python3 tools/timing/timing_pairs.py <build>/falcon_tr_content.html`
  finishes with **return code 0** (no FAIL lines). Run it on `falcon_tr_content.html`, the page
  with the timing tables, **not** on `falcon.tr.html`, which is only the frameset around it.
  This check looks at signals that pass from one clock to another. The slack summary can show
  0.000 even when one of those pairs fails, so this check is needed as well.
- [ ] **Clock speeds.** From the timing report's Fmax table:
  - [ ] `clk_cpu030` (the 68030 processor clock) is **16 MHz or more**.
  - [ ] `clk32_core` (the main 32 MHz system clock) is **32 MHz or more**.
  - [ ] `clk_sd80` (the SD card clock) is **80 MHz or more**.
  - [ ] `clk_hdmi640_pix` (the HDMI pixel clock) **meets 25.2 MHz**.
- [ ] **Fits in flash.** The core image `falcon.bin` ends **below `0x600000`**, so it does not
  overwrite the helper firmware, which lives at `0x600000`.

### Flashing rules

- **Never bulk-erase the SPI flash.** A bulk erase wipes the helper and board data.
- **Keep the helper at `0x600000`.**
- **Never reflash or touch the BL616**, the board's built-in USB chip.

See the [Helper & Serial Link Guide](HELPER_GUIDE.md) and the
[build and flash guide](../Falcon030_rtl/BUILD.md) for the flashing steps.

## 2. On the board

Run these on the live board with the build that passed section 1.

### Operating systems

- [ ] **TOS 4.04 cold boot with the Falcon language disk.** Cold boot TOS 4.04 with the Falcon
  language disk in drive A:. **Pass:** the GEM desktop appears, and **Mouse Accelerator 3** in
  the disk's AUTO folder installs with **no bombs** (bombs are the row of small bomb icons TOS
  shows when a program crashes).
- [ ] **EmuTOS boot.** **Pass:** EmuTOS boots to its desktop without errors or hangs.
- [ ] **NetBSD 11.1/atari, all the way to user space.** Boot NetBSD 11.1/atari through EmuTOS,
  with the optional TT-RAM switched **off** (see [TT-RAM](TT-RAM.md)). **Pass:** NetBSD reaches
  its `login:` prompt, you can **log in**, and **user-space commands** run (for example
  `uname -a`). Then **shut it down cleanly**. A kernel that boots is not enough: user space is
  where NetBSD can fail. NetBSD is slow at 16 MHz, so allow plenty of time.
- [ ] **FalconLinux.** Boot FalconLinux through EmuTOS. **Pass:** it reaches the
  `falcon login:` prompt.

### Speed

- [ ] **GEMBench 6.31.** Run GEMBench 6.31 in **ST Medium** (640×200, 4 colours), compared
  against the `FALCON30.GB6` reference (a stock Falcon030). Write down **Display**, **CPU**,
  **Average** and **VDI Graphics**. **Pass:** no score drops noticeably from the latest
  reference. Latest reference (29 December 2026): **Display 103%, CPU 110%, Average 106%,
  VDI Graphics 97%** (10.965 s).

### Demos and games

- [ ] **Hmmm** (DSP demo). **Pass:** the demo runs, with its 3D scenes.
- [ ] **Sonolumineszenz** (DSP demo). **Pass:** the demo runs, with its 3D scenes.
- [ ] **Bad Mood** (the Falcon Doom engine). **Pass:** in E1M1 the **status bar** at the bottom
  draws cleanly (ammo, health, arms, face and armour), and the **music and sound effects** play.
- [ ] **100 Hz VGA modes (`VGA100T`).** Run `VGA100T.PRG` in VGA mode and step through all three
  modes (320×100 line-doubled, 320×240, 320×120 line-doubled). **Pass:** each mode reports
  99–100 Hz and fills the HDMI picture with no letterboxing or tearing, and **Esc** exits cleanly.
- [ ] **Binliner VGA (`FREAKY` and `LANDSCAPE`).** Run both in VGA mode. **Pass:** both fill
  the screen at full speed with no 200-row letterboxing.
- [ ] **VGA 60 Hz and RGB 50 Hz desktops unchanged.** **Pass:** TOS 4.04 boots cleanly to the GEM
  desktop in both VGA 60 Hz and RGB 50 Hz modes.

### Disks and storage

- [ ] **IDE hard disk.** **Pass:** an IDE hard-disk image can be **read and written**.
- [ ] **SCSI drive.** **Pass:** a SCSI drive **mounts** and appears on the desktop.
- [ ] **Copying between them.** **Pass:** files copy between the IDE and SCSI drives on the
  desktop, and the copies open correctly.
- [ ] **Heavy copy.** Copy **thousands of files in one go** from a SCSI drive to an IDE drive.
  **Pass:** the copy finishes with no errors or hangs, and the copied files open correctly.
  (Already passed once during testing, December 2026.)
- [ ] **On-screen drive activity lights (F/I/S).** **Pass:** the bottom-left **F** (floppy),
  **I** (IDE) and **S** (SCSI) tiles light **green on read** and **red on write**, and turning
  **F12 → Settings → Drive LEDs** to **Off** hides them.

### USB, menu and settings

- [ ] **Left USB socket (full-speed host with hub support).** Plug in a **USB hub** with a
  **keyboard, a mouse and a gamepad**. **Pass:** all three work.
- [ ] **Right USB socket (low-speed host).** Plug in a **low-speed keyboard or mouse**.
  **Pass:** it works.
- [ ] **F12 menu.** **Pass:** pressing **F12** opens the on-screen menu, and its **Reset**
  option does a **cold reset** back to a clean desktop.
- [ ] **Persistent NVRAM (saved settings).** Change a Falcon setting that is stored in NVRAM
  (for example with the desktop's save option). **Pass:** the change is still there after a
  **cold reset**, **and** after a **full power-off** of the board (switch it off, wait, switch
  it on again). The power-off check is new to this list. NVRAM settings survive a full
  power-off, confirmed by David on 30 December 2026.

## 3. Recording the result

Keep a short record with each release: the commit, the build's clock speeds and check results,
and the result of each board test. If anything fails, either fix it before release, or write it
down in the [known-issues list](KNOWN_ISSUES.md) so users know about it.
