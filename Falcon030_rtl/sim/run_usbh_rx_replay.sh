#!/bin/bash
# Play a DSLogic recording of D+/D- into hdl/usbh/usbh_rx.v and compare the packets it
# receives with the ones tools/usb/dsl_usb.py decodes from the same recording.
# Usage: run_usbh_rx_replay.sh <capture.bin> [plusargs...]     e.g. +ppm=2500 +phase_ps=7000
# The speed and the tick come from the recording. Needs iverilog and uv (for numpy).
set -e
H=$(cd "$(dirname "$0")" && pwd); R=$H/../hdl/usbh; T=$H/../tools/usb
CAP=$1; shift
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
INFO=$(uv run --quiet --with numpy python "$T/dsl_usb.py" "$CAP" --show 0 --packets "$W/want.txt" --stim "$W/stim.txt")
echo "$INFO" | head -1
ARGS="+tick_ps=$(echo "$INFO" | head -1 | awk '{ printf "%d", 1e12 / $2 }')"
if echo "$INFO" | head -1 | grep -q 'low speed'; then ARGS="$ARGS +ls +pol_ls"; fi
iverilog -g2005 -o "$W/sim" "$H/tb_usbh_rx_replay.v" "$R/usbh_rx.v"
vvp -n "$W/sim" +stim="$W/stim.txt" +out="$W/got.txt" $ARGS "$@" | grep -v '^\$finish\|finish called'
if cmp -s "$W/want.txt" "$W/got.txt"; then
    echo "PASS: $(wc -l < "$W/want.txt" | tr -d ' ') packets, all the same as the decoder"
else
    echo "FAIL: decoder $(wc -l < "$W/want.txt" | tr -d ' ') packets, receiver $(wc -l < "$W/got.txt" | tr -d ' ')"
    diff "$W/want.txt" "$W/got.txt" | head -20
    exit 1
fi
