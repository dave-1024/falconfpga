#!/bin/bash
# Jitter test of the receiver (hdl/usbh/usbh_rx.v): random DATA packets with moved edges
# (usbh_rx_jitter.py), played with tb_usbh_rx_replay.v at three phases of the 48 MHz clock.
# Usage: run_usbh_rx_jitter.sh           the cases that must pass, "ALL PASS" or the failures
#        run_usbh_rx_jitter.sh sweep     bad packets against jitter, to see the margin
# Cases: full speed up to +-10 ns per edge (+-20 ns between two edges; USB allows +-18.5 ns
# at a receiver) with the device clock at +-0.25 % and D+ / D- up to 10 ns apart; low speed
# up to +-80 ns per edge at +-1.5 % and 60 ns apart, on the root port and behind a hub.
set -e
H=$(cd "$(dirname "$0")" && pwd); R=$H/../hdl/usbh
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
N=${N:-1500}
iverilog -g2005 -o "$W/sim" "$H/tb_usbh_rx_replay.v" "$R/usbh_rx.v"
bad_of() {      # mode jitter_ps skew_ps ppm -> packets that differ, over three clock phases
    local a="" n=$N bad=0
    [ $1 = fs ] || n=$((N / 5))
    [ $1 = ls ] && a="+ls +pol_ls"; [ $1 = lshub ] && a="+ls"
    python3 "$H/usbh_rx_jitter.py" $n $2 $3 $4 "$W/stim.txt" "$W/want.txt" 1 $1
    for ph in 0 7000 14000; do
        vvp -n "$W/sim" +stim="$W/stim.txt" +out="$W/got.txt" +tick_ps=100 +phase_ps=$ph $a > /dev/null
        bad=$((bad + $(diff "$W/want.txt" "$W/got.txt" | grep -c '^<' || true)))
        [ "$(wc -l < "$W/got.txt")" -le "$(wc -l < "$W/want.txt")" ] || bad=$((bad + 1))
    done
    echo "$bad $((3 * n))"
}
if [ "$1" = sweep ]; then
    for j in 0 5000 10000 12000 15000 18000 20000 25000; do
        for sk in 0 5000; do
            set -- $(bad_of fs $j $sk 2500)
            echo "full speed, +-$((j / 1000)) ns per edge, lines $((sk / 1000)) ns apart: $1 bad of $2"
        done
    done
    exit 0
fi
fail=0
for c in "fs 0 0 0" "fs 10000 0 2500" "fs 10000 0 -2500" "fs 10000 5000 2500" "fs 10000 10000 -2500" \
         "fs 10000 -10000 2500" "fs 5000 10000 -2500" \
         "ls 0 0 0" "ls 80000 60000 15000" "ls 80000 -60000 -15000" "lshub 80000 60000 -15000" "lshub 80000 -60000 15000"; do
    set -- $(bad_of $c)
    if [ "$1" = 0 ]; then echo "pass  $c: $2 packets"; else echo "FAIL  $c: $1 bad of $2"; fail=$((fail + 1)); fi
done
[ $fail = 0 ] && echo "ALL PASS" || { echo "$fail case(s) failed"; exit 1; }
