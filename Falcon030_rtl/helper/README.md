# AE350 helper firmware

> **falcon1** (30 Nov 2026) is the Falcon-only helper: build it with `companion/build_companion.sh` and flash
> `helper_companion.bin` at **0x600000** (op 56, never 0x500000, no bulk erase). The previous board image was
> `osd3` (15 Oct 2026). Step-by-step build and flash, including `FALCON_TC` / `FALCON_SDK`: [BUILD.md](../BUILD.md).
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
- **Falcon-only console.** `mount a` / `eject a` only (the Falcon core has one floppy and no ACSI; `b`, `h0`, `h1`
  are gone). `sd` lists A: and the TOS image. `save` writes `falcon.ini`, never the ST's `atarist.ini`.
- **Menu file.** An SD override of the menu is read from `/sd/falcon.xml` (was the generic `/sd/config.xml`, which
  could pick up an ST/MiSTeryNano menu). Normally the menu comes from the core (`osd/falcon.xml`).
- **Menu.** One "Disk A:" and one "TOS ROM" entry (the old Storage submenu repeated both), Settings (Monitor,
  Save settings), Reset.
- Kept: USB keyboard/mouse to IKBD, TOS 4.04 load from the SD card, floppy A:, NVRAM, the status link, and the
  remote console (`key`, `type`, `mouse`, `click`, `mount`, `w`/`c` reset, `osd`).
## What is here
- `fpga-companion/`: **FPGA-Companion** by Till Harbaum / MiSTle-Dev (the MiSTeryNano helper MCU firmware), with an
  AE350 port in `src/ae350/` (`main.c`, `mcu_hw.c`, `console.c`, `usb.c`, the RTOS shim). Menu, config, FatFs, the
  SD/floppy protocol (`sdc.c`) and u8g2 are the upstream code. Keep the upstream credits in those files.
  The board photos and a few files that the vendored upstream READMEs link to (`DEBUGGING.md` `debug.png`, `SPI.md`
  `src/spi.c`, the `src/bl616`, `src/esp32` and `src/rp2040` board pictures) were not copied here; see them upstream at
  <https://github.com/MiSTle-Dev/FPGA-Companion>.
- `companion/`: the build for the image that runs on the board, `helper_companion.bin`.
  - `build_companion.sh`: Linux (Andes AST v5.1.1 + Gowin AE350 BSP; setup in [../docs/BUILD.md](../../Atarist_030_wip/docs/BUILD.md) section 8).
  - `build_companion.bat`: Windows (AndeSight RDS v5.1.1 toolchain, same flags, same output).
- `mailbox/`, `ready/`, `st_test/`, `tools/`: the bring-up firmware (the 0xA5 ready stub, the $FFFB00 mailbox test,
  `MBXTERM.PRG`). History only, superseded by the companion image.

## Build and flash
```
bash companion/build_companion.sh          # -> companion/output/helper_companion.bin (+ size, SHA-256)
programmer_cli -d GW5AST-138C --location <loc> --run 56 --mcuFile helper_companion.bin --spiaddr 0x600000
```
- **0x600000** (leading zero; not 0x6000000). Op 56 only, no bulk erase. **Never 0x500000**: that is TOS.
- Back up the `.bin` that is on the board first and roll back to it if the console doesn't come up.
- The helper starts after the core loads (op 1 reload or power cycle). Boot sequence and the flash handoff:
  [../docs/ST_HELPER.md](../../Atarist_030_wip/docs/ST_HELPER.md).

## Console
BL616 USB serial (Linux `/dev/ttyUSB1`), 115200 8N1. `help` lists the commands: boot/reset (`c`, `w`), images
(`ls`, `mount a <img>`, `eject`, `save`), files (`crc`, `scrc`, `get`, upload with `put`/`h`/`pend`), input
(`key`, `type`, `mouse`, `click`), SD status (`sd`, `sdlog on`) and, with a `SD_WRITE_DEBUG` core, `sdwlog`,
`sdstate`, `sdrw` ([../docs/SD_WRITE_DEBUG.md](../../Atarist_030_wip/docs/SD_WRITE_DEBUG.md)).

The console has no mkdir, rename, move or delete commands. To reorganise the SD card, take it out with the board
off and do it on a PC.

Note: contiguous images are read/written by the core directly (sd_card.v direct mapping), so `sdlog` shows only
helper-handled requests; use the core-side `sdwlog` for those.
