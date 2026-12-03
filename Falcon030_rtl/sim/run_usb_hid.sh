#!/bin/bash
# Icarus run of tb_usb_hid.v (USB HID host receiver). Usage: run_usb_hid.sh [plusargs...]
# e.g. run_usb_hid.sh +err=15000 +seed=2     run_usb_hid.sh +mouse
# Takes about a minute per run (1 s of USB time at 32 MHz).
set -e
H=$(cd "$(dirname "$0")" && pwd); U=$H/../hdl/tang/console138k
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
cp "$U/usb_hid_host_rom.hex" "$W/"
cd "$W"
iverilog -g2005 -o sim "$H/tb_usb_hid.v" "$U/usb_hid_host.v"
vvp -n sim "$@" | grep -v '^\$finish\|finish called'
