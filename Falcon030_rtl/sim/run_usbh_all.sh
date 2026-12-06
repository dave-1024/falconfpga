#!/bin/bash
# Regression of the USB host transaction engine (hdl/usbh): every script in usbh_scripts/
# through tb_usbh_sie.v, the low-speed ones both on the root port (+mode=1) and behind a
# hub (+mode=2), each at the nominal bit rate and at both ends of the allowed device clock
# error with a turnaround of up to 17 bit times, and once more through the companion-link
# bridge (st_helper_usbh.v, BRIDGE=1). Runs in parallel, takes about a minute.
# Usage: run_usbh_all.sh          prints one line per run and "ALL PASS" or the failures
# The receiver alone is tested against raw line recordings with run_usbh_rx_replay.sh.
H=$(cd "$(dirname "$0")" && pwd)
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
JOBS=${JOBS:-8}
run() {
    local name=$1; shift
    "$H/run_usbh_sie.sh" "$@" > "$W/$name.log" 2>&1
}
wait_slot() { while [ "$(jobs -r | wc -l)" -ge "$JOBS" ]; do sleep 1; done; }
for f in 03_mouse_fs 04_kbd_fs 05_combo_fs 07_pad_fs errors; do
    run "${f}_fs"        "$H/usbh_scripts/$f.txt" & wait_slot
    BRIDGE=1 run "${f}_fs_bridge" "$H/usbh_scripts/$f.txt" +seed=4 & wait_slot
    run "${f}_fs_slow"   "$H/usbh_scripts/$f.txt" +ppm=2500  +tamax=170 +seed=2 & wait_slot
    run "${f}_fs_fast"   "$H/usbh_scripts/$f.txt" +ppm=-2500 +tamax=170 +seed=3 & wait_slot
done
for f in 01_mouse_ls 02_kbd_ls 06_pad_ls errors_ls; do
    for m in 1 2; do
        [ $m = 1 ] && t=port || t=hub
        run "${f}_${t}"      "$H/usbh_scripts/$f.txt" +mode=$m & wait_slot
        BRIDGE=1 run "${f}_${t}_bridge" "$H/usbh_scripts/$f.txt" +mode=$m +seed=4 & wait_slot
        run "${f}_${t}_slow" "$H/usbh_scripts/$f.txt" +mode=$m +ppm=15000  +tamax=170 +seed=2 & wait_slot
        run "${f}_${t}_fast" "$H/usbh_scripts/$f.txt" +mode=$m +ppm=-15000 +tamax=170 +seed=3 & wait_slot
    done
done
wait
fail=0
for l in "$W"/*.log; do
    n=$(basename "$l" .log)
    if grep -q 'transactions, 0 wrong, 0 device-side errors' "$l"; then
        echo "pass  $n: $(grep -o '[0-9]* transactions' "$l")"
    else
        fail=$((fail + 1)); echo "FAIL  $n"; tail -5 "$l" | cut -c1-200
    fi
done
[ $fail = 0 ] && echo "ALL PASS" || { echo "$fail run(s) failed"; exit 1; }
