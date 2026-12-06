#!/bin/bash
# Native test of the helper's USB host stack (see test_usbh.c). Needs gcc.
# Usage: run.sh [single|hub|flaky|deaf]      TUSB_DEBUG=2 run.sh hub   prints TinyUSB's own log
set -e
H=$(cd "$(dirname "$0")" && pwd); S=$H/../fpga-companion/src; T=$H/../tinyusb/src
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
# hid.c uses a GCC nested function, so this needs a real gcc (on macOS: brew install gcc)
if [ -z "$CC" ]; then
    CC=$(ls /opt/homebrew/bin/gcc-[0-9]* /usr/local/bin/gcc-[0-9]* 2>/dev/null | sort -V | tail -1)
    [ -n "$CC" ] || CC=gcc
fi
$CC -std=gnu11 -O1 -g -Wall -Wno-unused-function -Wno-unused-variable -DCONTROLLERDB_ATTR= ${TUSB_DEBUG:+-DCFG_TUSB_DEBUG=$TUSB_DEBUG} \
  -I"$H/stub" -I"$S/u8g2/csrc" -I"$S/fatfs/source" -I"$S/ae350/rtos_shim" -I"$S/ae350" -I"$S" -I"$T" -I"$H" \
  "$H/test_usbh.c" "$H/usbh_emu.c" "$H/stubs.c" \
  "$S/ae350/hcd_usbh.c" "$S/ae350/usbh_hid.c" "$S/hid.c" "$S/hidparser.c" "$S/ps2helper.c" \
  "$T/tusb.c" "$T/common/tusb_fifo.c" "$T/host/usbh.c" "$T/host/hub.c" "$T/class/hid/hid_host.c" \
  -o "$W/test_usbh" 2> "$W/cc.log" || { grep -E 'error|Undefined|undefined' -A3 "$W/cc.log" | head -60; grep -E "^  \"_" "$W/cc.log" | sort -u | head -40; exit 1; }
grep -E "warning" "$W/cc.log" | grep -E "hcd_usbh|usbh_hid|usbh_emu|test_usbh" | head -20 || true
cd "$H" && "$W/test_usbh" devices "$@"
