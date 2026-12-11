#!/bin/bash
# margin-clean: equivalence of the narrowed pll_wdog against the pre-change file (git show 8525bc8d9), both msg ifdef states.
cd "$(dirname "$0")"
IV=${IVERILOG:-iverilog}; VVP=${VVP:-vvp}
O=${OUT:-/tmp/pll_wdog_sim}; mkdir -p $O
git show ${BASE:-8525bc8d9}:Falcon030_rtl/hdl/tang/console138k/pll_wdog.v | sed 's/^module pll_wdog/module pll_wdog_orig/' > $O/pll_wdog_orig.v
touch $O/build_sel.vh
rc=0
for def in "" "-DPLL_WDOG_MSG"; do
  for tw in 1 2 3 100 1000 33000; do
    $IV -g2012 $def -I$O -Ptb_pll_wdog.TW=$tw -Ptb_pll_wdog.TM=$((tw*5+7)) -o $O/t.vvp tb_pll_wdog.v $O/pll_wdog_orig.v ../hdl/tang/console138k/pll_wdog.v && $VVP -n $O/t.vvp | tee -a $O/log | grep -E "MISMATCH|tb_pll_wdog" ; 
  done
done
grep -q FAIL $O/log && rc=1; grep -c PASS $O/log; exit $rc
