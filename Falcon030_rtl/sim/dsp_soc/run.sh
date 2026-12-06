#!/bin/bash
# BLI-58 pass 19 (PRIVATE): SoC DSP bench. ./run.sh [extra iverilog defines e.g. -DDSP_HI_SYNC] [+GAP=n]
cd "$(dirname "$0")"; IV=${IVERILOG:-/workspace/tools/iverilog/bin/iverilog}; VVP=${VVP:-/workspace/tools/iverilog/bin/vvp}
[ -x "$IV" ] || IV=iverilog; [ -x "$VVP" ] || VVP=vvp
D=(); P=(); for x in "$@"; do case $x in -D*) D+=("$x");; +*) P+=("$x");; esac; done
H=../../hdl; [ -e rtl ] || ln -s ../../hdl/dsp rtl
# DSP_ENABLE: dsp56_core reads the ROM images by bare name from the cwd (as the Gowin build does)
for h in dsp56_xrom.hex dsp56_yrom.hex; do [ -e $h ] || ln -s ../../hdl/dsp/$h $h; done
$IV -g2012 -DDSP_ENABLE "${D[@]}" -o tb_dsp_soc.vvp tb_dsp_soc.v $H/bus/falcon_bus.v $H/peri/falcon_io.v $H/peri/falcon_dmasnd.v \
  $H/dsp/falcon_dsp.v $H/dsp/dsp56_*.v -I $H/dsp -I $H/tang/console138k 2>&1 | grep -v "warning: Port\|implicit\|^$" | head -20
$VVP -n tb_dsp_soc.vvp "${P[@]}"
