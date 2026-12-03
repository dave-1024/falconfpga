# AE350 helper firmware

> **falcon3** (3 Dec 2026) is the current Falcon-only helper: build it with `companion/build_companion.sh` and flash
> `helper_companion.bin` at **0x600000** (op 56, never 0x500000, no bulk erase). It keeps **falcon2**'s IDE image
> mount, `mount tos` and `zfill`, **falcon1c**'s fragmented-image fix and **falcon1b**'s `mdown`/`mup`, and adds
> SCSI image mount (`mount scsi0`..`scsi6`, F12 **SCSI 0:** .. **SCSI 6:**). It was preceded by **falcon2**
> (3 Dec 2026), **falcon1c** (2 Dec 2026), **falcon1b** (2 Dec 2026, 08:39:00), **falcon1** (30 Nov 2026) and
> `osd3` (15 Oct 2026). Step-by-step build and flash, including `FALCON_TC` /
> `FALCON_SDK`: [BUILD.md](../BUILD.md). IDE use: [docs/IDE.md](../docs/IDE.md). SCSI use:
> [docs/SCSI.md](../docs/SCSI.md).
>
> Older build and boot notes live with the retired ST tree:
> [`Atarist_030_wip/docs/BUILD.md`](../../Atarist_030_wip/docs/BUILD.md),
> [`ST_HELPER.md`](../../Atarist_030_wip/docs/ST_HELPER.md),
> [`SD_WRITE_DEBUG.md`](../../Atarist_030_wip/docs/SD_WRITE_DEBUG.md).

The Tang Console 138K SOM has an Andes AE350 RISC-V SoC. In the `ST_HELPER` builds it does the job the BL616 does
on MiSTeryNano: SD card, floppy images, USB keyboard/mouse, the OSD and a serial console. The BL616 stays the USB
JTAG/serial bridge and is never reflashed.

## falcon1 changes (BLI-15)
- **F12 menu shows on HDMI.** The core side was missing: the Falcon top now has `hdl/misc/falcon_osd_hdmi.v`
  (the companion's 128x64 menu, 4x scaled, centred). The helper code for the menu is unchanged upstream code.
- **Falcon-only console.** `mount a` / `eject a` for the one floppy (the Falcon has no ACSI, which was an ST
  interface). `sd` lists A: and the TOS image. `save` writes `falcon.ini`, never the ST's `atarist.ini`.
  (IDE mount arrived later, in falcon2.)
- **Menu file.** An SD override of the menu is read from `/sd/falcon.xml` (was the generic `/sd/config.xml`, which
  could pick up an ST/MiSTeryNano menu). Normally the menu comes from the core (`osd/falcon.xml`).
- **Menu.** One "Disk A:" and one "TOS ROM" entry (the old Storage submenu repeated both), Settings (Monitor,
  Save settings), Reset.
- Kept: USB keyboard/mouse to IKBD, TOS 4.04 load from the SD card, floppy A:, NVRAM, the status link, and the
  remote console (`key`, `type`, `mouse`, `click`, `mount`, `w`/`c` reset, `osd`).

## falcon1b changes (2 Dec 2026)
- **`mdown` / `mup`.** Console commands that press and hold, or release, the left mouse button.
  Mouse moves while the button is down keep it held, so a GEM popup can be opened with `mdown`,
  the pointer moved over a control, and the choice taken with `mup`. Nothing else in the helper
  changes. The board prints `FPGA-Companion for the AE350 (falcon1b, <date>)` on its console
  (the flashed image is `falcon1b, Dec  2 2026 08:39:00`).

## falcon1c changes (2 Dec 2026)
- **Fragmented floppy images.** A fix taken from the FPGA-Companion project (with help from laoo) so floppy
  images that are split into many pieces on the SD card still mount reliably.
- Keeps **falcon1b**'s `mdown` / `mup` console commands.
- The board prints `FPGA-Companion for the AE350 (falcon1c, <date>)` on its console
  (the flashed image is `falcon1c, Dec  2 2026 11:38:23`).

## falcon2 changes (3 Dec 2026)
- **IDE hard-disk images.** `mount ide0|ide1 <file>` (aliases `h0`/`h1`) attaches a raw image to the
  Falcon IDE master or slave; `eject ide0|ide1` detaches it; `ide` shows the strings sent to the
  core. The F12 menu has **IDE 0:** and **IDE 1:** file selectors. `falcon.ini` keys: `ide0=`,
  `ide0_model=`, `ide0_serial=`, `ide0_fw=`, `ide0_swap=` (and the same for `ide1`).
- **`mount tos <file>`** loads another 512 KB TOS or EmuTOS image until the next reset. It is not
  saved; `drive4=` in `falcon.ini` is unchanged.
- **`zfill <file> <bytes>|<n>M`** pads an existing file on the card with zeros (used after a
  head-only serial upload of a large hard-disk image). It never shrinks a file or overwrites data.
  Copying the image onto the card from a PC is much faster; see [docs/IDE.md](../docs/IDE.md).
- The board prints `FPGA-Companion for the AE350 (falcon2, <date>)` on its console
  (the flashed image is `falcon2, Dec  2 2026 23:15:10`).

## falcon3 changes (3 Dec 2026)
- **SCSI hard-disk images.** `mount scsi0`..`scsi6 <file>` attaches a raw image as that SCSI ID
  (IDs 0 to 6; the Falcon itself is ID 7); `eject scsi0`..`scsi6` detaches it; `scsi` shows the
  units, IDs and INQUIRY strings sent to the core. The F12 menu has a **SCSI** submenu with
  **SCSI 0:** to **SCSI 6:** file selectors. `falcon.ini` keys: `scsiN=`, `scsiN_vendor=`,
  `scsiN_product=`, `scsiN_rev=`, `scsiN_wp=` (and optional `scsiN_unit=`).
- Keeps **falcon2**'s IDE mount, `mount tos` and `zfill`.
- The board prints `FPGA-Companion for the AE350 (falcon3, <date>)` on its console
  (the flashed image is `falcon3, Dec  3 2026 07:14:22`).

## What is here
- `fpga-companion/`: **FPGA-Companion** by Till Harbaum / MiSTle-Dev (the MiSTeryNano helper MCU firmware), with an
  AE350 port in `src/ae350/` (`main.c`, `mcu_hw.c`, `console.c`, `usb.c`, the RTOS shim). Menu, config, FatFs, the
  SD/floppy protocol (`sdc.c`) and u8g2 are the upstream code. Keep the upstream credits in those files.
  The board photos and a few files that the vendored upstream READMEs link to (`DEBUGGING.md` `debug.png`, `SPI.md`
  `src/spi.c`, the `src/bl616`, `src/esp32` and `src/rp2040` board pictures) were not copied here; see them upstream at
  <https://github.com/MiSTle-Dev/FPGA-Companion>.
- `companion/`: the build for the image that runs on the board, `helper_companion.bin`.
  - `build_companion.sh`: Linux (Andes AST v5.1.1 + Gowin AE350 BSP; setup in [../BUILD.md](../BUILD.md)).
  - `build_companion.bat`: Windows (AndeSight RDS v5.1.1 toolchain, same flags, same output).
- `tools/sd_upload.ps1`: upload a file to the SD card over the console (`put`/`h`/`pend`).
  The old bring-up firmware (0xA5 ready stub, $FFFB00 mailbox test, `MBXTERM.PRG`) was removed on 30 Nov 2026.

## Build and flash

**1. Get the tools (once).** The Andes AST v5.1.1 toolchain (`nds32le-elf-newlib-v5`; on Linux unpack it with
`tar xf`) and Gowin's RiscV_AE350_SOC_V1.3 BSP. Defaults: Linux `~/andes/5_1_1/nds32le-elf-newlib-v5/bin` and
`~/ae350sdk`; Windows `C:\Dev\AndeSight_RDS_v511\...` and `C:\Dev\RiscV_AE350_SOC_V1.3`. Point elsewhere with
`FALCON_TC` / `FALCON_SDK` (Windows: also `FALCON_CYGBIN`, or an `env.bat` next to the `.bat`). Details:
[../BUILD.md](../BUILD.md).

**2. Build.** From the repository root:

- Linux: `bash Falcon030_rtl/helper/companion/build_companion.sh`
- Windows: `Falcon030_rtl\helper\companion\build_companion.bat`

Both make `Falcon030_rtl/helper/companion/output/helper_companion.bin` and print its SHA-256 and size. If you see
**"WARNING: no .bootloader section. Do not flash."**, do not flash that file. Every build has a different
checksum (it contains the build date and time); the board prints `FPGA-Companion for the AE350 (falcon3, <date>)`
on its console when it starts.

**3. Flash** (from the Gowin Programmer folder; find `LOC` with `./programmer_cli --scan-cables` first):

```
./programmer_cli -d GW5AST-138C --location LOC --run 56 --mcuFile helper_companion.bin --spiaddr 0x600000
./programmer_cli -d GW5AST-138C --location LOC --run 53 --fsFile falcon.fs
```

- Helper: op **56** at **0x600000** (leading zero; not 0x6000000). **Never 0x500000.**
- Core: op **53** at address 0. Its end address must stay below 0x500000. The F12 menu needs a core from
  30 Nov 2026 or later.
- **No bulk erase** (never ops 10, 14, 47, 52, 64). **Never flash the BL616** (the board's USB chip).
- Keep a copy of the old `.bin` / `.fs` so you can go back if the console doesn't come up.
- Power-cycle the board afterwards. The helper starts after the core loads.

## Console
BL616 USB serial (Linux `/dev/ttyUSB1`), 115200 8N1. `help` lists the commands: boot/reset (`c`, `w`), images
(`ls`, `mount a <img>`, `eject`, `save`), files (`crc`, `scrc`, `get`, upload with `put`/`h`/`pend`), input
(`key`, `type`, `mouse`, `click`, `mdown`, `mup`), SD status (`sd`, `sdlog on`) and, with a
`DEBUG_LOG` core (SD1 and the older `SD_WRITE_DEBUG` builds), `sdwlog`,
`sdstate`, `sdrw` ([../docs/SD_WRITE_DEBUG.md](../../Atarist_030_wip/docs/SD_WRITE_DEBUG.md)).

The console has no mkdir, rename, move or delete commands. To reorganise the SD card, take it out with the board
off and do it on a PC.

Note: contiguous images are read/written by the core directly (sd_card.v direct mapping), so `sdlog` shows only
helper-handled requests; use the core-side `sdwlog` for those.
