> **Historical (ST-era record, retired 25 Nov 2026).** This note belongs to the ST/STE 68030 test bed and is kept as a dated record. It was true when it was written and may be out of date now. The current Falcon core and its status are on the [project front page](../../README.md) (build from **main**).

# F157: the 3-clock issue loop (9 Nov 2026)

**Branch:** `speed`. Phase A + the 2.25→2 pipe-rdy bubble are in RTL (`F157_PHASE_A`).
IRQ half-cycle cone is fixed and board-proven (`d353f03` F157m). Phase B is
F157n: combo RESULT + write in EXECUTE for ADD/SUB/AND/OR/ADDQ/SUBQ/ADDI/SUBI/
ANDI/ORI/EORI/EOR/CLR/NEG/NEGX/NOT Dn (board-proven, flashed). F157o
(`ae278ee`) adds same-edge operand forward so ADD-type is 2 clocks (UM 2):
`data_registers` muxes `DR_IN` onto `DR_OUT`/`DR_IDX_OUT` when the write
select matches, and START_OP may INIT on `F157_WR_EXEC`. NOP / `MOVE.L Dn,Dn`
/ CLR stay 2. Gowin/board of F157o is still pending; flash 0 is now F157q (`7c6b5e0`, programmed 07:55 Europe/London).

## Board gates (from F157o)

From F157o onward, a board-ready bitstream is gated with GEM desktop,
LOOPTEST (`lta1.st`), and a full GEMBENCH run (especially the display
tests). Do not use FrontBench (`tts.st` / TTSEL) as a required gate;
leave it for later. Flash only if those three pass. F157q is the
current flash fallback.

The goal was to issue register-to-register instructions in 2 clocks, matching
MC68030UM section 11 (I-cache case). F145 already raises `OW_REQ` in
`INIT_EXEC_WB` (`EARLY_ISSUE`, except ADDQ/SUBQ `#`,An). That is not enough:
MOVEQ / NOP stay at 3 clocks, MOVE.L / ADD.L / ADDQ stay at 4.

## What the third (and fourth) clocks are

A simple register op on this core is three exec-side states after it has been
decoded:

| Clock | `FETCH_STATE` | `EXEC_WB_STATE` | What happens |
|---|---|---|---|
| 0 | `START_OP` | (previous) | `OPD_ACK`; MOVEQ goes straight to `INIT_EXEC_WB` (no `DR_IN_USE` wait). |
| 1 | `INIT_EXEC_WB` | `IDLE` → `EXECUTE` | `ALU_INIT` latches operands. `ALU_REQ` is registered and rises on this edge (`P_BUSY` in `wf68k30L_alu.vhd`). Early `OW_REQ` is raised here. |
| 2 | `START_OP` (next) | `EXECUTE` | `ALU_REQ` is 1 for the whole clock. **`P_OUT` copies the ALU result into `RESULT` on this edge.** |
| 3 | `START_OP` / `INIT` (next) | `WRITEBACK` | `RESULT` is now valid. `DR_WR` / `CACR_WR` fire. `ALU_ACK` clears `ALU_BSY`. |

The next instruction’s `INIT_EXEC_WB` waits on `ALU_BSY`, so it cannot start
until clock 3 is over. Together with early `OW_REQ` that is still **3 clocks**
per MOVEQ.

A fourth clock appears when `START_OP` also waits on `DR_IN_USE`. MOVEQ skips
that wait (F141: overwrite-only). `MOVE.L Dn,Dn` and `ADD.L Dn,Dn` do not:
the dest register is checked via `DR_SEL_ADH_2`, so a write-after-write looks
like a hazard. That is the 4.00 in the F156 table.

`CMP` / `TST` have no `WRITEBACK` (`EXECUTE` → `IDLE`, `ALU_ACK` in the
`EXECUTE` clock). That is why F141 measured them at 2.38 rather than 3: they
only pay the issue handshake, plus an occasional pipe refill.

## Attempt 1: write in `EXECUTE` (wrong)

`F157_ISSUE2` folded `WRITEBACK` into `EXECUTE` for MOVEQ only: when
`ALU_REQ` was set, `NEXT_EXEC_WB_STATE` went to `IDLE` and `DR_WR` used a
`WB_CLK` that included that `EXECUTE` clock.

The speed harness then hung (`TIMEOUT`, `dbf d7,top` never expired, ~195
writes to `$3400`). A clock-by-clock dump of `FETCH_STATE`, `EXEC_WB_STATE`,
`ALU_REQ`, `ALU_ACK`, `DR_WR`, `DR_MARK_USED`, `UNMARK`, `OP_WB_I`, D7 and
CACR showed why.

Setup in `sim/speed/gen.py` is:

```
fcfff8  moveq #1,d7
fcfffa  movec d7,cacr
...
fd0016  moveq #1,d7
fd0018  top: move.w d7,$3400
...
fd003c  dbf d7,top
```

First MOVEQ write, folded into `EXECUTE` (`DR_IN1` is `ALU_RESULT`):

```
F157T D7=00000000 D0=00000000 CACR=00000000
      CACR_WR='0' DR_WR1='1' DR_IN1=XXXXXXXX OPSIZE_WB=long
      PC=00FCFFF8 BIW0=7E01 OPWB=moveq
```

The value written is **XXXXXXXX** (the previous `RESULT`, still unset). D7
becomes X. The following `movec d7,cacr` therefore writes X:

```
F157T D7=XXXXXXXX CACR_WR='1' DR_IN1=XXXXXXXX
      PC=00FCFFFA BIW0=4E7B OPWB=movec
```

CACR becomes `0000XXXX`, so the I-cache never enables. Later, after
`move.l #0x12345,d0`, the pre-loop `moveq #1,d7` writes the **stale** ALU
result `00012345` instead of 1:

```
F157T D7=XXXXXXXX D0=00000000 CACR=0000XXXX
      DR_WR1='1' DR_IN1=00012345 PC=00FD0016 BIW0=7E01 OPWB=moveq
```

`$3400` then counts `2345`, `2344`, `2343`, … — the low word of `0x12345`.
`dbf` is working; it is decrementing the wrong starting value. With
`MAXCLK=20000` that looks like a hang.

**Path that depends on `WRITEBACK`:** `P_OUT` in `wf68k30L_alu.vhd` (~1112):

```vhdl
P_OUT: process
begin
    wait until CLK = '1' and CLK'event;
    if ALU_REQ = '1' then
        RESULT <= ...;  -- MOVEQ uses OP2 & RESULT_OTHERS
    end if;
end process P_OUT;
```

`RESULT` (hence `DR_IN_1` / `DATA_IN_EXH` for CACR) is registered on the
**same** edge where `EXECUTE` has `ALU_REQ = '1'`. The register-file write
samples the old `RESULT`. `WRITEBACK` exists so the write happens one clock
later, when that register has updated.

`CACR_WR` itself is also qualified with `EXEC_WB_STATE = WRITEBACK`
(`wf68k30L_control.vhd`). Folding MOVEC (or accidentally folding it via an
out-of-range `BIW_0_WB(13 downto 12)` test — `BIW_0_WB` is only bits 11:0)
would skip the CACR write even with valid data. The MOVEQ-only fold did not
change MOVEC’s state; CACR failed because D7 was X, not because `CACR_WR`
was suppressed.

With `F157_ISSUE2` forced off, the same wiring restored F156 (`nop` 65 vs 41
→ 3.00). The switch is equivalent when down.

## Attempt 2: overlap next `INIT` with this `WRITEBACK` (correct data, still 3 clocks)

This keeps the write in `WRITEBACK` (when `RESULT` is valid) and tries to
start the next `ALU_INIT` in that same clock:

- `ALU_TRIG` may fire while `ALU_BSY = '1'` if `EXEC_WB_STATE = WRITEBACK`
  and the new `OP` is MOVEQ (MOVEQ does not read its destination, so a
  same-edge write + `ALU_INIT` does not need forwarding).
- `INIT_EXEC_WB` may leave for `START_OP` in that situation.
- `WRITEBACK` goes to `EXECUTE` rather than `IDLE` when `ALU_INIT_I = '1'`,
  so the next ALU is not dropped.
- `UNMARK` also fires on `WRITEBACK` → `EXECUTE`.

That sequence is functionally right:

```
WRITEBACK moveq: DR_WR1='1' DR_IN1=00000001   (correct)
movec WRITEBACK: D7=00000001 CACR_WR='1'        (cache on)
later:           CACR=00000001
dbf WRITEBACK:   D7=00000001 → DR_IN1=00000000
$3400 writes:    0001, then 0000, then FFFF
DONE marker at clk 344
```

It does **not** save a clock. Consecutive MOVEQs look like this (condensed):

```
INIT_EXEC_WB  EXEC=idle       ALU_INIT OW_REQ     → next START, next EXECUTE
START_OP      EXEC=execute    ALU_REQ  OPD_ACK=0  → next WRITEBACK
START_OP      EXEC=writeback  DR_WR    OPD_ACK=1  → next IDLE, next INIT
INIT_EXEC_WB  EXEC=idle       ALU_INIT            ← one clock after the write
```

`OPD_ACK` for the next MOVEQ arrives in the **writeback** clock, not the
execute clock. `FETCH` therefore enters `INIT_EXEC_WB` only after
`WRITEBACK` has already gone `IDLE`. The overlap condition (`FETCH` in
`INIT` while `EXEC` is in `WRITEBACK`) never holds.

Early `OW_REQ` is already raised in `INIT` of the current MOVEQ. The decoder
only asserts `OPD_ACK` when `OW_REQ = '1'` and `PIPE_RDY = '1'`. For a
level-D opcode `PIPE_RDY` needs `IPIPE_PNTR > 1`. Taking the current MOVEQ
pops one word, so the pipe often has a single word when the early request
is made. The next word arrives a clock later; `OPD_ACK` slips into
`WRITEBACK`. That is the same “one opcode word per two clocks” limit
described as cause 2 in `docs/SPEED_OVERHAUL.md` (F140).

So the remaining issue-loop beat is **not only** writeback occupancy. It is
writeback occupancy **plus** the pipe not being ready in time for the early
`OW_REQ` to be acknowledged during `EXECUTE`.

## Why ADD.L cannot reach 2 clocks without extra work

`add.l d1,d0` reads D0 (dest is a source) and writes D0. Back-to-back copies
are a read-after-write on D0.

If `ALU_INIT` of N+1 shares the clock edge with `WRITEBACK` of N, both the
register-file write and the ALU operand latch sample the **old** D0.
VHDL/hardware does not apply the write before the read on the same edge.
Getting the new value into that `ALU_INIT` is ALU-result forwarding, which
this attempt was not allowed to add as a workaround.

Ways to make ADD 2 clocks without a same-edge race:

1. Present `RESULT` during `EXECUTE` (see below) and write then; `ALU_INIT`
   of N+1 is the following clock and sees the written register.
2. Forward `RESULT` / `RESULT_INTOP` into the ALU operand mux when the
   next instruction reads the register being written.

## Concrete proposed design

Two pieces are both required for a 2-clock MOVEQ/MOVE.L stream. Neither is a
small, isolated control-unit fold.

### A. Keep the opcode pipe at two words during sequential issue

So that `OW_REQ` in `INIT_EXEC_WB` of N produces `OPD_ACK` in `EXECUTE` of N
(the next `START_OP` is one clock, not two). This is the F140 next-word /
queue-hit path, with the prefetch-count and board lessons from F140–F144
kept in mind. Without it, overlap of `INIT` with `WRITEBACK` never lines up.

### B. Either overlap `INIT` with `WRITEBACK`, or retiming `P_OUT`

**B1 (preferred if A is in place).** Leave `P_OUT` and the write in
`WRITEBACK`. During that clock, allow `ALU_INIT` of a following instruction
that does **not** read the register being written (MOVEQ, `MOVE.L D1,D0` as
a WAW on D0, not a RAW on D1). `WRITEBACK` → `EXECUTE` when `ALU_INIT_I`
is set; `UNMARK` on that transition; `ALU_TRIG` not blocked by `ALU_BSY`.
Attempt 2 is this design; it only needs A so that `FETCH` is actually in
`INIT` during `WRITEBACK`.

**B2.** Make `RESULT` valid in the `EXECUTE` / `ALU_REQ` clock — either
drive the write port from the already-combinational `RESULT_OTHERS` /
`RESULT_INTOP` (computed from operands latched at `ALU_INIT`), or register
`P_OUT` earlier — and then write in `EXECUTE`. That is what attempt 1
tried, without waiting for `P_OUT`. It would also let a following RAW
`ALU_INIT` happen the clock after the write (2-clock ADD) without a
forwarding mux. It lengthens the `EXECUTE` combinational path into the
register file and must be checked against `clk_cpu030 >= 16 MHz`.

Do not write in `EXECUTE` while `P_OUT` still updates `RESULT` on that
same `ALU_REQ` edge.

### Order, if this is taken up again

1. Prove A on its own (pipe ready at early `OW_REQ`) with the existing
   `expect_icache_*` prefetch counts and `sim/speed/irq/run_lt_tt.sh`.
2. Add B1 for MOVEQ, then `MOVE.L Dn,Dn` (WAW only). Measure the speed
   table: nothing faster than the manual. `ext.l` / `swap` / `scc` / `adda.w`
   / `cmpa.l` are already at the manual floor (4) and must not be included.
3. ADD/SUB/AND/OR/EOR.L and ADDQ/SUBQ to Dn: either accept 3 clocks without
   forwarding (still better than 4 if the `DR_IN_USE` WAW wait is removed
   only when the write has completed) or add B2 / explicit forwarding.
4. Leave ADDQ/SUBQ `#`,An out (F145 board). Do not touch Gowin version,
   constraints, or the board until the table, `run_rtl.sh`, `expect_mmut`
   and the irq cached-TT-RAM harness are clean.

## Phase A + bubble (implemented, sim-clean)

`F157_PHASE_A` in control, ALU, decoder and bus interface:

- Overlap next `INIT` with current `WRITEBACK` when `EARLY_OW` (`F157_OLAP`).
  Writes stay in `WRITEBACK`. `F157_ALU_FREE` replaces `ALU_BSY` waits in
  `INIT` so DBcc and the `others` arm cannot re-init. ALU_TRIG opens only
  during that overlap. ALU_REQ re-arms when ACK and INIT (same as MOVEM).
- After a level-D issue, `F157_NEED_REFILL` / `OPC_RD_NEXT` plus a Q_NMATCH
  `Q_HIT` clause fetch the next word without waiting for another OPCODE_RDY.
- **Bubble (2.25→2):** `PIPE_RDY` is true for a valid level-D opcode at
  `IPIPE_PNTR > 0`, with a consume path at `pntr = 1`. Not used for F-line
  (PMOVE vs UNIMPLEMENTED needs C) or MOVEC `4E7A`/`4E7B` (vs ILLEGAL needs C).
  A faulted D still waits for `pntr > 1` so the BERR SSW keeps `RC` and `RB`
  (`0x3005`). `P_STAGE` treats the next incoming word as stage C, not B.

Without the F-line/MOVEC guard, `pmove CRP` at `pntr = 1` was issued as an
F-line trap (`prog_slmmu` hung). Without the `P_STAGE` / faulted-D wait,
`prog_branch` stacked SSW `0x1005`/`0x2005` instead of `0x3005`.

### Speed table (I-cache, `/tmp/speed_f157a3.txt`)

Nothing faster than the manual. `empty=20`.

| op | manual | F156 | A+bubble |
|---|---|---|---|
| MOVEQ | 2 | 3.00 | **2.00** |
| MOVEA.L Dn,An | 2 | 3.00 | **2.00** |
| CMP.L Dn,Dn | 2 | 2.38 | **2.00** |
| TST.L Dn | 2 | 2.38 | **2.00** |
| NOP | 2 | 3.00 | 3.00 (no `EARLY_OW`) |
| MOVE.L / ADD / ADDQ / AND / CLR / NEG / NOT Dn | 2 | 4.00 | 4.00 (Phase B) |
| BSR+RTS | 15 | 28 | 28 |
| JSR+RTS | 13 | 28.50 | 28 |
| dbf_loop8 | 54 | 69.50 | 69 |
| delay_loop8 | 72 | 90.50 | 90 |

### Verification

- `run_rtl.sh` (`/tmp/sim030rtl_f157c`): chk/branch/cas2/mrmw/slmmu/frame/spwb/loop
  (DONE clk 40290), dcache, pmmu, mmucfg, xlate, pmop, xlate2, xlate3, df, prm all
  matched. I-cache `$5000` results unchanged; unused prefetch of the 16-byte loop
  line dropped 48→34 (same class of change as F144). Alternate lines in
  `expect_icache_ci{1,0}_f157.txt`. `expect_mmut.txt` nop calibration only:
  blk1 14.62→14.50, blk12 15.00→14.62; MMU blocks 2–11 unchanged.
- IRQ TT-RAM `/tmp/lt_tt_f157a3.log`: all four (asis/tw × WS 0/1) `done=1`,
  `d0=FFFFFFFF`.

## Morning summary (9/10 Nov 2026, Europe/London)

Phase A + the pipe-rdy bubble are in (`1deaaf7` F157a, then `e0dd090` F157b
MOVE dest WAW). MOVEQ/MOVEA/CMP/TST measure exact manual 2.00; NOP stays 3.00
until Phase B adds it to `EARLY_OW`. ADD/ADDQ/CLR/`MOVE.L Dn,Dn` stay at 4.00
until Phase B (implemented in the working tree, not committed).

F157a SRAM on the board was solid black (helper alive, Gowin .03, timing_pairs
clean, TMDS mapping unchanged). F156 SRAM immediately showed GEM; flash 0 was
not written.

That black screen is a real CPU bug, not (yet) placement. EmuTOS boot traces
diverge because `lsr.l #8,d0` in memcpy setup finished on the overlapping
`ALU_ACK` and wrote the unshifted count, so `dbf` copied for the byte count
instead of `count/256` and never reached video. Isolation: overlap-on hangs,
overlap-off matches F156; the bubble only moves mmut nop-cal. TOS 2.06 traces
were still in the timer-B poll and matched once `FFFA21` values were masked.

`7f06860` F157f (pushed to `origin/speed`) stops `ALU_REQ` re-arm on
shift/mul/div INIT+ACK. The memcpy reproduction and the EmuTOS boot then follow
the F156 path (E13AC2 18 writes, last PC E02E18). MOVEQ/CMP stay at 2.00.

HDMI_TESTPATTERN+ST_VIDEO=1 has no helper OSD, so a black capture after
`osd f12` does not prove missing HDMI sync. If F157f is still black on the
board after SRAM, treat placement/DDR/`clk_pixel` next.

`7f06860` was built on linserver in a clean worktree (`/home/dave/builds/f157f`)
with Gowin V1.9.12.03. Result: 46465 LUT + 5356 ALU, clk_cpu030 18.003 MHz,
clk32_core 35.063 MHz. `timing_pairs` failed (setup `clk_cpu030_n` →
`clk_cpu030` −2.775 ns, `IRQ_1_s0` → `EX_P_RTE_s9`; F157a was +0.503 on that
pair). The bitstream was **not** SRAM-loaded. The board stays on F156. No
seed sweep.

Phase B (uncommitted) boot traces match F156 (TOS identical; EmuTOS same path,
memcpy loop exits). `F157_WR_EXEC` does not cover shifts/mul/div/bitfield/BCD/
CHK2/CAS (those keep `RESULT_REG`). Isolated `prog_fidx` passes on F157f and
fails on Phase B (brief-format index results 0). `prog_mdx` also failing in
`run_rtl`. Do not commit Phase B until those are fixed.

`0ff7d9b` F157g registered the shift/mul/div class as `F157_REARM_OK` (OP is
issued in START_OP, one clock before ALU_INIT) so P_BUSY would not do the
12-way `OP_IN` compare. Gowin V1.9.12.03 in `/home/dave/builds/f157g`: 46430
LUT + 5364 ALU, clk_cpu030 19.654 MHz, clk32_core 37.128 MHz,
SHA256 `e4ff5412c4eba78b58ddd3957c93c911c1b195c5881cddb3ca9f3f89e6d5bffc`.
`timing_pairs` still failed (setup `clk_cpu030_n` → `clk_cpu030` −1.582 ns,
`IRQ_2_s0` → `EX_P_TRAPcc_s9`/CE; F157f was −2.775 on IRQ_1 → EX_P_RTE).
Detailed path: IRQ_2 → n113 → MOVEM_INH_WR → NEXT_FETCH_STATE → OP_SIZE →
ALU_OP1_IN → n3083 → EX_P_TRAPcc CE. Not SRAM-loaded.

`75a31c9` F157h (pushed) restores the F157a write condition (`ALU_ACK` and
`ALU_INIT`, `PHASE_A` makes the MOVEM compare constant-true) and assigns
`ALU_REQ <= F157_REARM_OK` so the qualifier is the D input, not extra AND on
the CE. memcpy lsrdbf2 still writes `$3408=0`; `prog_fidx` still writes A001.
Gowin of F157h (`/home/dave/builds/f157h`, 00:33 Europe/London, 10 Nov 2026):
46413 LUT + 5353 ALU, clk_cpu030 19.690 MHz, clk32_core 34.436 MHz,
SHA256 `af67b48f55358ed13ec8f53ee5afdd0d6e91811ae519d38be8386907120cc6d9`.
`timing_pairs` failed (−1.289 ns `IRQ_1_s0` → `PC_I_29`; EX_P_* no longer the
worst path on that pair). Not SRAM-loaded.

`65ebf29` F157i restored the F157a `ALU_REQ` re-arm and took register shifts
out of `EARLY_OW`. Gowin (`/home/dave/builds/f157i`, 00:53 Europe/London):
46454 LUT + 5356 ALU, clk_cpu030 18.824 MHz, clk32_core 34.707 MHz,
SHA256 `9c0fcff54347689f6a0d7ef46431bd2b16f6e43931f9946ac7ca6376af2aa9d5`.
`timing_pairs` failed worse (−4.726 ns `IRQ_1_s0` → `OP_16`). `EARLY_OW`
already includes `IRQ_HOT`; removing the shift term reshaped that cone. Not
SRAM-loaded.

`73e1533` F157j (pushed) puts shifts back in `EARLY_OW`, keeps the F157a
P_BUSY re-arm (`ALU_REQ_Q`), and drives `ALU_REQ` low while `SHIFT_STATE=RUN`
or `DIV_STATE` is INIT/CALC. memcpy `$3408=0`; `prog_fidx` A001. Gowin started
in `/home/dave/builds/f157j` (~01:00 Europe/London, 10 Nov 2026). Board stays
on F156.

Gowin of F157j (01:11 Europe/London): 46256 LUT + 5360 ALU, clk_cpu030
18.743 MHz, clk32_core 34.902 MHz, SHA256
`3aa274b6d3c0d3412f8254c5510d82f3056f21cf837dfc50c6c61d9ecbc59ca5`.
`timing_pairs` failed (−2.444 ns `IRQ_1_s0` → `P_SHFT_CTRL.BIT_CNT_0`).
Tapping `SHIFT_STATE` on `ALU_REQ` pulled the shifter into the IRQ cone.
Not SRAM-loaded.

`73e1533` successor F157k (pushed; check `git log -1`) registers
`F157_MC_HOLD` from `SHFT_LOAD`/DIV INIT and drives
`ALU_REQ <= ALU_REQ_Q and not F157_MC_HOLD`. Gowin started in
`/home/dave/builds/f157k` (~01:16). Board stays on F156.

Gowin of F157k (`/home/dave/builds/f157k`, 01:27 Europe/London): 46370 LUT +
5356 ALU, clk_cpu030 18.572 MHz, clk32_core 33.167 MHz, SHA256
`9ff29fe4f0153e25d91c81675131e130b4425a6f6581657c70a594eb8a822c98`.
`timing_pairs` failed (−2.733 ns `IRQ_1_s0` → `F_CUR_15`). Not SRAM-loaded.
Closest fail so far is F157h (−1.289 ns). F157i showed `EARLY_OW` (it already
includes `IRQ_HOT`) must not be edited to exclude shifts.

`58dc31c` F157l decodes `IRQ_LVL7` / `IRQ_GT_MASK` / `IRQ_HOT` on the same
`CLK_F` edge that loads `IRQ`. Gowin (`/home/dave/builds/f157l`, 01:52
Europe/London): 46360 LUT + 5357 ALU, clk_cpu030 20.848 MHz, clk32_core
35.617 MHz, SHA256
`db8a2e074f437b6845521b91de7a79bb205236debac9116d423addeb61418d5f`.
`timing_pairs` failed (−1.096 ns `IRQ_HOT` → `EX_P_DIVZERO`). Not loaded.

`d353f03` F157m (pushed) is a rising-edge copy `IRQ_HOT <= IRQ_HOT_N`.
PENDING still uses the `CLK_F` flags, so interrupt recognition stays
cycle-identical to F156/F157a (lt_tt WS=0 iack=158, ticks 22/13/13/13).
ALU remains F157h (`ALU_REQ <= F157_REARM_OK`). Gowin
(`/home/dave/builds/f157m`, 02:08 Europe/London): 46361 LUT + 5357 ALU,
clk_cpu030 19.845 MHz, clk32_core 35.231 MHz, SHA256
`ee720b4ac2eaa6048b0ee371cafb37dd15ee4fc51440d07ec826c6662bf2ed26`.
`timing_pairs` PASS; `clk_cpu030_n` → `clk_cpu030` +7.484 ns (was +0.503
at F157a, negative on F157f–l). SRAM-loaded 02:10 (cable 5777, `--run 2`)
and flashed 02:14 (`--run 53`, then `--run 1`). GEM desktop on both
captures (`/tmp/f157m_sram.png`, `/tmp/f157m_flash.png`). Copy saved as
`/home/dave/fpga_bitstreams/st_helper_f157m.fs`. F156 fallback kept.
Phase-A-lite (olap_off + bubble only) was not needed.

## F157n Phase B (10 Nov 2026)

C2/C4 root cause was not F97 index UNMARK. With EXECUTE writes, `or
F157_WR_EXEC` in START_OP Dn let the next `ALU_INIT` share the write edge,
so the ALU latched the old Dn (`add.l d1,d0` saw 2 not 3; LSL wrote 0x10;
EA 0x2010). The bypass is gone. `INDEX_LIVE` is used at `STORE_ADR_FORMAT`
for a Dn index. Isolated `prog_fidx`/`prog_mdx` match on WS 0/1/3/7.

`run_rtl` (`/tmp/run_rtl_pb2.log`): no new FAIL keys vs F157a/l. No
fidx/mdx/chk/branch/shift FAILs. `prog_loop` WS=5 DONE at clk 40290.
`FAIL run_icache` remains on CIMODE=1 (CIMODE=0 passed). `FAIL prog_mmut`
blk1 14.00 … blk12 14.12 (same numbers as the earlier unfixed Phase B;
F157c/expect is 14.50…14.62). Many PMMU/dcache keys that failed on F157a
passed here.

lt_tt vs F157m: I+D delay-loop ticks 18 vs 19 because SUBQ writes in
EXECUTE (ticks are level-6 counts during `subq/bcc`, not IRQ latency).
TOS/EmuTOS data-side match F156 (timer masked); EmuTOS memcpy E13AC2 n=18
$7DC–$7FE, last PC E02E18.

Focused speed: nothing faster than the UM. nop/moveq/move.l/cmp/clr 2.00;
add/addq/subq/and/or/eor/neg/not 3.00 (were 4.00). The last ADD clock is
a later operand-forward change, not the unsafe INIT bypass.

The remaining `run_rtl` FAILs vs the old expect were timing-only (10 Nov
2026, `50665d5`). `run_icache` CIMODE=1: `$5000` result words identical,
only prefetch/fetch counts shifted (`expect_icache_ci1_f157.txt`).
`prog_mmut`: blk1/12 −0.50 because NOP is now 2 clocks; MMU blocks 2–11
each −2 clocks with identical inter-MMU deltas (`expect_mmut_f157n.txt`).
Not a cache or PMMU functional fault.

## F157o operand forward (10 Nov 2026)

`ae278ee` (pushed). `wf68k30L_data_registers.vhd` forwards `DR_IN_1/2`
onto `DR_OUT_1/2` and `DR_IDX_OUT` on the write edge (LONG/WORD/Byte,
using the registered write pointer `DR_SEL_WR_I*`). The ADD-type Dn
START_OP arm again allows `INIT` when `F157_WR_EXEC = '1'`, now safe
because ALU_INIT and the index path see the new value.

Gates (GHDL): add/addq/subq/and/or/eor/neg/not 2.00; nothing faster than
the UM; `lsl.l #2` still 6.00. `prog_fidx` all WS PASS. `run_rtl` PASS
(`/tmp/run_rtl_o.log`, `prog_loop` 40290, mmut matches
`expect_mmut_f157n.txt`). TOS boot exact F156/pb2 (8946 events). EmuTOS
exact pb2 (34628 events); F156 has the same +6 tail writes as Phase B.
lt_tt matches F157n (iack 161, ticks 22/13/12/13 and 248 / 3C/1B/1C/1B).

Two Gowin V1.9.12.03 builds were not loaded (no seed sweep):

- `ae278ee` (wide `DR_OUT` forward), finished 04:28 Europe/London:
  `timing_pairs` FAIL setup `clk_cpu030` → `clk32_core` −0.224 ns
  (`ADR_LATCH_0` → `r_adr_1`). F157n was +0.309 ns. LUT 46745 + ALU 5391.
  `/home/dave/fpga_bitstreams/st_helper_f157o_wide.fs`.
- `5bd3b10` (forward confined to `DR_FWD_1/2` ALU ports + `DR_IDX_OUT`),
  finished 04:48 Europe/London: same pair FAIL −5.851 ns
  (`ADR_LATCH_14` → `r_fc_2`). LUT 46784 + ALU 5394. Fmax clk_cpu030
  18.288 / clk32_core 33.685 (F157n 19.217 / 35.186).
  `/home/dave/fpga_bitstreams/st_helper_f157o_scoped.fs`.

Board remains F157n (`st_helper_f157n.fs`). F157n is the fallback.

FrontBench on flashed F157n (`tts.st`, TTSEL key 0 at 03:48): fresh
capture `/tmp/f157n_tts8.png` at 04:26 Europe/London (38 minutes) still
shows 65 frames / 0 lastcount — counters never advanced. F156 was
~1237 ±6.

COF speed on F157o RTL (04:50): `bsr_rts` 28.00 (UM 15), `jsr_rts`
28.00 (UM 13), `dbf_loop8` 68.50 (UM 54).

## What was not done (at 04:50 Europe/London, 10 Nov 2026)

- A timing-clean F157o bitstream, so no SRAM/GEM/LOOPTEST/flash of F157o.
- A finished FrontBench lastcount on F157n (stuck at 65 / 0).
- BSR/JSR/RTS and DBF RTL changes (measurements only so far).


## Morning summary (10 Nov 2026, ~06:33 Europe/London)

**Flash 0 is F156** (`st_helper_f156.fs`, programmed 05:08 Europe/London).
F157p was built but failed `timing_pairs` and was not SRAM-loaded and not
flashed. The board’s persistent image is F156.

### FrontBench hang (required board gate)

Flashed F157n hung at 65 frames / 0 lastcount for 38 minutes (cube scene).
SRAM `tts.st` / TTSEL key 0:

| build | ~90 s / later | verdict |
|---|---|---|
| F156 | 433 city; finished 1237/1237 (`f156_fb*.png`) | good |
| F157h | 436 | good |
| F157j | 439 | good |
| F157k | 431 factory (`/tmp/f157k_tts2.png`) | good |
| F157l | 419 road; finished 304 frames / 1251 lastcount at 05:38 (`/tmp/f157l_tts3.png`) | good (SRAM only; timing_pairs historically −1.096 ns, not flashed) |
| F157m | 24/0 space for ~7 min | hang |
| F157n | 65/0 cube for 38 min (flashed) | hang |
| F157q | 434 factory / 0; 419 road / 1266; finished 1257/1257 Frontier start (`/tmp/f157q_tts1.png`, `tts2`, `tts3`) | good (SRAM then flashed 07:55) |
| F157a | black SRAM | unusable midpoint |

The `tts.st` / TTSEL key 0 procedure itself is proven (F156/h/j/k/l run at
F156 pace; F157l completed). First-bad: **F157m** (`d353f03`). LOOPTEST TT
I-cache 1428571 on F157n did not see this.

### Cause

F157m registered `IRQ_HOT` from `IRQ_HOT_N` on the rising edge so `EARLY_OW`
left the `clk_cpu030_n` → `clk_cpu030` cone (F157l was −1.096 ns
`IRQ_HOT` → `EX_P_DIVZERO`). PENDING still sampled the CLK_F
`IRQ_GT_MASK` / `IRQ_LVL7` flags. `EX_P_INT` could latch on the first
rising edge where those flags were new, while clocked `EARLY_OW` still
saw `IRQ_HOT=0` and raised an early `OW_REQ` in the same `INIT_EXEC_WB`.

### F157p (`cb45333`, pushed) — F157n Phase B + coherence

PENDING now uses `IRQ_GT_MASK_R` / `IRQ_LVL7_R`, registered in the same
rising-edge process as `IRQ_HOT`. Take and `EARLY_OW` share one view.
The core asserts `IRQ_HOT=1` in the take cycle (that holds early `OW_REQ`).
The F157o operand-forward commits stay in history (`ae278ee`, `5bd3b10`)
but are not in `cb45333`.

Sim gates:

- `run_irq_window.sh` (IPL_MODE=2, `IRQ_DLY` 0–31): PASS. F157m+Phase B
  failed the same stimulus at DLY 3/14/17/24/27.
- `run_rtl.sh` (`/tmp/run_rtl_p4`, 06:15 Europe/London): PASS.
  `prog_loop` 40290.
- lt_tt: asis/tw WS=0 iack=161 ticks **22/13/12/14** (F157n 22/13/12/**13**,
  last I+D pass +1 tick). WS=1 iack=245 ticks 3C/1B/1B/1B (F157n
  3C/1B/1C/1B). Not faster.
- TOS 2.06 boot (`ST=1 QUIET=2 MAXCLK=250000`): write sequence identical
  to F156 (8 writes); 8954 lines before TIMEOUT (`/tmp/boot_p_tos.log`).
- EmuTOS: write/EXC prefix identical to F156; F156 has +6 tail writes
  to `$FFFE04` (same Phase B / F157n delta; `/tmp/boot_p_etos2.log`).

### Interrupt recognition vs MC68030UM §8.1.9

Recognition is **one rising edge of `clk_cpu030` later than F156**.

UM 8.1.9 (pp. 8-14–8-17): the processor “continuously samples the
IPL0–IPL2 signals on consecutive falling edges of the processor clock to
synchronize and debounce these signals. An interrupt request that is the
same for two consecutive falling clock edges is considered a valid input.”
A request “held for as short a period as two clock cycles could be
recognized.” After IPL > mask, “the processor makes the request a pending
interrupt” (Fig. 8-2) and asserts IPEND (Fig. 8-4: IPLs synchronized,
compare with the SR mask, assert IPEND). IPEND “is internally checked by
the processor once per instruction” (Fig. 8-4–8-6, STAT0/STAT1).

F157p does **not** change the falling-edge sample/debounce: `IRQ_FILTER`
on `CLK_F` still requires two matching falling edges (`IRQ_TMP_1/2`),
which is the UM rule. F156 then let PENDING latch `EX_P_INT` on the
immediately following rising edge if `INT_TRIG` (instruction boundary) —
the earliest sensible synchronous “make pending” after that debounce.
F157p copies the decoded flags on a rising edge and takes from those
copies, so “make pending” is one CPU clock later than F156.

That is **further from the earliest legal recognition** F156 implemented,
and **the conservative side of “never faster than the manual”**: the
two-falling-edge minimum pulse and the once-per-instruction boundary
check are unchanged; we did not sample more aggressively than §8.1.9.
The +1 tick on lt_tt’s last I+D pass (14 vs 13) is consistent with that
extra clock of pending latency.

### Gowin / timing (F157p not loaded)

Gowin V1.9.12.03 finished 06:29 Europe/London
(`/home/dave/builds/f157p/Atarist_030_wip/impl/pnr/st_helper.fs`,
SHA256 `e32c55f377dc22164cc4cf3a7afbd393afbc57cdecf87abaeeac652c20e2768e`).
LUT 46527 + ALU 5362. Fmax clk_cpu030 20.528 / clk32_core 32.327
(F157n was 19.217 / 35.186).

`timing_pairs` FAIL setup `clk_cpu030` → `clk32_core` **−0.179 ns**
(`ADR_LATCH_13_s1` → `r_dout_3_s1`). No seed sweep. Because of that fail,
F157p was not SRAM-loaded (no GEM, no LOOPTEST, no FrontBench on F157p)
and was not flashed.

### Not done

- A timing-clean F157p (or later letter) bitstream, so no F157p board gate
  and no flash of F157p.
- F157o timing-clean forward (keep it off the address/AU paths; both
  earlier F157o builds failed `timing_pairs` on `ADR_LATCH` → `r_adr`/`r_fc`).
- BSR/JSR/RTS and DBF RTL (sim on F157o RTL: `bsr_rts` 28 vs UM 15;
  `jsr_rts` 28 vs 13; `dbf_loop8` 68.50 vs 54).


### F157q (`7c6b5e0`, pushed) — registered pin address (07:21 Europe/London)

Flash 0 is **F157q** (programmed 07:53–07:55 Europe/London). F157p was not loaded.

The recurring `clk_cpu030` → `clk32_core` pair (`ADR_LATCH` →
`r_adr`/`r_fc`/`r_dout`) is the F61 live start in `cpu030_st_bridge.v`:
on an `enPhi1` that coincides with the first `clk_32` after AS,
`r_adr`/`r_fc`/`r_dout` load `q_* = cpu_adr/cpu_fc/cpu_dout`. `cpu_adr`
was combo `ADR_LATCH + ADR_OFFSET` (or `F_CUR`/`FILL_WADR`). That 32-bit
carry also feeds `can_start` (ROM/IACK decode), which is the CE of
`r_dout` — matching F157p’s `ADR_LATCH_13` → `r_dout_3` (−0.179 ns).
The live path is required for same-edge S0 (dropping it would add a
`clk_32` and change bus timing).

F157q keeps the live start and registers the pin: `ADR_OUT_P <= ADR_OUT_Q`,
loaded each `clk_cpu030` with the next-state value of combo `ADR_OUT_I`.
Internal sizing still uses the combo. A GHDL assert requires
`ADR_OUT_Q = ADR_OUT_I` after reset. No SDC or seed changes.

Sim (functionally identical to F157p; assert never fired):

- `run_rtl` `/tmp/run_rtl_q` PASS 07:18 Europe/London. `prog_loop` 40290.
- lt_tt `/tmp/lt_tt_q`: asis/tw WS=0 iack=161 ticks 22/13/12/14; WS=1
  iack=245 ticks 3C/1B/1B/1B (same as F157p). Not faster.
- TOS 2.06 writes identical to F157p and F156 (`/tmp/boot_q_tos.log`).
- EmuTOS writes/EXC identical to F157p (`/tmp/boot_p_etos2.log`, 33564
  events). F156 still has +6 tail writes to `$FFFE04`.

Gowin V1.9.12.03 finished 07:34 Europe/London
(`/home/dave/builds/f157q/Atarist_030_wip/impl/pnr/st_helper.fs`,
SHA256 `80acc518b24c8e3f298aea46c46b2f67a776e054b7f156815fb69d6bef3172c2`).
LUT 46648 + ALU 5421. Fmax clk_cpu030 20.563 / clk32_core 33.381
(F157p 20.528 / 32.327).

`timing_pairs` PASS (rc=0). setup `clk_cpu030` → `clk32_core` **+4.919 ns**
(`PF_ACC_s1` → `r_adr_1_s1`). F157p’s failing pair was `ADR_LATCH_13` →
`r_dout_3` (−0.179 ns); that adder is no longer the capture path.

SRAM-loaded 07:36 Europe/London, cable 5777, `--run 2` EXIT 0 (28.37 s).
Helper came up (`s`: link OK, id=00, FPGA cold boot, A: `/sd/gbref.st`
from atarist.ini — mount not saved). HDMI capture is on Gaming-Laptop
(`C1-2 USB3 Video`, machineId `d756c108-91d2-40fc-9a6c-3164120151de`),
not linserver `/dev/video0`.

SRAM visual gates (all passed; FrontBench did not hang):

- GEM `/tmp/f157q_gem1.png` (257766 B, 07:40 Europe/London; laptop
  `%TEMP%\f157q_gem1.png`): TOS desktop Desk/File/View/Options.
- LOOPTEST `lta1.st` `/tmp/f157q_loop1.png` (07:42, plus `_crop` /
  `_nums` / `_right`): complete, “Press a key”. 16 MHz, start
  `$000003111`. ST-RAM caches-off / I / I+D all **325203**. TT-RAM
  caches-off **557103**; I-cache on **1428571**; I+D on **1428571**.
- FrontBench `tts.st`, TTSEL key 0 at 07:44. Menu
  `/tmp/f157q_tts_menu.png`. Factory ~07:46 `/tmp/f157q_tts1.png`
  **434 frames / 0 lastcount** (F156 pace). Road/hills 07:49:37
  `/tmp/f157q_tts2.png` **419 frames / 1266 lastcount**. Finished
  07:51:57 `/tmp/f157q_tts3.png` Frontier “Select Start Position”
  **1257 frames / 1257 lastcount** (around the 1237–1251 expected
  band).

Flashed 07:53–07:55 Europe/London: `--run 53` location 5777 EXIT 0
(135.25 s, ends at 0x04E0900), then `--run 1` EXIT 0 (0.42 s). A
second `--run 1` at 08:00 plus helper `c` (`ST cold boot via sysctrl
R=3`) after the first reload’s HDMI frames were black (8695 B).
Post-flash GEM `/tmp/f157q_flash.png` (laptop `%TEMP%\f157q_flash4.png`,
257772 B, 08:02) is TOS desktop Desk/File/View/Options. Copy saved as
`/home/dave/fpga_bitstreams/st_helper_f157q.fs`.


## Morning update (10 Nov 2026, 08:02 Europe/London)

**Flash 0 is F157q** (`st_helper_f157q.fs`, programmed 07:55
Europe/London, SHA256 `80acc518b24c8e3f298aea46c46b2f67a776e054b7f156815fb69d6bef3172c2`).

F157q (`7c6b5e0`) registers the CPU pin address so the ST bridge F61
live capture is flop-to-flop. Sims matched F157p (run_rtl PASS,
`prog_loop` 40290; lt_tt ticks unchanged; TOS/EmuTOS writes unchanged).
Gowin V1.9.12.03 `timing_pairs` PASS, +4.919 ns on `clk_cpu030` →
`clk32_core` (`PF_ACC` → `r_adr`; was −0.179 ns `ADR_LATCH` → `r_dout`
on F157p). SRAM GEM, LOOPTEST (325203 / 557103 / 1428571) and full
FrontBench (finished 1257/1257, no hang) all passed on Gaming-Laptop
HDMI capture, then the bitstream was flashed.

### F157o retake (`3836a8a`, pushed) — ALU-only forward on F157q (08:53 Europe/London)

On top of F157q (`7c6b5e0`). Same-edge operand forward is confined to
`DR_FWD_1/2` and the ALU operand muxes in `top.vhd`. `DR_OUT` and
`DR_IDX_OUT` stay plain register reads, so the address and AU/index
paths are unchanged (the earlier `ae278ee` wide `DR_OUT` and `5bd3b10`
`DR_IDX_OUT` forwards failed `timing_pairs` on `ADR_LATCH` →
`r_adr`/`r_fc`). START_OP again allows `INIT` when `F157_WR_EXEC = '1'`
for the ADD-type Dn arm. No SDC or seed changes.

Sim:

- `run_rtl` `/tmp/f157o_rtl` PASS. `prog_loop` 40290.
- `run_irq_window.sh` PASS (`fail=0`, 32 iacks, DLY 0–31).
- lt_tt `/tmp/lt_tt_o`: asis/tw WS=0 iack=161 ticks 22/13/12/14; WS=1
  iack=245 ticks 3C/1B/1B/1B (same as F157q).
- TOS 2.06 writes identical to F157q (`/tmp/boot_o_tos.log`, 8 WR).
- EmuTOS writes/EXC identical to F157q (`/tmp/boot_o_etos.log`, 33566
  events).
- Speed `/tmp/f157o_speed.txt`: `add.l Dn,Dn` / `addq` / `subq` /
  `and` / `or` / `eor` / `neg` / `not` / `clr` Dn all 2.00 (UM 2).
  `nop` / `moveq` / `move.l Dn,Dn` stay 2.00. Nothing faster than the
  UM. `lsl.l #,Dn` still 6.00 (UM 4). `bsr_rts` 28 (UM 15), `jsr_rts`
  28 (UM 13), `dbf_loop8` 68.50 (UM 54). `adda.l Dn,An` still 4 (UM 2).
- `prog_mmut` matched `expect_mmut.txt` (blk1 14.50 / blk12 14.62),
  which `run_rtl` accepts as well as `expect_mmut_f157n.txt`
  (14.00/14.12).

Gowin V1.9.12.03 finished 08:52 Europe/London
(`/home/dave/builds/f157o/Atarist_030_wip/impl/pnr/st_helper.fs`,
SHA256 `0c707120f66116bb0aac2cf601077b79382512de095c4e8230352529e32b37b0`).
LUT 46807 + ALU 5436 (F157q 46648 + 5421). Fmax clk_cpu030 20.135 /
clk32_core 34.464 (F157q 20.563 / 33.381).

`timing_pairs` PASS (rc=0). setup `clk_cpu030` → `clk32_core` **+8.222 ns**
(`ADR_OUT_Q_26_s0` → `r_dout_4_s1`). F157q was +4.919 ns `PF_ACC` →
`r_adr`. The failing path of the earlier F157o builds is gone.

Flash 0 is still **F157q**. SRAM GEM / LOOPTEST / a full GEMBENCH
run (especially the display tests) and any flash of F157o wait until
the board is free. Do not use FrontBench as a board gate from F157o
onward (David, 10 Nov 2026).

### F157r (sim, off the board) — BSR/JSR/RTS COF refill

On `3836a8a` (F157o). Warm `bsr.w`+RTS was 28 clocks (UM 15 = 6+9);
`jsr (An)`+RTS was 28 (UM 13). The 16-bit port adds extra word cycles
on each long stack access (cannot remove without beating a real 16-bit
bus). The rest was post-`IPIPE_FLUSH` refill: the PC register and
`OPCODE_RD_I` updated on the flush edge, so the I-cache target lookup
started one clock later, and RTS spent an empty `INIT_EXEC_WB` after
the return PC was already on `DATA_TO_CORE`.

RTL (`wf68k30L_top.vhd`, `wf68k30L_opcode_decoder.vhd`,
`wf68k30L_control.vhd`):

- `PC_L` presents the destination in the `PC_LOAD_MAIN` /
  `PC_ADD_DISPL` clock (exception `PC_LOAD_EXH` unchanged).
- `OPCODE_RD` is asserted combinationally on `IPIPE_FLUSH` (not during
  `BUSY_EXH`) so `IC_MTAKE` can look the target up in that clock.
- `COF_BLK` also covers JMP/JSR/RTS/RTD/RTR (same stream-hold as F144
  BRA/BSR).
- RTS/RTD go `FETCH_OPERAND` → `START_OP` once `RD_RDY` (no ALU work
  in INIT); `PC_LOAD` and `IPIPE_FLUSH` already fire on that
  transition.

Sim (off the board):

- `run_rtl` `/tmp/f157r_rtl` PASS. `prog_loop` 40290 (same as F157o).
- `run_irq_window.sh` PASS (`fail=0`, 32 iacks).
- lt_tt `/tmp/f157r_lttt`: asis/tw WS=0 iack=153 ticks 20/13/13/12;
  WS=1 iack=248 ticks 3B/1B/1C/1B. `done=1` and every pass `d0=FFFFFFFF`.
  Tick counts moved vs F157o (22/13/12/14 iack=161) because COF/DBcc
  refill is shorter; not a correctness fail.
- TOS 2.06 writes identical to F157o (`/tmp/boot_r_tos.log`, 8 WR, vs
  `/tmp/boot_o_tos.log`).
- EmuTOS (`/tmp/etos256uk.hex`): write/EXC prefix identical to F157o
  through all 33556 events (`/tmp/boot_r_etos.log` vs
  `/tmp/boot_o_etos.log`); 146 extra `FFFE04`/`FFFE06` loop stores
  after that because more work fits in `MAXCLK=250000`.
- Speed `/tmp/f157r_speed.txt`: `bsr_rts` 26 (was 28, UM 15);
  `jsr_rts` 26 (was 28, UM 13); `dbf_loop8` 61.50 (was 68.50, UM 54)
  as a side-effect of the same early target lookup on DBcc flush.
  ADD-type Dn stay 2.00. `bra.w`/`bra.s` stay 7 (UM 6). Nothing faster
  than the UM. `adda.l` still 4 (UM 2); `lsl.l #` still 6 (UM 4).

Gowin V1.9.12.03 finished 09:58 Europe/London on a clean worktree
(`/home/dave/builds/f157r/Atarist_030_wip`, 809c10c).
`/home/dave/builds/f157r/Atarist_030_wip/impl/pnr/st_helper.fs`
SHA256 `f66846e8ac6c827aafa657c64db07f09299291e997355659ffa81db1f9b85de8`,
archived `/home/dave/fpga_bitstreams/st_helper_f157r.fs`.
LUT 46691 + ALU 5439 (F157o 46807 + 5436). Fmax clk_cpu030 17.184 /
clk32_core 34.494 (F157o 20.135 / 34.464).

`timing_pairs` FAIL (rc=1). setup `clk_cpu030_n` → `clk_cpu030`
**-10.609 ns** (`RETRY_s6` → `ADR_OUT_Q_31_s0`). Do not SRAM-load.
The F157o `clk_cpu030` → `clk32_core` pair is still positive
(+7.449 ns `ADR_OUT_Q_25_s0` → `r_adr_6_s1`). Stay off the board.
When free, SRAM-load F157o (not F157r) and run GEM / LOOPTEST / a
full GEMBENCH (especially display tests) — not FrontBench.

Remaining COF gap vs the UM is mostly the 16-bit extra half of the two
long stack accesses plus a couple of decoder/control handshake clocks
after the target words arrive.

