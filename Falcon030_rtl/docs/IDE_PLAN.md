# Falcon IDE (IDE1) - plan and design notes

> **Status (8 Dec 2026):** this is the 3 Dec 2026 plan and result record. IDE works with EmuTOS and a FAT image (checked on the board) and is in every build since, including the current **FDSND** build. TOS 4.04 with HDX / HDDRIVER has not been tried yet. The build and helper named below (`falcon_IDE1.fs`, helper `falcon2`) are long superseded; the current helper is falcon3+usbh7. For using IDE, see [IDE.md](IDE.md).

## In plain English

The real Falcon030 has one IDE port for an internal 2.5" hard disk. This core now has that port too.
Instead of a real disk it uses a **hard-disk image file on the SD card**, the same way floppies are
`.st` files. You can attach up to two images (master and slave). Pick one in the F12 menu
(`IDE 0:` / `IDE 1:`) or put it in `falcon.ini`:

```
ide0=/sd/hd0.img
ide0_model=QUANTUM FIREBALL
```

`ide0_model` sets the drive name a disk tool sees when it asks the drive "who are you?" (the ATA
IDENTIFY command). Old Atari tools such as HDX/AHDI check that name, so you can make the image look
like a drive they accept.

The port behaves like the real hardware at the register level, so TOS 4.04 hard-disk drivers (AHDI,
HDDRIVER, CBHD) and EmuTOS should all work. The first test uses EmuTOS, which reads PC-style FAT
partitions on its own, with an image made on Linux. HDX/AHDI comes after that.

## Where it comes from (credit)

- **Blueprint:** the project's own Hybrid030 device model,
  `reference/Hybrid030/hybrid_musashi/falcon_ide.c` (now in the archive zip in `Historic_retired_workbench/`) (Hybrid030 M11q-M14, the Musashi-on-AE350 Falcon;
  Musashi by Karl Stenerud). It booted TOS 4.04, EmuTOS, AHDI/HDX and HDDRIVER from IDE images.
  The RTL follows its register map, bus rules, command set, geometry, signature and `HD0NAME` idea.
- **Cross-checks:** Hatari `src/ide.c` (Falcon decode, derived from Aranym) and EmuTOS `bios/ide.c`
  (`struct IDE` at `$FFF00000`). The FPGA-Companion / MiSTeryNano `sd_card.v` hard-disk slots 2/3.

## Register map (`$FFF00000`, 24-bit `$F00000`, 64-byte window, one interface)

| Offset | Read | Write | Width |
|---|---|---|---|
| +$00 (+$02) | data | data | word only (a long = two word cycles) |
| +$05 | error | features | byte, odd lane (D7..D0) |
| +$09 | sector count | sector count | byte |
| +$0D | sector number / LBA 7..0 | same | byte |
| +$11 | cylinder low / LBA 15..8 | same | byte |
| +$15 | cylinder high / LBA 23..16 | same | byte |
| +$19 | device/head (bit 4 = DEV, bit 6 = LBA) | same | byte |
| +$1D | status (clears INTRQ) | command | byte |
| +$39 | alternate status (does not clear INTRQ) | device control (nIEN bit 1, SRST bit 2) | byte |

- Other offsets in the window read `$FF`/`$FFFF`, writes ignored. Outside `$F00000-$F0003F`
  `falcon_bus` still bus-errors (EmuTOS probes for a second interface and must get a BERR).
- Absent selected device: registers read `$00` (never `$FF`, which looks like BSY forever).
- **Interrupt:** INTRQ, gated by nIEN, wired-OR with the floppy interrupt onto **MFP GPIP5**
  (active low at the MFP), like the real Falcon. Set on read-block ready, write-block taken,
  completion and abort; cleared by reading status (+$1D), writing a command, or reset.
- **Reset:** power-on and SRST give the ATA signature (sector count 1, sector 1, cylinder 0,
  error 1) and status `$50`. SRST shows BSY (`$80`) while set.

### Commands

| Code | Command | Notes |
|---|---|---|
| EC | IDENTIFY DEVICE | model/serial/firmware from the helper, CHS + LBA28 capacity, never byte-swapped |
| 20/21, C4 | READ SECTOR(S) / MULTIPLE | CHS or LBA28, 1-256 sectors, one IRQ per block |
| 30/31, C5 | WRITE SECTOR(S) / MULTIPLE | write-back to the image after each 512-byte block |
| 40/41 | READ VERIFY | bounds check only |
| 91 | INITIALIZE DEVICE PARAMETERS | sets the current CHS translation (AHDI uses it) |
| C6 | SET MULTIPLE | block size 1 only |
| 90 | EXECUTE DEVICE DIAGNOSTIC | signature, error 1 |
| 08 | DEVICE RESET | signature, no INTRQ (as Hybrid030) |
| E5/98, E7, EF, 50 | power mode, flush, set features, format track | accepted |
| others | | ABRT (status `$51`, error `$04`) |

Default geometry: 16 heads x 63 sectors, cylinders = size / (16*63) clamped to 16383 (as Hybrid030
and Hatari). Out-of-range LBA/CHS gives IDNF.

### Byte order

The core and helper work on **raw 512-byte sectors only** (David, 22:43): LBA n of the drive is
bytes n*512..n*512+511 of the image file, CHS is translated with the current geometry, and nothing
looks at partitions or filesystems. `ideN_swap=0|1|auto`. `0` (default) hands the image bytes to the 68030 in file order (Hatari images, Linux
`mkfs.fat` images). `1` is for a raw dump of a disk written by a real Falcon (PC byte order).
`auto` is opt-in only: it guesses from the two signature bytes of sector 0 (`55 AA` in file order
= 0, `AA 55` = 1); without it nothing reads the image contents. IDENTIFY is never swapped.

## Hardware files

| File | Change |
|---|---|
| `hdl/peri/falcon_ide.v` | new: register file, FSM, 512-byte buffer (two write-first byte BSRAMs), IDENTIFY generator, SD slot handshake |
| `hdl/peri/falcon_io.v` | IDE stub removed; the IDE window goes to `falcon_ide` on the `io_ext` port |
| `hdl/top/falcon_top.sv` | instance, GPIP5 wired-OR, **SD arbitration**: TOS loader and FDC first, IDE gets the card only when both are idle and keeps it until its transfer acks |
| `hdl/misc/sysctrl.v` | command 11: IDE identity strings and swap flag |
| `osd/falcon.xml` | `IDE 0:` / `IDE 1:` file selectors (sd_card slots 2/3; `.img .hd .hdf .raw`) |
| `sim/tb_ide.v` | testbench: signature, IDENTIFY, read, write, swap, abort, CHS, out-of-range, SRST - PASS |

## Helper (FPGA-Companion, FW `falcon2`, flag `-DFALCON_IDE`)

- `src/ae350/falcon_ide.c/.h`: `falcon.ini` keys, byte-order detection, sends strings with sysctrl
  command 11 **before** the image is reported mounted (so IDENTIFY is right from the first command).
- `sdc.c`: drives 2/3 call `falcon_ide_attach()`. `inifile.c`: reads/writes the keys below.
- `console.c`: `mount ide0|ide1 <file>`, `eject ide0|ide1`, `ide` (status), `mount tos <file>`
  (load another 512K TOS/EmuTOS, not saved), `zfill <file> <bytes>|<n>M` (pad an uploaded image head with
  zeros on the card; a serial upload of a whole image would take hours).

### Protocol: sysctrl command 11

`CMD 11, byte0 = {6'b0, swap, unit}`, then up to 68 bytes: 40 model, 20 serial, 8 firmware
(ASCII, space-padded, ATA word order is done in the core).

### `falcon.ini` keys

```
ide0=/sd/hd0.img          ; image for the master (ide1= for the slave)
ide0_model=FALCON IDE HD0 ; IDENTIFY model, max 40 chars (default: image file name, as Hybrid030 HD0NAME)
ide0_serial=FFPGA0001     ; max 20
ide0_fw=IDE1              ; max 8
ide0_swap=0               ; 0 (default) | 1 | auto
```

## Test plan

1. **Simulation:** `iverilog -g2012 sim/tb_ide.v hdl/peri/falcon_ide.v` - PASS.
2. **Build:** Gowin, timing pairs, clk_cpu030 Fmax >= 16 MHz.
3. **EmuTOS + FAT:** `tools/mk_ide_fat_image.sh hd.img 32` (MBR + one FAT16 partition, mtools,
   no Atari tools). Boot EmuTOS 512K (`mount tos /sd/etos512uk.img`), `mount ide0 /sd/hd.img`,
   reset: drive C: appears, open README.TXT, copy a file to C: and back, check the image on Linux
   with `mdir`/`fsck.fat`.
4. **TOS 4.04 + AHDI/HDX:** boot HDX from floppy, check that it lists the drive with the ini model
   name, partition and format the image, install the AHDI driver, reboot to C:. Then HDDRIVER.
5. **Two units, swap images, hot eject** (eject while idle only).

## Risks and open questions

- **SD sharing:** IDE is lowest priority. A floppy stream and IDE at once just alternate; a long IDE
  write delays floppy sectors a few ms. Watch for FDC timeouts.
- **Byte order:** default 0 (raw). A dump of a real Falcon disk needs `ide0_swap=1`.
- **No DMA:** the real Falcon IDE is PIO only, so nothing to do; speed is limited by SD latency per
  512-byte block.
- **HDX drive names:** which model strings HDX accepts is not known yet; the ini key exists so
  David can try names from a real Falcon drive list.
- **Hot eject during a transfer** aborts the command with an error; Atari drivers may not recover.
- **LBA48 / >128 GB** not supported (TOS cannot use it anyway).

## Results (3 Dec 2026, overnight)

- Build `falcon_IDE1.fs` (commit 8e1708e hardware; c475201 incl. helper): 0 errors, timing pairs
  pass, clk_cpu030 Fmax 16.302 MHz (>= 16), clk32_core 33.466, clk_sd80 108.919. md5
  `fd5bf70dc94ec76ca021549bd7b9d0f9`. Flashed at 0 (ends 0x0488200, verified). Helper `falcon2`
  md5 `bceae4867df15e411aebd7f6aed6aabe` at 0x600000.
- Test image `/sd/hd0_120m.img`: 125,411,328 bytes = CHS 243/16/63 (244,944 sectors), MBR + one
  FAT16 partition (type 06) at LBA 63, label FALCONIDE, README.TXT. Made with
  `START=63 tools/mk_ide_fat_image.sh hd0_120m.img 120`; uploaded as the first 294,400 bytes with
  `up3.py`, then `zfill hd0_120m.img 125411328` on the card; card CRC32 `bf5087d0` = local.
  (zfill of 120 MB finished in under ~40 min and the crc of it took ~24 min: the helper moves one sector at a time.)
- EmuTOS 1.4 UK (`etos512uk.img`): DISK C appears; C:\ lists README.TXT; README shows the right
  text; GB608B31.PRG (107,586 bytes) copied A: -> C: from the desktop; read back from the SD
  image byte-exact (CRC32 `aeb1463d`); the PRG starts from C:; files still there after the core
  was re-flashed. Screenshots: NOTES board/IDE1/.
- TOS 4.04: boots as before with the IDE present (no driver yet, so no C:).

## Testing TOS 4.04 + HDX (next)

1. Put HDX/AHDI (e.g. AHDI 6.061 floppy image) on the card as a new `.st` and mount it in A:.
2. Make a blank image (any size up to 2047 MB; e.g. `truncate -s 125411328 blank.img`, a multiple
   of 516,096 bytes keeps whole cylinders) and attach it as ide0. Optionally
   `ide0_model=` in falcon.ini with a name HDX accepts (the default is the file name).
3. Boot TOS 4.04, run HDX.PRG: it should list the IDE unit with the model name. Partition +
   format, run HINSTALL to install the driver, reboot: C: should appear.
4. Report the IDENTIFY name HDX wants if it refuses the drive.
