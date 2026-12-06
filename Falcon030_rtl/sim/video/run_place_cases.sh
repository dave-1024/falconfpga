#!/bin/bash
# parallel placement bench: run.sh cases.txt outdir
IV=/workspace/tools/iverilog/bin/iverilog; VVP=/workspace/tools/iverilog/bin/vvp
C=$1; O=$2; mkdir -p $O
cd ${RTL:-/workspace/falcon_screen2/Falcon030_rtl}
one() { tag=$1; shift; defs="$*"; d=$(echo "$defs" | sed "s/\([^ ]*\)/-D\1/g")
  $IV -g2012 $d -o /tmp/${PFX:-s22}_$tag.vvp sim/video/tb_scanout_place.v hdl/video/falcon_scanout.v hdl/video/falcon_sdp_ram.v > $O/$tag.c 2>&1 || { echo "$tag COMPILE FAIL" > $O/$tag.r; return; }
  r=$(timeout 1500 $VVP -n /tmp/${PFX:-s22}_$tag.vvp 2>&1)
  { echo "$tag [$defs]: $(echo "$r" | rg 'PLACE ' | cut -c1-230) => $(echo "$r" | rg -o '^(PASS|FAIL)' | tail -1)"; echo "$r" | rg "row [0-9]+ x" | head -4; } > $O/$tag.r; }
export -f one; export IV VVP O PFX
cut -d' ' -f1- $C | xargs -P 8 -L 1 bash -c 'one "$@"' _
cat $O/*.r
