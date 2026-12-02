#!/bin/bash
# mk_ide_fat_image.sh - IDE1 test image: a raw hard-disk image with a DOS MBR and one FAT16
# partition, made on Linux without Atari tools. EmuTOS reads it on the Falcon IDE with the
# core's default byte order (falcon.ini ide0_swap=auto or 0).
#
#   tools/mk_ide_fat_image.sh [image] [size_MB] [files...]
#   defaults: hd0.img, 64 MB. Files given are copied into the partition root.
#   then: copy the image to the SD card root (new name, do not overwrite), and in falcon.ini:
#     ide0=/sd/hd0.img
#     ide0_model=FalconFPGA test disk
#
# Needs python3 and mtools (mformat, mcopy, mdir); uses mkfs.fat instead of mformat if present.
# FAT16 keeps the partition at 16..2047 MB (EmuTOS reads DOS FAT12/FAT16 partitions).
set -e
IMG=${1:-hd0.img}; MB=${2:-64}; shift 2 2>/dev/null || shift $#
[ -e "$IMG" ] && { echo "$IMG exists, not overwriting"; exit 1; }
[ "$MB" -ge 16 ] && [ "$MB" -le 2047 ] || { echo "size must be 16..2047 MB for FAT16"; exit 1; }
START=${START:-2048}                      # first partition sector (1 MiB aligned; START=63 keeps all data in the first ~64 KB for a head-only upload + zfill)
TOTAL=$(( (MB * 2048) / 1008 * 1008 ))         # 512-byte sectors, whole cylinders of 16 heads x 63 sectors
                                             # (the core reports C = size/1008, H 16, S 63)
PSEC=$((TOTAL - START))
truncate -s $((TOTAL * 512)) "$IMG"
python3 - "$IMG" "$START" "$PSEC" << 'PY'
import sys, struct
img, start, n = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
def chs(lba, h=16, s=63):
    c = lba // (h * s); r = lba % (h * s)
    if c > 1023: return bytes([0xFE, 0xFF, 0xFF])
    return bytes([r // s, ((r % s) + 1) | ((c >> 2) & 0xC0), c & 0xFF])
ptype = 0x06 if n * 512 >= 32 * 1024 * 1024 else 0x04      # FAT16 >= 32 MB, else FAT16 < 32 MB
entry = bytes([0x80]) + chs(start) + bytes([ptype]) + chs(start + n - 1) + struct.pack('<II', start, n)
with open(img, 'r+b') as f:
    f.seek(0x1B8); f.write(struct.pack('<I', 0x46414C43))   # disk signature "FALC"
    f.seek(0x1BE); f.write(entry + bytes(48))
    f.seek(0x1FE); f.write(b'\x55\xAA')
PY
if command -v mkfs.fat >/dev/null; then
  # format a temporary partition file and splice it in (no loop device needed)
  P=$(mktemp); truncate -s $((PSEC * 512)) "$P"
  mkfs.fat -F 16 -n FALCONIDE -h $START -S 512 "$P" >/dev/null
  dd if="$P" of="$IMG" bs=512 seek=$START conv=notrunc status=none; rm -f "$P"
else
  mformat -i "$IMG@@$((START * 512))" -T $PSEC -h 16 -s 63 -H $START -v FALCONIDE ::
fi
echo "IDE1 FAT16 test disk: EmuTOS on a FalconFPGA IDE disk" > /tmp/README_IDE.TXT
mcopy -i "$IMG@@$((START * 512))" /tmp/README_IDE.TXT ::README.TXT
for f in "$@"; do mcopy -i "$IMG@@$((START * 512))" "$f" ::; done
mdir -i "$IMG@@$((START * 512))" ::
echo "$IMG: $TOTAL sectors ($((TOTAL * 512)) bytes) = CHS $((TOTAL / 1008))/16/63, partition at LBA $START, $PSEC sectors"
last=$(python3 -c "import sys;d=open(sys.argv[1],'rb').read();print(max(i//512 for i in range(0,len(d),512) if d[i:i+512].strip(b'\\0'))+1)" "$IMG")
echo "data ends at sector $last: head-only upload = first $((last * 512)) bytes, then console zfill <name> $((TOTAL * 512))"
md5sum "$IMG"
