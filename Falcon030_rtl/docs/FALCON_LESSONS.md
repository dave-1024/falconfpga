# Lessons for the Falcon core

This is the living lessons file. It started as a copy of the ST-era `Atarist_030_wip/docs/FALCON_LESSONS.md`,
which is unchanged and now sits in the archive zip in [`Historic_retired_workbench/`](../../Historic_retired_workbench/README.md)
(`Atarist_030_wip/` and `docs/history/` below mean paths inside that zip). The ST-era "Bugs found" list below is the record of
68030 core bugs found on the ST test bed, each with symptom, cause, fix and commit. Falcon-era items are in
[Bugs found (Falcon core)](#bugs-found-falcon-core). Which lessons were actually used in later work is in
[Lessons that were used later](#lessons-that-were-used-later). Last updated 8 Dec 2026.

*This is a dated engineering log. Each entry is true as of its date; where a later entry fixes or replaces an earlier one, the later entry wins. Build names such as C5, S8f or B3 are old test builds, not the current one (the ready-to-flash build is the 23 Dec 2026 build of main, with the NetBSD fixes and the ROM write bus-error fix).*

What we learned on the 030 ST core (Atarist_030_wip, Tang Console 138K, AE350 helper) and want to keep
doing from day one on a Falcon core. Background: `../BUILD.md`, `docs/history/investigations/float_panic/FLOAT_PANIC.md`, `docs/history/investigations/float_panic/BLITTER_REVIEW.md` (the last two in the archive).

## Build and switches
1. **Make every major path a compile-time switch.** CPU type (`ST_CPU_68000` vs 030), bridge, `BRIDGE_EARLY_AS`,
   `WF030_FAST_HANDOFF`, cartridge, caches, diag probes. Never hard-code `CPU_030`.
   *Why:* every A/B test (F62d vs early-AS vs F65, cart vs no cart, 68000 vs 030) only took a rebuild, not a code edit.
   *How:* one `build_*.tcl` per variant, writing `build_sel.vh` (Gowin has no command-line define).
2. **Gate shared 030-tuned logic too.** The double cold-start reset and the early SDRAM path (`RAM_EARLY`, reset gap)
   run in every build. On a 68000 they can produce a different boot fault (we saw exception 33 / TRAP #1, a GEMDOS
   call before GEMDOS was ready). Put them behind the CPU switch, or expect that.
3. **Keep the cartridge and helper hooks optional.** An autoboot cartridge runs before the memory test and before AUTO
   programs, so it changes boot order. Have a no-cart build ready, and remember the remote driving needs the mailbox.

## Flashing and the board
4. **Always leave the board on a working build.** Flash only with op 53 `--fsFile`. Never bulk erase. Never write 0x500000
   (TOS) or 0x600000 (helper firmware). Never reflash the BL616. Keep the last good `.fs` (now `st_helper_sdw_p3.fs`) as the fallback.
5. **Rescan the cables every time.** The location changes after reboots or replugs (289, 417, 4225 ...).
6. **A partial flash doesn't lose the debugger.** The FT2232 shows up on USB whatever is in flash. If it's missing
   from `lsusb`, the board has no power or the cable/port is bad. A bad flash only gives a black screen.
7. **Capture:** the Hagibis (345f:2130) needs explicit v4l2 settings and warm-up frames:
   `ffmpeg -f v4l2 -input_format yuyv422 -video_size 1920x1080 -framerate 60 -i /dev/video0 -vf 'select=gte(n\,60)' -frames:v 1 out.png`
   (`~/fpga_tools/grab.sh`). A black frame on its own doesn't prove the core is dead.

## Debugging
8. **Probe what you can't see.** A CPU-side write watch misses floppy DMA, blitter and helper writes. Watch at the RAM
   port and tag every entry with its master (CPU/DMA/blitter). Check that the probe's own decoder is right too: our
   "address corruption" was a bit-18 misread in the decoder.
9. **Don't trust software labels alone.** Read the raw cookies (`_CPU`, `_FPU`, `_MCH`, `_SND`) and test Line-F
   directly (FNOP must trap to vector 11). A wrongly answered probe might not show any FPU type in a sysinfo tool.
10. **Bus-error reads must not write back.** After a read that bus-errors, the destination register must be unchanged.
    Our core put `$FFFF` in D0 after `move.w $FFFA40,d0`. Falcon software probes a lot of addresses, so fix this before reusing the core.
11. **Match Hatari exactly before comparing.** Same machine type (`_MCH`, ST vs STE vs Falcon), `_SND`, TOS version,
    RAM size, cartridge image and resolution. STE vs ST changes software paths. Note that Hatari forces EmuTOS 192 to a 68000.
12. **Cross-check differences in a differential harness first.** Musashi vs the RTL bench (`docs/history/investigations/float_panic/diff/`, in the archive) cleared the
    CPU in a few hours. Then move to the board-only differences (DMA, blitter, helper, IRQ sources).
13. **Bus arbitration must be cycle-correct.** Blitter HOG/BUSY, BR/BG/BGACK through the 030 bridge, and floppy DMA must
    never own the bus together. The Falcon adds more masters (DSP, sound DMA, VIDEL), so plan arbitration and tags in from the start.

## Process
14. **Don't merge half-fixes.** The SD write fix went to main only with its error path to the FDC (`ST_SD_HARDEN`).
    Test new data paths on small chunks first.
15. **Leave a trail.** Before any overnight or token-limited run, write the state into the notes (board build, bitstream
    names, what's next) and keep the bitstreams in `~/fpga_bitstreams`, so work can pick up cold. Always end on the fallback `.fs`.
16. **Run the rollback on the same procedure before blaming a build.** A failure that the known-good bitstream shows too is the setup, not the change (the missing `c` of 16 Oct 2026).
17. **Keep credits.** Keep the original authors' headers and `LICENSE-NOTES.md` up to date as cores are borrowed (WF68K30L, fx68k, FX blitter, MiSTeryNano).

## Lessons that were used later

This answers "which of the lessons above did later work actually apply?". Each row names the lesson, where it was used afterwards, and
where the evidence is. Only uses that can be found in a file, a commit or the project notes are listed. Lessons not listed here have not
been checked against later work, so no use is claimed for them. Numbers are the numbered lessons above.

| Lesson | Used in | Evidence |
|---|---|---|
| 1. Make major paths compile-time switches | The DSP is a switch (`FALCON_DSP=0` builds without it, `FALCON_PLACE_OPT` picks the placement). The on-screen debug panel is a switch (`DBG_HUD` in `falcon_soc.v`, off in release builds), so a diagnostic build and a release build come from the same source. The host-wait fix has a sim switch (`-DBLI67_NO_HWAIT`) for before/after runs. | `build_falcon.tcl`; `falcon_soc.v` (DBG_HUD); commit `d668de1`; Sonolumineszenz notes (builds P91b, P93h) |
| 8. Probe what you can't see | The debug panel in build P91b showed the last program fetch and last IO write. It showed the 68030 spinning in a TXDE poll loop while the timer interrupt still ran, which pointed at the DSP host port. | `hdl/video/falcon_dbg_hud.v` (in `build_falcon.tcl`); `CONTEXT.md`, Sonolumineszenz |
| 11. Match Hatari exactly before comparing | The DSP's work through the first Sonolumineszenz scene was replayed and compared with Hatari: 519,559 operations matched. Hatari was also run with a faster CPU clock and with exact CPU timing off to see whether Hatari shows the freeze (it did not, so the cause is board-only). | `DSP.md`, "What is being worked on now"; `CONTEXT.md` |
| 12. Cross-check in a harness first, then the board | The DSP has its own SoC bench (`sim/dsp_soc`, `tb_dsp_soc.v`). The host-wait fix was first shown in that bench: the new `+RXWAIT` test passes with the fix and fails (7 of 8 words stale) without it, before any build was started. | `sim/dsp_soc/`; `CONTEXT.md` (fix `00f2ff5`, local) |
| 14. Don't merge half-fixes | The DSP reached main only after a build passed the timing gate and ran on the board (DSP39, merged 7 Dec). The host-wait fix is kept on a local branch until a gate-passing build shows it working on the board. | commits `172a6d2`, `df126cc`; `CONTEXT.md` |
| 15. Leave a trail | Each build pass writes its state, md5 and next step to the notes before it stops; the board is left as found and the next step is written down. | project notes `/workspace/p76/NOTES.md` (box); `CONTEXT.md` |
| 17. Keep credits | Credits were added when the USB host (laoo, TinyUSB), the DSP test demos (Steven Tattersall / Avena) and the floppy sound (requested by Łukasz Jokiel) came in. | commits `7b16afa`, `c675d09`, `8a93472`; `NOTICE.md` |
| Timing lesson: check every clock-pair report, not just TNS; no build with a negative pair slack goes on the board (PMMU section) | Builds P93h and P96h met clk_cpu030 and clk32_core and the report script returned `rc=0`, but the pair table showed the SDRAM write-data path from clk_sd80 to clk_32 at -1.570 ns (and a small ddr3_rw_clk miss), so neither was flashed. P93 and P96 failed on clk_cpu030 (15.02 MHz) and clk32_core (28.31 MHz). | Sonolumineszenz notes (passes 93-96); `tools/timing/timing_pairs.py`; `USB_HOST.md` ("report_timing never lists them") |
| SDR-1: route 80/32 MHz crossings through clk_cpu registers; change the structure instead of adding stages | The same fix style was used again for new failing crossings: a registered copy of `cpu_ack` for `falcon_bus` only, a clk_32 copy of the IO address for the clk_32 peripherals, and registered flags in the SDRAM controller. | commits `6f711a8`, `543aa99`, `61eff5b`, `ae55860` |
| SDR-1/S7: every RAM client needs a 4-phase handshake | The IDE RAM slots were written with the same 4-phase read/write and ack handshake as the floppy controller. | `hdl/peri/falcon_ide.v` header; `falcon_fdc.v` |

## Bugs found (ST/030 core)

Each entry gives the symptom, the cause, the fix or current status, and the commit. Where it says "n/a", the fix was a patch outside this branch (for example `reset_fix.patch` or `doublereset.patch` on the box) or isn't committed yet. The full story is in `HISTORY.md` and `docs/float_panic/FLOAT_PANIC.md`.

### CPU core (WF68K30L) and its timing

- **Two idle bus states, and the request handoff after S5.** *Symptom:* the 030 ran slower than a real one; the AS-to-AS gaps missed ST bus slots. *Cause:* the core spent idle clocks between bus requests instead of starting the next cycle straight after S5, and it put idle clocks between the halves of a long fetch. *Fix:* the F62 prefetch queue does aligned long-word fetches with no idle clocks (`8f104b3`/`973c1df`). F65 rolls a prefetch's S5 straight into S0 of the next one, behind the `WF030_FAST_HANDOFF` switch (`3921274`, `a4da0c5`, merged `bb9baa2`). Operand cycles still go through IDLE, so the full handoff rework is still open (`c179218`, `handoff/HANDOVER_2026-10-09_cpu_rework.md`). *Lesson:* make the core's request timing match the 030 before tuning the bridge.
- **The prefetch restart and the 4n+2 target.** *Symptom:* black screen at boot with TOS 2.06 UK. *Cause:* F62 made the vblank-sync loop at `E013F6` (a 4n+2 target) 24% slower, too slow to catch the 60 Hz blank. *Fix:* F62b restarts the stream with a long fetch at the requested word (`7a53162`/`9e612d5`), with `prog_loop.s` as a guard.
- **The prefetch flush flag.** *Symptom:* stale or extra fetches after a flow change. *Cause:* the queue used its own copy of the flush condition. *Fix:* F62c uses the decoder's `OPCODE_FLUSH` directly (`d7b6b8d`/`ef56b11`).
- **Prefetch fault handling** (fixed in F62). An unused prefetch fault no longer fails the next data read (`DATA_VALID`). A faulted opword now gives BERR instead of Line-F, and there's no stale Line-F trap after a BERR.
- **JSR and the SP writeback.** *Symptom:* a crash on program exit and a GEMBENCH menu freeze (TOS 2.06 AES Pexec wrapper at `E21C0C`). *Cause:* in `ADDA.W #16,SP; JSR (d16,PC)`, the A7 writeback and the JSR predecrement landed in the same clock, and the decrement was lost. *Fix:* JSR waits for a pending A7 writeback, as BSR already did (`79f5951`/`75bfc8c`, F62d), with the `prog_spwb.s` bench. The bug was latent on main and the faster prefetch exposed it.
- **F65 "desktop stop".** *Symptom:* after the F65 handoff flash, the board stopped at the desktop. *Cause:* an SD card fault, not the handoff (`2c9b35b`). *Fix:* none in the core; F65 merged as `bb9baa2`.
- **CHK operand.** *Symptom:* spurious CHK traps (GEMBENCH 6 "Subscript out of range"). *Cause:* ALU operand 2 came from A0 (AR port 2) instead of Dn. *Fix:* F60 `87fac46`.
- **Bus-error destination writeback.** *Symptom:* after the `$FFFA40` SFP004 probe bus-errors, the target register holds `$FFFF` (`moveq #0,d0; move.w $FFFA40,d0` gave D0 = `$0000FFFF`; logged in `9653a01`). *Cause:* upstream WF68K30L control's bus-error branch in `STATE_REGs` tests `DATA_RD_I = '1'` together with `RD_RDY = '1'`, but `DATA_RD_I` is forced to 0 while `DATA_RDY` is high, so it never fired: the faulted read went on to INIT_EXEC_WB and the ALU wrote the bus value. A real 030 leaves the register unchanged. *Fix:* F66, unconditional core fix: a faulted operand read (FETCH_OPERAND/FETCH_MEMADR) returns the fetch FSM to START_OP; the write-back stage keeps finishing the previous instruction (`7e3660e`, merged `1e0e229`). RTL bench `prog_berrwb.s` (Dn .b/.w/.l, MOVEA, ADD, MOVEM, (An)). Board 15 Oct (`st_helper_hdn_berr_7e3660e_p3.fs`): COOKIEFP D0 stays 0, GEMBENCH all tests 123%, Float Math 13.080 s (101%), unchanged. *Lesson:* check that an upstream error branch can actually fire.
- **Float Math bus error / panic (gb403).** *Symptom:* GEMBENCH Float Math panics (CHK `$4320` executed from data, vector 6, bad A5, `jsr $416528`, BERR). *Cause:* not the CPU. AUTOFPU.BIN on the SD card's gb403.st had desktop INF text (`#a000000`...) written into it at offset $400 by the runtime-swap disk-change bug (see "AE350 helper and SD"). *Fix:* clean image (CRC 791ee820) plus `ST_FLOPPY_MEDIACH`. Float Math passes on p3: 13.075 s, and 13.080 s on the hardening build (`3b9b8d2`, `9a3d030`). *Lesson:* checksum test images before chasing a CPU fault.
- **Bus-width register on a chained long read that bus-errors (phase 2).** *Symptom:* in the prog_berrwb bench the format B frame's data input buffer was only half filled. *Cause:* P_BUSWIDTH kept the ending cycle's DSACK ("01", word port) on the chain edge, because the DSACK sample is still the old one there; the chained cycle then ran as a word port until its own DSACK. F65's prefetch chain had the same latent bug (harmless with a single 16-bit port). *Fix:* the chain edge resets DSACK_MEM first (`6b4f100`).
- **Posted-write frame DOB (phase 2, option b).** *Symptom:* after a write bus error the stacked format B frame's data output buffer held the data of an older write (e.g. `$11112222` instead of `$33334444`). *Cause:* with writes completing at S3, the core still runs the next instruction's operand cycle before it takes the exception, and that cycle reloaded WP_BUFFER. *Fix:* DOB_HOLD keeps OUTBUFFER until the exception (BUSY_EXH) (`dfa0f15`, bench prog_wpberr.s `de35f5f`). The late fault and the $B-only frame were fixed by FLT1/FLT2 (next entry).

- **Data write fault taken after the next instruction (FLT1/FLT2, 17 Oct 2026).** *Symptom:* after `move.w d1,$20000` (BERR) the next instruction's operand read ran and changed D3/CCR before the frame was stacked, the frame PC pointed at it (RTE would run it twice), a MOVEM kept writing after its first fault, and a write fault always stacked format $B. *Cause:* the faulting write runs in the write-back stage while the fetch side already works on the next instruction; the exception handler only started once the control unit was idle. *Fix:* no program bus cycle after a faulted data write; a write fault at an instruction boundary stacks the short $A frame (MC68030UM 8.1.2, Table 8-6). Unconditional (`f045aa9`, merged on main with `caches`), bench `prog_fault.s`; FAULT_FIXES.md. *Lesson:* with a pipelined write-back, "wait until idle" is not "take the exception for the faulted cycle".

- **Core-side cycle savings are masked by the ST bus (option (a), 17 Oct 2026).** Saving 1 clock per MOVEM transfer (writes 4 -> 3, reads 7 -> 6 clocks) left the whole-ST bench cycle-identical and moved GEMBENCH by 1%: the next AS still misses the same ST en1 slot. *Lesson:* before a core pipelining change, check against the bridge timing whether the saving crosses a 500 ns slot boundary; bigger core-side gains need the caches.

- **The F62 misaligned stream and the I cache (17 Oct 2026, branch `caches`).** *Finding:* a stream that starts at a
  4n+2 branch target stays misaligned for good (F_ADR steps by 4 from 4n+2), so every bus prefetch holds halves of two
  long words. With per-long valid bits the first cache version filled nothing at all in such streams. *Fix:* the cache
  keeps the second word of a misaligned fetch and stores the long when the next fetch brings its first half; only the
  stream's first long is lost (ICACHE_DESIGN.md Q1). *Lesson:* a cache on the queue must handle every fetch shape the
  queue makes, not only the aligned one a 68030 makes.
- **Direct-mapped test layout (17 Oct 2026).** *Symptom:* the freeze case of the first I cache test missed although the
  cache was right. *Cause:* the test's own driver code shared a 16-byte line index with the loop (256-byte
  direct-mapped cache) and evicted it just before FI was set. *Fix:* driver code in an uncached area (prog_icache.s).
  *Lesson:* in a cache test, check which other code maps to the same lines before calling a miss a bug.
- **Bus-error frame stage B/C and rerun bits (FRM, 20 Oct 2026, frame-fix).** *Symptom:* the long frame took $0C/$0E
  from BIW_1/BIW_2, so for instructions shorter than three words stage B ($0E) was a word of an earlier instruction
  (prog_movemx: $6000 or $0536 depending on prefetch timing); RC/RB were latched from IPIPE_C/B at the last pipe
  request (pipe progress, not the faulted fetch), and FC/FB were never set for a faulted extension word taken by an
  extension-word request (`move.w #imm,d0` with the immediate faulting stacked SSW $2005, `move.l #imm,d0` with
  the 2nd word faulting $0005). *Fix:* the decoder records the words at PC+2/PC+4 of the issued instruction and their
  fault flags as they reach the pipe (P_STAGE; FC/FB = the instruction used that word and it faulted), the top level
  takes words not yet in the pipe from the prefetch queue by address (P_QSTAGE, Q_HEAD/Q_FAULT), frozen while the
  frame is stacked; RC/RB = the word came from a faulted fetch (MC68030UM 8.2). Unconditional. Bench prog_frame.s:
  stage C fault $B005, stage B fault $5005 with stage C = the 2nd word, data read faults with stage C/B = the next
  words, a write fault, an opcode-word fault, each RTE re-run; same frames at WS 0/1/3/7, CIMODE 1, random waits.
  *Lesson:* a frame field copied from a register "that usually holds it" is a timing bug; derive it from the
  address it is defined by. Not yet checked on the A1200 (real silicon decides): the open question is RB for a fault
  on the opcode word (prog_branch case 9: the frame PC is the faulted opcode $10000, RC from the same long, RB
  because the core refetches $10004 before the exception and that fetch faults too: SSW $2005 -> $3005).

- **LINK/UNLK user-mode SP hang (F167/F168, fixed F169, 23 Nov 2026).** *Symptom:* TOS 2.06 on the board hung at the white screen with the busy bee after ROM init (AES/desktop). F166 from SRAM reached the desktop on the same disk; F167 (`ef70457`) and F168 (`d4589b9`) both hung, so it was not a marginal-timing issue. *Cause:* since F167_LU_GO, UNLK can enter SWITCH in the last clock of a previous memory WRITE_DEST. Two bugs then showed up only in user mode: (1) `address_registers` P_IN_USE gave UNMARK priority over a coincident AR_MARK_USED, so MSBIT reset to `"01"` (ISP) and the UNLK An->SP write went to the ISP while USP kept the old SP; (2) in that same SWITCH clock DATA_WR had already dropped while ALU_BSY was still 1, so the F167 AR_IN_1 term picked ALU_RESULT (the previous MOVE's data, e.g. `$B`) as the new SP. Supervisor-mode code is unaffected (MSBIT `"01"` is right there), which is why every earlier sim missed it. *Fix (F169, `7dbefeb`):* MSBIT priority is RESET > AR_MARK_USED > UNMARK (AR_USED keeps the old UNMARK priority); control raises `UNLK_SW` while UNLK is in SWITCH_STATE, and top selects AR_OUT_1 for AR_IN_1 whenever `UNLK_SW` is set. Cycle counts unchanged (LINK/UNLK stays 15). Reproduced and checked with `lu_stress` in user and supervisor mode, wait states, random WS and IRQs. Board: F169 from SRAM reaches the TOS 2.06 desktop and the A: window (`193628 bytes used in 7 items`). *Lesson:* sims must include user-mode runs; SRAM-test TOS desktop before flashing.
- **F168 Fmax recovery (23 Nov 2026).** *Symptom:* F167 dropped clk_cpu030 to 16.00 MHz / 49 levels (F166 was 16.738 / 45). *Change (F168, `d4589b9`):* `F168_LU_Q` registered and factored the LINK/UNLK qualifiers (OP_IS_LINK / OP_IS_UNLK, LU_HOLD, UNLK_FO_Q) with no cycle change; clk_cpu030 closed at 17.349 MHz / 35 levels. F168 still carried the F167 hang, so it was never a release candidate. F169's hang fix brought the official Fmax back to 16.008 MHz / 43 levels (constraint still met). F170 later closed at 17.516 MHz / 32 levels. *Lesson:* an Fmax-only change on top of un-gated logic must be SRAM-tested on the board for functional bugs, not only timed in P&R.
- **F170 memory-operand MOVE / RMW (23-24 Nov 2026).** *Change (F170, `8968788`):* `F170_WR_GO` lets `PW_GO` start an operand write from IDLE after any cycle; `F170_RW_GO` / `F170_RW_Q` chain a posted write's S5 into the next instruction's operand read. Memory-to-memory MOVE and RMW ALU ops each lose 2 clocks (`move.l (An),(An)` 12 to 10, `add.l Dn,(An)` 12 to 10); 17 of 98 survey rows faster, none slower; total 1266.0 against the manual's 1059 (ratio 1.195). clk_cpu030 17.516 MHz / 32 levels, 46274 LUT + 5464 ALU. SRAM gates passed (TOS 2.06, EmuTOS, LOOPTEST, Linux); written to flash 0 on 24 Nov 2026 06:33-06:35 UK, verified. Open: uncached TT-RAM LOOPTEST 557103 against F166 558659 (0.28% slower). *Lessons:* (1) update `run_verify.sh` exact-count gates when an intended cycle change lands, or the script prints `VERIFY_INCOMPLETE` / `SVY_FAIL` / `ICACHE_FAIL` on a real speedup (F170 LINK/UNLK 15 to 14, icache DONE 3 clocks faster); (2) a sim shell that exported `WORKDIR=/tmp/w169` silently ran the survey on the old core — pin `WORKDIR` to the build under test inside the verify script.

### Debug tooling

- **Decoder bit-18 mask.** *Symptom:* an apparent A23:16 address corruption. *Cause:* our overlay decoder masked bit 18 (row d, bit 20), so the address "corruption" was a decode error. *Fix:* `86882a8`, re-read in `5e855f4`. *Lesson:* check your probe before you believe it.
- **Stability script without the cold boot (16 Oct 2026).** *Symptom:* every reload of the option (b) build showed "System halted!" after the cartridge self-test, and the known-good 5246d00 rollback did too. *Cause:* the script dropped the initial `c` cold boot of the earlier procedure; a bare reload after a flash or after a halt keeps halting (stale state) until `c`. *Fix:* `c` first (gb/wp/stab.sh); then 10/10 reloads and 3/3 `w` were clean on the same bitstream. Lesson: compare against the rollback on the same procedure before calling a build bad.

- **Prefetch hold must not cancel a decided S5 hand-over (16 Oct 2026, prefetch-cof).** *Symptom:* step 1 (833183b)
  halted with "System halted!" on reloads r6-r10 after a `c` cold boot; de35f5f did 8/8 under the same procedure.
  *Cause:* the change-of-flow hold was also ANDed into PF_CHAIN_GO, so a prefetch-to-prefetch hand-over armed at S3
  could be refused at S5 when the hold rose in between. Not reproduced in RTL; narrowed on the board: the same RTL
  with PF_HOLD removed from PF_CHAIN_GO (vchain) did 10 reloads, 3 warm resets and GEMBENCH clean. *Fix:* the hold
  only stops new requests (PF_REQ and the S3 arm), never the S5 decision, as on a real 030. *Lesson:* a gate added to an
  S3-armed/S5-decided path must apply at the arm only.
### Bridge, bus and RAM

- **Early AS in the bridge.** *Status:* F64, behind `BRIDGE_EARLY_AS` (AS and read DS at S0 en2, write DS at S2 en2), off by default (`d43f5fd`). F62d and the early-AS build both still hit the float panic, so this isn't its cause.
- **F61 bridge read timing.** *Symptom:* wrong RAM reads in the bench. *Cause:* F61 took the data at A+375, but it only reaches the ST bus at A+406. *Fix:* reverted (`6611246`). Reinstated together with the SDRAM early start (F63 `f484271`, `RAM_EARLY`), which moves the data to A+344. The bench RAM model was also wrong: it never wrote anything (`016016e`).
- **Exception 33 (TRAP #1) on the 68000 build** (open). *Symptom:* `68000_cmp` doesn't boot. *Suspects:* the 030-tuned shared logic (`DR_GAP` double reset, `RAM_EARLY`) running on a 68000. The cartridge isn't in that build. *Status:* the new `ST_CPU_68000` switch (`cc2ee21`) is being built for the test.

- **Board test false halts (16 Oct 2026).** The HDMI capture gives single all-black frames on every build, and after a
  USB/FT2232 event it stayed black (and `v4l2-ctl --query-dv-timings` reads 0x0 even with a picture). The helper serial
  went silent once (no reply to `s`; warm resets sent then never happened); an op 1 reload brought it back. *Rules:*
  count a halt only if 5 grabs over ~40 s are all non-desktop (rl.sh), check the serial with `s` before relying on `c`/`w`,
  and confirm a known-good build shows a picture before blaming a test build.
### Reset, clocks and timing constraints

- **rigsdram double cold-start reset.** *Why:* the SDRAM isn't always ready on the first reset after power-up. *How:* after the first ST reset, the CPU runs for `DR_GAP` clk32 cycles (1536), then gets a second reset (`atarist.v`; ported from rigsdram, `doublereset.patch`). It is tuned for the 030 and may hurt a 68000.
- **`bl616_jtagsel` in POR.** *Symptom:* resets or hangs at power-up. *Cause:* `bl616_jtagsel` (which idles high) was part of the POR term. *Fix:* removed from POR (`reset_fix.patch`; see DEBUG2 7m). It stays on pin logic only.
- **Reset synchronisers.** *Symptom:* recovery and removal timing failures (−5.4 ns / −1.4 ns) and a `pll_init` hold miss. *Cause:* the raw POR went straight into the clk32 and flash_clk domains. *Fix:* 3-flop async-assert/sync-deassert chains, and the clk_osc loads moved onto the global network (`382524f`). Also `place_option 1` for a clk_osc hold miss (`6c706f0`).
- **SDC clocks.** *Symptom:* STA found clocks that nobody had created (TA1132), so those paths went unchecked. *Fix:* created ae350_flash_clk, st_flash_clk, spi_io_clk, ddr3_sysclk, i2s_bclk_d and ds2_clk_spi, with groups (`6fd2bad`). *Lesson:* every clock in a design needs an SDC entry.

### AE350 helper and SD

- **AE350 boot from flash.** *Symptoms:* the AE350 couldn't read flash, CS# stuck low, no UART. *Causes and fixes:* the flash and ready-mark IOBUFs blocked fabric reads (`949bd27`). MSPI is now lent to the AE350 after `flash_ready` and reinitialised before the 030 is released (`11e3f28`/`9790cc1`), and the AE350 starts from S1 after the 030 has booted (`b3283fc`). Flash SPI is at `0xF0F00000`, CS# is released before `0xA5`, and the switch is forced if CS# stays low (`269bff8`). The ready stub got the UART2 offsets and the loader (`02e2c92`).
- **Mailbox lost byte.** *Cause:* the RX ring wasn't drained while transmitting. *Fix:* `3e0d6b8`.
- **SD write jam.** *Symptom:* the card stuck in state 13, followed by floppy errors (`b5a7f96`). *Cause:* sd_rw issued CMD17/CMD24 while DAT0 was still busy. *Fix:* `ST_SD_WRITE_FIX` waits for "not busy", retries CMD24 a bounded number of times, and completes a failed write (`7e3d5dd`, board result in `f2b13e6`). *Status:* on main (15 Oct 2026). No jam in stress tests on the debug build (runtime mounts, 2x 737 KB uploads, desktop saves mid-upload). Hardening (token check, error flag) is now on main, see the next entry.
- **Runtime image swap corrupts the new disk (the gb403 / AUTOFPU.BIN corruption, GEMDOS -35).** *Symptom:* desktop INF text inside another file (`#a000000`... in AUTOFPU.BIN), foreign directories, -35 / "not readable" after a runtime mount. Never after an `atarist.ini` power-up mount. *Cause:* not the SD write path. Every write went to base + image sector (SD_WRITE_DEBUG ring). TOS notices a disk change only by the write-protect line changing while a disk goes in. The helper swaps images instantly and the core held WP at the static OSD value, so TOS kept the old disk's FAT/directory cache and wrote it into the new image. Reproduced: save on tools2.st, `mount a gbsnap.st`, save. gbsnap's root became tools2's, and the INF landed in GEMBENCH.RSC. *Fix:* `ST_FLOPPY_MEDIACH` holds WP for about 0.75 s after each insert (`7df7f29`, on in `build_st_helper.tcl`). Board retest: the swapped image keeps its own directory, the INF goes to that image's free clusters, and GEMBENCH loads from a runtime-mounted disk. *Lesson:* emulated media must signal a disk change the way the real drive does. A corrupt disk image can pose as a CPU bug (the float panic) for days.
- **FNOP "format error" was the probe.** *Symptom:* RTE after FNOP took exception 14 on the board. *Cause:* the hand-built probe wrote the skip address to 2(A2) instead of 2(SP) and printed the format nibble wrongly. *Fix:* none needed in the core. `sw/fnop_probe/fnop4.s` shows Line-F, format 0, offset $2C, and RTE to the patched PC on the board. *Lesson:* keep probe source in the repo and disassemble a probe before trusting its result.
- **SD hardening and the FDC error status (`ST_SD_HARDEN`).** *Symptom:* a rejected or unanswered block was silently counted as written, read timeouts retried forever, and the FDC sector could move between request and hand-off. *Fix:* sd_rw checks the data-response token, re-inits the card (CMD0) and re-issues the request (2 re-inits, then gives up), and bounds the CMD17/read-timeout retries. sd_card latches the sector at the request edge. A give-up now raises `sd_err`, which reaches fdc1772 as status bit 3 (CRC error), so TOS reports a disk error instead of using bad data. Multi-sector commands stop at the failing sector (`054b0b6`, `917668c`, benches `tb_sd_harden.v` and `fdc1772/sim/tb_fdc_sderr.v`). *Board (15 Oct 2026):* runtime mounts/swaps/saves, a 737 KB upload with saves injected mid-upload (CRC ok), and Float Math 13.080 s. 0 WERR, 0 give-ups, 0 timeouts, max 580 clocks in CMD24, gbref still 791ee820. The give-up path itself was only fault-injected in simulation.
- **Whole-ST netlist bench needs FAST_HANDOFF in the netlist (16 Oct 2026, prefetch-cof).** *Symptom:* a CPU change looked 4-13% slower in `run_bus.sh`, every prefetch-to-prefetch transition 250 ns late. *Cause:* `wf030_syn.tcl` synthesises `WF68K30L_TOP` with its generic default `FAST_HANDOFF = 0`; the bridge's `WF030_FAST_HANDOFF` parameter is ignored by a netlist. The baseline netlist had been made with a hand-edited default of 1, so the comparison was invalid. *Fix:* synthesise every netlist for comparison with `FAST_HANDOFF := 1` (as the board builds). *Lesson:* check that both sides of an A/B netlist comparison were built with the same generics.
- **Helper serial silent after the first warm-reset attempt (OPEN, 16 Oct 2026).** *Symptom:* on vchain db04754 (20:40 UK) and again on option-a 08e1cf8 (23:15 UK), the first `w` after a run of op 1 reloads left the helper UART silent: no reply even to `s`, while the ST kept showing the desktop (so the reset may not have happened). ftdi_sio was loaded and /dev/ttyUSB1 present. *Workaround:* an op 1 reload restores the serial; after `c`, three `w` in a row all answered "ST reset via sysctrl" and reached the desktop. *Cause:* unknown (helper firmware or USB-serial, not the CPU core: the same on two different cores). *Clue (17 Oct 00:30 UK, oa 039c710):* the first `w` after 10 reloads was answered with the helper's command help line ("w / c  reset / cold-boot the ST ...") instead of "ST reset via sysctrl", i.e. the first command after reloads arrives garbled or is taken as unknown; the serial stayed alive this time and the next `w`s worked. *Lesson:* check `hc.sh s` and the `w` reply before counting a warm reset; a DESK grab alone does not prove one happened.
- **Gowin synthesis segfault on a 2-D valid-bit array (17 Oct 2026, caches).** *Symptom:* `gw_sh build_st_helper_hdn.tcl` crashed (rc 139) about a minute in, always right after "Running inference ...", on the I cache branch; the standalone `wf030_syn.tcl` of the same core synthesised fine. *Bisection (syn only):* not the unused dcache file, not `-rw_check_on_ram`/`-replicate_resources`, not RAM init values; a stub I cache built cleanly. *Cause:* the valid bits as `array (0 to 15) of std_logic_vector(3 downto 0)` with a dynamic two-index bit write (`VALID(line)(lw) <= '0'`) and a whole-row read-modify-write. *Fix:* one flat `std_logic_vector(63 downto 0)` written bit by bit in a loop (`75c4c18`), same behaviour (I cache tests and the 92-run regression unchanged). *Lesson:* keep small flag arrays flat in VHDL for Gowin, and run the full ST synthesis, not only the core alone, before calling a core change buildable.
- **Active-low cache pin inverted in the bridge (17 Oct 2026, caches).** *Symptom:* none in the RTL regression (tb030 drives CIINn itself), and the netlist unit bench passed; only a gate-level cache test through the bridge showed ST ROM code being filled while the reserved fast-RAM range was inhibited. *Cause:* `CIINn = ~fast_sel` (CIIN is active low: negated = cachable). *Fix:* `CIINn = fast_sel` (`47eba71`), plus `sim/run_icache_net.sh`. *Lesson:* test every new bridge signal end to end at gate level with a case where it must change behaviour, not just "nothing changed" benches.
- **D cache lookup bypassed by chained cycles (17 Oct 2026, caches).** *Symptom:* the first D cache unit test had no hits at all, and later a read right after a posted write still missed. *Cause:* reads that chain from S5 (OP_CHAIN) or start from IDLE after a posted write (PW_GO) never went through the START_CYCLE path where the hit was checked. *Fix:* a registered lookup on the next address, a hit check at S5 for chained reads, and PW_GO only for writes while the D cache is on (`1cbfdcf`). *Lesson:* every path that can start a bus cycle must pass the cache lookup.
- **Cache commit stall changed ST timing (17 Oct 2026, caches).** *Symptom:* prog_berrwb, prog_fault and prog_fpuprobe changed cycle counts with the D cache off. *Cause:* the one-clock IDLE stall after a cache commit fired after every read. *Fix:* commit only when the cache is on and something cachable or a bus error was seen (`706a0aa`); regression 92/92 identical again. *Lesson:* a disabled cache must cost zero clocks; check with the whole-log compare, not only PASS/FAIL.
- **D cache data in flip-flops instead of RAM16 (17 Oct 2026, caches).** *Symptom:* the first D cache build used 2048 DFFCE and ~6k LUTs for 256 bytes. *Cause:* each bank was written through two index ports, and the lanes were read through a VHDL function that took whole arrays as arguments, so Gowin did not extract them as RAM (the syn log has no "Extracting RAM" line for them). *Fix:* one write port per bank (no write split needed: the two entries of an operand are always in different banks) and direct indexed reads (`cbfcedb`, `ff6af03`): 74 RAM16SDP4, -4.4k LUT, -2.4k registers, timing unchanged. *Lesson:* check "Extracting RAM for identifier" in the Gowin syn log for every array meant to be RAM.
- **TOS 2.06 turns the caches on at boot (17 Oct 2026, board dc_ff6af03).** *Finding:* the desktop Options menu shows "Cache" ticked after a cold boot, so TOS 2.06 writes CACR itself (the TOS code writes $3919 with Cache on, which includes WA). GEMBENCH stayed at 133% because every ST-side cycle is cache-inhibited. *Lesson:* a cache that is "only enabled by software" is enabled on the first boot; WA write allocation still creates entries for ST writes (CIIN is ignored on writes), so D-Q2 needs a board check (TODO.md).
- **MOVEM -(An) decremented twice with one register (18 Oct 2026, f1-movem-timing, caught in sim before commit).** *Symptom:* prog_movemw differed from the old core for `MOVEM.L Dn,-(An)` with a single register: An ended 4 too low. *Cause:* with the new priority encoder the list ends one clock earlier, and the old last-write test (`MOVEM_LAST_WR`, a registered "last bit" flag) came one clock late, so the predecrement ran once more. *Fix:* drive the -(An) stop from `MOVEM_END` (no list bit above the current index, combinational) and drop `MOVEM_LAST_WR`; prog_movemx.s now covers every single register with every base in -(An)/(An)+. *Lesson:* when a state machine gets faster, re-check every registered "last step" flag that was timed against the old sequence.
- **Read-ahead moved prefetches into the bus-error frame (18 Oct 2026, f1-movem-timing).** *Symptom:* prog_movemx frames differed only in the DIB ($2C) after a bus error on a MOVEM read. *Cause:* a read-ahead runs before the control unit asks for that register, so the prefetch pair that used to run before the faulted read now ran after it, before BUSY_EXH froze INBUFFER. *Fix:* `RA_DIB_HOLD` freezes INBUFFER from the clock after a faulted read-ahead until BUSY_EXH (or a drop). Left-over bytes (DIB high word of a .W read, DOB of a read fault) still differ; the 68030 does not define them for a read fault, and all handler-visible fields are identical. *Lesson:* any change in bus-cycle order shows up in the frame buffers first; compare whole frames, then judge field by field which ones are defined.
- **Benchmark names and the blitter (18 Oct 2026).** *Finding:* the image we called "GEMBENCH 6" for weeks (`gbref.st`) holds GEMBench 4.03; GEMBENCH 6.08 is `gb608.st` (title bar "GEMBENCH 6.31"). Its RAM/ROM tests (MOVEM loops) showed a 71/73% gap the 4.03 tests (MOVE loops, 115%) never showed. GEMBENCH 6 also reports "BLiTTER NP" on our system, so its Display group against a blitter STE (46%) mostly measures the missing blitter; against a blitter-less ST it is 93%. *Lesson:* name a benchmark by program and version, keep its image CRC, and pick the reference machine that matches the hardware features actually in use (CPU clock, bus, blitter) before reading a gap as a CPU problem.
- **F3 needed no write queue (18 Oct 2026, f3-write-queue).** *Finding:* the F3 plan assumed the next MOVEM write had to be set up before the current one's outcome was known, which would need a queue and an undo of the (An)/-(An) step on a fault. Tracing the p608w loop cycle by cycle showed the posted write's outcome is already final in its S3 clock (WP_GO), one clock before DATA_RDY, and that is early enough for an S5 chain. *Lesson:* before designing speculation and undo, trace when the outcome is actually known; a signal named "ready" may be a registered copy of a decision made a clock earlier. Also: the GitHub connector's push re-encodes latin-1 bytes to UTF-8 and drops CRLF, so check `git diff -w` after every push.
- **CAS2 wrote the wrong operands and hung back to back (19 Oct 2026, fix-c-indirect, ISA audit).** *Symptom:* `cas2.w` that succeeded wrote Du1 to (Rn2) and Du2 to (Rn1); a second CAS2 right after the first wrote to a stale address and hung the core; a failed CAS2 loaded Dc1/Dc2 swapped; CAS/CAS2 N, V, C were metavalues in simulation; the CCR of a CAS2 whose first compare failed was overwritten by the second compare. Pre-existing (F1 and F3a). *Causes:* (1) the first compare was treated as final whenever the fetch side was in FETCH_OPERAND, so in CALC_AEFF the stale CAS2_COND of the previous CAS2 let writes start during the second read; (2) ADR_EFF_WB is loaded one clock after ADR_MARK_USED, the write went out with the previous address; (3) the Dc selector is latched at DR_MARK_USED in the order EXECUTE then WRITEBACK and named Dc1 first while the data order is (Rn2) first; (4) CAS/CAS2 missing in the ALU's RM/SM/DM case; (5) the CCR suppress terms tested a fetch state the pipelined CAS2 no longer meets. *Fix:* first compare goes to IDLE unless FETCH_STATE = SLEEP, a registered one-clock CAS2_WGAP before each write, Dc2 then Dc1 (UM: with Dc1 = Dc2 operand 1 wins), CAS/CAS2 in the flag case, a registered CAS2_CCHOLD. Regression `prog_cas2.s` in run_rtl. *Lesson:* rarely used multi-operand instructions need a result-checking test (memory, registers and CCR) for every outcome, not just a timing run; a hang in a timing suite is a correctness bug first.
- **Memory-indirect pointer read used a stale address (19 Oct 2026, fix-c-indirect).** *Symptom:* the third `move.w ([bd,An]),Dn` in a row read its pointer at the previous instruction's final operand address (bus error); `jmp ([bd,An])` never read its pointer and hung; `jsr ([bd,An])` jumped to the pointer address; `sub.w d0,([bd,An])` never re-read its pointer. Pre-existing. *Causes:* ADR_EFF is registered, so in the first FETCH_MEMADR clock it still holds the last value (with an idle bus the read went out at once); MEMADR_RDY was set by any DATA_RDY, so the acknowledge of an earlier write that finished while the instruction waited (ADR_IN_USE) counted as the pointer read (JMP hang, RMW without pointer read); JMP/JSR loaded MEM_ADR from ADR_EFF instead of the bus; CLR/JMP/JSR/Scc/MOVE from SR went from FETCH_MEMADR straight to INIT_EXEC_WB, before pointer + od was computed. *Fix:* registered MEMADR_IN gate on the pointer read, MEMADR_RDY only from a read, DATA_TO_CORE before ADR_EFF in the AR_IN_1 mux during FETCH_MEMADR, one SWITCH_STATE address clock for those ops. Regression `prog_memind.s`. *Lesson:* every registered address needs one clock between the state that selects its inputs and the bus request that uses it; check "ready" flags against the cycle type (read vs write).
- **Interrupt one instruction after the mask drop is correct (19 Oct 2026).** A pending interrupt after `move #$2000,sr` is taken after the next instruction. MC68030UM 8.1.9 (Fig. 8-4 to 8-6): IPEND asserts only after IPL is synchronised with the new mask and is checked once per instruction, so the interrupt is taken at STAT1 (example 1). Not changed. *Lesson:* check "late" exceptions against the manual's boundary rules before fixing them.


## T6 timing padding (19 Oct 2026)
- Pad in the ALU with a registered down counter loaded at ALU_INIT; never pad an op whose result drives a control
  decision at ALU_ACK (CHK trap): parking it let the next instruction run before the trap.
- Holding OPCODE_REQ does nothing for memory-indirect; prefetches chain inside the bus interface. Hold PF_HOLD instead.
- CAS2/CAS/TAS are RMC sequences on the 68030: no prefetch may sit between their reads and writes.
- Rebuild sim benches into separate dirs; editing sources mid-run produced a spurious all-FAIL run_rtl.
- A padded ALU op whose result decides control flow (CHK trap) needs the control unit to wait for ALU_ACK
  (CHK now waits in SLEEP like DBcc), not just the ALU to hold BUSY.
- Barrel shifter correctness: check against the old bit-serial core over every op x size x count (incl. 0,
  size, size+1, 63) with CCR (prog_shift); ROXx period is size+1.
- On linserver use `pgrep -x gw_sh`: `pgrep -f "gw_sh build"` matches its own ssh command line.

## TT-RAM detection (20/21 Oct 2026)
- **Root cause: CPU bug [C2].** WF68K30L computed the CMPA.W flags from bit 15 (MSB by operand size) instead of all
  32 bits of An. EmuTOS sizes TT-RAM with `cmpa.w #0,a2; bgt` and a2 = `$010FFFFF` (low word `$FFFF`), so the
  loop ended at once and `_ramtop` stayed 0. Fixed in the ALU (no switch): CMPA takes N/Z/V/C from bit 31 and the
  unextended An. *Lesson:* sized-compare flags for address ops are always 32-bit; check An-destination ops
  (CMPA/ADDA/SUBA) against values whose low word has the opposite sign.
- Found by calling EmuTOS's own routines from the boot cartridge (`ttram_detect` at `$E0CE08`, `is_bus32` at `$35C2`
  in the 1.4 256K UK image) and comparing with a hand-written copy of the probe that used long compares.
- A bitstream reload does not clear SDRAM: TOS may reuse an old `_ramvalid`/`_ramtop`. The core now masks reads of
  memvalid (`$420`) and `_ramvalid` (`$5A8`) after por until their first write (sampled at CAS inside sdram.v), so
  every load re-probes. The earlier crash with the `$5A8` mask (tt5) was not TT-RAM use; that build had -8.2 ns.

## FrontBench prgflags 7 black screen (21 Oct 2026)
- **Root cause: CPU bug [C3].** In `wf68k30L_bus_interface.vhd`, the odd-opcode address-error check (AERR_I, the
  START_CYCLE abort, OPC_LEGACY) tested `ADR_IN_P(0)`. While the control unit requests data, `ADR_IN_P` is the
  *data* address, and a data-cache read hit drops `RD_REQ`. So an odd-address byte read that hits in the D-cache,
  with an opcode request pending, raised a false address error (vector 3, fault address = the data address). Fix:
  test `OPC_ADR(0)` (PC_L).
- Never seen before TT-RAM because the ST side is cache-inhibited (CIIN), so no data hit could happen. TT-RAM is
  the first cachable memory. Caches off (CACR 0) hid it; Hatari ran the same program fine.
- *Lessons:* any "no bus cycle" path (cache hit, held read-ahead) must not leave another request looking at the
  shared address bus. Test caches with **code running from cachable memory**, not only data: the bus-level and RTL
  benches passed while the test code was in uncached ROM, and failed at once with the code copied to TT-RAM
  (`sim/rtl/prog_ttcache.s`, tb030 now has a 32-bit cachable TT port at $01000000).
- Bisect on the board with a small AUTO menu (SEL.PRG: CACR before Pexec) instead of desktop clicks.

## Incomplete sensitivity lists: RTL sim can differ from hardware (21 Oct 2026)

- Gowin EX4749 flagged `CHK2_RN` missing from the ALU COND_CODES process list (CHK2/CMP2 Z flag). A script audit
  (`sens.py`: signals read in each combinational process vs its list) found two more: `OPC_ADR` in BUS_IF
  BUS_CTRL_DEC (added with [C3]) and `MOVEM_FIRST_RD` in CONTROL FETCH_DEC (MOVEM memory-to-register path).
- Synthesis ignores sensitivity lists, so the hardware was always combinational; only the RTL simulation could lag.
  An RTL bench that "passes" proves nothing about a path whose process misses a signal.
- *Lessons:* whenever a signal is added to a combinational process, add it to the list (or use `process(all)`
  under VHDL-2008), and treat every "may differ" synthesis warning as an error. Rerun the audit after core edits.
  CHK2_RN is not the TT-RAM cause (no test uses CHK2/CMP2).

## TT-RAM caches-on SP -2 slip: block-RAM read-during-write in the I-cache (21 Oct 2026)

- **Root cause [C10].** `WF68K30L_ICACHE` describes DATA_RAM as an asynchronous-read array, but Gowin mapped it
  to a block RAM (SDPB, READ_MODE 0) and retimed the read address onto the D input of the F_ADR register, so the
  read is sampled at the clock edge. When a prefetch fill writes a long at edge E and the queue looks up the same
  long right after E (a taken branch to 4n+2 inside the long just fetched, e.g. TTM1 `beq` to 010001CE), the block
  RAM returns the OLD long (no write-through) while VALID and TAG, which are flip-flops/LUT RAM, already say hit.
  The decoder got `3F3C` (move.w #2,-(sp) from 010003CE, the previous tenant of slot C3) instead of `5888`, so SP
  slipped by 2 and the next rts faulted (EXC 2 frame 2704FFC6 0100A008 FFFF3005).
- Fix: a write-to-read forwarding register (FW_V/FW_IDX/FW_DATA) in front of HIT_DATA. RTL behaviour is
  unchanged; it holds for any RAM mapping. tt19 (71624aa): TTM1 caches on, I-only and D-only all pass.
- How it was found: RTL, gate-level reviews and STA all looked clean. A DIAG ring of the decoder word stream
  (Q_HEAD, opword, queue flags, I-cache index fields, ISP, cycle stamps) caught the wrong word and its exact index.
  Then the synthesis netlist (`.vg`) showed the DATA_RAM primitive.
- *Lessons:* the RTL simulation of an inferred RAM is not the hardware when synthesis may pick a block RAM: check
  the `.vg` for which primitive each array became (SDPB/DPB = synchronous read). For a write and a read of the same
  address in neighbouring clocks, either add forwarding or force distributed RAM explicitly. Alignment-dependent,
  layout-dependent, deterministic board failures that RTL cannot reproduce point at primitive semantics, not at
  timing.

## A false-by-opcode path can be the worst path: CHK2/CMP2 term carried the MOVEM F3 decision (22 Oct 2026)

- **Symptom.** tt20 worst setup path -4.887 ns, a half-cycle clk_cpu030_n[R] -> clk_cpu030[R] path (31.25 ns budget,
  36.085 ns data delay): `SLICE_CNT_N_2` -> `T_SLICE` -> `WR_EARLY` -> (F3_EARLY, ALU_BSY_M) -> `ALU_INIT`
  (fanout 393) -> `USE_DREG` -> `AR_IN_1` -> `ADR_MUX` -> `+BASE_DISPL` -> `ADR_EFF_VAR` -> `+ADR_OFFSET` ->
  `ADR_EFF_I_27`. About 19 LUT levels plus two 32-bit carry chains.
- **Cause.** `USE_DREG`'s CHK2/CMP2 arm used `ALU_INIT_I`, and `ALU_INIT_I` includes the [F3] MOVEM back-to-back term
  (`WR_EARLY`, valid only in the S3 half clock). OP cannot be MOVEM and CHK2/CMP2 at once, so the path can never
  carry a transition, but STA times it.
- **Fix [T7].** `ALU_INIT_C2`: the same function as `ALU_INIT_I` for CHK2/CMP2 (ALU_BSY = 0, INIT_EXEC_WB, no write
  fault, PHASE2), without the MOVEM term. No switch; behaviour identical (a clock-sampled simulation assert checks
  `ALU_INIT_C2 = ALU_INIT_I` whenever OP is CHK2/CMP2). New bench `prog_chk2.s` (CHK2/CMP2 coverage; none existed).
- **Lesson.** Before pipelining a failing path, read the netlist cell names along it and ask whether every leg can
  really be active in the same clock. A shared "init" strobe with a fast MOVEM term leaked into an unrelated
  opcode's address mux; giving that opcode its own strobe removes the path without changing a single cycle.

## Second false-by-opcode leg: UNLK's SP write carried NEXT_FETCH_STATE (22 Oct 2026)

- **Symptom.** After [T7], tt21 worst -1.010 ns, same half-cycle clk_cpu030_n -> clk_cpu030 shape: `DSACK_In_0` ->
  `WR_EARLY` -> `F3_EARLY` -> `MOVEM_PVAR` -> `NEXT_FETCH_STATE` -> `AR_WR_1` -> `AR_IN_1` -> `ADR_MUX` -> adders ->
  `ADR_EFF_I_26`.
- **Cause.** `AR_WR_I`'s UNLK arm tested `NEXT_FETCH_STATE /= SWITCH_STATE`, and NEXT_FETCH_STATE carries the MOVEM
  F3 decision. For UNLK, FETCH_DEC always goes SWITCH_STATE -> CALC_AEFF, so the term was constant '1'.
- **Fix [T8].** Drop the constant term. No switch, behaviour identical (clock-sampled sim assert that UNLK never
  stays in SWITCH_STATE).
- **Lesson.** Same as [T7]: a fast, late signal (here via the next-state decode) shared into an unrelated opcode's
  enable is a timing path even when it is logically constant there.

## Third half-cycle leg: CLK_F-sampled pins into WP_GO (22 Oct 2026)

- **Symptom.** tt23 (265e3fb, cartridge off) worst -1.203 ns, clk_cpu030_n -> clk_cpu030 half cycle:
  `HALT_In` -> `WR_EARLY` (3 LUTs) -> `F3_EARLY` -> `MOVEM_INH_WR` -> `NEXT_FETCH_STATE` -> `IPIPE_FLUSH` -> `PC_I` adder ->
  `PC_I_27`. tt22 had the same path at +2.879 ns; removing the cartridge only moved placement.
- **Cause.** `WP_GO` (= `WR_EARLY`) combined several flip flops clocked on CLK_F (`HALT_In`, `DSACK_In`, `STERM_In`,
  `BUS_FLT_N`, `SLICE_CNT_N` through `T_SLICE`) with CLK registers in about three LUT levels, all inside the half
  cycle before the rest of the [F3] MOVEM decision.
- **Fix [T9].** One CLK_F flip flop `WP_NEG` holds the S3 test and the pin terms, computed on the same edge from the
  same pins (SLICE_CNT_N <= SLICE_CNT_P there, and SLICE_CNT_P only changes on CLK). The redundant `WAITSTATES = '0'`
  term (implied by S3, DSACK, RESET_OUT_I = 0) is dropped. No switch, behaviour identical: a clock-sampled sim
  assert compares WP_GO with the original decode every clock; run_rtl PASS, cmp_full all progs x WS 0/1/2/3/7 SAME,
  movemx SAME.
- **Lesson.** In a half-cycle path, fold the negative-edge inputs into a single negative-edge flip flop at their
  source, so only one LUT level is left before the CLK-domain logic.

## TOS 2.06 hangs with TT-RAM: tagged exception vectors (22 Oct 2026)

- **Symptom.** tt24 (TTRAM) + plain TOS 2.06: static ATARI logo after the memory test, no bombs. tt24n (no TTRAM)
  boots to the desktop. EmuTOS is fine on both.
- **Bisection on the board.** Patched-ROM checkpoints (a stub fills the screen with stripes and halts) narrowed it:
  the ACSI/IDE boot loop is fine, AUTO is reached, and it hangs inside the first GEMDOS Pexec (`$E011F8`) before GEM.
- **Cause.** At `$E004E0`, TOS 2.06 fills vectors 2..63 with `$E010E2 + (n << 24)`. The bomb handler reads the
  vector number back from the high byte of the PC, which only works because a 68000 ignores A31:24. With TTRAM the
  bridge sent every A31:24 other than $00/$FF/$01 to a bus error. So the first exception taken through one of these
  vectors fetched `$nnE010E2`, which bus-errored, and vector 2 (`$02E010E2`) bus-errored again: an endless BERR loop.
  Without TTRAM the 24-bit wrap hides it.
- **Fix [T10].** Program-space cycles (FC 2/6) with A31:24 other than $01 take the ST side (24-bit wrap, as on a
  68000). Data cycles still bus-error, so TT-RAM sizing is unchanged: EmuTOS reads up from $01000000 until a BERR
  at $02000000, and IS_BUS32 uses $0100000C. No switch. ST timing is unchanged (the ST side ignores A31:24).
  prog_tt.s checks a jump to `$03E0xxxx` ($132C = 1) and the $02000000 data BERR ($131C = 1). run_rtl PASS; the
  core VHDL is unchanged.
- **Second tag [T10b].** With T10 the boot showed 2 bombs. A ROM stub that dumps the saved frame at the bomb exit
  gave PC = `$E00D80`, `movea.l (a0),a0`, in the BIOS/XBIOS trap dispatcher. Table entries with bit 31 set are
  indirect (for example `$80000472`), and the dispatcher reads them through that tagged address. So A31 = 1
  ($80..$FF) now always takes the ST side, and the data BERR is kept only for $02..$7F (TT-RAM sizing, TT_RING
  $7E). prog_tt.s also checks that a data read at `$80001330` returns ST `$1330` ($1334).
- **Lesson.** On a 32-bit bus behind 68000-era TOS, high-byte-tagged pointers are real (bomb vectors, $80
  BIOS indirections). Keep the 24-bit wrap for instruction fetches and for A31 = 1; bus-error only the data range
  that memory sizing probes. To bisect a silent hang, patch ROM checkpoints and dump the saved exception frame.

## TODO 9: blitter hang in the TOS VT52 scroll = RMC/BR deadlock in the bridge [T9b]

- **Symptom.** With Blitmode(1), the first TOS console scroll hung the machine hard, even at IPL 7, and a timer
  A watchdog never ran. The same blits from RAM code (scroll, clear, HOG font blits, back to back) always passed.
  Running TOS's own restart loop (`move.w d2,(a5)` / `tas (a5)` / `nop` / `bmi`, at $E06670) hung, which also
  reproduced in the full ST bench (`prog_scrom2.s`, exact TOS alignment: tas at 4n+2): no ST cycle after the
  prefetch at `$E000EC`.
- **Cause.** The WF68K30L asserts RMCn early, during the blitter start write and the prefetches before the TAS
  read. The blitter asserted BR right after the start write. The bridge then refused a grant (bg_block includes
  rmc_lock) and also refused to start the 030's next cycle (`bus_avail` needed BRi high). The 030 waited for
  its prefetch and the blitter waited for BG: a deadlock. From RAM the timing differed and the window was missed.
- **Fix.** `bus_avail = (BRi | rmc_lock) & BgackI & (arb == A_IDLE)`. While RMC is held, the 030 keeps the bus as
  a 68000 does through an RMC sequence, and BR is served once RMC is released. No switch. flash_dspi was checked
  and is not involved (no missed or short ROM selects in the bench).
- **Lesson.** Any arbiter that blocks the grant during a lock must not also block the lock holder: check both
  sides of every hold condition. A loop that hangs only from ROM points at timing, so reproduce it with the
  exact code and alignment.

## TODO 9 follow-up: cycle-correct RMC in the WF68K30L [RMC1]

- **Problem.** The control unit's `RMC` was high for the whole TAS/CAS/CAS2 instruction, and the bus interface
  drove `RMCn` and its own bus lock straight from it. RMCn went low on prefetches and on the previous
  instruction's writes, before the locked read, and the core refused BR there (the root of the [T9b] deadlock).
  The prefetcher also ran between the locked read and its write (`RD, PROG, PROG, WR` with RMCn low).
- **Change (bus_interface).** `RMC_PIN` drives RMCn, the BR hold in the bus controller and the arbiter:
  low from S0 of the first operand read while RMC is set, held through the reads and writes, and released
  after S5 of the write that matches the last locked read (`RMC_NR`/`RMC_NW` cycle counts; CAS2 = R R W W).
  If no write comes (failed compare), it is released when RMC drops. While the lock is held and writes are
  still owed, no opcode cycle may start (`PF_REQ`/`OPC_LEGACY` masked by `RMC_HOLD`). MC68030UM 7.6.
- **Latent race found (control).** Without a prefetch between read and write, CAS requested its write in
  the clock that ADR_EFF_WB is loaded (one clock after ADR_MARK_USED) and wrote to the previous instruction's
  address. CAS2 already had the fix ([C1] `CAS2_WGAP`); it now covers CAS too.
- **Checks.** GHDL bench, old core vs new, programs prog_* at 0/1/3 wait states: every log identical except
  prog_tas/prog_cas2/prog_dcache (the RMC programs), whose write sequences (address, size, data) are
  identical; RMCn falls with AS of the locked read and rises one half clock after AS of the last write.
  Full ST bench prog_scrom2 (exact TOS tas loop, blitter): completes (600DC0DE, 39 blits, same checksum),
  ~260 us sooner than before; identical trace with and without the [T9b] bridge change, so the deadlock
  window is gone in the core itself. The bridge change stays as a guard.
- **Lesson.** A pin that only means something per bus cycle must be derived from the bus cycle, not from the
  instruction state. Removing a cycle from a sequence can expose address/data races the cycle used to hide.

### Failed CAS/CAS2 compare: no write cycle [RMC2]

- **Rule.** MC68030UM 3.2.11 (Table 3-11: CAS "destination - Dc -> CC; if Z then Du -> destination") and
  7.3.3 (the RMW cycle "conditionally modifies the data ... and may write the data out to memory"; Fig. 7-29:
  no write -> negate RMC, unlock the bus). Only the MC68040 writes the operand back on a failed compare.
- **Bug found (alu).** The structure was already right (EXECUTE -> WRITEBACK on ALU_COND = false, and
  [RMC1] releases RMCn when RMC drops with no write owed), but `ALU_COND_I` for CAS had an unsized byte term:
  `OP = CAS and RESULT(7 downto 0) = 0`. A word or long CAS whose low bytes matched (e.g. mem $1234, Dc $5634)
  counted as equal: it wrote Du to memory and did not load Dc, while the CCR (full width) said Z = 0. prog_cas2
  case 7 hid it because Du happened to equal the memory value. Fix: the byte term tests `OP_SIZE = BYTE`.
- **Checks.** prog_cas2 case 8 (word CAS fails, low bytes equal: memory unchanged, Dc = memory, N C set) passes at
  WS 0/1/3/7; on dade512 it writes $9999. RMC windows (RMCMON) at WS 0/1/3/7: TAS RW x30; CAS ok RW, CAS fail R;
  CAS2 ok RRWW / RRRRWWWW, CAS2 fail RR; no PROG inside a window; after a failed compare RMCn rises before the
  next opcode cycle and RMC_LK/RMC_DONE/counters clear with RMC (no lock held over). Old (dade512) vs new full
  logs at WS 0/1/3: all prog_* identical except prog_cas2 (the failing-CAS write is gone, 4 cycles fewer).
- **Lesson.** Check a condition flag against the flag register it is meant to agree with: here Z and ALU_COND
  disagreed and nothing compared them.

### Gowin V1.9.12.04 build stopped: flash clock wire renamed [GW1204]

- **What happened.** A friend's build with Gowin V1.9.12.04 stopped in place-and-route with TA2003/TA2004
  ("Cannot get clock with name 'ae350_flash_clk'", `atarist_st_helper.sdc` lines 91-127). Reproduced exactly here.
- **Cause.** The timing file finds the AE350 flash clock by the wire name `ae350_flash_clk`. V1.9.12.04's synthesis
  merges that wire away and calls it `n250_3`, so the timing file finds nothing and every line using that clock fails.
- **Fix.** `top.sv` marks the wire `(* syn_keep = 1 *)` so synthesis keeps its name. The timing file is unchanged.
- **Checks.** Main build (`build_st_helper.tcl`), no errors and no negative slack on any clock in both versions:
  V1.9.12.03: clk32 35.35 MHz, clk_cpu030 22.88 MHz, 40240 LUTs. V1.9.12.04: clk32 33.55 MHz, clk_cpu030 21.79 MHz,
  40408 LUTs.
- **Lesson.** If a timing constraint names an internal wire, mark that wire keep, or a different tool version may
  rename it.

## Flash left in continuous-read mode across a JTAG reconfigure: helper silent after every reload
**Symptom:** after any FPGA reload without a power cycle (op 53 + op 1, op 1 alone, or an SRAM load), the AE350 helper printed nothing and
never answered on U15. TOS still booted. A replug always fixed it, and so did a programmer flash op (verify, op 66) before the load.
**Cause:** flash_dspi.v (the ST's TOS reader) runs the SPI NOR in dual-I/O 0xBB **continuous read** (mode bits M5:4 = 10). The flash then
takes every CS# cycle as address + mode bits with no command. A JTAG reconfigure resets the FPGA but not the flash, so the AE350 boot loader's
read of 0x600000 was misread, the helper image was garbage, and the helper never came up. The ST reader re-inits the flash for itself, so TOS was fine.
PLLs were ruled out on the board: a no-PLL "alive" bitstream and a one-PLL variant both talked, and the PLL locked.
**Fix:** `flash_unstick.v`. After por, while the AE350 is in reset, the fabric sends a mode-bit exit (CS# low, 16 SCK with IO0 = IO1 = 1),
then 0x66 and 0x99 (reset), and waits 40 µs. st_helper_ctrl releases the AE350 only after that (`fu_done`). Sim: `sim/tb_flash_unstick.v`.
**Lesson:** a design that leaves an external chip in a sticky mode must put it back at its own start-up, not rely on power-up. JTAG reloads
do not reset the board.
## WF68K30L: CpID 0 (PMMU) F-line must be privileged; PMMU stage 1 (branch pmmu)
- Symptom: user-mode `$F0xx` (CpID 0, MMU) opcodes took Line-F (vector 11). MC68030UM p. 9-65 says every MMU
  instruction is privileged: in user mode they must take privilege violation (vector 8) first. Fixed unconditionally.
- Stage 1 PMMU adds PMOVE TC/TT0/TT1/MMUSR/CRP/SRP with manual masks (TC $83FFFFFF, TTx $FFFF8777,
  MMUSR $EE47, CRP/SRP $FFFF0003_FFFFFFF0). TT0/TT1 matches with CI=1 drive CIOUTn and block cache fills.
  No ATC or table walk yet: TC.E is stored but translation is identity. EmuTOS 1.4 (CONF_WITH_68030_PMMU)
  writes CRP/TC/TT0/TT1 with PMOVE abs.L at boot, so CRP/SRP had to be in stage 1. TOS 2.06 has no PMOVE.
- Lesson: PMOVE reuses the MOVES operand path; the R/W bit is ext-word bit 9 (not MOVES bit 11). Any mux keyed on the
  direction must check BIW_1(9), or data reads back as 0.

## WF68K30L: a TT cache-inhibited write must not touch the data cache (branch pmmu, e68e21f)
- Rule: MC68030UM 6.1.2 p6-8: "when CIOUT is asserted, the data cache is completely ignored, even on write
  cycles operating in the write-allocation mode". 6.1 p6-3: a read that hits the cache ignores the MMU, so CI bits only
  matter for accesses that go to the bus.
- Bug: stage 1 fed TT CI only into CIIN (fills). A write into a TT CI block still updated a hit, or allocated with
  CACR WA set. Fix: DC_WR_GO is gated by a TT CI match on the write's own address and FC. prog_pmmu case: write-allocate
  $1111, TT CI write $2222, the hit then reads stale $1111 (as the manual says), and $2222 after CD.
- Lesson for tests: after changing TTx/TC, clear the caches (CACR CI/CD) before timing a cache-inhibited region,
  or the old lines keep hitting (the first PMMUTEST board run "failed" this way).

## WF68K30L: MMU between the bus interface and the pins; a running cycle keeps its translation (branch pmmu, stage 2b)
- Design: `wf68k30L_mmu.vhd` (22-entry ATC, table walker) sits between the bus interface and the CPU pins. With TC.E = 0
  it is a plain wire, so every old sim program gives a byte-identical bus log (cmp_full.sh, all prog_*.s, WS 0 and 3).
- Bug found in sim (WS >= 3 only): the PMOVE to TC writes back while the next prefetch is already on the bus. TC.E going
  to 1 in the middle of that cycle switched the address mux and blocked the cycle half way, and the table walker then
  took the old cycle's DSACK as its own and read garbage descriptors. Fix: a cycle the pins already run keeps the
  translation (pass-through / physical page / CI) it started with until AS negates; only new cycles see the new TC,
  TTx or a flush. Same rule protects against PFLUSH/PMOVE flushes in the middle of a cycle.
- Bug: a write through a root-pointer page (CRP DT = 1, no descriptor in memory) stored an ATC entry with M = 0, so the
  retried write missed again (write + M = 0 must search) and the walker looped forever. Fix: the entry made by a write's
  search is marked modified. (The manual: the M bit in the ATC records that the page descriptor's M is already set.)
- Lesson for sims: a test that briefly enables TC (stage-1 prog_pmmu/prog_mmucfg) needs a valid root pointer once
  translation is real; they now load an identity CRP (DT = 1) first.
- Known deviation (core, not MMU): RTE does not rerun a faulted *write* (SSW DF); a faulted read is rerun. Demand paging
  of writes needs that; listed for stage 3.
- Bug (board, PMMUTEST pmmu3): PFLUSH/PLOAD/PTEST are decoded as an F-line LEA with the An write switched off. The data
  register write strobe is "on at every writeback unless an An write locks it out", so with the An write gone the
  instruction wrote its EA into Dn (d5 = $00029000 after `move.l (a1),d5; ptestr #5,(a1),#7`). Fix: the MMU LEA
  never writes a register; prog_pmop now checks a data register across a PTEST.
- Lesson: when an instruction borrows another's path and switches one write off, check every strobe that was keyed on
  the one you removed (here DR_WR_1 used AR_WR as its lock).
- Bug (sim, prog_xlate2): the walker checked a table's LIMIT only when the *next* table was long. MC68030UM 9.5.1.x: the
  limit belongs to the long descriptor (or root pointer) that points to the table, whatever that table's format. A long
  table descriptor with DT = 2 (short next table) ignored its limit. Fix: the check depends only on the limit coming from a
  long descriptor / root pointer (LIM_ON).
- Bug (sim, prog_xlate3, stage 3): the walker ORed bit 2 (WP) of *every* valid descriptor into the walk's WP, including an
  indirect descriptor. In an indirect descriptor bits 31-2 are the address of the page descriptor (MC68030UM 9.5.1.11/12,
  Figures 9-17 and 9-18), so a pointer such as $6906 made the page look write protected (PTEST gave W). Fix: only table and
  page descriptors add to WP (and S on long ones); prog_xlate3 has an indirect pointer with bit 2 set.
- Lesson: a descriptor field is only that field for the descriptor types that have it; check the DT before reading flags.
- Stage 3: RTE of a format $A frame now reads the SSW ($0A); with DF = 1 and RW = 0 it reads the fault address ($10)
  and the data output buffer ($18) and reruns the write with the SSW's FC and size before restoring PC and SR
  (MC68030UM 8.1.2, 8.2.1). Before this a demand-paging handler that fixed a page saw the faulted write lost.
  prog_df covers word, odd byte and long writes with the handler fixing WP and TC left on; prog_xlate's WP case now
  expects the rerun. Limits: format $B frames still restart (no rerun); a rerun that faults again takes a new bus error.
- Bug (review against the M68000PRM, stage 3): the decoder accepted PMOVE with (An)+ and -(An) for TC, TT0/TT1 and
  MMUSR. The 68030 PMOVE takes control alterable modes only (PRM pp. 6-48..6-50; MC68030UM 11.7.1 has no such form), so
  those encodings must take the F-line trap. Fix: decoder; sims rewritten to (An) + ADDQ; prog_pmmu and PMMUTEST T_prm
  check the F-line.
- Bug (same review): the MMU took PFLUSHA as mode 010; it is mode 001 ($2400, PRM p. 6-34). PFLUSHA still flushed every
  entry through the FC/mask path (mask 000), so only its 11.7.2 timing was wrong. Fix: mode 001.
- Lesson: check every encoding against the PRM's field tables, not against what the assembler happens to emit, and test
  the forms that must trap as well as the ones that work.

## Bridge sampled translated 030 pins half a clk_cpu after AS: FreeMiNT halted after `pmove tc` (branch pmmu, F65/F66)
- Symptom (board, pmmu8): FreeMiNT 1.19 with memory protection stops after the FAT/VFAT banner. The diagnostic overlay
  showed the CPU halted (double fault). The last fetch was just after `pmove 12(sp),tc; rts` in MiNT's set_mmu, and the
  last cycle was a table-search read. An RTL replay of the same moment (Hatari RAM snapshot, wait states 0/1/3/random,
  interrupts) and MTREE.PRG (MiNT's exact TC and tree under TOS) on the board both passed.
- Cause (most likely; not yet confirmed on the board, which waits for a replug): the MMU sits between the bus interface and the pins, and with TC.E = 1 it gates AS and
  drives A31:8 from its ATC lookup in the same clk_cpu as AS:
  C_ADR -> HITV -> HIT_OK/XLATE -> BLK -> ASn and H_PA -> A31:8.
  The ST bridge takes a request on the first clk_32 edge with AS low, which is half a clk_cpu (31.25 ns) after AS.
  That path is a whole clk_cpu deep. On pmmu8, clk_cpu030 -> clk32_core failed by -7.0 ns (DC_OA -> FILL_WADR -> MMU ->
  AS -> bridge r_adr CE); on the diagnostic builds it failed by -13 ns. So the bridge could take a half-settled AS or
  address (a logical page, or an AS glitch while the lookup settles) and run an ST cycle with it. That only happens with
  translation on, depends on placement and data, and cannot be seen in RTL simulation.
- Why it was missed: the Gowin "Total Negative Slack" table showed 0 for every clock on these builds. Only the explicit
  F58 `report_timing` clock-pair tables showed the negative slack, and the check only looked at TNS.
- Fix:
  - F65: DC_OA + 4 is registered with DC_OA, which takes a 30-bit incrementer out of the bus address path. It is
    cycle-identical.
  - F66: while TC.E = 1 (the new MMU_ON output), the bridge takes a new 030 request (ST and TT front ends) only on clk_32
    edges that are also clk_cpu rising edges, at least 62.5 ns after AS, and the live same-edge path is off.
  - The SDC gives the paths through the MMU's kept pin-side nets (BLK_PIN, XLATE_PIN, H_PA) two clk_32 cycles. With
    TC.E = 0 those nets are constant and the bridge timing is the old one.
  - Translated ST cycles start up to 31.25 ns later.
- Lesson 1: a combinational output of a lookup (ATC, cache tags) must never reach a sampler of another clock domain on a
  half-cycle path. Either register it or make the sampler wait for a full cycle, and say so in the SDC.
- Lesson 2: check every explicit clock-pair report (tools/timing/timing_pairs.py), not just TNS. No build with negative
  pair slack goes on the board.

## Untimed flash pads: TOS read errors that come and go with placement (pmmu f70-f77, F79)

- Symptom: pmmu f70, f71, f73 and f77hb gave a black screen, or on f77hb "WARNING: BAD ROM CRC IN CHIP E: / O:" and
  bombs; f69, f73hb, f74hb, f78tr and main f70 booted. The logic of the flash path was the same in all of them. The
  F77 register dump showed TOS restoring registers from opcode bytes (ISP = $4E7340DD) and double-faulting at $E0FBBA.
- Cause: flash_dspi.v latched the IO0/IO1 pads straight into eight dout flops per pin. Eight loads cannot go into the
  IOB, and the SDC has no input/output delays on the flash pads, so STA never timed them (no mspi path in any
  timing_pairs report). The routing delay from each pad to its flops changed with every placement; at 100 MHz with SCK
  on a 22.5 degree PLL phase there is no margin for that.
- Board (SRAM): f79hb, f79rel and f79ovl (three placements) 3/3 cold boots each, no ROM CRC warning, TOS desktop, pmt5 PMMUTEST running with PASS lines.
- Fix (F79, ST_HELPER flash reader): one register per pad (ireg_in_iob), dout latched one clock later (states 26-33,
  CS# still rises after state 32). The sample instant is the same clk edge as before (sim: bit-identical to the old
  reader). main has the same unregistered latch and no pad constraints.
- Lesson 1: a pad sampled at 100 MHz must go through one IOB register, and an unconstrained I/O is a placement lottery:
  give it set_input/output_delay or an IOB register, and check that the path shows up in STA.
- Lesson 2: "same logic, different placement, different behaviour" means look for untimed paths first (pads, async
  crossings, clocks through LUTs), not for logic bugs.

## WF68K30L: indexed EA used the previous brief word's scale (FreeMiNT memory protection halt, branch pmmu, F93)

- **Symptom.** FreeMiNT with memory protection on stopped on the board after the FAT/VFAT banner. Hatari and RTL
  simulation ran on. A board trace of MiNT's clear loop showed `clr.l (0,a4,d1.l*4)` stepping by 2 and the next
  `clr.w (0,a5,d1.l*2)` stepping by 4: each instruction used the other one's index scale. The word clear ran
  twice as far as its buffer and zeroed a byte of MiNT's page-type map, so a page was marked invalid and MiNT halted.
- **Root cause.** In `wf68k30L_address_registers.vhd` the scale is a separate register, latched from the brief
  extension word on the `STORE_ADR_FORMAT` clock edge. The scaled index (index x scale) is computed in a clocked
  process on that same edge, so it read the scale register before it had been updated, i.e. the previous indexed
  instruction's scale. The index register itself was the new one.
- **Fix (F93, 39ab2c4).** On the store edge the scaled index takes the scale straight from the extension word.
  No switch. Board: MPTEST (child writes to parent memory get SIGBUS/SIGSEGV, parent unchanged, children run side
  by side) passes with 0 failures.
- How it was found: a BRAM bus trace on the board (cpu_trace, triggered by PC and address) of the loop's writes,
  compared with the instruction encoding. The netlist had no RAM in this path, so it was not a tt19-style
  block-RAM read; the caches were not involved.
- *Lessons:* when a value is latched into a register on edge E, anything computed on edge E must use the source
  (here the extension word), not the register. RTL simulation that passes does not clear such a race if the
  result's use timing differs on the board. Look for "one instruction late" patterns (a field from the previous
  instruction combined with the current operand) as a sign of it.

## WF68K30L: full-format indexed EA used the index Dn before the previous instruction wrote it (FreeMiNT GEM launch crash, branch pmmu, F97)

- **Symptom.** FreeMiNT 1-19-4a6 (030 kernel, memory protection on) from a FAT16 ACSI disk: with EmuTOS from ROM
  "MEMORY VIOLATION type=hardware RW=r AA=2E020613 PC=101B258" in pid 0 right after the keyboard table; with the
  EmuTOS PRG over TOS 2.06 "RW=w AA=0" at "Launching GEM". Even a 60-byte GEM.PRG crashed the same way. Hatari ran
  the same disk to XaAES/TeraDesk. The fault PC is kernel text+19c2c, after
  `lsl.l #3,d0 ; movea.l (bd.l,d0.l),a0 ; movea.l (a0),a0` (full extension word, base suppressed, 32-bit bd).
- **Proof.** EATEST.PRG (same sequence, table of known values) on the board: index 0 correct, 1..7 wrong. The
  values read match d0 from *before* the lsl (idx*3 instead of idx*24: bytes +3..+21 of the table). Brief format
  `(0,a1,d0.l)` and `(An)` read the right values. RTL sim (tb030, prog_fidx.s) reproduces it at all wait states.
- **Root cause.** `wf68k30L_control.vhd` FETCH_EXWORD_1: the brief format waits there until the index register
  is no longer in use (ADH: DR_IN_USE / AR_IN_USE), but the full format left the state on EW_ACK straight to
  FETCH_D_HI / D_LO / OD / MEMADR without that check. `STORE_ADR_FORMAT` latches INDEX (DR_OUT_1) on that exit
  edge, so an index written by the instruction right before was taken before its write-back. Memory indirect
  `([bd,Dn.l])` was affected the same way.
- **Fix (F97).** In FETCH_EXWORD_1 a full-format extension word stays in the state (EW_RDY keeps the word) while
  the index register (Dn: DR_IN_USE, An: AR_IN_USE) is in use; the full-format exits also accept EW_RDY.
  Regression: `sim/rtl/prog_fidx.s` + `expect_fidx.txt` in run_rtl.sh (full format bd.l/bd.w with and without
  base, word index *8, brief, memory indirect; WS 0/1/3/7, CIMODE 0/1, FASTH 0/1).
- *Lessons:* every path out of a state that latches an operand needs the same hazard interlock; when one
  addressing form has a "wait while in use" check, check all its sibling forms. "Value from one instruction
  earlier" again (as F93), this time the register value instead of the scale. A tiny board-side test program
  copied from the crashing code (EATEST) found it in two runs where a full OS boot took 5 minutes per try.
- **One pattern, three bugs (C10, F93, F97).** In plain words: something reads a value at the moment it is being
  changed, and gets the old one. C10 (I-cache, "TT-RAM caches-on SP -2 slip"): the cache read the long a fill had
  just written and got the old long, because the block RAM had no write-through. F93: the scaled index was computed
  on the edge that loaded the new scale, so it used the previous instruction's scale. F97: the full-format EA
  latched its index register before the previous instruction's write-back landed. Each time: the result looked
  like it came from "one write earlier". When a board result is one step stale, look for a register that is
  latched on the same edge (or before) the write that should feed it, and check every path into that latch has
  the same wait/forwarding as the one that works.
- **Method that found it fast.** Take the crash PC from the OS's report, disassemble that spot in the binary, copy
  the exact instruction sequence (same registers, same addressing mode, same preceding instruction) into a tiny
  test PRG with a table of known values, print expected vs got, and run it on the board and in Hatari. Hatari
  passing and the board failing on 20 instructions points straight at the core; then the same sequence becomes
  the RTL sim regression. This took two board runs (~5 min each) instead of many full OS boots.
- **FreeMiNT note (software, not the core).** `sys/arch/mprot030.c` sizes its page-mode table from `_ramtop`
  ($5a4; init_tables: mint_top_tt, tt_mbytes, global_mode_table_size), while `sys/memory.c` takes the alt-RAM
  regions from TOS `Mxalloc(-1, F_ALTONLY)`. `mark_region()` then does an unchecked
  `memset(&global_mode_table[start>>13], mode, len>>13)`. If `_ramtop` is changed (we cleared it to "hide"
  TT-RAM) the table is too small and MiNT bus-errors at ramtop+$3b during boot (0200003b with 16 MB, 0180003b with
  8 MB; same in Hatari). Do not touch `_ramtop`/`ramvalid`; EmuTOS 1.4 256K adds the full TT-RAM with xmaddalt and
  that works with memory protection on.
- **EmuTOS 192K on this core:** EmuTOS 1.4 192K UK (padded to 256K at flash $500000) panics with "Exception
  number 33" (pc $00FCCFE4) before any disk boot. Use the 256K build.
- **F94 reverted, black screens not explained yet.** F94 (ext_io read select registered on clk_32) was never
  board-tested. On the board the F94 build (22b6c04), the first F97 build on top of it, AND the F97 build without
  F94 (f97n) all gave no HDMI picture after a cold boot, while f93n on the same setup showed the EmuTOS desktop.
  The f93n and f97n trees differ only in wf68k30L_control.vhd; a tb030 sim of the EmuTOS 256K ROM boot gives an
  identical bus trace with and without F97 (EmuTOS does not use full-format EAs early). So F94 is not proven bad:
  two different changes giving the same black screen points at placement (see the untimed flash pads, F79) rather
  than logic. Lesson: do not stack an untested timing fix under a functional fix; test each bitstream on the board.
- **F97 fix PENDING (29 Oct 2026; fixed by forwarding, next entry).** The FETCH_EXWORD_1 interlock (all variants: f97n, f97p1, f97B Dn-only, f97fx
  registered wait flag) passes every RTL sim test but gives a black screen on the board; the same tree with the
  old wf68k30L_control.vhd boots. The control.vhd change is reverted on pmmu; prog_fidx stays in the suite and
  fails until F97 is fixed another way (next try: forward the Dn write-back into INDEX in address_registers).
- **F97 fixed by forwarding (29 Oct 2026, f97fw).** No fetch-logic change: the data register file reports whether
  the index Dn still has a write-back pending (DR_USED) and gives its live value; the address unit keeps re-reading
  INDEX from that Dn while it is pending, plus one clock to take the written value. prog_fidx 16/16, run_rtl,
  icache, dcache PASS; timing_pairs pass; 44524 LUT + 5327 ALU, 18213 registers. Board: EmuTOS desktop after a cold
  boot, EATEST PASS, MiNT (MP on) now gets past the old crash to XaAES start. Why every FETCH_EXWORD_1 interlock
  variant blacked the board while RTL sim matched bit for bit is still not explained (sim/hardware mismatch).

- F99 "Pexec() failed" after uploading .hd images (OPEN when written, 29 Oct 2026; the F110 entry below found a separate cause of the same "Pexec() failed" symptom, the SDRAM bank bug). Symptom: MiNT's loader stops with
  "FreeMiNT loader: Pexec() failed!"; it looked like bad uploads. First theory: the image's position on the SD card
  (all failing files started above ~128 MB, the working ones below). DISPROVED: an SD_WRITE_DEBUG build (f99d)
  shows the core uses the correct start sector (361624) and reads the correct card sectors (base + image sector),
  with no read timeouts or bad tokens. The real split is the image CONTENT: every failing image comes from the
  local copy (crc 31dc9006, short MINT.INI with WRITE_BOOT=YES, BOOT.LOG, no 040SP/060SP.PRG); the working ones
  are older images on the card (185-byte MINT.INI, 040SP/060SP present). The same local image boots in Hatari.
  The register change to sd_card.v (direct_start in flip-flops, module-level ds) is harmless and kept.
  Lessons: (1) build_st_helper.tcl rewrites build_sel.vh - add SD_WRITE_DEBUG in the tcl or the sdstate/sdwlog
  readout is junk (0x8C); (2) before blaming hardware for "one file works, the other fails", diff the files'
  contents (config files, logs) and not only their location.
- **F110: SD card FAT corruption was the SDRAM controller reading the wrong bank (FIXED, 30 Oct 2026).**
  Symptom: every MiNT boot wrote 4 wrong bytes into FAT1 sector 2050 at offset 0x34 (clusters 0x1A/0x1B,
  MINT030.PRG's chain), so the *next* boot failed with "Pexec() failed". The FAT2 copy had the same bytes.
  Cause, in plain words: `sdram.v` sends the ST READ/WRITE command (CAS) with the column address but did not
  set the bank, trusting the bank left by the ACTIVE one clock earlier. The TT-RAM engine sets the bank to 1 or 2
  for its own commands, later in the same clocked block, so whenever one of its steps landed on the ST ACTIVE
  clock it overwrote that command and its bank. The ST READ that followed went to the TT-RAM bank, at the ST
  column, and returned TT-RAM data. A second bug in the same engine issued AUTO REFRESH while a TT bank was still
  recovering from an auto-precharge write (tWR + tRP).
  Fix (F110): every ST CAS drives bank 0; TT command steps wait on every ST ACTIVE / REFRESH / CAS clock (they
  never override, and nothing is aborted); TT writes also wait while ST or TT read data is on DQ; an ST write is
  held up to 3 clocks while TT read data is on DQ (its cycle end is kept); TT drives DQ/DQM only on its own
  command clocks; REFRESH is deferred while a TT bank is open or recovering. +46 LUT, Fmax unchanged. Board: 5 MiNT
  boots (MP on and off, 3 cold reloads), every FAT clean, second boots work.
  How it was found (watchpoint chain, one stage per build, each on a fresh image):
  F106 latched CPU writes to the FAT buffer in TT-RAM ($01FDE000): only EmuTOS memmove wrote it, with correct
  data. F107 shadowed every TT write and compared every TT read: no mismatch, so the buffer was never read back
  wrong. F108 latched the ACSI DMA side: the DMA already read the bad long out of ST-RAM, and the sector buffer and
  SD write path passed it through unchanged; the last write into the EmuTOS bounce buffer ($01007C, from a Hatari
  trace) was correct. F109 recorded the SDRAM pins: the write went to bank 0, the DMA's read of the same address
  went out with bank = 1. That pointed straight at the missing `sd_ba` on the ST CAS.
  Wrong turns: (1) MMU translation: ruled out because it happened the same with memory protection on and off;
  (2) "stale TT-RAM read" when the CPU copies the buffer out: F107 disproved it, the TT path was clean; (3) a
  wrong label: the board ROM had been written down as TOS 2.06 when it is EmuTOS 1.4 256K, so for a while the
  Hatari reference looked like it did not match; (4) the TT bench had been "failing anyway" for days because
  `zmask` was left unconnected (X on every ST read), so nobody trusted it and it could not show the bug.
  General rule for the "fine in sim, wrong on hardware when timing coincides" class: every command must drive all
  of its fields (command, address, bank, DQ/DQM ownership) on the clock it is issued, never rely on a value left
  by an earlier command; and the bench must randomise the arbiter phase (tb_ttram `OFFGRID=1 ./run_ttram.sh`:
  ST slot gaps of 8..15 clocks). On the fixed 8-clock grid both the old and new controllers pass; off-grid the
  old one shows exactly the board bug ("RD on idle bank 1"), plus REFRESH with a busy bank, swallowed commands,
  DQ contention and lost ST writes. A bench that keeps failing for a known reason is worse than none: fix it.

## Cycle-accuracy work: measuring cycles honestly (F158-F163, 16-18 Nov 2026)
1. **A cycle-harness gain can come from code alignment.** The sim delay_loop went 87 -> 75 clocks with Phase A (F162),
   but the gain was only on the copies split across a 4n+2 longword boundary; the aligned `subq/bcc` loop the board
   runs did not move (LOOPTEST and BogoMIPS unchanged). Always run cycle tests both longword-aligned and at 4n+2.
2. **Benchmark with the real loops, not synthetic proxies:** LOOPTEST's `subq.l #1,d0; bcc.s` and the kernel's
   `__delay`. LOOPTEST's resolution is one 200 Hz tick (about 0.87%), so smaller differences are noise.
3. **ST-RAM is cache-inhibited**, so every wasted prefetch there costs a full ST bus cycle. The F163 short-branch fix
   (no fetch of an unneeded word before a short branch) gave +50% LOOPTEST in ST-RAM against +12.7% cached.
4. **Early issue of An-writing ops races the next instruction's An use.** EARLY_ISSUE on ADDA/SUBA (and
   ADDQ/SUBQ #,An) let the next instruction read the old An; that was the TOS 2.06 squashed (stacked) menu text found
   by Łukasz Jokiel. Same family as F62d and F145: any early issue needs an An hazard check, not a blanket guess.
5. **When timing_pairs fails, restructure the logic off the critical path** (F163a moved the flag check out of the
   Bcc decision path). Never relax constraints or seed-sweep to get a pass.
6. **Record the test conditions with every cycle figure.** The earlier "BSR/RTS 28 clocks" (against the manual's 15)
   was measured with the subroutine at 4n+2 and the stack in 16-bit low RAM; with an aligned subroutine and a 32-bit
   stack it is 18. Write down alignment, bus width/wait states, cache state and stack location next to each number.


## LESSONS_LEARNED (F167-F169, 23 Nov 2026)

Process lessons from the F167 LINK/UNLK hang, the F168 Fmax work, and the F169 fix.

1. **Sims must include user-mode runs.** The F167 hang (wrong stack on UNLK, busy-bee lock-up in TOS 2.06 AES)
   only appeared in user mode. Supervisor-mode instruction tests, the cycle survey and the existing RTL suite all
   passed on F167/F168. Add a user-mode stress (`lu_stress` here) that covers LINK/UNLK frames, writes before UNLK,
   and both USP and ISP.
2. **Stress with wait states, random wait states and interrupts.** The second F169 bug (UNLK SWITCH writing
   ALU_RESULT into SP) showed up at WS=3, WSRND=3 and CACR=0101 WS=0; WS=0 alone was not enough. Keep IRQ periods
   sparse enough that the test can finish, and judge user-mode checksums (supervisor frame bytes are not
   IRQ-invariant if the test reads uninitialised stack slots).
3. **Coincident MARK/UNMARK needs an explicit priority in `address_registers`.** P_IN_USE has one AR_USED slot.
   If a new AR_MARK_USED lands in the same clock as the previous operation's UNMARK, UNMARK-wins resets MSBIT to
   `"01"` (ISP) and the mark is dropped. Since F167_LU_GO that coincidence is reachable. F169 gives AR_MARK_USED
   priority over UNMARK for MSBIT (RESET still wins first). AR_USED can keep the old UNMARK priority. Any later
   overlap of a write-retire with a stack-pointer mark should be reviewed the same way.
4. **Always SRAM-test TOS desktop before flashing.** F167 was written to flash 0 without an SRAM TOS/EmuTOS/Linux
   gate. It hung at the busy bee, and a power cycle then came up hung until F166 was restored. Load a candidate
   with `pop.sh 2`, cold-boot `gbref.st`, wait ~150 s, and grab once. Only flash after that gate (and the others)
   pass. Flash 0 was put back to F166 and left there for F169.
5. **A remote `while pgrep -f` loop matches itself.** `pgrep -f gw_sh` inside a remote `while` command line that
   also contains those words returns true because it sees its own argv. Wait with sleeps of a few minutes and a
   single status check (`tail` the build log, or a one-shot `pgrep`), never a remote self-matching loop.
6. **Box restarts wipe `/tmp` sim workdirs.** Keep NOTES and `wave_*.ok` stamps in the workspace so verify can be
   resumed (rebuild the GHDL workdirs with `mk.sh`, then rerun `run_verify.sh`; it skips stamped waves). Do not
   start a second verify while the recorded pid is still alive.
7. **Linserver capture:** `ffmpeg` from `/dev/video0`, skip about 90 frames
   (`-f v4l2 -input_format yuyv422 -video_size 1920x1080 -vf select='gte(n\,90)' -frames:v 1`). Retry once if the
   frame is all black; if the picture is a busy bee, confirm with one more grab about two minutes later. Do not
   grab in a loop.
8. **Fmax fixes must be retested on the board for logic bugs.** F168 recovered clk_cpu030 (17.349 MHz) on top of
   F167's LINK/UNLK logic and inherited the hang. A timing-only close is not a functional close.

## LESSONS_LEARNED (F170, 23-24 Nov 2026)

Process lessons from the F170 memory-operand MOVE / RMW work and its verify run.

1. **Update `run_verify.sh` exact-count gates when an intended cycle change lands.** F170 made 17 survey rows
   faster (LINK/UNLK 15 to 14 as a side effect) and the icache unit test DONE counts 3 clocks faster (5736/6680
   against the script's F169 5739/6683). The functional tests passed, but the script still printed `SVY_FAIL`,
   `ICACHE_FAIL` and `VERIFY_INCOMPLETE` because `wave_svy.ok` and `wave_icache.ok` were not stamped. Review
   faster-is-allowed results by hand, then update the gates so a later run does not look like a failure.
2. **Do not leave `WORKDIR` exported to an old core in the sim shell.** A survey started with `WORKDIR=/tmp/w169`
   still in the environment silently ran against F169, so the C-only F170 result was invalid. `run_verify.sh`
   must export `WORKDIR` for the build under test itself; check the workdir path in the log before trusting a
   survey total.

## LESSONS_LEARNED (F171, 24 Nov 2026)

1. **Run stress batches from a frozen, read-only source snapshot, and never edit sources while a batch runs.**
   The GHDL simulator (mcode) re-reads and re-checks the VHDL sources each time a test starts. During F171 the
   sources were edited while the first MOVE stress batch was running: from the eighth configuration on, every
   run stopped with "file ... has changed and must be reanalysed" and wrote empty `done=0` lines, so the whole
   batch was invalid. Copy the sources to a snapshot folder, make it read-only (`chmod -R a-w`), build the sim
   work folders from that snapshot only, and make further changes in a separate folder.

## LESSONS_LEARNED (F172, 24 Nov 2026)

Process lessons from the F172 MOVEM work, the SYNC test bench, and the vC1 verify run.

1. **Rebuild every `/tmp` reference workdir after a test-bench commit.** Commit `06bab9c` added `SYNC`/`BASEW`
   generics to `tb030.vhd`. The F170 s1r ref (`/tmp/w170s1r`) had been analysed against the previous test bench,
   so GHDL refused to run it ("tb030.vhd has changed and must be reanalysed") and the regress compared against
   empty output (`f156=None`). That looked like a DUT `REG_FAIL` but was not. After any test-bench change, rebuild
   the refs (`mk.sh` on the frozen s1r snapshots plus the current repo test bench) before `run_verify.sh`.

2. **The SYNC test bench only works with `BASEW=0` and `WS=0`.** `tb030` waits `BASEW+WS` clocks after asserting
   AS before it performs the TT-region access. A 2-clock STERM cycle has already finished by then, so writes are
   lost and stress runs time out (`done=0`) on both the new core and the F171 reference. Use `BASEW=0 WS=0` for
   SYNC stress (`sim/run_{mv,lu}_sy.sh`); the `st=1` configuration times out on the F171 reference too (test-bench
   limit, not a DUT failure).

3. **Count mem-heavy `okc` from each `mh*.log` summary line, not from `grep -c` over several files.** `grep -c`
   with more than one file prints `file:count` per file, so a wrapper that compares the result to `6` treats a
   pass as `MH_FAIL` and prints `VERIFY_INCOMPLETE` even when every chunk is `ok=24 fail=0`. Read the
   `ok=24 fail=0` line (and the `MATCH`/`FAIL` rows) in each `mh*.log`. Do not write `wave_*.ok` stamps by hand.


## LESSONS_LEARNED (SDR-1: SDRAM at 80 MHz, S1-S8f, 25-26 Nov 2026)

- **80/32 MHz clock crossings are fragile; route them through clk_cpu registers.** The 80 MHz
  controller clock (clk_sd) and clk32 come from the same PLL, but their closest edges are only
  6.25 ns apart. Every direct clk32 <-> clk_sd path (the blitter's request/grant mux into the write
  data, clk32 copies of the CPU-port ack/read data, palette writes) passed in one build and failed by
  0.02-0.5 ns in the next as placement moved (S8d, S8e). Adding stages or re-registering only moved the
  failure to another path. *Fix (S8f):* the blitter reaches the controller through clk_cpu (16 MHz)
  registers: clk32 -> clk_cpu has 31.25 ns, clk_cpu -> clk_sd 12.5 ns, the same as `falcon_bus`.
  The ack and read data come back together the same way. The grant is registered with the request,
  so the mux never mixes stale halves. Palette write ports from clk_cpu are re-registered in clk32
  before the RAM. *Lesson:* do not cross the 6.25 ns pair with anything wide; when a crossing fails,
  change the structure rather than adding stages.
- **Every RAM client needs a 4-phase handshake (S7).** The 80 MHz controller's clk32 ack falls
  3 clk32 after the request drops. The old FDC RAM master asked again after 2 and took the stale
  ack as a new one: it skipped words, and the floppy directory came out garbled (S5). *Fix:* the
  master waits for `ram_ack` low before the next request (`falcon_fdc_ram_master`). The blitter was
  already 4-phase. `sim/tb_sdram_fast` has a 512-word back-to-back FDC stream test (`-DFDC_OLD`
  must still FAIL).
- **Simulate start-up and the TOS cold clear.** `tb_sdram_fast -DSTART` raises a loader request
  during the 200 us SDRAM init, drops PLL lock mid-init and releases the CPU right after the last
  loader word. The long-write test copies the TOS cold-path memory clear (long writes as two
  word cycles on the 16-bit port). Both pass on S8f.
- **USB debugger and flash 0 (unproven lead).** With S8 in flash 0, the SIPEED USB debugger
  dropped during a series of boots and only came back after FPGA recovery mode (no flash-0 load).
  This looks like the old flash-release bug. Five forced cold boots each of S8f and C5 from SRAM
  never dropped USB. Flash-0 boots of S8f are the next check.
- **Board numbers (S8, flash 0):** GEMBENCH 6.31 ST medium Display 147%, CPU 278%, average 202%
  (C5 120/237/169). FrontBench lastcount 1612 (C5 1317 in the same set-up).

## Bugs found (Falcon core)

Findings from the Falcon build, in the same format. Sources: the
`falcon` git log and the 24–25 Nov 2026 NOTES. No item below invents a cause or a
commit that those sources do not state.

- **TOS loader dropped every other word (`73aa520`).** *Symptom:* on the board, TOS could be copied
  with a matching loader CRC and still execute a wrong instruction (a long read of `$FFFC.w` was
  seen). *Cause:* `sd_card` delivers one byte every 4 clk32, so one word every 8 clk32; the loader
  kept only one pending word, and the next word overwrote it (or the new request was cancelled by
  the old ack). The loader CRC is over the SD byte stream, not over SDRAM, so a CRC match did not
  prove the copy. Simulation (`sim/tb_ldrate.v`) showed the old loader losing 2047 of 4096 words
  in 16 sectors (every other word stale). *Fix:* a 256×16 sector buffer and a 4-phase handshake
  (`73aa520`, 24 Nov 2026).

- **Faster ST-RAM/ROM bus, then a cache hang (`d3bfb3d`, `2a4fa13`).** *Symptom:* the bus was slower
  than a real 68030. In `sim/tb_bus_lat.v`, before the fix, RAM word reads were 12.77 clocks, long
  reads 25.60, word writes 12.80, long writes 25.60, ROM long reads 25.60 (no scanout). *Cause /
  fix (`d3bfb3d`, 25 Nov 2026):* the arbiter now parks at phase 7 when idle (the next slot starts
  on the following clk32), read acknowledgement is on the data-out edge, writes are posted, the
  extra ack sync stage is gone, and aligned long reads fetch both words in one burst-2 slot.
  After the fix: RAM word reads 7.10, long reads 11.17, word writes 5.30, long writes 10.45, ROM
  long reads 11.17 (simulation, errors=0). The same commit also made TOS ROM (`$E00000–$E7FFFF`)
  instruction and data cachable, and ST-RAM cachable for program fetches only. *Follow-up:* with
  those caches enabled, TOS hung (described at the time as the `$E00D5A` vsync wait). `2a4fa13`
  kept the bus-latency fix but asserted cache-inhibit on every cycle again. The desktop then
  booted, and GEMBENCH 6.31 (ST medium) measured Display 109%, CPU 218%, average 154%. ROM
  instruction-cache only was later shown to boot (`66940d0`).

- **ROM data-cache halt at `$E1C3B8` (later fixed).** *Symptom:* with ROM instruction *and* data caching
  enabled and RAM still inhibited (bisect3, 25 Nov 2026, 13:42 UK), the board came up on a white
  screen, the CPU halted, PC=`$E1C3B8`, and the bus-error count was 9 (the first was the normal
  `$FF8E09` probe). *Cause (working theory at the time, later proven):* a WF68K30L data-cache
  fill over the 16-bit DSACK port (dynamic sizing). ROM data caching alone was enough to kill
  the boot, so the earlier `d3bfb3d` hang is on the data-cache path, not the RAM instruction
  cache. *Fix:* none in this first note. The halt was later traced to a commented-out data-cache
  guard and fixed in `901047d` (see below). ROM data caching is on in the current board build (B3).
  RAM data caching is still open.

- **Timer B was clocked from HDMI lines, not native lines (`d8e6a1f`).** *Symptom:* in FrontBench,
  the panel split (Timer B event count 168) appeared about 120 native lines too early: the palette
  change was at HDMI rows 136–138 (native line 48) instead of native line 168. *Cause:* MFP Timer B
  was driven from horizontal blank / every 31 kHz HDMI hsync (about 523 edges per frame, including
  blanking), not from the Falcon's display-enable (one falling edge per displayed native line).
  *Fix (`d8e6a1f`, 25 Nov 2026):* Timer B comes from a display-enable pulse in the HDMI row that
  fetches and decodes each native line. Simulation then had 200 edges per frame and the split at
  row 376 (native 168). On the board, FrontBench's split moved to the right line (lastcount 1076;
  later 1079 on the follow-up builds). A separate, older line-buffer artefact around HDMI row 375
  was not fixed in this commit.

- **RGB forced to 50 Hz, with a native-time frame buffer (`7f0611e`).** *Symptom:* RGB timing
  followed whatever 50/60 Hz value TOS wrote, and a free-running RGB picture could roll on the
  60 Hz HDMI output. *Fix (`7f0611e`, 25 Nov 2026):* on an RGB monitor the beam is always 313
  lines by 2048 clk32 (49.92 Hz), whatever VFT TOS writes. A 640×240×12-bit frame buffer is filled
  at native beam time when the native height is at most 240 lines, and HDMI 640×480@60 line-doubles
  it (a torn frame is accepted). The VGA path is unchanged. On the board, FrontBench lastcount was
  1079 in VGA 60 Hz and 1319 in RGB 50 Hz, with the panel split on the right line and no roll in
  the RGB grabs. *Still open, recorded with this work:* RGB modes taller than 240 lines (interlaced)
  still use the HDMI-row fetch path; the RGB buffer stores 4 bits per colour (the Falcon palette is
  6).

- **Data-cache guard commented out in the CPU core (`901047d`).** *Symptom:* with ROM data reads
  made cachable (bisect3), TOS 4.04 halted the CPU (double fault, HUD halted flag on) at
  `$E1C3B8`, the RTE at the end of a BIOS/XBIOS trap, soon after TOS turns the caches on
  (CACR `$3111` at `$E0063E`). Instruction caching alone (ROM and ST-RAM) was fine. A GHDL
  simulation of the same setup ran 8 million clocks without halting. *Cause:* in October the F2
  MOVEM read-ahead change (`ab1f3ec`) put a comment in front of the data-cache guard
  `and FILL_PEND = '0' and DC_DECIDE = '0'` on `OP_CHAIN_RAW` in `wf68k30L_bus_interface.vhd`,
  so the guard had been switched off since then. That let a prefetch hand straight over to an
  operand cycle while data-cache fill cycles were still pending or being decided. It does nothing
  while every data read is cache-inhibited, which is why nothing broke until data caching was
  tried. Supporting evidence from the earlier trace runs (without the guard): the first difference
  in RAM contents between ROM-I and ROM-I+D simulation is a word written to `$AB2` straight after
  an extra data-cache fill read at `$E4984A`; the trace shows `$0001` going out, but a later read
  returns `$0000`. *Fix (`901047d`, 25 Nov 2026, approved by David):* the guard line is restored
  and always on. With ROM data caching (build B) the halt is gone: the CPU keeps running and the
  halted flag stays off. *Still open at the time:* ROM data caching still failed later in boot
  (TOS looped in the floppy wait at `$E0451A`, bus-error count climbing). With ROM and RAM data
  caching, TOS bombed at `$E1C3C0`. *Follow-up:* a second fill-race on operand writes (`PW_GO`,
  BLI-11e / `1ee33df`) and a MOVEM read-ahead fix (BLI-11f / `4334f74`) made ROM data caching
  boot and score normally. Build B3 (ROM I+D, ST-RAM I) is in flash 0 as of 26 Nov 2026. RAM data
  caching still bombs at `$E1C3C0`.

- **Second data-cache race: operand write from IDLE overtook pending fills (BLI-11e, 25 Nov 2026).**
  *Symptom:* with the `901047d` guard in, the ROM-I+D and ROM+RAM-I+D simulations still wrote
  different RAM values from the instruction-only run: TOS's ROM-to-RAM copy at `$E0065A`
  (`move.l (a0)+,(a1)+` from `$E4984A` to `$AD4`) left `$0000` at `$AD8` although `$005F0055`
  was written, so later `W $87B4` got `$0001` instead of `$0060`. *Cause:* the trace shows the
  operand write `W $AD4` going out *between* the data-cache fill cycles (the second fill read of
  `$E4984E` only ran after the write). Only `PW_GO` (the IDLE -> S0 start of `[PH2-WP]` and
  F170_WR_GO, "an operand write after any cycle") can do that: unlike `OP_CHAIN_RAW` (`901047d`),
  `RW_GO` and the START_CYCLE path (fill first), it had no `FILL_PEND`/`DC_DECIDE` guard, and the
  write left with stale data. *Fix (approved by David 20:51 UK):* `PW_GO` also requires
  `FILL_PEND = '0' and DC_DECIDE = '0'`. Scratch sim before applying: fills now complete before
  `W $AD4`, `R $AD8` = `$005F`, `W $87B4` = `$0060`. *Lesson:* every path that starts a bus cycle
  (START_CYCLE, OP_CHAIN, PW_GO, RW_GO, WW_GO, RA_GO) needs the same data-cache fill rule; check all
  of them when adding a new fast start. Also: `tb_falcon` used `WA_ADR_HI = -1` while the board uses
  1 (new generic `WAHI`), and answers ROM/RAM in 2 clocks (new generic `MEMWAIT`).

- **ROM data caching made MOVEM from ROM slower (BLI-11f, 26 Nov 2026).**
  *Symptom:* build B2 (ROM I+D, RAM I) scored GEMBENCH ROM Access 61.8 s against 49.2 s for
  `c563143` (instructions only), although every bus cycle was the same. GEMBENCH 6.08's ROM test
  (`BIN/ALLTEST.o` at `$35E`) streams 10 KB from `*$4F2` with `movem.l (a6)+,d3-d7/a1-a3`, so the
  data cache never hits. *Cause:* the MOVEM read-ahead (`RA_GO`, F2/F172) only chained behind a
  cache-inhibited read (`DC_ON = '0' or CIIN_LAT = '0'`), so with ROM data cachable every register
  went IDLE -> START_CYCLE -> S0: 16 clocks per long instead of 11 in `tb_falcon` (+35% for the loop).
  A real 68030 runs a cachable miss with the same bus cycles as an inhibited read (UM 6.1.3.1: one
  long-word entry; on a 16-bit port the aligned long's own two cycles fill it). *Fix (approved by
  David 07:06 UK):* `RA_GO` is also allowed when the running read is an aligned long (`RA_NOFL`),
  which can never need a fill; the fill guards stay. Sim: 11 clocks per long, RAM writes identical
  (`sim/romtest/`). *Still different from a 68030:* read-aheads are not looked up or allocated, so
  data read by MOVEM does not enter the data cache. *Lesson:* measure a slower benchmark against
  the actual test loop (disassemble it) before blaming fill cycles; `tb_falcon` `CIMODE=6` and
  `BUF2W` model the board's B2 settings.
  *Board (26 Nov 2026):* build B3 (`4334f74` plus ROM I+D / ST-RAM I in `falcon_bus.v`) booted,
  completed GEMBENCH 6.31 ST medium with Display 124%, CPU 234%, average 170% (ROM Access 49.180 s,
  same as `c563143`), and was written to flash 0 (bitstream md5 `d71b644a977dd56ff9a2093adad5038f`).
  RAM data caching remains open (C2 still bombs at `$E1C3C0`).
- **ST-RAM data caching needs CACR WA (BLI-11g, 26 Nov 2026).** Build C2 (all caching) bombed at
  `$E1C3C0` (GEMDOS/BIOS trap exit) right after the memory test. Cause: `falcon_core.v` built the CPU
  with `WA_ADR_HI(1)` (an ST-core workaround), so write allocation never happened on the Falcon.
  The 68030 data cache tags include FC2-0; a user write (FC=1) misses a line the supervisor cached
  with FC=5 and, without write allocation, neither updates nor evicts it (MC68030UM 6.1.2 p6-8:
  write allocation is what removes this supervisor/user stale data). TOS 4.04 sets CACR `$3111` (WA)
  and its trap dispatcher reads user-pushed parameters through USP with FC=5, so it read stale
  parameters as soon as user code ran. Sim: `sim/romtest/dc_user.S` reads 7,7,7... with the old
  setting. *Fix (approved by David 08:34 UK):* new `WF68K30L_TOP` generic `WA_ADR_LIM`;
  `falcon_core.v` `WA_ADR_HI(0), WA_ADR_LIM(14680064)` = write allocation in ST-RAM only (what TOS's
  page-table CI gives a real Falcon; our cache writes honour TT CI but not page CI, so I/O must stay
  out explicitly); `falcon_bus.v` caches ROM and ST-RAM instructions and data (build C3). TOS flushes
  the D-cache after floppy/ACSI DMA, blitter runs and self-patched code, so no snooping is needed.
  All `dc_*.S` (`dc_check.sh`, `WAHI=0 -gWALIM=14680064`) pass. *Lesson:* test user/supervisor
  traffic, not only supervisor code, and check a board-only generic against the real chip.
  *Board:* build C3 booted past the memory test and completed GEMBENCH 6.31 ST medium (Display
  119%, CPU 235%, average 167%). Flash 0 was later moved to C5 (see below).

- **Stale fill-word buffer after a cached word miss (BLI-11h, C4 then C5, 26 Nov 2026).**
  *Symptom:* to avoid an extra SDRAM slot on a cached byte/word miss (a real 68030 also fills the
  rest of the long word, UM 6.1.3.1), C4 made `falcon_bus` fetch both words in one slot (`rd2` for
  cachable byte/word reads at A1=0) and answer the CPU's follow-up fill from `buf2`. C4 booted to
  the desktop, but launching GEMBENCH gave two bombs and a hang while the program loaded from
  floppy. Fmax also fell (clk_cpu030 16.335 MHz, 39 levels, against C3's 17.020 / 33). C4 was not
  left in flash. *Cause:* after a word read, `buf2` stayed valid until the next CPU cycle with no
  time limit. A floppy DMA write to the other half of the long word in that gap did not clear it,
  so the fill came back stale. Long reads had never shown this, because they only use the buffer
  in the immediately following cycle. The C4 `buf_hit` compare was also on the critical path.
  *Fix (C5, approved by David 10:03 UK):* drop `buf2` on every arbiter DMA/loader write slot
  (`ext_wr_tog` from `falcon_sdram_arb`, synchronised in `falcon_bus`) and after four idle CPU
  clocks (and, as before, at the start of any new CPU cycle). Byte/word hits are decided in a new
  `S_CHK` state from a registered address compare, which recovered Fmax (clk_cpu030 17.619 MHz,
  34 levels). New `sim/tb_buf_dma` reproduces the C4 bug (stale fill after a DMA write, and after
  idle) and passes on C5; `tb_bus_sdram`, `tb_bus_lat`, blit, and all `dc_*.S` pass. *Board:* C5
  ran the full GEMBENCH 6.31 ST medium with no bombs: Display 120%, CPU 237%, average 169%, equal
  or faster than C3 on every test. *Lesson:* a buffered fill word can go stale if something else
  writes memory while the CPU is idle; clear it on those writes and after idle, and add a
  directed test for that case before a board build.

- **SD write jam on helper/MCU writes (SD1, 2 Dec 2026).** *Symptom:* from about 07:50 UK, every
  helper upload hung with "SDC: write timeout on sector 739521" and the card stuck in state 13
  until a reload. Reads still worked. Directory (file-name) writes went through; the following
  data write always landed on the same first free sector. Core writes into a floppy image
  (FreeMiNT) still worked, so the card itself could still take writes. *Cause:* the Falcon core
  had not enabled the ST core's SD write hardening (`WRITE_FIX` / `HARDEN` in `sd_card` /
  `sd_rw.v`). Without them, a write command the card did not answer was never retried, and the
  core sat in CMD24 (state 13). *Fix (`075f0e1`):* `falcon_top.sv` instantiates `sd_card` with
  `WRITE_FIX(1)`, `HARDEN(1)`, `DEBUG_LOG(1)` (`sd_err` was already wired to the FDC). *Board:*
  an SRAM test and the flash-0 write of `falcon_SD1.fs` (md5 `01753cef74b0829b9526f0496453b2df`)
  both uploaded including sector 739521, with 0 WERR, give-ups, timeouts or bad tokens. Fmax
  clk_cpu030 16.556 MHz, `timing_pairs` rc=0, TNS 0. Flashed 2 Dec 2026, 10:02-10:04 UK, end
  `0x0487700`, verified with op 66. Helper **falcon1b** (`784b1ab`) is also in flash. *Lesson:*
  a write fix already proven on the ST core is still off until it is switched on in the Falcon
  top; a hang that always hits the same sector can be the first free cluster of every new file,
  not a worn card.

### DSP56001 and its build (7-8 Dec 2026)

- **A long subroutine call one instruction before the end of a DSP hardware loop returned to the wrong address (DSP46, 7 Dec 2026).**
  *Symptom:* in Maggie 26's intro the scroller ran but the 3D view in the middle, drawn by the DSP, stayed black. *Cause:* a JSR-long placed
  at the instruction before the loop end must return to the loop start, and the core did not. *Fix (`b5681a4`):* the return goes to the loop
  start. *Board:* the 3D picture now matches Hatari. *Lesson:* a real demo finds loop-end corner cases that our own self-test (DSPT1) does not.
- **Host reads of the DSP without waiting for RXDF can return a stale word (BLI-67, 8 Dec 2026; the fix is under test, not confirmed on the board).**
  *Symptom:* Sonolumineszenz (Avena) freezes on its first 3D scene (build DSP46), or stays in the white load phase (build P91b); the music keeps
  playing. Hatari does not freeze, and the DSP replay matches Hatari for 519,559 operations. *Cause (read from the demo's code and the debug
  panel, not yet proven on the board):* the demo reads several DSP words in a row with no RXDF poll between them. A real 030 is slower than the
  DSP, but our WF68K30L (1-cycle ALU, hardware multiplier) reaches the next byte cycle first, reads a stale word, and host and DSP then wait for
  each other for ever. The hang point moves with timing, which is why different builds stop in different places. *Fix (`00f2ff5`, local branch,
  not on main):* in `falcon_bus`, a host byte cycle to the DSP host port that reads with RXDF=0 (or writes with TXDE=0) holds DSACK until the
  flag is set, for at most 48 clk_cpu (3 us). *Lesson:* a faster-than-original CPU exposes software that relied on being slow; hold the cycle
  in hardware as a real bus would, and keep the wait bounded.
- **A placement box that cannot fit is dropped without a message (8 Dec 2026).** *Symptom:* the DSP landed anywhere, and any netlist change
  reshuffled it, so timing swung between builds. *Cause:* the DSP box `R26-100 C106-178` in `dsp_region.cst` overlapped the 68030 and could not
  be satisfied; `gw_sh` always passes `-no_cst_warning` to place-and-route, even with `-cst_warn_to_error 1`, so nothing was reported. *Fix
  (local branch, not on main):* a box that does not overlap, `R2-62 C2-80`. *Lesson:* after a placement constraint, read back where the cells
  really landed (a box script, `p90_locs.py`, not in this repository, groups the cell locations in the timing report by module) instead of trusting the file.
- **A second box for the 68030 did not route (P95/P95h, 8 Dec 2026).** Both builds ended with about 3,000 unrouted nets (logic-cell use 79%; the earlier P91b with one box
  routed at 84%). That floorplan was dropped. *Lesson:* one floorplan constraint at a time; a constraint can make
  a design unroutable even when it fits on paper.
- **One long clock route can move every PLL clock (P93h, 8 Dec 2026).** *Symptom:* the SDRAM write-data path clk_sd80 to clk_32 failed by
  -1.570 ns although its own logic had not changed. *Cause:* the PLL's source clock from pad V22 went over general routing and took 5.547 ns
  instead of the usual 3.55-3.64 ns, which moved all PLL clocks by about 2 ns against the fixed port clock. *Lesson:* when one pair fails with
  nothing nearby changed, check the PLL input latency in the report before touching the logic.
- **The same source gives the same result (8 Dec 2026).** Rebuilding the same source with the same options (P96 against P93, P96h against P93h)
  gave identical timing reports; only the bitstream timestamp differed. *Lesson:* re-running a failed build is wasted time. Change the design or
  the constraints, not nothing.
- **Fine horizontal scroll was not implemented (BLI-77, 9 Dec 2026).** *Symptom:* Sonolumineszenz's scrolling-words scene (8 planes, 384 wide,
  VWRAP $C0 plus line offset $820E $178, scrolling 1 pixel per frame) showed sloping streaks and dashes, with one clean frame in 16. *Cause:*
  writes to $FF8264/$FF8265 were dropped. When the scroll value is not 0 the Videl reads one more 16-pixel group per line (Hatari
  `conv_gen.c`: next line + planes words) and starts the line that many pixels into the first group; without the extra group every line
  started 16 bytes early. *Fix:* store the register; in bitplane modes add one group to the stride and the fetch, and start the decode
  hscroll pixels in (true colour ignores it). *Lesson:* a picture that is right exactly once per N frames points at a register that
  cycles with period N; read the demo's registers in Hatari (`info videl` over the control socket) before guessing.
- **RGB line doubling needs 4 HDMI rows per line (BLI-77, 9 Dec 2026).** *Symptom:* Sonolumineszenz's 3D scenes (true colour 384x100,
  VMODE bit 0, RGB 50 Hz) filled 200 of the 480 HDMI rows, with wide bars above and below. *Cause:* the height is halved for VMODE bit 0
  and the HDMI side then doubled once; on a 15 kHz RGB monitor each line is shown on two monitor lines, and each monitor line is two
  HDMI rows. *Fix:* RGB monitor + VMODE bit 0 + height <= 120: 4 rows per native line in the DDR3 frame-buffer reader and the scanout's
  picture height. VGA, where VMODE bit 0 is the normal double scan, is unchanged.
- **Diagnostics that stay built cost routing (margin-clean, 9 Dec 2026).** *Symptom:* every small change to the core moved the placement and some
  path failed timing; the chip was about 80% full. *Cause (part of it):* a netlist audit found about 1,000 cells of leftover diagnostics that no
  normal run uses: the SD write ring with its 32-bit counters (`sd_card DEBUG_LOG(1)`, 3 BSRAM, 362 flops on the 32 MHz clock, 109 loads on the
  reset net), the `pll_wdog` "P..." status sender, the loader flag dots, and one net from the 68030's HALTED state to the board LED.
  *Fix:* they are now switches that are off by default: `FALCON_SD_WRITE_DEBUG=1`, `FALCON_PLL_WDOG_MSG=1`, `FALCON_LOADER_FLAGS=1` (or
  `FALCON_DEBUG_EXTRAS=1` for all) before `gw_sh Falcon030_rtl/build_falcon.tcl`, see [BUILD.md](../BUILD.md). With `DEBUG_LOG` off, SDC commands
  9 to 11 return zero bytes (`sdwlog`/`sdstate`/`sdrw` print zeros). `pll_wdog` counters are 22 bits instead of 32. The LED goes through two
  local flops. Sims: `sim/run_sdcard_dbg.sh` (DEBUG_LOG 0 against 1, cycle by cycle) and `sim/run_pll_wdog.sh` (narrowed against original).
  *Lesson:* a file name does not say what module it holds: the audit's "dead" `atarist_keymap.v` defines the module `keymap`, which `hid.v`
  instantiates. Check module names, not file names, before dropping a file from the build list.

### Falcon IDE (BLI-46)

- **The blitter is a bus master too: AHDI/HDX move IDE data with it through $F00000-$F0003F (BLI-46, 23 Dec 2026).**
  *Symptom:* with the blitter present, HDX showed the drive name as one repeated word (`¥u¥u…`) and failed with
  "Cannot format unit 0"; booting the HDX floppy, whose AHDI.PRG/SHDRIVER.SYS uses the same code, gave bus-error bombs.
  HDX has no blitter option, and it checks `Blitmode` bit 1 (hardware blitter *present*), not bit 0 (*enabled*), so
  unticking Blitter on the desktop does not stop it. *Cause:* the Falcon IDE port has no DMA channel, so Atari's
  AHDI/HDX `IDE.S` uses the blitter as a fast word-copy engine: 256-word blocks between ST-RAM and the IDE data register,
  addressed as `$F00000` by the 24-bit blitter (`$FFF00000` for the CPU). In our RTL the CPU reached `falcon_ide`, but the
  blitter's bus cycles did not: its reads went to SDRAM (the same word over and over) and its writes at $E00000 and above
  were dropped (the FORMAT TRACK descriptor never arrived). *History:* the Hybrid030 emulator hit exactly this and fixed it
  as **M12f, "THE BLITTER-IDE WINDOW" (6 Aug 2026)**; that fix was not carried over when the blitter moved to RTL.
  *Fix (branch `fix-blitter-ide`):* `falcon_blitter.v` sends blitter bus-master cycles with A23:6 = $F00000>>6 to a
  `clk_32` IDE port (one `ide_sel` pulse per blitter cycle, DTACK from `ide_done`, read data returned to stBlitter),
  and keeps them out of the SDRAM request and the dropped-write path; `falcon_soc.v` muxes the CPU and blitter IDE
  selects onto `falcon_ide` (they cannot overlap: the blitter only owns the bus between CPU cycles).
  *Sim:* `sim/blit/tb_blt_ide.v` (falcon_bus + falcon_blitter + falcon_blt_port + falcon_ide, 68030 bus model):
  blitter IDENTIFY drain, 2-sector blitter read (shared mode), blitter WRITE SECTOR, blitter FORMAT TRACK $50, CPU
  accesses through $FFF00000 and the $00F00000 alias, ST-RAM and ROM copies, writes to ROM and past the window; 34 checks,
  0 errors. *Lesson:* when a peripheral is reachable by the CPU, check every other bus master (blitter, DMA) that real
  software points at it, and when porting a core from an emulator, carry over the emulator's hardware fixes, not only
  its feature list. The Falcon SCSI chip (NCR5380) does **not** need a blitter window: it sits behind the Falcon DMA
  controller ($FF8600) and transfers to ST-RAM by DMA, never through the blitter.
  *Testbench lesson:* the first `tb_blt_ide.v` failures were all in the testbench, not the RTL: HOG start written as
  $8080 set FXSR (bit 7 of $FF8A3D; HOG is bit 14, so HOG start is $C000), which added an extra source read; the SDRAM
  model's early ack came at a fixed latency although the read latency varied, so some blitter source reads latched the
  previous word; status was checked while the drive was still BSY flushing a write; and the sector 9 read-back ran in CHS
  mode because FORMAT TRACK had left the head register at $A0. Check the testbench against the register definitions and
  the memory timing it models before suspecting the RTL.
