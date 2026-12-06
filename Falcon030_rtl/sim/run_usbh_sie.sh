#!/bin/bash
# Icarus run of tb_usbh_sie.v: the USB host transaction engine against a device model that
# replays a recorded device. Usage: run_usbh_sie.sh <script> [plusargs...]
#   run_usbh_sie.sh usbh_scripts/03_mouse_fs.txt
#   run_usbh_sie.sh usbh_scripts/01_mouse_ls.txt +mode=1 +ppm=15000
#   run_usbh_sie.sh usbh_scripts/01_mouse_ls.txt +mode=2          (the same device behind a hub)
# A script made from a low-speed capture needs +mode=1 or +mode=2; see tb_usbh_sie.v.
# BRIDGE=1 run_usbh_sie.sh ...  runs the same through the companion-link bridge.
set -e
H=$(cd "$(dirname "$0")" && pwd); R=$H/../hdl/usbh
S=$1; shift
case "$S" in /*) ;; *) S=$PWD/$S ;; esac
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
# BRIDGE=1: through hdl/tang/console138k/st_helper_usbh.v, as the helper does on the board
if [ -n "$BRIDGE" ]; then
    iverilog -g2005 -DBRIDGE -o "$W/sim" "$H/tb_usbh_sie.v" "$R/../tang/console138k/st_helper_usbh.v" "$R/usbh_sie.v" "$R/usbh_tx.v" "$R/usbh_rx.v"
else
    iverilog -g2005 -o "$W/sim" "$H/tb_usbh_sie.v" "$R/usbh_sie.v" "$R/usbh_tx.v" "$R/usbh_rx.v"
fi
vvp -n "$W/sim" +script="$S" "$@" | grep -v '^\$finish\|finish called'
