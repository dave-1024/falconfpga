#!/bin/bash
# Builds JOYTEST.TOS (joytest.s) and a 720 K floppy image JOYTEST.ST with it.
# Needs m68k-elf-as / m68k-elf-ld (brew install m68k-elf-gcc) and mtools (brew install mtools).
# Output in $OUT (default: this directory): JOYTEST.TOS, JOYTEST.ST
set -e
H=$(cd "$(dirname "$0")" && pwd); OUT=${OUT:-$H}
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
m68k-elf-as -m68000 "$H/joytest.s" -o "$W/joytest.o"
m68k-elf-ld -Ttext=0 --oformat binary -e _start "$W/joytest.o" -o "$W/text.bin"
# GEMDOS program header: $601A, text / data / bss / symbol sizes, reserved, flags,
# absflag != 0 = no relocation table (the code is position independent)
python3 - "$W/text.bin" "$OUT/JOYTEST.TOS" <<'PY'
import struct, sys
t = open(sys.argv[1], 'rb').read()
t += b'\0' * (len(t) & 1)
open(sys.argv[2], 'wb').write(struct.pack('>HIIIIIIH', 0x601A, len(t), 0, 0, 0, 0, 0, 1) + t)
print('JOYTEST.TOS: %d bytes of code' % len(t))
PY
rm -f "$OUT/JOYTEST.ST"
mformat -C -i "$OUT/JOYTEST.ST" -f 720 -v JOYTEST ::
mcopy -i "$OUT/JOYTEST.ST" "$OUT/JOYTEST.TOS" ::JOYTEST.TOS
mdir -i "$OUT/JOYTEST.ST" :: | tail -4
