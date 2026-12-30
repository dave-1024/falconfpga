# FalconFPGA Helper & Serial Link Guide (`falcon4+usbh7`)

The **helper** is a small support processor (an AE350 soft CPU) that runs alongside the Falcon030 core inside the Tang Console 138K. It looks after the SD card, floppy and hard-disk images, USB keyboards, mice and gamepads, the **F12** on-screen menu, persistent Falcon **NVRAM**, and a **USB-serial console** you can open from your PC.

> **Important:** The current release (30 December 2026) uses the **`falcon4+usbh7` helper firmware**, first shipped on 23 December 2026 and unchanged since. The core and the helper go together, so flash both the bitstream (`falcon.fs`) and the helper (`helper_companion_falcon4_usbh7.bin`) if your board does not already have `falcon4+usbh7`. Persistent NVRAM, the fixed F12 Reset, and the SD file-management and high-speed transfer commands need this helper.

---

## 1. Flashing the new helper firmware

The helper lives in SPI flash at address **`0x600000`** (separate from the Falcon FPGA bitstream at address `0`).

1. Find your programmer cable location from the Gowin Programmer `bin` folder:
   ```
   ./programmer_cli --scan-cables
   ```
2. Flash the helper to **`0x600000`** (operation **56**), and flash the Falcon bitstream (operation **53**):
   ```
   ./programmer_cli -d GW5AST-138C --location LOC --run 56 --mcuFile helper_companion_falcon4_usbh7.bin --spiaddr 0x600000
   ./programmer_cli -d GW5AST-138C --location LOC --run 53 --fsFile falcon.fs
   ```
3. **Power-cycle the board** afterwards. The helper starts automatically after the FPGA core loads and prints its banner on the USB-serial console:
   ```
   FPGA-Companion for the AE350 (falcon4+usbh7, ...)
   ```

### Safety rules when flashing
- Always use **`0x600000`** (five zeros, not `0x6000000`, and never `0x500000`).
- **Never run a bulk erase** (never ops 10, 14, 47, 52, or 64) — a bulk erase wipes the helper and board data.
- **Never reflash the BL616** (the board's built-in USB chip).
- The Falcon core image must finish below `0x600000` (the 30 December 2026 release ends at about `0x503700`).
- Keep a copy of your previous `falcon.fs` and helper `.bin` so you can roll back if needed.

If you want to build the helper from source (`Falcon030_rtl/helper/`), see [Falcon030_rtl/helper/README.md](../Falcon030_rtl/helper/README.md).

---

## 2. Connecting to the USB-serial console

Plug the Tang Console's USB-C port into your PC and open the second USB-serial port (typically `/dev/ttyUSB1` on Linux, or the higher-numbered COM port on Windows) at:

- **Speed:** `115200` baud
- **Format:** `8N1` (8 data bits, no parity, 1 stop bit), no flow control

Press **Enter** to see the `>` prompt, or type `help` (or `?`) to print the full command list. Every command ends with Enter.

---

## 3. Complete command reference (`falcon4+usbh7`)

### System status & reset
| Command | What it does |
| --- | --- |
| `help` or `?` | Print the command summary. |
| `s` | Show core status over the companion link. |
| `i` | Show the core IRQ line and pending interrupt sources. |
| `w` | **Warm reset** the Falcon (keeps TOS in memory). |
| `c` | **Cold reset** the Falcon (reloads TOS from the SD card and clears warm-boot memory; NVRAM is preserved). |
| `cfg` | Dump the core's parsed XML menu configuration. |
| `xml [n]` | Link test: read the core's gzipped XML menu config `n` times (default `1`). |
| `spd [n]` | Show or set the SPI bit-bang delay per half clock period (default `2`). |

### SD card & file management
*New in `falcon4+usbh7`: `rm`/`del`, `mv`, `df`, and general-purpose `bput`.*

| Command | What it does |
| --- | --- |
| `sd [init]` | Show SD card and drive status. Add `init` to re-initialise the card. |
| `ls [dir]` | List files in an SD directory (default `/sd`). |
| `df` | Show SD card filesystem type, total space, free space, used space, and cluster info. |
| `rm <file>` / `del <file>` | Delete `/sd/<file>`. Refuses to delete directories or protected config files (`falcon.ini`, `atarist.ini`). |
| `mv <src> <dst>` | Rename or move `/sd/<src>` to `/sd/<dst>`. Fails safely if `<dst>` already exists, if `<src>` is a directory, or if either name is `falcon.ini` or `atarist.ini`. |
| `crc <file>` | Print the byte size and CRC32 of `/sd/<file>`. |
| `scrc <file>` | Print the CRC32 of every 512-byte sector in `/sd/<file>` (read-only). |
| `get <file> [off] [len]` | Hex dump of `/sd/<file>` starting at byte offset `off` for `len` bytes (default 512 bytes, read-only). |
| `zfill <file> <bytes>\|<n>M` | Pad `/sd/<file>` with zero bytes up to the given size (handy after uploading only the start of a hard-disk image). |
| `save` | Save the current F12 menu settings and Disk A: choice to `/sd/falcon.ini`. |

### Uploading files over USB-serial (`bput` and `put`)
| Command | What it does |
| --- | --- |
| `bput <file> <baud> [r]` | **High-speed binary upload** to `/sd/<file>` (supports up to **3,125,000 baud / 3.125 Mbaud**). Uses CRC32-verified frames with automatic zero-run and deflate support, temporarily switches the UART to `<baud>`, and automatically returns to `115200` baud when done (or on timeout). Overwrites `<file>` if it exists. Pass `r` as a third argument to stay at 115200 baud (echo/relay mode). |
| `put <file>` / `h <hex>` / `pend` | Simple text/hex-line upload at `115200` baud, used by `tools/up2.py <local_file> <sd_name>`. |

**Built-in safety rules for `bput`, `rm`/`del`, and `mv`:**
- **`falcon.ini` and `atarist.ini` are protected** — the helper refuses to overwrite, rename, or delete them.
- Directories, read-only files, path separators (`/`, `\\`), `.` / `..`, and invalid FAT characters are rejected before anything is touched.

### Persistent Falcon NVRAM (`nvram`)
*New in `falcon4+usbh7`.*

| Command | What it does |
| --- | --- |
| `nvram load [file]` | Load 64 bytes of Falcon NVRAM from `/sd/<file>` (default `/sd/nvram.bin`) into the core. |
| `nvram save [file]` | Save the core's current 64 bytes of Falcon NVRAM to `/sd/<file>` (default `/sd/nvram.bin`). |
| `nvram dump` | Print all 64 bytes of NVRAM in hex along with the stored and computed Falcon checksums (`OK` or `INVALID`). |

### Mounting & ejecting disks and TOS ROMs
| Command | What it does |
| --- | --- |
| `mount a <file>` / `eject a` | Insert or remove a floppy image (`.st`) in drive `A:`. |
| `mount ide0\|ide1 <file>` | Attach a hard-disk image to IDE master (`ide0` or `h0`) or slave (`ide1` or `h1`). |
| `eject ide0\|ide1` / `ide` | Detach an IDE image, or show current IDE images, `falcon.ini` strings and byte order. |
| `mount scsi0..scsi6 <file>` | Attach a hard-disk image to SCSI ID `0`–`6`. |
| `eject scsi0..scsi6` / `scsi` | Detach a SCSI image, or show current SCSI units, IDs and INQUIRY strings. |
| `mount tos <file>` | Load another 512 KB TOS or EmuTOS image from the SD card (temporary until reset; set `drive4=` in `falcon.ini` or pick it in F12 and save to make it permanent). |

### USB host, remote input & OSD control
| Command | What it does |
| --- | --- |
| `usb` | Show USB keyboard/mouse status on the board's USB-A sockets. |
| `uh ...` | Full-speed USB host engine commands on the first USB-A socket (run `uh help` for the subcommands). |
| `osd <ev> ...` | Drive the F12 on-screen menu from the serial console. Events: `toggle` (F12), `up`, `down`, `left`, `right`, `select` (Enter), `back` (Esc), `pgup`, `pgdn`. |
| `key <k> ...` | Send key presses to the Falcon (`a-z`, `0-9`, `ret`, `esc`, `space`, `tab`, `bs`, `del`, `up`, `down`, `left`, `right`, `f1`–`f10`, `help`, `undo`, plus `alt+x`, `ctrl+x`, `shift+x`). |
| `type <text>` | Type a string of text on the Falcon (UK keyboard layout). |
| `mouse <dx> <dy>` | Move the Falcon mouse by `dx, dy`. |
| `click [2]` | Left-click the mouse (`click 2` for double-click). |
| `mdown` / `mup` | Press and hold, or release, the left mouse button. |

### SD debugging
| Command | What it does |
| --- | --- |
| `sdlog on\|off` | Log every helper-handled SD card request (`SDLOG #n R/W drv img-lba -> card-lba`). Note: contiguous disk images are handled directly by the FPGA core, so `sdlog` only shows helper-handled accesses. |
| `sdwlog [n]` / `sdrw` / `sdstate` | Core-side SD write log and state (only available on special `SD_WRITE_DEBUG` diagnostic builds). |

---

## 4. How persistent Falcon NVRAM works

A real Atari Falcon stores 64 bytes of settings (language, keyboard layout, default video mode, boot preferences, SCSI ID, and so on) in battery-backed NVRAM.

Since the 23 December 2026 core and helper `falcon4+usbh7`, FalconFPGA keeps those 64 bytes on your SD card in **`/sd/nvram.bin`**:

1. **Automatic load at boot:** As soon as the SD card mounts at power-on, the helper reads `/sd/nvram.bin` (if present and its Falcon checksum is valid) and loads it into the core's NVRAM before TOS reads it.
2. **Automatic save on change:** Whenever TOS or a Falcon program updates NVRAM (for example, when you save your desktop or video preferences), the core marks NVRAM as changed. After a short pause (debouncing rapid writes), the helper automatically writes the updated 64 bytes back to `/sd/nvram.bin`.
3. **Survives cold resets and a full power-off:** Both the F12 **Reset** button and the serial `c` command preserve NVRAM, and powering the board off and on again reloads `/sd/nvram.bin`.
4. **Manual inspection:** Use `nvram dump` on the serial console to inspect the bytes and checksum, or `nvram save` / `nvram load` to back up or restore a custom file (for example `nvram save my_nvram.bin`).

---

## 5. Using the F12 On-Screen Menu (OSD)

Press **F12** on a USB keyboard plugged into the board (or run `osd toggle` on the serial console) to open the menu:

- **Disk A:** — pick a `.st` floppy image from the SD card.
- **TOS ROM** — pick a 512 KB TOS 4.04 or EmuTOS image (default `TOS404.IMG`).
- **IDE 0: / IDE 1:** — attach IDE hard-disk images (`.img`, `.hd`, `.hdf`, `.raw`).
- **SCSI -> SCSI 0: .. SCSI 6:** — attach up to seven SCSI-2 hard-disk images.
- **Settings:**
  - **Monitor:** `VGA 60Hz` or `RGB 50Hz`
  - **Sound out:** `Off` or `HDMI`
  - **Floppy sound:** `Off` or `On` (subtle head-step click mixed into HDMI audio)
  - **Drive LEDs:** `On` (default) or `Off`: shows or hides the on-screen **F** (floppy), **I** (IDE) and **S** (SCSI) activity lights in the bottom-left corner of the HDMI picture (green on read, red on write)
  - **TT-RAM (exp):** `Off` (default, 14 MB ST-RAM) or `16MB EXPERIMENTAL` (switch off for NetBSD 11.1/atari)
  - **Save settings** — writes your choices to `/sd/falcon.ini` so they load automatically next time.
- **Reset** — performs a **true cold reset** (fixed in the 23 December 2026 release): clears warm-boot memory, reloads TOS cleanly from the SD card, closes the menu, and keeps your NVRAM intact.
