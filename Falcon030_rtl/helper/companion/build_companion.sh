#!/bin/bash
# build_companion.sh - builds the Falcon030 helper firmware "falcon3" (SCSI1 + IDE1) on Linux
# (FPGA-Companion on the AE350 RISC-V helper inside the SOM). Mirror of build_companion.bat.
# Toolchain: Andes AST v5.1.1 Linux nds32le-elf-newlib-v5 (gcc 10.3.0), from
# github.com/andestech/Andes-Development-Kit release ast-v5_1_1-release-linux (unpack with tar xf).
# BSP: Gowin RiscV_AE350_SOC_V1.3 library/bsp. Paths: FALCON_TC / FALCON_SDK (defaults below).
# Output: output/helper_companion.bin -> programmer_cli --run 56 --mcuFile helper_companion.bin
# --spiaddr 0x600000 (leading 0; never 0x500000, no bulk erase, never flash the BL616).
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
FALCON_TC=${FALCON_TC:-$HOME/andes/5_1_1/nds32le-elf-newlib-v5/bin}
FALCON_SDK=${FALCON_SDK:-$HOME/ae350sdk}
GCC=$FALCON_TC/riscv32-elf-gcc; OBJCOPY=$FALCON_TC/riscv32-elf-objcopy
OBJDUMP=$FALCON_TC/riscv32-elf-objdump; SIZE=$FALCON_TC/riscv32-elf-size
BSP=$FALCON_SDK/library/bsp
S=$HERE/../fpga-companion/src
OUT=${OUT:-$HERE/output}
mkdir -p "$OUT/obj/u8g2" "$OUT/obj/tu"; rm -f "$OUT"/obj/*.o "$OUT"/obj/u8g2/*.o "$OUT"/obj/tu/*.o
BSPINC="-I$BSP/ae350 -I$BSP/config -I$BSP/driver/ae350 -I$BSP/driver/include -I$BSP/lib"
TU=$HERE/../tinyusb/src   # TinyUSB 0.21.0, host side only (see ../tinyusb/README.md)
APPINC="-I$S/ae350/rtos_shim -I$S/ae350 -I$S -I$S/fatfs/source -I$S/u8g2/csrc -I$TU"
COMMON="-DREF_TEST_CLK -DFALCON_IDE -DHID_QUIET -O2 -mcmodel=medium -g3 -Wall -Wno-unused-function -mcpu=a25 -ffunction-sections -fdata-sections -fno-builtin -fomit-frame-pointer"
LDFLAGS="-mcpu=a25 -O2 -nostartfiles -static -T$BSP/sag/ae350-ddr.ld -Wl,--gc-sections -Wl,-Map=$OUT/helper_companion.map"
cd "$OUT/obj"
$GCC $COMMON $BSPINC -c $BSP/ae350/{start.S,ae350.c,cache.c,initfini.c,interrupt.c,loader.c,reset.c,trap.c}
$GCC $COMMON $APPINC -c $S/ae350/{main.c,mcu_hw.c,console.c,stubs.c,tinyprintf.c,usb.c,usbh.c,hcd_usbh.c,usbh_hid.c,falcon_ide.c,falcon_scsi.c,rtos_shim/coop.c} \
  $S/{sdc.c,sysctrl.c,inifile.c,config.c,xml.c,puff.c,hid.c,hidparser.c,ps2helper.c,menu.c,osd_u8g2.c} $S/fatfs/source/{ff.c,ffunicode.c}
# TinyUSB in its own directory: its host/usbh.c and ae350/usbh.c would both be usbh.o
(cd tu && $GCC $COMMON $APPINC -c $TU/tusb.c $TU/common/tusb_fifo.c $TU/host/{usbh.c,hub.c} $TU/class/hid/hid_host.c)
cd u8g2
for f in $S/u8g2/csrc/*.c $S/u8g2/sys/bitmap/common/u8x8_d_bitmap.c; do $GCC $COMMON $APPINC -c "$f"; done
cd ..
# NTFS lists the .o case-insensitively sorted; keep that link order
U8OBJ=$(ls u8g2/*.o | LC_ALL=C sort -f)
$GCC $LDFLAGS start.o ae350.o cache.o initfini.o interrupt.o loader.o reset.o trap.o main.o mcu_hw.o console.o falcon_ide.o falcon_scsi.o stubs.o tinyprintf.o usb.o usbh.o hcd_usbh.o usbh_hid.o tu/tusb.o tu/tusb_fifo.o tu/usbh.o tu/hub.o tu/hid_host.o hid.o hidparser.o ps2helper.o coop.o menu.o osd_u8g2.o $U8OBJ sdc.o sysctrl.o inifile.o config.o xml.o puff.o ff.o ffunicode.o -o $OUT/helper_companion.adx -lc -lgcc
$OBJCOPY -S -O binary $OUT/helper_companion.adx $OUT/helper_companion.bin
$OBJDUMP -h $OUT/helper_companion.adx | grep -qi '\.bootloader' || echo "WARNING: no .bootloader section. Do not flash."
$OBJDUMP -h $OUT/helper_companion.adx | grep -Ei '\.(text|data|bss|bootloader|loader)'
$SIZE $OUT/helper_companion.adx
sha256sum $OUT/helper_companion.bin; stat -c '%s bytes' $OUT/helper_companion.bin
echo "Flash output/helper_companion.bin at 0x0600000. Leading 0. Not 0x6000000."
