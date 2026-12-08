> **Historical (ST-era record, retired 25 Nov 2026).** This note belongs to the ST/STE 68030 test bed and is kept as a dated record. It was true when it was written and may be out of date now. The current Falcon core and its status are on the [project front page](../../README.md) (build from **main**).

# WF68K30L speed overhaul: cycle counts against MC68030UM section 11

Branch `speed` (from main 528aea1). Goal: the instruction-cache-case clock counts and bus-cycle placement of the
MC68030 User's Manual section 11, as near cycle-exact as possible. The core must never be faster than the manual.
ST-RAM stays cache-inhibited (TF536-style accelerated STE).

## Harness (`hdl/cpu030/sim/speed/`)

- `tests.txt` lists the tests: name | one copy of the instruction(s) (`;` = new line) | K | manual I-cache-case clocks per copy | note.
- `gen.py` builds the test program at $FD0000, which is cacheable with `CIMODE=1`, using the bench `tb030.vhd`.
  It sets up the registers, enables the I-cache, and runs the block twice: pass 1 fills the cache.
  It writes a marker to $3400 before each pass and after the end.
- `one.sh` runs one program at WS0.
- `runall.sh <built bench> <out>` runs every test with K and K/2 copies. Result = (T(K) - T(K/2)) / (K/2), so loop and
  marker overhead cancel. The figure is the clocks per copy with the instruction stream hitting the cache.
- `build.sh <cpu030 dir> <workdir>` builds the bench (GHDL, set `GHDL=`).
- Usage: `GHDL=... ./build.sh $PWD/../.. /tmp/w && GHDL=... ./runall.sh /tmp/w out.txt` (about 1 minute with 8 cores).

Limits:
- The bench bus is 16 bit with DSACK1, about 4 clocks per cycle at WS0. The manual assumes two-clock 32-bit reads
  and writes, so rows with operand cycles (memory EA, stack, MOVEM) are not directly comparable.
  The register-only and branch rows are comparable.
- MUL/DIV rows are maximum times in the manual. The harness operands are data dependent.
- `delay_loop8` is the Linux `__delay` loop: moveq, then 8 passes of subq.l/bcc.s, then the exit. The manual figure is 72.

## Baseline (main 528aea1) and the F140 prototype

| Test | Manual (I-cache case) | Baseline 528aea1 | F140 prototype | Note |
|---|---|---|---|---|
| `nop` | 2 | 3.00 | 3.00 |   |
| `moveq` | 2 | 4.00 | 4.00 |   |
| `move.l_Dn_Dn` | 2 | 4.00 | 4.00 |   |
| `movea.l_Dn_An` | 2 | 3.00 | 3.00 |   |
| `move.w_Dn_(An)` | 3 | 7.00 | 7.00 | mem write  |
| `move.w_(An)_Dn` | 5 | 10.00 | 10.00 | fea (An) 3 + move 0..2  |
| `move.w_Dn_(An)+` | 3 | 7.00 | 7.00 | mem write  |
| `move.w_(An)+_Dn` | 5 | 10.00 | 10.00 |   |
| `move.w_Dn_-(An)` | 4 | 7.00 | 7.00 |   |
| `move.w_d16(An)_Dn` | 6 | 12.00 | 12.00 |   |
| `move.w_Dn_d16(An)` | 4 | 9.00 | 9.00 |   |
| `move.w_d8(An,Xn)_Dn` | 8 | 12.00 | 12.00 |   |
| `move.l_#imm_Dn` | 4 | 9.00 | 7.00 | fiea #.L 4  |
| `add.l_Dn_Dn` | 2 | 4.00 | 4.00 |   |
| `add.w_(An)_Dn` | 5 | 10.00 | 10.00 | fea 3 + 2  |
| `add.w_Dn_(An)` | 6 | 14.00 | 14.00 | fea 3 + 3  |
| `adda.l_Dn_An` | 2 | 4.00 | 4.00 |   |
| `adda.w_Dn_An` | 4 | 4.00 | 4.00 |   |
| `cmp.l_Dn_Dn` | 2 | 3.00 | 3.00 |   |
| `cmpa.l_Dn_An` | 4 | 3.00 | 3.00 |  FASTER than manual (bug) |
| `addq.l_Dn` | 2 | 4.00 | 4.00 |   |
| `subq.l_Dn` | 2 | 4.00 | 4.00 |   |
| `addi.l_Dn` | 6 | 10.00 | 6.00 | ADDI 2 + fiea #.L 4 (4+op head)  |
| `and.l_Dn_Dn` | 2 | 4.00 | 4.00 |   |
| `eor.l_Dn_Dn` | 2 | 4.00 | 4.00 |   |
| `or.l_Dn_Dn` | 2 | 4.00 | 4.00 |   |
| `clr.l_Dn` | 2 | 4.00 | 4.00 |   |
| `neg.l_Dn` | 2 | 4.00 | 4.00 |   |
| `not.l_Dn` | 2 | 4.00 | 4.00 |   |
| `ext.l_Dn` | 4 | 4.00 | 4.00 |   |
| `swap` | 4 | 4.00 | 4.00 |   |
| `tst.l_Dn` | 2 | 3.00 | 3.00 |   |
| `scc_Dn` | 4 | 4.00 | 4.00 |   |
| `lsl.l_#_Dn` | 4 | 6.00 | 6.00 |   |
| `asl.l_#_Dn` | 6 | 7.00 | 7.00 |   |
| `asr.l_#_Dn` | 4 | 6.00 | 6.00 |   |
| `ror.l_#_Dn` | 6 | 7.00 | 7.00 |   |
| `lsl.l_Dx_Dn` | 6 | 7.00 | 7.00 |   |
| `roxl.l_Dn` | 12 | 13.00 | 13.00 |   |
| `mulu.w_Dn_Dn` | 28 | 30.00 | 30.00 | max  |
| `muls.l_Dn_Dn` | 44 | 46.00 | 46.00 | max (fiea none: Dn)  |
| `divu.w_Dn_Dn` | 44 | 46.00 | 46.00 | max  |
| `divs.l_Dn_Dn` | 90 | 92.00 | 92.00 | max  |
| `lea_d16(An)` | 2 | 6.00 | 5.00 |   |
| `lea_d8(An,Xn)` | 4 | 6.00 | 5.00 |   |
| `bra.w_taken` | 6 | 11.00 | 10.00 |   |
| `bra.s_taken` | 6 | 11.00 | 10.00 | skipped nop not run  |
| `beq.s_not` | 6 | 11.00 | 11.00 | Z clear, incl. nop 2  |
| `beq.w_not` | 6 | 11.00 | 10.00 |   |
| `bfextu` | 10 | 13.00 | 13.00 |   |
| `btst_#_Dn` | 4 | 6.00 | 4.00 |   |
| `bset_Dn_Dn` | 6 | 7.00 | 7.00 |   |
| `bsr_rts` | 15 | 32.00 | 30.00 | BSR 6 + RTS 9 (stack long on 16-bit port)  |
| `jsr_rts` | 13 | 32.00 | 30.00 | JSR 4 + jea (An) 0 + RTS 9  |
| `pea_(An)` | 4 | 11.00 | 11.00 |   |
| `dbf_loop8` | 54 | 107.00 | 85.00 | moveq 2 + 7x DBcc taken 6 + expired 10  |
| `delay_loop8` | 72 | 110.00 | 102.00 | Linux __delay: moveq 2 + 8x(subq 2+Bcc taken 6) + subq 2 + Bcc.B not taken 4  |


Summary of the baseline:
- Every register-to-register single-word instruction takes 3 to 4 clocks; the manual gives 2.
- Taken branches take 11 clocks against 6, and the Linux delay loop takes 13.75 clocks per pass against 8 (110/8).
- Only one instruction is faster than the manual: `CMPA.L Rn,An`, 3 against 4. That is a bug by the cycle-exact rule.

## Root causes (RTL evidence, GHDL waveform of a cached MOVEQ stream at WS0)

1. **Instruction issue loop of 3 clocks plus a hazard clock.**
   - The control unit asserts OW_REQ in START_OP. The decoder answers with a registered OPD_ACK one clock later
     (opcode_decoder HANDSHAKING).
   - The control unit then latches OW_RDY, goes to INIT_EXEC_WB, and only after that returns to START_OP and raises
     OW_REQ again (control.vhd OW_REQ, FETCH_DEC START_OP).
   - Minimum: 3 clocks per instruction.
   - For MOVEQ/EXT/SWAP/DBcc and the Dn-destination ALU group, FETCH_DEC also waits while `DR_IN_USE` is set by the
     previous instruction's writeback. This happens even when the new instruction only writes that register: MOVEQ
     has a write-after-write case only. That adds the 4th clock (MOVEQ, MOVE.L Dn,Dn, ADD, SUBQ, AND... all 4.00).
   - A 68030 issues these in 2.
2. **Opcode words reach the decoder pipe one per 2 clocks.**
   - `OPCODE_RD_I` (decoder P_BSY) is cleared asynchronously by OPCODE_RDY and set again on the next edge.
   - The bus interface serves a queue hit only when `OPCODE_RDY_I = '0'` (Q_HIT).
   - The I-cache itself delivers a whole long into the queue in one clock (IC_TAKE). So multi-word instructions and
     every refill after a change of flow pay 2 clocks per word. Examples: MOVE.L #imm 9 against 4, ADDI.L 10 against 6,
     LEA d16 6 against 2, BTST # 6 against 4.
3. **Branch restart.** BRA/Bcc taken takes 11 clocks against 6, and DBcc in a loop about 13 against 6.
   - The branch goes INIT_EXEC_WB, then SLEEP, then a flush.
   - About 3 clocks pass before the new OW_REQ.
   - Then the pipe needs two words (PIPE_RDY needs IPIPE_PNTR > 1 for level D), which at 2 clocks per word (cause 2)
     costs another 4.
4. **Single-word ALU ops in the EXEC_WB unit** (shifts, MUL/DIV, BFEXTU) are only 1-2 clocks above the manual. That is
   mostly the issue overhead of cause 1, not the ALU.

## F140 prototype (not merged; `F140_b2b_prototype.patch`, in docs/ for reference, not applied)

The prototype addresses cause 2:
- `OPC_RD_NEXT` from the decoder: in an OPCODE_RDY clock, the next word is wanted too if IPIPE_PNTR < 2 and there is
  no flush, exception or loop.
- `Q_HIT` serves it from the queue when the head matches PC_L + 2.

Results:
- MOVE.L #imm 9 → 7, ADDI.L 10 → 6 (manual), LEA d16 6 → 5, BTST # 6 → 4 (manual).
- Taken branch 11 → 10, DBF loop 107 → 85, delay loop 110 → 102.

Gates: `run_rtl.sh` fails two of them, so the prototype is not committed.
- `run_icache`, CIMODE=1: cases 2/9/10/11/21/25 fetch one more long of the loop line (prefetch count 6 → 8).
  The faster pipe drains the queue earlier, so the stream prefetches a further long past the loop's RTS.
  That is a change in bus-cycle placement.
- `prog_mmut`: some blocks get faster but block 2 gets slower (35.88 → 42.75).
- Everything else passed.

## Plan

1. Rework cause 2 so the queue refill threshold (PF_REQ_RAW, Q_CNT) is unchanged, so the bus placement stays as before.
   Reach the expected prefetch counts first, then the faster delivery.
2. Cause 1: OW_REQ for the next instruction in INIT_EXEC_WB, so ACK(N+1) arrives in the clock after INIT(N).
   - Interrupts and trace are triggered in INIT_EXEC_WB (INT_TRIG), so OW_REQ must stay off while an exception is
     about to be taken.
   - Drop the DR_IN_USE wait for pure write-after-write (MOVEQ, CLR Dn, MOVE to Dn with another source).
   - Then match the manual's 2 clocks.
3. Cause 3: start the target fetch when the branch resolves, and let PIPE_RDY take a level D instruction with one
   word when it is a single-word opcode.
4. Slow outliers (BSR/JSR/RTS, PEA, Scc, shifts), then the fast bug: CMPA.L Rn,An 3 → 4.
Each step needs the full `run_rtl.sh`, the `/workspace/simall` process(all) variant and a Gowin V1.9.12.03 build
(clk_cpu030 >= 16 MHz, timing_pairs).

## Progress log (overnight, UK time)

- 2026-11-04 00:10: F140 (back-to-back opcode read from the queue, fetch counts preserved: stale sequential prefetch is blocked while the decoder asks for an address the queue head does not match) plus F141 (early OW_REQ in INIT_EXEC_WB for register-only ops, gated by TRACE_MODE="00" and the new IRQ_HOT; MOVEQ no longer waits on an overwrite-only DR_IN_USE hazard; in the register file, a new in-use mark now wins over a release in the same clock). Both are uncommitted while run_rtl runs. Backup: /workspace/speedh/wip_f140_f141.patch.
- Harness (clocks/instr, manual / base / now): moveq 2/4/3, cmp.l 2/3/2.38, tst.l 2/3/2.38, move.l #imm 4/9/7, addi.l 6/10/6, lea d16 2/6/5, btst # 4/6/4, bra 6/11/10, bsr+rts 15/32/30, dbf_loop8 54/107/79, delay_loop8 72/110/101.
- Open bug: cmpa.l Dn,An is 3, but the manual says 4 (faster than the manual). CMPA is excluded from early issue. Step 4 will fix it.
- 2026-11-04 01:45 UK: WIP is safe on branch speed-wip (05f1121). The Gowin V1.9.12.03 build of F140+F141 (/workspace/bld141) gives clk_cpu030 20.069 MHz (f132: 20.869), clk32_core 33.885 MHz, 45892 LUT + 5330 ALU, timing_pairs rc=0, fs md5 5734c25d. The first run_rtl had one failure, prog_mmut: every block is faster, all still slower than the manual floors. expect_mmut.txt has been updated, and run_rtl plus simall are re-running.
- 2026-11-04 01:50 UK: F140+F141 gates PASS: run_rtl.sh (bus-error/restart F122-F131 included), the simall process(all) variant, and timing_pairs. Committed to speed.
  Harness clocks/instr (manual / base / F141):
  moveq 2/4/3, cmp.l 2/3/2.38, tst.l 2/3/2.38, move.l #imm 4/9/7, addi.l 6/10/6, lea d16 2/6/5, btst # 4/6/4,
  bra 6/11/10, bsr+rts 15/32/30, dbf_loop8 54/107/79, delay_loop8 72/110/101.
  Open bug: cmpa.l is 3, the manual says 4.
- 2026-11-04 01:55 UK: board step blocked. ssh linserver fails: linserver itself is offline on the tailnet (correction: not the PC). The bld141 bitstream is ready (impl/pnr/st_helper.fs, md5 5734c25d) and has passed timing_pairs. It has not been loaded. The board is unchanged: f132 in SRAM, f131 in flash.
- 2026-11-04 02:45 UK: F142 (CMPA Rn,An gets one extra START_OP clock; 3 -> 4 = manual, which removes the faster-than-manual bug). The harness shows no other change. Regressions run on a snapshot (/workspace/snap142), so source edits can continue. WIP is on speed-wip. linserver is still offline.
- Step 3 analysis: a taken Bcc goes START_OP -> INIT_EXEC_WB (ALU) -> SLEEP (condition) -> flush/PC load -> START_OP, then the target opcode comes from the cache: 10 clocks against the manual's 6. Getting to 6 needs the condition decided and the target fetch started in START_OP/INIT_EXEC_WB (BRA/BSR unconditional, Bcc when the CCR is not pending), with trace and IRQ handled as in F141 (IRQ_HOT).
- 2026-11-04 03:08 UK: F142 gates PASS (run_rtl incl. F122-F131, simall). Committed. cmpa.l is now 4 (manual 4). No harness row is faster than the manual.
- 2026-11-04 03:30 UK: F140-F142 build (/workspace/bld142, 62acb13): clk_cpu030 20.241 MHz, clk32_core 33.502 MHz, 46085 LUT + 5320 ALU, timing_pairs rc=0, md5 8a08cbd1.
- 03:33-03:47 UK board, SRAM load: EmuTOS 1.4 boots to the desktop (it sees 16 MB Alt-RAM), and floppy A: directory reads work. But the AUTO folder of lta1.st (TTRAM.PRG + LOOPTEST.PRG) shows no output, on both warm and cold boot.
  The same disk on f132 (reloaded to SRAM 03:48 UK) runs LOOPTEST from AUTO at once: 216684 / 557103 / 1117318 loops/s, as before.
  So **F140-F142 has a board-only regression** (AUTO programs fail silently, possibly a crash or immediate exit), and every sim gate missed it. It was not flashed.
  The board was left on f132 in SRAM, with f131 in flash. atarist.ini was restored to drive0=/sd/gbref.st.
  Next: find which change it is (F140 vs F141/F142). Options: board builds of F140 alone and F141 alone, or a sim of LOOPTEST.PRG/TTRAM.PRG under tb030 with ST-like wait states and interrupts (the MFP 200 Hz timer). Suspects: F141 early OW_REQ with IRQ_HOT (interrupt and trace timing on the board), and F140 Q_HIT next-word path with real bus wait states.
- 04:20 UK: new sim checks in sim/speed/irq/:
  - irqchk.s: a register-only instruction mix (every F141 early-issue op) with periodic level 4 + level 6 (MFP-style vector) interrupts, loop in ROM (cached) and in TT-RAM (32-bit, cached), WS1 + WSRND 2, 16 IRQ phases.
  - smc_tt.s / smc_st.s: code copied into cacheable RAM, CACR clear, run, new code, clear, run (Pexec-like).
  Baseline (838ef0c) and F142 give identical results in every case. **The board failure does not reproduce in sim yet.**
  The bisect build without F141 early issue (bld142n, EARLY_OW forced to '0') is running. The first try failed with a Gowin "License verification failed / server not responding"; a plain retry is building.
- 04:37 UK **bisect result**: the F142 build with the F141 early issue forced off (bld142n: clk_cpu030 / timing_pairs rc=0, 46091 LUT + 5331 ALU, SRAM) runs LOOPTEST from AUTO on a cold boot:
  ST-RAM 216684 loops/s (73.8 clk) in all three cache modes; TT-RAM caches off 557103 (28.7); TT-RAM I-cache and I+D 1204819 (13.3 clk/pass, f132: 1117318 = 14.3).
  So **the fault is in F141's early OW_REQ**, not F140 or F142 (the F140 queue path and the MOVEQ overwrite-only hazard change are in this build).
  F143 turns early issue off (EARLY_ISSUE constant). bld142n is logically the same as F143.
  The board is left on bld142n in SRAM, with f131 in flash. atarist.ini is restored to drive0=/sd/gbref.st.
  The F143 regressions (run_rtl + simall) are running.
  F141 root cause is still open. The sim IRQ checks pass, so suspects are board-only paths: the ST bridge FAST_HANDOFF / ST-RAM wait timing, a bus-error retry, MFP vectored interrupts on the real bridge, and TRAP/line-A/GEMDOS paths with an early OW_REQ while the next opcode is in ST-RAM.
- 04:40 UK: loopmode.s (DBcc loop mode with register-only bodies) added. F142 and F143 both pass it; an apparent F142 failure was a stale GHDL mcode bench (sources edited after the build). F143 regressions are running. F143 WIP is on speed-wip.
- 05:31 UK: F143 gates PASS (run_rtl incl. F122-F131, simall). Committed. Board build = bld142n (logically identical).
- 05:32 UK: F141 per-group board bisect started. Groups: A MOVEQ/EXG/SWAP/EXT, B register ALU, C Dn immediates, D MOVE/MOVEA Rn, E register shifts, F bit ops on Dn. Builds bld_abc (A+B+C early) and bld_def (D+E+F early), both from the F142 source.
- 06:27 UK: **bisect: bld_abc (groups A+B+C early, D+E+F off) FAILS** on the board (AUTO shows no output; desktop only). The fault is in A (MOVEQ/EXG/SWAP/EXT), B (register ALU) or C (Dn immediates). bld_def is building.
- 07:25 UK: Linux (linux68k30.st via AUTO bootstrap, lxa.st) on bld142n/F143 SRAM reaches the busybox prompt (~20 min): **Clocking 7.1MHz, BogoMips 1.79** (Calibration 8960 loops), f131: 6.6 MHz / 1.66. A real 16 MHz 030 gives ~3.95. drive0 restored to /sd/gbref.st and the TOS desktop confirmed.
- 07:33 UK: **bisect: bld_def (groups D+E+F early) PASSES** on the board: AUTO LOOPTEST runs on a cold boot (lta1.st), same numbers as F143 (ST 216684, TT off 557103, TT I/I+D 1204819). The fault is in A, B or C. Single-group builds bld_a / bld_b running (bld_c next).
- 08:20 UK: **bisect: the failing group is B** (register ALU: ADD/ADDA/ADDQ/SUB/SUBA/SUBQ/AND/OR/EOR/CMP/CLR/NEG/NEGX/NOT/TST with a Dn/An <ea>). Single-group builds, each timing_pairs rc=0, SRAM, cold boot with lta1.st: bld_a (A only) PASS, bld_b (B only) FAIL (desktop, AUTO LOOPTEST does not run), bld_c (C only) PASS; bld_def PASS.
  Sim does not reproduce B: 48 random group-B programs (grpb/gen.py: Dn/An ALU ops followed by An address use, Bcc on the flags, Scc, X-flag ops, TRAP #0; WS 0-2, WSRND, CIMODE 0/1, and 24 of them with periodic level 4 + level 6 interrupts, autovector and vector 30) write identical results on F143 and on the B-only core. Next: bld_b1 (ADD/SUB/AND/OR/EOR/CMP/ADDA/SUBA) and bld_b2 (ADDQ/SUBQ/CLR/NEG/NEGX/NOT/TST) are building.
- 09:00 UK: **bisect B: both halves fail on the board.** bld_b1 (ADD/SUB/AND/OR/EOR/CMP/ADDA/SUBA early) FAIL (desktop, no AUTO LOOPTEST); bld_b2 (ADDQ/SUBQ/CLR/NEG/NEGX/NOT/TST early) FAIL (AUTO does not run; FreeMiNT then panics "Bus Error" addr=$E1091C pc=$E0F89E sr=2300 ssr=0115). Both timing_pairs rc=0.
  The two halves share address arithmetic on An (ADDA/SUBA, ADDQ/SUBQ #,An, ALU with An source) and CCR-setting Dn ops; A (MOVEQ/EXG/SWAP/EXT), C (Dn immediates) and D (MOVE/MOVEA Rn) pass.
  grpb extended (An as index, (An)+/-(An), LEA/PEA/MOVEM/JSR (An) right after the An write, SP arithmetic, BSR, user mode with USP and interrupts); a label bug in gen.py (0x1fc rewritten) is fixed. 32 programs on the fixed generator are identical on F143 and the B-only core. The fault is not reproduced in the CPU-only bench.
  Board left on bld142n (F143) SRAM, drive0=/sd/gbref.st (read back), TOS desktop confirmed.
- 09:55 UK: **F144** (branch refill): the decoder starts no stream read behind a pending change of flow (COF_PEND, and COF_BLK from the BRA/BSR hand-over), which the flush used to dismiss and which delayed the target request two clocks; the bus interface takes the restart long from the instruction cache in the stream-restart clock (IC_MTAKE). Harness: bra.w/bra.s taken 10 -> 7 (manual 6), beq not taken 10 -> 9, bsr/jsr+rts 30 -> 29, dbf_loop8 79 -> 72, delay_loop8 102 -> 95; 83 rows: slower 72, equal 11, faster 0. Gates: run_rtl and the process(all) variant PASS except two expected-value updates: prog_mmut (every block 0.75-0.88 clock faster from the loop branch, all still far above the 11.7.2 figures) and run_icache case 17 (CIMODE=1 with wait states fetches one long less in the loop line: 6 instead of 8; accepted via expect_icache_ci1_f144.txt, cache results unchanged).
- 09:55 UK: **bisect B by addressing: Dn-only PASSES, An-involved FAILS** on the board. bld_bdn (group B with <ea>=Dn, no ADDA/SUBA) runs AUTO LOOPTEST; bld_ban (group B with <ea>=An or ADDA/SUBA) does not (desktop only). timing_pairs rc=0 for both. The F141 fault is early issue after an instruction that reads or writes an address register by register-direct <ea> (ADDA/SUBA, ADDQ/SUBQ #,An, ADD/SUB/CMP An,Dn, TST An). MOVEA Rn (group D) passes.
- 11:00 UK: **F144 board PASS**: Gowin build bld144 (F143 + F144) clk_cpu030 20.720 MHz, clk32_core 36.328 MHz, 46278 LUT + 5326 ALU, timing_pairs rc=0. SRAM, cold boot: AUTO LOOPTEST ST 216684 / TT off 557103 / **TT I-cache and I+D 1307189 loops/s** (F143: 1204819, +8.5%, 12 clk/pass); TOS desktop with gbref.st. Not flashed.
- 11:00 UK: **bisect An: the fault is ADDQ/SUBQ #,An alone.** bld_aq (only ADDQ/SUBQ with An destination early) FAILS (desktop, no AUTO); bld_aa (only ADDA/SUBA early) PASSES. Both timing_pairs rc=0. Not reproduced in sim: grpb weighted to ADDQ/SUBQ An (FOCUS=1, 24 programs, user mode, interrupts), a directed ADDQ/SUBQ An + TRAP #0/#1/line-A test (WS 0/1/3, CIMODE 0/1), and the whole run_rtl suite on the B-early core (only prog_mmut differs: the F144 expected values) are all clean. Differences of ADDQ/SUBQ An from ADDA/SUBA in the control unit to check next: quick data from BIW_0(11:9) and the size from BIW_0(7:6) (word ADDQ to An is long), UPDT_CC=0 for An, AR_SEL_WR_1 from BIW_0(2:0).

## Broad harness, F143 (EARLY_ISSUE=false), 2026-11-04

Summary: 83 rows: slower 72, equal 11, faster 0.
Values are clocks per instruction, WS0 bench, I-cache warm. ~ = manual figure estimated. The bench is a 16-bit port at ~4 clocks per bus cycle, so memory-operand rows are not directly comparable (the manual assumes 2-clock 32-bit cycles).

| Test | Manual | F143 | Ratio |
|---|---|---|---|
| `nop` | 2 | 3.00 | 1.50 |
| `moveq` | 2 | 3.00 | 1.50 |
| `move.l_Dn_Dn` | 2 | 4.00 | 2.00 |
| `movea.l_Dn_An` | 2 | 3.00 | 1.50 |
| `move.w_Dn_(An)` | 3 | 7.00 | 2.33 |
| `move.w_(An)_Dn` | 5 | 10.00 | 2.00 |
| `move.w_Dn_(An)+` | 3 | 7.00 | 2.33 |
| `move.w_(An)+_Dn` | 5 | 10.00 | 2.00 |
| `move.w_Dn_-(An)` | 4 | 7.00 | 1.75 |
| `move.w_d16(An)_Dn` | 6 | 12.00 | 2.00 |
| `move.w_Dn_d16(An)` | 4 | 9.00 | 2.25 |
| `move.w_d8(An,Xn)_Dn` | 8 | 12.00 | 1.50 |
| `move.l_#imm_Dn` | 4 | 7.00 | 1.75 |
| `add.l_Dn_Dn` | 2 | 4.00 | 2.00 |
| `add.w_(An)_Dn` | 5 | 10.00 | 2.00 |
| `add.w_Dn_(An)` | 6 | 14.00 | 2.33 |
| `adda.l_Dn_An` | 2 | 4.00 | 2.00 |
| `adda.w_Dn_An` | 4 | 4.00 | 1.00 |
| `cmp.l_Dn_Dn` | 2 | 3.00 | 1.50 |
| `cmpa.l_Dn_An` | 4 | 4.00 | 1.00 |
| `addq.l_Dn` | 2 | 4.00 | 2.00 |
| `subq.l_Dn` | 2 | 4.00 | 2.00 |
| `addi.l_Dn` | 6 | 6.00 | 1.00 |
| `and.l_Dn_Dn` | 2 | 4.00 | 2.00 |
| `eor.l_Dn_Dn` | 2 | 4.00 | 2.00 |
| `or.l_Dn_Dn` | 2 | 4.00 | 2.00 |
| `clr.l_Dn` | 2 | 4.00 | 2.00 |
| `neg.l_Dn` | 2 | 4.00 | 2.00 |
| `not.l_Dn` | 2 | 4.00 | 2.00 |
| `ext.l_Dn` | 4 | 4.00 | 1.00 |
| `swap` | 4 | 4.00 | 1.00 |
| `tst.l_Dn` | 2 | 3.00 | 1.50 |
| `scc_Dn` | 4 | 4.00 | 1.00 |
| `lsl.l_#_Dn` | 4 | 6.00 | 1.50 |
| `asl.l_#_Dn` | 6 | 7.00 | 1.17 |
| `asr.l_#_Dn` | 4 | 6.00 | 1.50 |
| `ror.l_#_Dn` | 6 | 7.00 | 1.17 |
| `lsl.l_Dx_Dn` | 6 | 7.00 | 1.17 |
| `roxl.l_Dn` | 12 | 13.00 | 1.08 |
| `mulu.w_Dn_Dn` | 28 | 30.00 | 1.07 |
| `muls.l_Dn_Dn` | 44 | 46.00 | 1.05 |
| `divu.w_Dn_Dn` | 44 | 46.00 | 1.05 |
| `divs.l_Dn_Dn` | 90 | 92.00 | 1.02 |
| `lea_d16(An)` | 2 | 5.00 | 2.50 |
| `lea_d8(An,Xn)` | 4 | 5.00 | 1.25 |
| `bra.w_taken` | 6 | 10.00 | 1.67 |
| `bra.s_taken` | 6 | 10.00 | 1.67 |
| `beq.s_not` | 6 | 10.00 | 1.67 |
| `beq.w_not` | 6 | 10.00 | 1.67 |
| `bfextu` | 10 | 13.00 | 1.30 |
| `btst_#_Dn` | 4 | 4.00 | 1.00 |
| `bset_Dn_Dn` | 6 | 7.00 | 1.17 |
| `bsr_rts` | 15 | 30.00 | 2.00 |
| `jsr_rts` | 13 | 30.00 | 2.31 |
| `pea_(An)` | 4 | 11.00 | 2.75 |
| `dbf_loop8` | 54 | 79.00 | 1.46 |
| `delay_loop8` | 72 | 102.00 | 1.42 |
| `move.l_(An)_Dn` | 5 | 14.00 | 2.80 |
| `move.l_Dn_(An)` | 3 | 11.00 | 3.67 |
| `move.w_(An)_(An)` | ~7 | 14.00 | 2.00 |
| `move.w_abs.w_Dn` | ~5 | 12.00 | 2.40 |
| `move.l_d16(An)_d16(An)` | ~9 | 24.00 | 2.67 |
| `movea.w_(An)_An` | 5 | 10.00 | 2.00 |
| `add.l_(An)_Dn` | 5 | 14.00 | 2.80 |
| `add.l_d16(An)_Dn` | 6 | 16.00 | 2.67 |
| `add.l_Dn_d16(An)` | ~7 | 22.00 | 3.14 |
| `cmp.w_(An)_Dn` | 5 | 10.00 | 2.00 |
| `cmpi.w_#_Dn` | 4 | 4.00 | 1.00 |
| `cmpi.l_#_Dn` | 6 | 6.00 | 1.00 |
| `tst.w_(An)` | 5 | 10.00 | 2.00 |
| `clr.w_(An)` | ~4 | 7.00 | 1.75 |
| `clr.l_-(An)` | ~5 | 11.00 | 2.20 |
| `and.w_#_Dn` | 4 | 4.00 | 1.00 |
| `ext.w_Dn` | 4 | 4.00 | 1.00 |
| `lea_(An)` | 2 | 4.00 | 2.00 |
| `lea_abs.w` | ~4 | 5.00 | 1.25 |
| `pea_d16(An)` | ~5 | 11.00 | 2.20 |
| `movem.l_4r_to_(An)` | ~12 | 37.00 | 3.08 |
| `movem.l_(An)_to_4r` | ~16 | 43.00 | 2.69 |
| `mulu.w_#_Dn` | ~30 | 33.00 | 1.10 |
| `lsr.w_#_Dn` | 4 | 6.00 | 1.50 |
| `asl.w_Dx_Dn` | ~8 | 9.00 | 1.12 |
| `bne.s_taken` | 6 | 7.00 | 1.17 |

## F147-F156: two-word decode, the TT-RAM I-cache hang and its fix (2026-11-05 to 2026-11-09)

- **F147/F148 (a8dd216, 40f939b): two-word opcode delivery.** After an I-cache restart (IC_MTAKE) the first queue hit
  delivers two words in one clock (OPCODE_RDY_2, Q_HIT2, decoder pipe fill 0->2 / 1->3, fetch offset +2 words).
  Every sim passed, but on the board LOOPTEST hung at the first TT-RAM I-cache-on test, and FrontBench from TT-RAM
  gave a white screen. ST-RAM runs (cache-inhibited) and all caches-off runs were fine.
- **F149-F154 (Grok chat, 2026-11-05): guard attempts, none fixed it.** F149 RESTART_PEND/RESTART_ADR guard plus the
  `F147_TWO_WORD` switch (0f101e0 = F149 with the switch off: F145 numbers exactly). F150 Q_CNT=2/INFL=0, F151 one-shot
  after IC_MTAKE, F152 one-shot only while PIPE_FULL=0, F153 decoder always takes both words. All still hung. F154 was
  an ADR_SKEW diagnostic (LED, then UART heartbeat): black screen, silent serial. The address-skew theory was later
  ruled out (the addresses are right in the waveform, see below).
- **F155 (a356d19): known-good restore.** The HDL/build tree is back to 0f101e0 (two-word off), handoff docs kept.
  Board: LOOPTEST ST 216684 x3, TT caches off 557103, TT I-cache 1307189, I+D 1307189. Build: clk_cpu030 19.181 MHz,
  clk32_core 34.847 MHz, 46203 LUT + 5317 ALU.
- **Root cause (db9354c, sim only).** New bench `sim/speed/irq/run_lt_tt.sh` + `lt_tt.s`: LOOPTEST's delay loop in the
  cacheable TT port with periodic level 4/6 interrupts. With two-word on, it hangs exactly like the board. The
  interrupt's RTE goes to REFILL_PIPE; the refill hits the I-cache and gets two words in one OPCODE_RDY strobe. The
  exception handler's PIPE_STATUS (exception_handler.vhd ~850-870) counted strobes and needs 3, but 3 words came in 2
  strobes, so PIPE_FULL never set: REFILL_PIPE forever, BUSY_EXH stuck, no OW_REQ, no interrupts, no bus cycles.
  Older benches missed it: `f147_icache_stress.s` has no interrupts, `irqchk.s` never turns the I-cache on.
  Details: `handoff/FINDING_F155_ICACHE_HANG.md`.
- **F156 (a54a611): fix.** PIPE_STATUS counts words (OPCODE_RDY_2 = two), so the pipe is full on the clock the third
  word arrives, same timing as before. PIPE_CNT (the refill ADR_OFFSET) follows. OPCODE_RDY_2 is wired to the
  handler (pkg/top). `F147_TWO_WORD := true`. expect_mmut re-pinned to the two-word values (all above MC68030UM 11.7.2).
  Sim: run_lt_tt all passes; run_rtl, irq/smc/loopmode and grpb same as F155.
  Build (Gowin V1.9.12.03): clk_cpu030 20.401 MHz, clk32_core 34.731 MHz, 46537 LUT + 5352 ALU, timing_pairs rc=0.

Harness clocks/instruction (I-cache warm, WS0):

| Test | Manual | F155 | F156 |
|---|---|---|---|
| bsr_rts | 15 | 29 | 28 |
| jsr_rts | 13 | 29 | 28.5 |
| dbf_loop8 | 54 | 72 | 69.5 |
| delay_loop8 | 72 | 94 | 90.5 |
| beq.s / beq.w not taken | 6 | 9 | 7 |
| bra.s / bra.w taken | 6 | 7 | 7 |

Nothing is faster than the manual; every other harness test is unchanged from F155.

Board (F156, flashed 2026-11-09):

| Test | F155 | F156 |
|---|---|---|
| LOOPTEST ST-RAM (off / I / I+D) | 216684 | 216684 |
| LOOPTEST TT caches off | 557103 | 557103 |
| LOOPTEST TT I-cache on | 1307189 | 1428571 |
| LOOPTEST TT I+D on | 1307189 | 1418439 |
| FrontBench from TT-RAM (tts.st, frames) | 1234 | 1237 (level: run-to-run jitter is about +-6) |
| Linux BogoMIPS | 1.79 (previous best) | 2.13 (about 8.6 MHz-equivalent: 2.13 / 3.95 x 16) |

Board notes: build with Gowin V1.9.12.03 only. The programmer cable on linserver now scans at location 5777 (it
changes; always rescan). HDMI capture is on Gaming-Laptop: `ffmpeg -rtbufsize 512M -f dshow -i video="C1-2 USB3 Video"
-ss 3 -frames:v 1 -update 1` (the first frame without `-ss 3` is black). `lxa.st` on the SD card is the autoboot
Linux image (AUTO\ZBOOT.PRG); BogoMIPS scrolls off, so record at 1 fps and pick the "Calibrating delay loop" frame.

Next steps, in order:
1. The issue loop: register-to-register ops take 3 clocks against the manual's 2 (MOVEQ, MOVE.L Dn,Dn, ADD...).
2. The taken-branch / change-of-flow restart: 11 clocks against 6 before the speed work (BRA is 7 in the harness now;
   BSR+RTS 28 against 15).
Still open: the SD write path bug (F132 on branch `sd-write`, awaiting review), NetBSD, the `sdram64` rebase.

## Roadmap: future ground-up 030 core

Decision (David, 2026-11-04): push the current WF68K30L core as far as possible first. Once a functioning Falcon exists, if the CPU still lags, a separate project will build a brand-new drop-in, cycle-exact 68030 core.
- It uses the lessons learned here (prefetch queue/COF handling, early issue hazards such as the F141 group B board failure, IRQ_HOT gating, bus-error restart F122-F131) and the MC68030UM (section 11 timings, bus protocol) as the oracle.
- It must be a drop-in replacement: same top-level ports and ST/TT bridge interface as WF68K30L.
- Keep the speed harness reusable as its test bench: `hdl/cpu030/sim/speed` (tests.txt, gen.py, runall.sh, the broad timing table vs the manual), `sim/speed/irq`, `sim/speed/grpb` (random differential test) and `sim/rtl/run_rtl.sh`.

## Planned steps: deeper pipelining (approved by David, 2026-11-04)

Order: after the F141 An-involved early-issue fault is found and fixed. Every step keeps all cycle counts at or above MC68030UM section 11 (never faster than the manual; the broad harness table must stay at faster 0), and passes run_rtl, the process(all) variant, grpb, the Gowin build with timing_pairs (clk_cpu030 >= 16 MHz) and the board check before it is committed.
1. **ALU result forwarding**: an instruction that reads a register written by the previous ALU instruction takes the ALU result directly instead of waiting for the register-file writeback (DR/AR_IN_USE stall removed for the forwarded case). An registers included only after the F141 An fault is understood.
2. **Decode-ahead**: decode the next operation word (and determine its extension-word count/INSTR_LVL) while the current instruction executes, so START_OP of the next instruction does not wait on decode; extension words are taken from the pipe as soon as they are present.
3. **Overlap of register-only instructions with pending write bus cycles**: as the 68030 bus controller, a posted operand write may run while following register-only instructions execute; the next memory access waits for the write as now. Bus-error/restart semantics (F122-F131) must be unchanged.

### F141/F143 ADDQ/SUBQ #,An root cause: board trace notes (2026-11-04 11:25 UK)
- The board ROM is EmuTOS 1.4 (etos256uk.img), not TOS 2.06. The B2 MiNT panic PC $E0F89E had been read
  against the wrong image. Its SSR $0115 decodes as a byte write (FC5) to ROM $E1091C.
- bld_aq + DIAG_TRACE (debug only: cpu_trace trigger on an address-error/illegal exception or any write to
  $E00000-$EFFFFF) caught only EmuTOS's deliberate CPU probe (illegal $7300 at $E0A536 behind `subq.l #4,sp`).
  The frame was stacked at the correct SP, so it is not the fault. No ROM write and no address error were seen
  in the LOOPTEST failure: AUTO programs are skipped silently and nothing crashes.
- Debug builds need DIAG_HEARTBEAT (and DIAG_DUMP); without it diag_go = 0 and the trace never transmits.
- Sim: early issue saves no cycles in tb030 unless the I-cache serves the stream (CIMODE=1, code at $FD0000).
  Earlier grpb runs did not exercise the hazard window. With I-cache, a supervisor `addq #6,sp; trap` test saves
  18 clocks and is still correct; no AR mark/UNMARK collision is seen.
- Next: trace trigger at the EmuTOS AUTO loop body ($E01656) to tell a failing Fsfirst from a failing Pexec/program.
- 2026-11-04 12:10 UK: the AUTO loop finds LOOPTEST (Fsfirst d0=0 at $E01656, trace build aqt3). The trace build aqt4
  (bld_aq CPU logic + DIAG_TRACE/HEARTBEAT, PC trigger $E0166A, which never fired: the trace PC field does not show
  every instruction address) ran LOOPTEST on 3 of 3 cold boots with bld144's numbers. The original bld_aq failed
  2 of 2 cold boots the same day. The same early-issue logic passes or fails per place-and-route, every time:
  suspect a timing/CDC path that timing_pairs does not cover (or a power-up value), not a pure logic error. This
  fits sim never reproducing it. Next: compare the bld_aq and aqt4 timing reports and unconstrained/async paths
  around OW_REQ/opword acknowledge, IC_MISS_LK and the bus-interface handoff.
- 2026-11-04 15:40 UK F145: early issue on again except ADDQ/SUBQ #,An (a workaround from an external review; the
  root cause of the bld_aq failure is not explained). Sensitivity lists completed (control EXEC_WB_DEC MV_RW_WB,
  exception handler EX_P_MMUCFG, mmu P_PINS BM_CNT).
  run_rtl PASS; irq suite and grpb (I-cache on/off) identical to F143.
  Build: clk_cpu030 21.312 MHz, clk32_core 33.902, 46160 LUT + 5322 ALU, timing_pairs PASS.
  Board (SRAM): AUTO LOOPTEST 3/3 cold boots, ST 216684, TT off 557103, TT I/I+D 1307189 (same as F144; the LOOPTEST
  loop is not register-only). Linux: BogoMIPS 1.95 (lpj 9792), F143 was 1.79 (8960).
  Brief-format index after DIVUL/MULS/MULU.L/BFEXTU/BFEXTS/BFFFO/DIVS.W/DIVU.W (lea/pea/move d8(An,Dn)) matches the
  padded reference at WS 0/1/3/7 on F143 and F145: the external claim is not reproduced.
- 2026-11-04 17:30 UK, timing gaps (sim harness, I-cache warm, WS=0), F145 baseline:
  BSR.W+RTS 29, JSR (An)+RTS 29 (manual 13-15); LEA (d16,An) 5 (manual 2); LEA (An) 4; MOVEM.L 4 regs to (An) 37,
  (An) to 4 regs 43 (manual ~12-16).
  * BSR/JSR+RTS and MOVEM: each 16-bit bus cycle takes 4 clocks in tb030 (that is ~16 of BSR+RTS's 29 and ~32 of
    MOVEM's 37). The rest is change-of-flow refill: 16 bus-idle clocks from the RTS's last read to the next push,
    and it is not an SP hazard (padding after BSR adds its full cost; NOP 3, BRA.W 7, JMP 9).
    Fixing it needs a bus-interface rework (cycle length) plus faster COF refill: skipped as a large rework.
  * LEA (d16,An): START_OP > FETCH_DISPL > SWITCH_STATE (the registered ADR_EFF calculation clock) > INIT_EXEC_WB.
    Removing a state needs a combinational EA path into the An write (Fmax risk): skipped.
  * F146 (not committed): LEA (An)/(d16,An) in F141 EARLY_OW gave LEA (An) 4 -> 3 clocks (d16 unchanged).
    irq and grpb were identical to F145; build 19.561 MHz, 46123 LUT + 5328 ALU, timing_pairs PASS; AUTO LOOPTEST
    passed 2/2. But Linux panicked early ("Attempted to kill the idle task") where F145 boots: dropped. The early-
    issue class of bug again (cf. ADDQ/SUBQ #,An, F143): real-board-only, sim does not catch it.
- 2026-11-04 17:40 UK, bus-cycle check: the 4-clock 16-bit cycle comes from the bench, not the CPU.
  tb030.vhd:171 waits 2+WS clock edges after AS before driving DSACK. With 1+WS (scratch copy only) the CPU runs
  3-clock async cycles (MC68030UM minimum); BSR.W+RTS 29 -> 25 and MOVEM.L 4 regs to (An) 37 -> 29.
  So bus_interface S0-S5 placement and handoff are fine; on the board the ST bridge sets the cycle length legitimately.
  MOVEM's remaining gap is mostly the 16-bit port (8 cycles x 3); the manual's 12-16 assumes a 32-bit port.
  Real CPU waste left: change-of-flow refill, about 13 internal clocks per BSR+RTS pair beyond 4 x 3 bus clocks
  (manual about 3). Plan (not small): (1) RTS/JMP/BSR should start the target fetch from the I-cache in the clock the
  target is known (extend the F144 IC_MTAKE path, bus_interface ~930-945 and 1400-1415, to RTS's operand-read end),
  (2) skip the decoder P_BSY/COF_BLK stall once the target long is queued (opcode_decoder ~245-300),
  (3) allow START_OP decode in the clock IPIPE becomes valid after the flush (control START_OP OPD_ACK wait).
  Estimated 150-300 lines across 3 files, plus board risk like F141/F146 (early-issue bugs seen only on the board).
  Optional bench change: tb030 DSACK at 1+WS to model 3-clock async cycles. That would rebase all harness numbers,
  so do it as its own step.
- 2026-11-04 18:10 UK, F147 refill rework, measured per clock (debug prints in a scratch copy, BSR.W+RTS loop, I-cache warm):
  flush (INIT_EXEC_WB) at t; t+1 Q_MISS/IC_MISS_LK/IC_MTAKE loads the target long from the I-cache (step (a)
  already done by F144); t+2 OPCODE_RDY (registered) to the decoder; t+3 IPIPE_PNTR 0->1; t+4 1->2, PIPE_RDY;
  t+5 OPD_ACK (registered), START_OP decodes the target. So 5 clocks per change of flow, 2 per BSR+RTS pair.
  RTS also waits about 6 clocks for BSR's push write-back before its stack read (bus serialisation, legitimate).
  What is left (none of it a small contained change):
  (b) the decoder takes one opcode word per clock (F140 OPC_RD_NEXT): take two queued words in the clock after a
      restart (decoder IPIPE fill ~370-445, bus_interface Q_HIT/Q_NMATCH ~915-925). Saves 1 per COF.
  (c) OPCODE_RDY from IC_MTAKE in the same clock, and/or OPD_ACK combinational from PIPE_RDY. Saves 1-2 per COF,
      but adds a long combinational path (Fmax is 21.3 MHz against a 16 MHz floor) and is early-issue-like board risk.
  Stopped here for the token budget; no RTL changed (F145 unchanged).
- 2026-11-04 18:20 UK, step (b) sized and not started (token budget): opcode delivery is one registered 16-bit strobe
  (bus_interface OPCODE_RDY_I process ~1610-1640, Q_HIT/Q_NMATCH ~915-925). Two words per clock needs a second
  word/valid/fault port (bus_interface, top ~1355/1495/1906, pkg component), a two-word queue pop (Q_CNT, Q_ADR+4,
  Q_C) and decoder IPIPE fill transitions 0->2 and 1->3 with fault bits (opcode_decoder ~370-475).
  About 100-150 lines over 4 files. Do it in a fresh session; F145 is unchanged.
