#!/bin/bash
# margin-clean: sd_card DEBUG_LOG=0 vs DEBUG_LOG=1 equivalence (everything but SDC commands 9..11).
cd "$(dirname "$0")"
IV=${IVERILOG:-iverilog}; VVP=${VVP:-vvp}; O=${OUT:-/tmp/sdcard_dbg_sim}; mkdir -p $O
$IV -g2012 -o $O/t.vvp tb_sdcard_dbg.v sd_card_model.v ../hdl/misc/sd_card.v ../hdl/misc/sd_rw.v ../hdl/misc/sdcmd_ctrl.v || exit 1
$VVP -n $O/t.vvp | grep -v "^sd_card.v:" | tee $O/log | tail -20
grep -q "PASS" $O/log
