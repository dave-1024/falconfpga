#!/bin/bash
# tb_mouse_ikbd: USB mouse reports through hid.v into the real IKBD (HD63701 + ikbd.hex).
# Usage: run_mouse_ikbd.sh [moves.hex] [hid.v]   (default moves: mouse_moves.hex next to this script)
# Several minutes (2.5 s of IKBD time). Needs Icarus 12: Icarus 13 refuses declarations after
# use, which ikbd.sv and HD63701.v have (as run_ikbd_real.sh).
# mouse_moves.hex: 2 s of a real USB mouse moved in circles, recorded with a USB analyzer.
set -e
R=$(cd "$(dirname "$0")/../.." && pwd); H=$R/Falcon030_rtl/hdl
MOVES=$(cd "$(dirname "${1:-$R/Falcon030_rtl/sim/mouse_moves.hex}")" && pwd)/$(basename "${1:-mouse_moves.hex}")
HID=${2:-$H/misc/hid.v}
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT; cd "$W"
cp "$H/ikbd/rom/ikbd.hex" .; cp "$MOVES" moves.hex
IV=${IVERILOG:-iverilog}; VVP=${VVP:-vvp}
$IV -g2012 -o tb -I $H/ikbd/hd63701 $R/Falcon030_rtl/sim/tb_mouse_ikbd.v "$HID" $H/misc/atarist_keymap.v \
  $H/ikbd/ikbd.sv $H/ikbd/rom/MCU_BIROM.v $H/ikbd/hd63701/HD63701.v $H/ikbd/hd63701/HD63701_ALU.v \
  $H/ikbd/hd63701/HD63701_CORE.v $H/ikbd/hd63701/HD63701_EXEC.v $H/ikbd/hd63701/HD63701_MCROM.v \
  $H/ikbd/hd63701/HD63701_SEQ.v
$VVP -n tb | grep -v 'finish called'
