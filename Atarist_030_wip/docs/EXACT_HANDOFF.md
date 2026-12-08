> **Historical (ST-era record, retired 25 Nov 2026).** This note belongs to the ST/STE 68030 test bed and is kept as a dated record. It was true when it was written and may be out of date now. The current Falcon core and its status are on the [project front page](../../README.md) (build from **main**).

# Exact bus hand-off vs MC68030UM (19 Oct 2026, branch exact-handoff)

Bench: tb030 16-bit port, DSACK 2+WS clocks after AS (4-clock cycles at WS0), uncached (CIIN, ST side).
Reference = worst case (no overlap) of UM 11.6 tables, NCC + n16*(4+ws) - n32*2 (UM 11.3 2-clock 32-bit basis, 11.5 wait states). It is an upper bound: below it is allowed, above it is too slow.

## Before (F3a 7919eb3)
```
test       | ours ws0 | 030 worst ws0 | delta | ours ws1 | 030 worst ws1 | delta | our idle ws0/ws1
wr_rd      |   24.34 |   17.0 |   +7.3 |   23.50 |   21.0 |   +2.5 | 8.3/3.5
wr_wr      |   16.00 |   16.0 |   +0.0 |   20.00 |   20.0 |   +0.0 | 0.0/0.0
rd_rd      |   19.50 |   18.0 |   +1.5 |   23.50 |   22.0 |   +1.5 | 3.5/3.5
rd1        |    8.00 |    9.0 |   -1.0 |   10.00 |   11.0 |   -1.0 | 0.0/0.0
wr1        |    8.00 |    8.0 |   +0.0 |   10.00 |   10.0 |   +0.0 | 0.0/0.0
rmw_or     |   12.00 |   13.0 |   -1.0 |   15.00 |   16.0 |   -1.0 | 0.0/0.0
rmw_addq   |   12.00 |   13.0 |   -1.0 |   15.00 |   16.0 |   -1.0 | 0.0/0.0
rmw_bclr   |   16.00 |   19.0 |   -3.0 |   20.00 |   23.0 |   -3.0 | 0.0/0.0
mvm_rd4    |   40.00 |   54.0 |  -14.0 |   50.00 |   64.0 |  -14.0 | 0.0/0.0
mvm_wr4    |   40.00 |   42.0 |   -2.0 |   50.00 |   52.0 |   -2.0 | 0.0/0.0
mvm_rdw4   |   34.50 |   38.0 |   -3.5 |   30.00 |   44.0 |  -14.0 | 10.5/0.0
mvm_wrw4   |   24.00 |   26.0 |   -2.0 |   30.00 |   32.0 |   -2.0 | 0.0/0.0
pop_l      |   34.89 |   30.0 |   +4.9 |   35.00 |   37.0 |   -2.0 | 6.9/0.0
push_l     |   34.89 |   30.0 |   +4.9 |   35.00 |   37.0 |   -2.0 | 6.9/0.0
jsr_rts    |   55.80 |   57.5 |   -1.7 |   68.75 |   70.4 |   -1.6 | 4.3/3.9
link_unlk  |   31.98 |   34.0 |   -2.0 |   40.03 |   42.0 |   -2.0 | -0.0/0.0
trap_rte   |  108.17 |   94.1 |  +14.0 |  129.38 |  115.2 |  +14.2 | 24.0/23.9
```

## After XH1
```
test       | ours ws0 | 030 worst ws0 | delta | ours ws1 | 030 worst ws1 | delta | our idle ws0/ws1
wr_rd      |   19.39 |   17.0 |   +2.4 |   20.00 |   21.0 |   -1.0 | 3.4/0.0
wr_wr      |   16.00 |   16.0 |   +0.0 |   20.00 |   20.0 |   +0.0 | 0.0/0.0
rd_rd      |   16.00 |   18.0 |   -2.0 |   20.00 |   22.0 |   -2.0 | 0.0/0.0
rd1        |    8.00 |    9.0 |   -1.0 |   10.00 |   11.0 |   -1.0 | 0.0/0.0
wr1        |    8.00 |    8.0 |   +0.0 |   10.00 |   10.0 |   +0.0 | 0.0/0.0
rmw_or     |   12.00 |   13.0 |   -1.0 |   15.00 |   16.0 |   -1.0 | 0.0/0.0
rmw_addq   |   12.00 |   13.0 |   -1.0 |   15.00 |   16.0 |   -1.0 | 0.0/0.0
rmw_bclr   |   16.00 |   19.0 |   -3.0 |   20.00 |   23.0 |   -3.0 | 0.0/0.0
mvm_rd4    |   40.00 |   54.0 |  -14.0 |   50.00 |   64.0 |  -14.0 | 0.0/0.0
mvm_wr4    |   40.00 |   42.0 |   -2.0 |   50.00 |   52.0 |   -2.0 | 0.0/0.0
mvm_rdw4   |   29.50 |   38.0 |   -8.5 |   30.00 |   44.0 |  -14.0 | 5.5/0.0
mvm_wrw4   |   24.00 |   26.0 |   -2.0 |   30.00 |   32.0 |   -2.0 | 0.0/0.0
pop_l      |   28.00 |   30.0 |   -2.0 |   35.00 |   37.0 |   -2.0 | 0.0/0.0
push_l     |   28.00 |   30.0 |   -2.0 |   35.00 |   37.0 |   -2.0 | 0.0/0.0
jsr_rts    |   55.75 |   57.5 |   -1.8 |   68.28 |   70.4 |   -2.1 | 4.2/3.9
link_unlk  |   32.00 |   34.0 |   -2.0 |   40.19 |   42.0 |   -1.8 | 0.0/0.0
trap_rte   |  108.12 |   94.1 |  +14.0 |  128.91 |  115.2 |  +13.8 | 24.0/23.9
```

## XH1
PF_REQ_RAW asked for the next prefetch long only at Q_CNT<=1; after an operand cycle the 4-word queue often held 2-3 words while the control unit drained it, so the bus idled (W->R 8 clocks, MOVEM.W read 10.5, push/pop 6.9 at WS0, R->R 3.5). Now Q_CNT<=2 (a long still fits: 2+2=4), except during exception processing (BUSY_EXH), where the extra long is fetched and thrown away (trap_rte +12 clocks when tried).

## Cache case (I-cache on, 4 copies x 64, CIMODE=1)
```
test       f3a ws0  x1 ws0 f3a ws1  x1 ws1
wr_rd        15.11   15.04   17.10   17.05
wr_wr         9.11    9.12   11.15   11.15
rd_rd        18.02   17.97   20.05   20.00
rd1           8.00    8.00    9.02    9.02
wr1           2.10    2.10    3.12    3.12
rmw_or        9.05    9.05   11.07   11.07
rmw_addq      9.05    9.05   11.07   11.07
rmw_bclr      9.11    9.12   11.15   11.15
mvm_rd4      40.98   40.98   49.02   49.02
mvm_wr4      35.08   35.09   43.12   43.12
mvm_rdw4     30.07   29.99   29.02   29.02
mvm_wrw4     19.08   19.09   23.12   23.12
pop_l        26.11   26.03   30.08   30.08
push_l       26.11   26.03   30.08   30.08
jsr_rts      48.05   48.00   54.03   53.97
link_unlk    29.05   29.05   33.11   33.11
trap_rte     93.08   93.04  103.12  103.07
```
XH1 does not change the cache case (no idle to remove; prefetch comes from the cache).

## Open
- TRAP/RTE: +14 over the bound. Gaps: 3 clocks between stack longs, 3 before the vector read, 4 between RTE frame reads, 5 before the refill. Cause: the exception handler drops DATA_WR/RD in the DATA_RDY clock and re-requests one clock after ISP_DEC because ADR_EFF is registered (P_D). Fix needs the SP step one clock earlier (at WP_GO / cycle start), which touches the DSACK->WR_EARLY path (Fmax) and the SP value after a fault while stacking. Not done.
- W->R residual +2.4 at WS0 in one of two alignments: queue full while the control unit executes LEA (about 5 clocks per instruction), not a hand-off.
- MOVEM.L reads 14 below the 8+4n bound: internal clocks hidden behind the bus; flagged for the A1200/ACA1230 oracle.

## XH2 (19 Oct night, shelved, branch exact-handoff-xh2)
Exception handler: ISP-4 taken into the registered effective address in the ISP_DEC clock (address section,
M = 0 only), P_D as a plain flip flop masked by DATA_RDY, next stack long / vector read / RTE frame reads
requested in the DATA_RDY clock. The SP still steps only on DATA_RDY. TRAP/RTE 108.12 -> 104.12 (WS0),
128.91 -> 124.91 (WS1); everything else unchanged. Sim: run_rtl, dcache, icache PASS, cmpall = XH1,
FILT 36/36, audit identical to XH1, prog_stkflt (fault while stacking) identical to F3a WS0/1/3/7.
Build clk_cpu030 20.356 MHz. Board: 2 of 6 cold boots halted (black 4/5); XH1 6/6. Not accepted: the cause
is not reproduced in RTL (candidates: an early request meeting bus arbitration (floppy DMA) or a DATA_RDY
of another cycle in BUILD_STACK on the real ST bus).

## exact-combined (T6 e6c26fe + XH1 1714a8d), 20 Oct 2026
- Merge was clean apart from docs/TODO.md: T6 changes control/alu/top/pkg, XH1 changes only PF_REQ_RAW in bus_interface.
- Sim: run_rtl PASS (cas2, memind, shift, chk included), dcache/icache PASS, cmpall vs T6 51 SAME plus the known movemx WS0
  BERR-frame difference, fault benches 36/36 SAME. Audit: all 208 isa + 13 sup tests finish at WS0 and WS5 (no hang).
- Timing: identical to XH1 on the exact harness (W->R 19.39, R->R 16, MOVEM.W rd 29.5, push/pop 28, TRAP/RTE 108.12 at WS0).
  Audit WS0 vs T6: 55 faster, 39 slower; the slower ones are change-of-flow (bra.w 20->28, jmp d16(pc)/d8(pc,x) 11->18):
  the XH1 long prefetch at Q_CNT=2 is fetched and thrown away at a branch. Needs a fix (e.g. no early long when the
  decoded opcode is a branch/jump) before this is a net win.
- Synthesis FAILS the Fmax floor: clk_cpu030 18.45 MHz (place_option 3), 17.20 (1), 18.80 (2) vs T6 22.63 and XH1 20.50.
  Logic 46,806 (LUT 39,921 + ALU 4,965), BSRAM 172/340. Worst paths: DSACK -> WR_EARLY -> NEXT_FETCH_STATE -> ADR_MUX/AR_IN
  -> ADR_EFF adder -> ADR_EFF_I, and DSACK -> NEXT_FETCH_STATE -> OP_SIZE -> ALU_OP1_IN -> STATUS_REG_Z. Not flashed; the
  board stays on XH1 19da44e.

## XH3 on exact-combined (78612dc), 20 Oct 2026 — flashed
- XH1's early long prefetch (Q_CNT=2) is masked by PF_NOEARLY = COF_ANY (broad predecode of the valid pipe/queue
  words: Bcc/BRA/BSR, DBcc, JMP/JSR, RTS/RTE/RTR/RTD, TRAP/TRAPV) or COF_PEND. bra.w 28 -> 20, jmp d16(pc)/d8(pc,x)
  18 -> 11 (back to T6); all XH1 gains kept (W->R 19.39, R->R 16, push/pop 28 at WS0).
- Audit WS0 vs T6: 53 faster, 30 slower (aerr +9.9, movemw_pair +8.4 in the audit loop, berr_rd +7, movep reads +3.6);
  WS5: 25 faster, 2 slower. Read/write counts identical. bra.w (20 vs ~16) and jmp xxx.L (29) remain above the manual.
- Fmax: a probe with the F3 early MOVEM write take off (WR_EARLY=0) removed the DSACK->WP_GO->fetch-state->EA adder
  path but costs +2.3 clocks per MOVEM register write, so it was dropped (no added clocks). With F3 on this build
  placed at clk_cpu030 21.68 MHz; the DSACK->ALU_TRIG->ALU_INIT->ADR_EFF_I path is still the CPU's worst and is
  placement-dependent (18.4-21.7 MHz across runs). LUT 39,981 + ALU 4,969, BSRAM 172/340.
- Board: 5/5 cold boots, GEMBENCH 6.08 Display 46 CPU 175 Avg 90; 4.03 Display 91 CPU 225 Avg 127. The CPU drop vs
  XH1 is Integer Division (6.08 510%, 4.03 2.690 -> 3.255 s): T6 pads DIVU/DIVS to the manual's table maximum.

## exact-trap (XT1-XT4, on main b7688fd), 20 Oct 2026
- XT1: the ISP is precomputed as a register (ISP_M4 = ISP_REG - 4, one clock behind; ISP_REG is stable for the whole
  stack bus cycle). In BUILD_STACK's DATA_RDY clock (no bus error, S = 1, M = 0) the handler asserts ISP_EARLY: the
  address section takes ISP_M4 into the registered effective address and the next stack long is requested in that
  clock. P_D is a plain flip flop masked by the registered DATA_RDY (was an asynchronous clear), so the request
  survives the edge. The ISP itself still steps only on DATA_RDY (fault-while-stacking SP unchanged, prog_stkflt SAME).
- XT2: PW_GO (IDLE -> S0 without START_CYCLE after a posted write) is allowed in BUILD_STACK/UPDATE_PC (EXH_STK).
- XT3: the vector read is requested in the last stack long's DATA_RDY clock. XT4: the RTE frame reads likewise (XH2's).
- TRAP/RTE 108.12 -> 102.12 (WS0), 128.91 -> 122.91 (WS1); bound 94.1 / 115.2. Audit: 7 faster, 0 slower (berr_rd and
  aerr -46, berr_wr -16, trapt_rte/chk_exc -8, trap_rte -6), all else identical; rd/wr counts identical.
- Remaining TRAP/RTE gaps (WS0): stack long 1, vector 2, refill after the vector 5, RTE reads 3+3, refill after RTE 5.
  The refills need the prefetch restart at the new PC one clock after the read (queue restart from DATA_TO_CORE).
- bra.w (20 vs ~16): the decoder refills pipe words D/C/B before it executes the branch (PF_DEMAND), so the long
  past the extension is always fetched; holding the stream earlier (XT5, counting the in-flight long) only delayed
  that fetch (+6) and was reverted. jmp xxx.L (29) is the same mechanism. W->R WS0 +2.4: not a handoff (queue full
  while LEA executes), not attempted.
- Build: clk_cpu030 22.259 MHz, LUT 40,079 + ALU 4,969. Board: see EXACT_LOG.md; the black>=4/5 halt rule gave
  false positives today (capture dropouts after the desktop appeared, also on XH3), so each boot also gets a final
  retried grab; all t4 boots reached the desktop. XH2's 2/6 "halts" were probably the same artifact.
