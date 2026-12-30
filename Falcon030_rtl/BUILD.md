# How to build and flash the Falcon core

This guide is for anyone who wants to build the Falcon core themselves. It tries to use plain words.
You only need to type the commands shown in the grey boxes.

> **Build with Gowin EDA V1.9.12.03 only.** In November 2026, a V1.9.12.04 build of the same source
> met its timing checks but gave a black screen with no HDMI picture, while a V1.9.12.03 build
> booted to the desktop. Settings, constraints and pins were identical. The same problem was also
> reported for the stock MiSTeryNano and NanoMig cores. Thanks to **Łukasz Jokiel** for finding
> this. Treat any other Gowin version as not supported. Use the V1.9.12.03 programmer too.

> **What you get (30 December 2026):** building from `main` makes the 30 December 2026 release.
> It adds two video (VIDEL) fixes, so *Bad Mood*'s status bar draws correctly and Atari's
> *Mouse Accelerator 3* no longer crashes at start-up, and the on-screen drive activity lights
> (**F** floppy, **I** IDE, **S** SCSI; F12 → Settings → **Drive LEDs** turns them off). It
> includes the 68030 instruction timing speed-ups of 28 and 29 December 2026 (Phases 1–5) and
> everything from the earlier releases: the VIDEL `HDE=$008D` fix for **FalconLinux 6.12 LTS**,
> persistent Falcon NVRAM (`/sd/nvram.bin`) and the fixed F12 OSD System Reset (23 December
> 2026), the 68030 memory-manager (MMU), exception and timing fixes that let **NetBSD
> 11.1/atari** boot and the ROM and vector-table write bus-error fix (21 December 2026), and
> **Linux/m68k** booting (18 December 2026). Pair it with the **`falcon4+usbh7`** helper (see
> [docs/HELPER_GUIDE.md](../docs/HELPER_GUIDE.md)).
>
> The build also has a built-in **MC68882 FPU** (TOS finds it by itself at boot and sets the
> `_FPU` cookie, so software that checks for an FPU finds it; `FALCON_FPU=0` in the environment
> builds without it), with the faster CPU-to-FPU hand-over and faster word divides of the FPU2
> build, the calibrated main clock settings, the fixes that let the **Hmmm** demo run through
> (one rare restart back to the desktop is an older issue and is being investigated), a DSP loop
> fix that lets the **Electric Night** demo run through to its credits, the **DSP56001** (the
> Falcon's DSP, see [docs/DSP.md](docs/DSP.md)), the optional **floppy drive sound** (a short
> click in the HDMI sound on each head step, switched on in the F12 menu, Settings > **Floppy
> sound**), the Sonolumineszenz and hard-disk fixes, the fix that keeps the video interrupt
> raised until the processor answers it (it removed long striped frames in demos), the bus speed
> work, **laoo**'s timing fix (pull request #29, merged 11 Dec 2026), which does not change how
> the Falcon runs but gives the clocks much more spare timing, the 68030 and blitter speed-ups,
> the 68030 `(An)+` fix found with the Hmmm demo and a timing clean-up (12 Dec 2026). It also has
> everything from the earlier USB host build: the full-speed USB host with hub support on the
> **left** USB socket (the **right** socket keeps the original low-speed host), optional
> experimental 16 MB TT-RAM, YM2149 and Falcon DMA sound over HDMI, the sound crossbar, the HDMI
> picture buffer in the board's DDR3, all standard screen modes, the screen-mode and
> sound-crackle fixes, and IDE and SCSI-2. The margins can still be tight, so a source change can
> miss timing: build, check the timing report, and flash only a build that passes.
> Keep the bitstream end below `0x600000` (where the helper firmware sits); the 30 December 2026
> core ends at about `0x503700` (`falcon.bin` 5,256,906 bytes), nearly 1 MB below that limit. The
> matching helper is **falcon4+usbh7**; flash both. A ready-to-flash copy is in
> [`falcon_built/`](../falcon_built/).

This is a personal workbench, not a finished product. David does not give support for it. See
"This is not a product" in the main [README](../README.md) before you buy anything.

Project overview: the top [README](../README.md). Technical status:
[README.md](README.md) in this folder.

---

## 1. What you need

### Hardware

1. A **Sipeed Tang Console** with the **138K** module (chip `GW5AST-LV138PG484AC1/I0`,
   **device version C**).
2. **One** Tang SDRAM module, plugged into slot **J9**. Do not flash the board with J9 empty.
3. A **USB cable** from your PC to the board (used for flashing and for the helper's text console).
4. A **microSD card** formatted FAT.
5. An **HDMI** screen, and a USB keyboard and mouse. Optional: a USB 2.0 hub and a gamepad
   (see [docs/USB.md](docs/USB.md) for what works in which USB socket).

### Software

1. **Gowin EDA V1.9.12.03** (build 86714), Windows or Linux. Use exactly this version.
2. **Gowin Programmer** (`programmer_cli`), which comes with Gowin EDA.
3. **git**, to download the code.
4. Your own **TOS 4.04** image (512 KB). Atari TOS is not in this repository.
5. To build the **helper** firmware (**falcon4+usbh7**, the Falcon-only helper; needed if your
   board still has an older helper, and required together with this core for the left USB socket):
   - The **Andes AST v5.1.1** toolchain (`nds32le-elf-newlib-v5`), from GitHub
     `andestech/Andes-Development-Kit`, release `ast-v5_1_1-release-linux`.
     A normal RISC-V compiler will **not** do instead.
     Unpack the release archive with `tar xf` on the command line. Do **not** unpack it with
     Midnight Commander: mc 4.8.30's xz unpack silently corrupts `riscv32-elf-gcc.gnu`, and the
     build then stops with `Bad fd number`. Found by Łukasz Jokiel.
   - Gowin's **RiscV_AE350_SOC_V1.3** package (the "BSP", the helper's basic support files).

Where to download Gowin EDA V1.9.12.03 and RiscV_AE350_SOC_V1.3 is not written in this repository.

### Where to put the Andes toolchain and the AE350 SDK

The helper build scripts do not use the Andes IDE. They call the compiler from an unpacked
directory, and they find it with environment variables.

**On Linux**, the defaults are:

| Variable | Default | What should be there |
|---|---|---|
| `FALCON_TC` | `$HOME/andes/5_1_1/nds32le-elf-newlib-v5/bin` | `riscv32-elf-gcc` in that folder |
| `FALCON_SDK` | `$HOME/ae350sdk` | `library/bsp` inside that folder, including the linker script `library/bsp/sag/ae350-ddr.ld` |

Unpack the Andes AST v5.1.1 release so that `~/andes/5_1_1/` exists, and unpack the Gowin
RiscV_AE350_SOC_V1.3 zip so that `~/ae350sdk/library/bsp` exists. If you put them somewhere
else, set `FALCON_TC` and `FALCON_SDK` before you run the script.

**On Windows**, the defaults are:

| Variable | Default |
|---|---|
| `FALCON_TC` | `C:\Dev\AndeSight_RDS_v511\toolchains\nds32le-elf-newlib-v5\bin` |
| `FALCON_SDK` | `C:\Dev\RiscV_AE350_SOC_V1.3` |
| `FALCON_CYGBIN` | `C:\Dev\AndeSight_RDS_v511\cygwin\bin` |

You can also put an `env.bat` next to `build_companion.bat` to set those variables.

---

## 2. Get the code

```
git clone https://github.com/dave-1024/falconfpga.git
cd falconfpga
```

That clones **main**, which is the mostly verified, semi-stable source. Other branches are
in-flight development and are not for building.

All the commands below start from this `falconfpga` folder unless it says otherwise.

---

## 3. Build the FPGA bitstream

This is the file that turns the board into a Falcon. From the repository root:

```
gw_sh Falcon030_rtl/build_falcon.tcl
```

On Linux, if you installed Gowin under `/opt/gowin`:

```
QT_QPA_PLATFORM=offscreen /opt/gowin/IDE/bin/gw_sh Falcon030_rtl/build_falcon.tcl
```

Use Gowin V1.9.12.03 only. The build takes around 15 to 40 minutes. This builds the core **with the
DSP** (the default), using `place_option 1` and the placement area in `hdl/dsp/dsp_region.cst`, which
gives the DSP its own part of the chip. Without that area the design did not route. Do not change
those two things unless you know why. (`FALCON_DSP=0` in the environment builds the older core
without the DSP, which uses `place_option 3`; `FALCON_FPU=0` builds without the FPU, which also frees a good deal of room on the chip.) The output file is
`impl/pnr/falcon.fs` (in the folder you ran the command from). The script also checks that
the design meets its timing, including that the 68030 clock can run at 16 MHz. If that check
fails, do not flash the result. Which placement setting meets the timing changes from one
source change to the next. On main the DSP and FPU build used **1** (the 21 December 2026 build: 16.21 MHz; LX1: 16.03 MHz on Gowin
V1.9.12.03, and timing met on every clock, including hold). The design is nearly full, so any source change can fail to route or miss timing even if it looks unrelated; see
[how we fitted it all in](../docs/CHANGELOG.md#squeezing-it-all-in-the-routing-and-timing-problems-we-overcame). Before flashing, check that the build is fully routed, meets timing, passes the cross-clock timing-pairs check, and ends below `0x600000`. The DSP-free build (`FALCON_DSP=0`)
uses **3** (16.65 MHz). A design that routes with one setting may fail with another, and the DSP build with a smaller
DSP area did not route at all. What was tried for the USB host is in
[docs/USB_HOST.md](docs/USB_HOST.md), "Timing"; the DSP build is in [docs/DSP.md](docs/DSP.md).

### Debug switches that are off by default

Three diagnostic parts are **not** built any more (since 9 Dec 2026). They have no effect on how the Falcon runs;
leaving them out only frees routing and clock/reset load. To build one back in, set the environment variable to `1` before
`gw_sh` (the script writes the matching `` `define `` into `hdl/tang/console138k/build_sel.vh`):

| Variable | Define | What comes back |
|---|---|---|
| `FALCON_SD_WRITE_DEBUG=1` | `SD_WRITE_DEBUG` | `sd_card` write ring and counters (`DEBUG_LOG`): the helper console's `sdwlog`, `sdstate` and `sdrw` show real data. Without it, SDC commands 9 to 11 answer zero bytes, so those three commands print zeros and nothing hangs. The write-failure flag and the retry logic are always built. |
| `FALCON_PLL_WDOG_MSG=1` | `PLL_WDOG_MSG` | `pll_wdog.v` sends its `P<retries><lock bits>` status line on U15 while the main PLL is unlocked. The PLL restart logic itself is always built. |
| `FALCON_LOADER_FLAGS=1` | `LOADER_FLAGS` | The 12 coloured loader status dots on the boot tray (and the same flags in the helper's port-status bytes). The tray, the sector bits and the progress bar are always built. |
| `FALCON_DEBUG_EXTRAS=1` | all three | |

The board LED that shows the 68030 HALTED state now goes through two small flops on `clk_cpu030` (about 120 ns late) instead of
straight out of the CPU.

---

## 4. Build the helper (optional)

The helper is a small program that lives on the board. It looks after the SD card, floppy
images, hard-disk images, USB keyboards, mice and gamepads, and the F12 on-screen menu. The
current helper is **falcon4+usbh7** (23 Dec 2026, Falcon-only — see [docs/HELPER_GUIDE.md](../docs/HELPER_GUIDE.md)). It keeps the earlier falcon3
features (console commands to hold and release the left mouse button, the fix from the
FPGA-Companion project so floppy images that are split into many pieces on the card still
mount reliably, IDE and SCSI image mount, `mount tos`, and `zfill`), the USB host
for hubs, full-speed devices and gamepads (added in falcon3+usbh), and persistent NVRAM
(`/sd/nvram.bin`), `rm`/`del`, `mv`, `df`, safe `bput` and `nvram load|save|dump`. It identifies itself on its console as
`falcon4+usbh7`. **The core and the helper must be updated together.** A new core with an
older helper leaves the left USB socket dead; a new helper with an older core says
`USB host: this core has no host engine` and behaves like the old helper. The F12 menu
needs a core from 30 Nov 2026 or later. The USB code (TinyUSB) is in the repository, under
`helper/tinyusb/`; there is nothing extra to download. What to plug in where:
[docs/USB.md](docs/USB.md).

**On Linux:**

```
bash Falcon030_rtl/helper/companion/build_companion.sh
```

**On Windows:**

```
Falcon030_rtl\helper\companion\build_companion.bat
```

The result is `Falcon030_rtl/helper/companion/output/helper_companion.bin`. The DSP build needs
the new **falcon4+usbh7** helper, flashed at `0x600000` (op 56, no bulk erase; flash it alongside the core). The script prints
the size and a checksum. If it warns that the `.bootloader` section is missing, do not flash
the file.

These scripts are the same style as the retired ST core's helper build: they use the unpacked
Andes SDK and Gowin BSP, not the IDE. See section 1 for `FALCON_TC` and `FALCON_SDK`.

---

## 5. Flash the board

### Where things go in flash

| Address | What goes there |
|---|---|
| `0x000000` | the FPGA bitstream (`.fs`) |
| `0x600000` | the helper firmware (already on the board) |

TOS 4.04 does **not** go in flash. It goes on the SD card (next section). The old ST core used
a TOS slot at `0x500000`; the Falcon core does not use it, so the bitstream may grow into that
area, up to the helper at `0x600000`.

### Safety rules

- **Never use "bulk erase".** It wipes everything on the flash chip.
- **Never reflash the BL616** (the board's own USB chip). This guide never needs it.
- Type the helper address carefully: `0x600000`, not `0x6000000`.
- If you flash a new helper, keep a copy of the `.bin` that is already on the board, so you
  can put it back.

### Order matters

Flash from a **fresh power-cycle**. Once the core has run, it can leave the flash chip in a
mode the programmer cannot talk to, and you may see "can't find SPI flash". If that happens,
power-cycle and try again. Never bulk-erase to "fix" it.

On Linux, run these from `/opt/gowin/Programmer/bin` as root (`sudo`), and type `./programmer_cli`.
On Windows use `programmer_cli.exe` from the Gowin Programmer folder.

1. **Power-cycle the board** (switch off and on).
2. **Find the board.** Do this every time, because the number changes:

   ```
   ./programmer_cli --scan-cables
   ```

   Note the "location" number it shows. Below, replace `LOC` with your number.

3. **Flash the helper** only if you built a new one and you mean to replace the one on the
   board. Skip this step if you are only updating the Falcon core.

   ```
   ./programmer_cli -d GW5AST-138C --location LOC --run 56 --mcuFile helper_companion.bin --spiaddr 0x600000
   ```

4. **Flash the bitstream** (takes a few minutes):

   ```
   ./programmer_cli -d GW5AST-138C --location LOC --run 53 --fsFile impl/pnr/falcon.fs
   ```

   It should end with "Program Flash finished". The end address it prints should stay below
   `0x600000`. For the 30 December 2026 build it is about `0x503700`, nearly 1 MB below the limit: if it is
   at or above `0x600000`, do not use the result.

5. **Power-cycle the board** again so it starts cleanly from flash. Later, to reload the FPGA
   without a power-cycle:

   ```
   ./programmer_cli -d GW5AST-138C --location LOC --run 1
   ```

6. **Linux only:** the programmer can disconnect the helper's console port. Bring it back with:

   ```
   sudo modprobe ftdi_sio
   ```

---

## 6. Set up the SD card

Format the card as **FAT**. Put these files in the **root** of the card (not in a subfolder):

1. **`TOS404.IMG`** — your 512 KB TOS 4.04 image, with exactly that file name.
2. **`falcon.ini`** — a small text file that tells the helper to mount TOS. It must contain
   this line:

   ```
   drive4=/sd/TOS404.IMG
   ```

   The on-screen menu's default name alone is not enough: TOS is only mounted when this
   `drive4=` line is present.

   All the lines `falcon.ini` understands (one per line; everything after a `;` is a comment).
   The ready-to-flash zip uses this file (sound on over HDMI by default):

   ```
   ; Sound defaults ON over HDMI (var A=1). If your monitor or an HDMI-to-DVI adapter/cable
   ; shows no picture, set Sound out to Off in F12 or put var A=0 below.
   drive4=/sd/TOS404.IMG   ; TOS image (required, or TOS is not mounted)
   drive0=/sd/games.st     ; floppy A: image mounted at power-on (optional)
   var V=1                 ; monitor: 0 = VGA 60 Hz, 1 = RGB 50 Hz
   var A=1                 ; Sound out: 1 = HDMI sound (default). DVI-only monitors: use Off / var A=0.
   option hotkey=69        ; OSD menu key, DECIMAL USB HID key code (69 = F12)
   option led=0            ; board LED: 0 = blink, 1 = on, 2 = off
   ```

   - `option hotkey=` must be a **decimal** number. A hex value such as `0x45` is read as 0
     and the menu can then no longer be opened.
   - A missing `drive4=` line means TOS is not mounted. A missing `var V` is VGA 60 Hz. A
     missing `var A` follows the helper's own default; put `var A=1` to match the ready-to-flash
     zip, or `var A=0` if your monitor or an HDMI-to-DVI adapter/cable shows no picture.

   Only write `falcon.ini` when you mean to. Do not use the on-screen "Save settings" item
   unless you intend to overwrite this file.

3. Optional **floppy images** (`.st` files). You can mount them from the on-screen menu
   (Disk A:) or from the helper console.

Do not put an `atarist.ini` here; that file belongs to the retired ST core. Do not delete or
overwrite other images already on the card.

---

## 7. First boot

1. Put the SD card in the board, connect HDMI, keyboard and mouse, and power on. A hub, a
   wireless dongle or a gamepad must go in the **left** USB-A socket; the **right** one takes
   one low-speed keyboard or mouse ([docs/USB.md](docs/USB.md)).
2. You should get a picture at 640x480, and after TOS has been copied from the card, the GEM
   desktop. The first boot can take a little while.
3. The on-screen menu can mount a floppy image and switch VGA 60 Hz / RGB 50 Hz (the change
   takes effect at the next reset).
4. The helper also has a text console on the USB serial port (Linux `/dev/ttyUSB1`, 115200
   8N1). Type `help` for the list of commands.

If the picture is missing after a flash, try a power-cycle, or reload with `--run 1`. If you
just flashed, a second reload sometimes brings HDMI up. Sound is on over HDMI by default; if
your monitor or an HDMI-to-DVI adapter or cable shows no picture, set **Sound out** to **Off**
in the F12 menu, or put `var A=0` in `falcon.ini`.

---

## If something goes wrong

- **Black screen, no HDMI sync, after a build with a Gowin version other than V1.9.12.03:**
  rebuild with V1.9.12.03.
- **"Can't find SPI flash":** power-cycle and try again. Never bulk-erase.
- **TOS never starts:** check that `TOS404.IMG` is in the root of the SD card and that
  `falcon.ini` contains `drive4=/sd/TOS404.IMG`.
- **A keyboard, mouse or gamepad does nothing:** try the **left** USB-A socket first (hubs, dongles and full-speed devices only work there), then see
  [docs/USB.md](docs/USB.md), "If a device does not work" (the helper console command `uh`
  shows what the USB host sees).
- **Helper console has gone after a flash (Linux):** `sudo modprobe ftdi_sio`. The port
  number may change (for example ttyUSB0 instead of ttyUSB1).

More technical notes: [README.md](README.md), [docs/DESIGN.md](docs/DESIGN.md), and
[docs/FALCON_LESSONS.md](docs/FALCON_LESSONS.md).
