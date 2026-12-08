# Falcon SCSI (SCSI1) - plan and design notes

> **Status (8 Dec 2026):** this is the 3 Dec 2026 plan and result record. SCSI-2 works with EmuTOS and a FAT image (checked on the board) and is in every build since, including the current **FDSND** build. TOS 4.04 with HDX / HDDRIVER has not been tried yet. The build and helper named below (`falcon_SCSI1b.fs`, helper `falcon3`) are superseded; the current helper is falcon3+usbh7. For using SCSI, see [SCSI.md](SCSI.md).

## In plain English

The real Falcon030 has a SCSI-2 port on the back for external hard disks (and CD-ROMs, scanners and
so on). It does **not** have the older ACSI port of the ST, so this core has no ACSI either.

This core now has the SCSI port. As with the floppy and the IDE disk, each "SCSI disk" is a
**hard-disk image file on the SD card**. Up to **seven** disks can be attached, one per SCSI ID 0-6
(ID 7 is the Falcon itself), just like a full SCSI chain. Pick them in the F12 menu
(`SCSI` -> `SCSI 0:` ... `SCSI 6:`) or put them in `falcon.ini`:

```
scsi0=/sd/scsi0.img
scsi0_vendor=QUANTUM
scsi0_product=LPS240S
```

`scsi0_vendor` / `scsi0_product` / `scsi0_rev` set the name a disk tool sees when it asks the drive
"who are you?" (the SCSI INQUIRY command). Old Atari tools such as HDX/AHDI and HDDRIVER list drives
by that name.

The port behaves like the real hardware at the register level (an NCR 5380 chip reached through the
Falcon's DMA chip), so TOS 4.04 hard-disk drivers and EmuTOS should work. The first test uses
EmuTOS, which reads PC-style FAT partitions on its own, with an image made on Linux.

## Where it comes from (credit)

- **References:** EmuTOS `bios/scsi.c` and `bios/dma.h` (how TOS-compatible code drives the Falcon
  5380: the `$FF8606` bit 3 register window, arbitration, selection, DMA set-up) and Hatari
  `src/ncr5380.c`, `src/fdc.c` and `src/ioMemTabFalcon.c` (5380 register behaviour, phase/IRQ rules,
  the Falcon IO map). The helper side follows the core's IDE code (`falcon_ide.c`, itself modelled on
  the Hybrid030 IDE device). The SCSI-2 command set follows the SCSI-2 standard (X3T9.2/375R).
- Nothing here is copied from those projects; they were used to check behaviour.

## How the real Falcon wires it

| Item | Falcon |
|---|---|
| Chip | NCR 5380 (SCSI-2, 8-bit, asynchronous) |
| Registers | no address of their own: write `$FF8606` with bit 3 set and bits 2:0 = 5380 register, then read/write `$FF8604` (EmuTOS uses `$88`-`$8F`) |
| Data | the floppy DMA chip: `$FF8606` bit 7 = 0 routes the SCSI DRQ (instead of the floppy's) to the DMA FIFO, bit 8 = direction; the 5380 does REQ/ACK for every DMA byte |
| Interrupt | 5380 IRQ wired-OR with the FDC and IDE interrupts onto **MFP GPIP5** |
| `$FF8700` (TT SCSI DMA) | bus error (EmuTOS uses that to choose the Falcon path) |
| `$FF8780`-`$FF878F` (TT 5380) | **bus error** (see decision below) |

## Decision: `$FF8780` bus-errors (3 Dec 2026)

The core used to carry a do-nothing 5380 stub at `$FF8780`-`$FF878F`, inherited from the Hybrid030
IO whitelist (`falcon_m28.c`). That is where a **TT** has its 5380. A real Falcon (and Hatari's Falcon
IO table) gives a **bus error** there. Drivers such as HDDRIVER may probe for TT SCSI; on the stub
they would find a fake, dead controller. David wants real-hardware behaviour, not compatibility
patches, so the range was taken out of the `falcon_bus.v` whitelist and the stub removed from
`falcon_io.v`. Probes now bus-error exactly as on a Falcon.

## The core side

| File | Change |
|---|---|
| `hdl/peri/falcon_scsi.v` | new: NCR 5380 register model + seven SCSI-2 disk targets, 512-byte sector buffer, INQUIRY strings RAM |
| `hdl/atarist/dma.v` | 5380 register access via `$FF8606` bit 3 + `$FF8604`; SCSI DRQ/DACK on the DMA FIFO when bit 7 = 0; the old MiSTeryNano ACSI target is disconnected (the Falcon has no ACSI) |
| `hdl/peri/falcon_fdc.v`, `hdl/top/falcon_soc.v` | wiring; GPIP5 = FDC or IDE or SCSI interrupt |
| `hdl/top/falcon_top.sv` | SD slots: SCSI units 0-6 = slots 5, 6, 7, 1, 8, 9, 10. SCSI shares the IDE's low-priority SD turn (floppy and TOS loader first, IDE before SCSI) |
| `hdl/misc/sd_card.v` | 16 image slots (was 8); SDC status byte 7 reports requests of slots 8-15 |
| `hdl/misc/sysctrl.v` | command 12: one unit's SCSI ID, write protect and INQUIRY strings |
| `hdl/bus/falcon_bus.v`, `hdl/peri/falcon_io.v` | `$FF8780` stub removed (bus error) |
| `osd/falcon.xml` | `SCSI` submenu with `SCSI 0:`-`SCSI 6:`; comments trimmed so the gzipped menu fits the 1024-byte ROM |
| `sim/tb_scsi.v`, `sim/fdc1772_stub.v` | testbench driving the DMA chip + 5380 the way EmuTOS does (PIO and DMA, IDs 0, 3 and 6, errors) - PASS |

### Bus phases and commands

- Arbitration (only as far as a lone initiator needs it), selection with or without ATN, MESSAGE OUT
  (IDENTIFY, ABORT), COMMAND, DATA IN/OUT, STATUS, MESSAGE IN (COMMAND COMPLETE), bus free. No
  disconnect/reselection, no parity, no synchronous transfers (the 5380 cannot do them anyway).
- Commands: TEST UNIT READY, REZERO, REQUEST SENSE, FORMAT UNIT, READ(6)/(10), WRITE(6)/(10),
  WRITE AND VERIFY(10), SEEK(6)/(10), INQUIRY, MODE SELECT(6)/(10), MODE SENSE(6)/(10) (pages 1, 3, 4,
  3F), START STOP UNIT, PREVENT ALLOW, SEND DIAGNOSTIC, READ CAPACITY(10), VERIFY(10), SYNCHRONIZE
  CACHE. Anything else: CHECK CONDITION, ILLEGAL REQUEST.
- LUN other than 0: INQUIRY answers "no device", other commands ILLEGAL REQUEST (LUN not supported).
- Write-protected units answer WRITE with DATA PROTECT; MODE SENSE shows the WP bit.
- Raw 512-byte sectors only: LBA n is bytes n*512 .. n*512+511 of the image file, sent on the bus in
  file order. Nothing looks at partitions or filesystems.

### Protocol: sysctrl command 12

`CMD 12, byte0 = {wp, unit[2:0], 1'b0, id[2:0]}`, then 28 bytes: vendor 8, product 16, revision 4
(ASCII, space-padded). Sent by the helper **before** the image is reported mounted.

## The helper side (FPGA-Companion, FW `falcon3`)

- `src/ae350/falcon_scsi.c/.h`: `falcon.ini` keys, unit/ID bookkeeping, command 12.
- `sdc.c`: drives 5, 6, 7, 1, 8, 9, 10 call `falcon_scsi_attach()`; reads SDC status byte 7.
- `config.h`: 16 drives on the AE350 build (was 8). `inifile.c`: two-digit `driveNN=`, SCSI keys.
- `console.c`: `mount scsiN <file>`, `eject scsiN`, `scsi` (status). N is the SCSI ID.

### `falcon.ini` keys (N = SCSI ID 0-6)

```
scsi0=/sd/scsi0.img       ; image for SCSI ID 0 (goes on unit 0, or the first free unit)
scsi0_vendor=FALCFPGA     ; INQUIRY vendor, max 8 (default FALCFPGA)
scsi0_product=MY DISK     ; INQUIRY product, max 16 (default: image file name)
scsi0_rev=SCS1            ; INQUIRY revision, max 4
scsi0_wp=1                ; write protect
scsi0_unit=2              ; optional: pin the ID to a unit (written by Save when ID != unit)
```

An image picked in F12 `SCSI N:` answers on ID N unless a `scsiN_unit=` line moved IDs around.

## Test plan

1. **Simulation:** `iverilog -g2012 -o tb_scsi.vvp sim/tb_scsi.v hdl/peri/falcon_scsi.v
   hdl/peri/falcon_fdc.v hdl/atarist/dma.v sim/fdc1772_stub.v && vvp tb_scsi.vvp` - PASS.
2. **Build:** Gowin V1.9.12.03, timing pairs, clk_cpu030 Fmax >= 16 MHz.
3. **EmuTOS + FAT:** done (3 Dec 2026) — see Results.
4. **TOS 4.04 + HDX/AHDI and HDDRIVER** (David).

## Results (3 Dec 2026, SCSI1b)

- Build `falcon_SCSI1b.fs` (Gowin V1.9.12.03): 0 errors, timing pairs pass (TNS=0), clk_cpu030
  Fmax 16.801 MHz (>= 16, 40 levels), clk32_core 35.413, clk_sd80 104.880, clk_hdmi640_pix 56.163.
  Logic 62134/138240 (45%). md5 `6b518f8264a0be12dcedabb33584becc`. Flashed at 0: op53 ends
  `0x049EB00` (< `0x500000`), op66 "Verify Flash successfully.", both rc=0. Helper `falcon3`
  md5 `1aacc876a40a2ae4ca5dbaa19e503178` already at 0x600000 (not re-flashed this pass).
- Test image `/sd/scsi0_48m.img`: 50,061,312 bytes, MBR + FAT16 at LBA 63, label FALCONSCSI,
  README.TXT (63 bytes). Made with the IDE image script at 48 MB. Nothing on the card was
  overwritten; `falcon.ini` was not edited.
- EmuTOS 1.4 UK (`etos512uk.img`), SCSI ID 0 + IDE0 both mounted: DISK D appears next to DISK C.
  D:\ lists README.TXT and the text shows correctly; GB608B31.PRG (107,586 bytes) copied C: -> D:
  from the desktop; read back from the SD image byte-exact (CRC32 `aeb1463d`). After the core was
  written to flash 0 and cold-booted, D: still shows both files (107,649 bytes used in 2 items).
  IDE C: still works with both drives mounted. Stills: `board/SCSI1/` (`u1`..`u6` SRAM tests,
  `f_etos.png` desktop after the flash boot, `f_d_persist.png` D: after that reboot).
- TOS 4.04: boots as before with SCSI present (no driver yet, so no D:).

## Risks and open questions

- **MODE SENSE geometry is a guess:** page 4 reports 64 heads and cylinders = sectors / 2048, page 3
  32 sectors per track. HDX may use it to show a size or to format; if HDX wants other numbers this
  is the place to change.
- **HDX drive names:** which vendor/product strings HDX accepts is not known; the ini keys exist so
  names from a real drive list can be tried.
- **SD sharing:** SCSI is the lowest priority on the SD card, behind floppy, TOS loader and IDE.
- **No disconnect/reselect:** fine for one initiator and disks; multi-tasking drivers that expect a
  slow device to disconnect simply see it finish at once.
- **Hot eject during a transfer** aborts the command; drivers may not recover.

## Future option: other SCSI device types

The design keeps the **5380 controller** (registers, bus phases, DMA handshake, IRQ) separate from
the **target command handling** (what a device answers to INQUIRY, READ and so on). The next step to
make that explicit is a per-unit **device type** (sent with command 12), with only "disk" implemented
now. Later device types could then be added without touching the controller:

- **CD-ROM** from an ISO image on the SD card (INQUIRY type 5, READ(10), READ TOC, 2048-byte blocks);
- **tape** (sequential access, type 1) from an image file;
- **scanner / printer passthrough** (processor or printer types) if a host-side bridge ever exists.

Each would be a new target command block plugged into the same bus-phase engine.
