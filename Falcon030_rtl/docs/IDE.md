# Using a hard-disk image on the Falcon IDE

The core presents a **hard-disk image file** on the SD card as the Falcon's internal **IDE**
drive (the same port a real Falcon uses for its 2.5" disk). The image is treated as raw
512-byte sectors: nothing in the core or the helper looks at partitions or filesystems.
That is left to TOS or EmuTOS, just as on a real machine.

EmuTOS can use a PC-style FAT partition on its own, which is the easiest first test. TOS 4.04
needs a hard-disk driver (AHDI / HDX, or later HDDRIVER). **Łukasz Jokiel** has used Atari
hard-disk tools, including the AHDI 6.06 driver, successfully under TOS 4.04 on his own board.
HDX and HDDRIVER on TOS 4.04 have not been tried by us yet.

The register-level behaviour follows the Hybrid030 IDE model in
`reference/Hybrid030/hybrid_musashi/falcon_ide.c` (now in the archive zip in `Historic_retired_workbench/`), cross-checked against Hatari and EmuTOS.

## Make an image

A good first size is about 120 MB, as a multiple of 516,096 bytes (that is 16 heads × 63
sectors, the geometry the drive reports). The image should have a DOS **MBR** and one
**FAT16** partition.

**On Linux**, from this repository:

```
Falcon030_rtl/tools/mk_ide_fat_image.sh hd0.img 120
```

That writes `hd0.img` (it will not overwrite a file that already exists), with a README.TXT
in the partition so you can see that the drive mounted. You can pass extra files to copy in.

**On Windows**, the same script runs under WSL or a Linux machine. Otherwise, create a file
of that size and use any tool that writes an MBR and one FAT16 partition (for example
`mkfs.fat` under WSL). The exact tool does not matter, as long as the result is a raw disk
image, not a "file in a folder" copy of a filesystem.

## Put it on the SD card

The quick way is to take the card out (with the board off) and **copy the image onto the
card from a PC**, as a **new** file in the root (for example `hd0.img`). Do not overwrite
files that are already on the card.

If you can only use the helper's serial `put` command, a 120 MB upload would take many
hours. A slower fallback is: upload just the start of the file (the part that holds the
partition table and the FAT — a few hundred kilobytes is enough for the image this script
makes), then on the helper console:

```
zfill hd0.img 125411328
```

(`125411328` is the full size in bytes for a 120 MB image from the script; use your own
size if it differs, or `120M`.) `zfill` only **adds zeros** at the end; it never shrinks a
file or overwrites data. It is still slow, because the helper writes one sector at a time
(a 120 MB pad took under about 40 minutes here, and checking the CRC took about 24 minutes).
Prefer a PC copy when you can.

## Attach the image

**On-screen menu (F12):** choose **IDE 0:** (master) or **IDE 1:** (slave) and pick the
image (`.img`, `.hd`, `.hdf` or `.raw`).

**Helper console:**

```
mount ide0 /sd/hd0.img
ide
```

`eject ide0` detaches it. `ide1` / `h1` is the slave. These mounts last until the next
power-cycle unless you also put them in `falcon.ini`.

To try EmuTOS without changing the file that TOS 4.04 boots from, you can load another
512 KB ROM until the next reset:

```
mount tos /sd/etos512uk.img
```

(That is not saved. The usual `drive4=` line in `falcon.ini` is unchanged.)

## `falcon.ini` keys

```
ide0=/sd/hd0.img          ; image for the master (ide1= for the slave)
ide0_model=QUANTUM FIREBALL
ide0_serial=FPGA-IDE-0
ide0_fw=IDE1
ide0_swap=0
```

- **`ide0_model`** is the name a disk tool sees when it asks the drive who it is (ATA
  IDENTIFY). Some original Atari tools, such as HDX, check this name. If you leave it out,
  the drive uses the image file name (without the extension). Up to 40 characters.
- **`ide0_serial`** (20 characters) and **`ide0_fw`** (8) are optional.
- **`ide0_swap=0`** (the default) uses the file bytes as they are. That is correct for
  images made on Linux or in Hatari. Use `1` only for a raw dump of a disk written by a
  real Falcon (byte-swapped). `auto` will guess from sector 0; leave this at `0` unless
  you need it.

Do not use the on-screen "Save settings" item, or the console `save` command, unless you
mean to overwrite `falcon.ini`.

More hardware detail, the test results, and a TOS 4.04 + HDX checklist:
[IDE_PLAN.md](IDE_PLAN.md). The SCSI-2 port is described in [SCSI.md](SCSI.md).
