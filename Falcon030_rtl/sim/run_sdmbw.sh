#!/bin/sh
# BLI-76: sd_rw.v multi-block write test (native SD model). Runs SDHC + byte-addressed, MULTI on, and MULTI off as reference.
cd "$(dirname "$0")"
IV=${IVERILOG:-iverilog}
set -e
for cfg in "1 1" "0 1" "1 0"; do
  set -- $cfg
  $IV -g2012 -o /tmp/tb_sdmbw_$1_$2.vvp -Ptb_sdmbw.CCS=$1 -Ptb_sdmbw.MULTI=$2 tb_sdmbw.v sd_card_model.v ../hdl/misc/sd_rw.v ../hdl/misc/sdcmd_ctrl.v
  vvp -n /tmp/tb_sdmbw_$1_$2.vvp | tee /tmp/tb_sdmbw_$1_$2.log | grep -v '^  \[' || true
done
