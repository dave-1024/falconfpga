# Using a hard-disk image on the Falcon SCSI port

The core presents a **hard-disk image file** on the SD card as a disk on the Falcon's
**SCSI-2** port (the same external SCSI port a real Falcon uses). Up to **seven** disks
can be attached, one per SCSI ID 0 to 6 (ID 7 is the Falcon itself). The image is treated
as raw 512-byte sectors: nothing in the core or the helper looks at partitions or
filesystems. That is left to TOS or EmuTOS, just as on a real machine.

A real Falcon has no ACSI port (that was an ST interface), and this core has none either.
The SCSI controller is the Falcon's NCR 5380, reached through the floppy DMA chip, the
same way as on the real machine.

EmuTOS can use a PC-style FAT partition on its own, which is the easiest first test
(checked on the board, 3 December 2026: a SCSI disk appeared as drive D: next to the IDE
drive C:, a file could be read, and a copy from C: to D: was still there after a cold
boot). **Łukasz Jokiel** found that copying larger files from an IDE disk to a SCSI disk
on the EmuTOS desktop could fail. That bug is fixed in the source on main (checked on the
board, 9 December 2026). Every ready-to-flash download since then, including the current 30 December 2026 one, includes the fix.
TOS 4.04 needs a hard-disk driver (AHDI / HDX, or later HDDRIVER). **Łukasz Jokiel** has
used Atari hard-disk tools, including the AHDI 6.06 driver, successfully under TOS 4.04 on his
own board. He first tried AHDI 6.061v with TOS 4.04 on 7 December 2026. He could see and format the SCSI
drive, but the four partitions he created were only visible under EmuTOS, and the included
HDINSTALL failed. He then switched to AHDI 6.06, which worked. We have not retested AHDI 6.061v
since then. HDX and HDDRIVER on TOS 4.04 have not been tried by us yet.

The register-level behaviour was checked against EmuTOS `bios/scsi.c` and Hatari
`src/ncr5380.c`. Nothing was copied from those files.

## Make an image

The same kind of image as for [IDE](IDE.md) is fine: a raw disk with a DOS **MBR** and
one **FAT16** partition. A good first size is about 48 MB to 120 MB. The image used in
the EmuTOS test was 48 MB.

**On Linux**, from this repository:

```
Falcon030_rtl/tools/mk_ide_fat_image.sh scsi0.img 48
```

That writes `scsi0.img` (it will not overwrite a file that already exists), with a
README.TXT in the partition so you can see that the drive mounted. You can pass extra
files to copy in, and you can pick a different size (for example `120`).

**On Windows**, the same script runs under WSL or a Linux machine. Otherwise, create a
file of that size and use any tool that writes an MBR and one FAT16 partition (for
example `mkfs.fat` under WSL). The exact tool does not matter, as long as the result is
a raw disk image, not a "file in a folder" copy of a filesystem.

## Put it on the SD card

The quick way is to take the card out (with the board off) and **copy the image onto the
card from a PC**, as a **new** file in the root (for example `scsi0.img`). Do not
overwrite files that are already on the card.

If you can only use the helper's serial `put` command, a large upload would take many
hours. Prefer a PC copy when you can. The [IDE guide](IDE.md) describes `zfill` as a
slower fallback if you only upload the start of the file.

## Attach the image

**On-screen menu (F12):** open the **SCSI** submenu and choose **SCSI 0:** to
**SCSI 6:** (the SCSI ID) and pick the image (`.img`, `.hd`, `.hdf` or `.raw`).

**Helper console:**

```
mount scsi0 /sd/scsi0.img
scsi
```

`eject scsi0` detaches it. Use `scsi1` to `scsi6` for the other IDs. These mounts last
until the next power-cycle unless you also put them in `falcon.ini`.

IDE and SCSI can be attached at the same time. To try EmuTOS without changing the file
that TOS 4.04 boots from, you can load another 512 KB ROM until the next reset:

```
mount tos /sd/etos512uk.img
```

(That is not saved. The usual `drive4=` line in `falcon.ini` is unchanged.)

## `falcon.ini` keys

```
scsi0=/sd/scsi0.img       ; image for SCSI ID 0 (scsi1= .. scsi6= for the other IDs)
scsi0_vendor=QUANTUM
scsi0_product=LPS240S
scsi0_rev=SCS1
scsi0_wp=0
```

- **`scsi0_vendor`** (8 characters), **`scsi0_product`** (16) and **`scsi0_rev`** (4)
  are the name a disk tool sees when it asks the drive who it is (the SCSI INQUIRY
  command). Some original Atari tools, such as HDX, list drives by that name. If you
  leave the product out, the drive uses the image file name (without the extension).
  The default vendor is `FALCFPGA`.
- **`scsi0_wp=1`** write-protects the image (writes fail; the default is writable).
- An optional **`scsi0_unit=`** pins the ID to a particular core slot. You can ignore
  it unless you have a reason to set it.

Do not use the on-screen "Save settings" item, or the console `save` command, unless you
mean to overwrite `falcon.ini`.

More hardware detail, the test results, and a TOS 4.04 + HDX checklist:
[SCSI_PLAN.md](SCSI_PLAN.md). The IDE port is described in [IDE.md](IDE.md).
