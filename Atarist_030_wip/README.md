> **Retired for now (25 Nov 2026).** This ST/STE 68030 core is archived and left untouched.
> The live work is the Falcon core on [`main`](https://github.com/dave-1024/falconfpga/tree/main),
> in [`Falcon030_rtl/`](https://github.com/dave-1024/falconfpga/tree/main/Falcon030_rtl).
> To build and flash it, clone **main** and follow the root [`README.md`](../README.md) and
> [`Falcon030_rtl/BUILD.md`](../Falcon030_rtl/BUILD.md). Other branches are in-flight development
> and are not for building.
> If the Falcon needs another module from here, that module is copied into `Falcon030_rtl/`.
> The status sections below are a historical record. The old project front page, including the
> ST screenshots, is at [`docs/README_ST_core_archive.md`](../docs/README_ST_core_archive.md).
> Current front page: [`README.md`](../README.md).

# Atarist_030_wip: a 68030 Atari ST, as a test bed for the Falcon

**In one paragraph:** an Atari ST/STE (MiSTeryNano core) whose 68000 is replaced by a 68030 (Wolfgang Foerster's
WF68K30L) behind a TerribleFire-style bus bridge, on a Sipeed Tang Console 138K, with a Gowin AE350 RISC-V helper for
SD card, disks, keyboard/mouse and OSD. It should behave like a real 68030/TF board on an ST bus (no compatibility hacks,
no write buffer beyond the cycle on the bus: a write ends for the control unit at S3 of its last portion, once DSACK
has decided it, as on a 68030). TOS 2.06 boots to the desktop; GEMBench 4.03 runs all tests at 134% of a
stock STE, GEMBENCH 6.08 at 91% of a blitter STE and 129% of a blitter-less ST (RAM 91%, ROM 104%). The 68030 I and D caches are built as in the MC68030 manual (TOS 2.06 turns them on at boot).

**Start here:** [docs/BUILD.md](docs/BUILD.md) (building the core and the helper on Windows or Linux, every switch and its
default, timing checks, flash addresses and rules), [docs/FALCON_LESSONS.md](docs/FALCON_LESSONS.md) (lessons and the
"Bugs found" list: symptom, cause, fix, commit), [docs/SD_WRITE_DEBUG.md](docs/SD_WRITE_DEBUG.md) (SD/floppy write path),
[docs/HISTORY.md](docs/HISTORY.md), [docs/TODO.md](docs/TODO.md) (open work, the
phase 2 follow-ups), [docs/ST_HELPER.md](docs/ST_HELPER.md) (helper, detailed lab sections),
[docs/DIAG_OVERLAY.md](docs/DIAG_OVERLAY.md), lab notes in [docs/notes/](docs/notes/) (RAM_PATH, TF536_NOTES, SPI_SDC, DEBUG2).
All HDL is under `hdl/` (since 9 Oct 2026). The helper firmware folder `helper_fw/` named in this file and in the docs below was **removed on 30 Nov 2026** (it is still in git history); the helper source now lives in [`Falcon030_rtl/helper/`](../Falcon030_rtl/helper/) (`companion/build_companion.sh`), and the ST test programs it held (`st_test/`, `MBXTERM.PRG`) are in history only.

## If the ST core is picked up again (26 Nov 2026)

Port the Falcon core's 80 MHz SDRAM controller first:
[`Falcon030_rtl/hdl/bus/falcon_sdram_fast.v`](../Falcon030_rtl/hdl/bus/falcon_sdram_fast.v) (SDR-1).
Its slot is 75 ns instead of 250 ns. This core's weak memory-heavy GEMBENCH scores (RAM 48-61%, ROM 60-69%)
were probably partly caused by the slow SDRAM path. For comparison, the Falcon core's C5 build, which
still had the old SDRAM path, averaged 99% against a real Falcon in Łukasz Jokiel's GEMBENCH 6.31 run
(weakest: blitting 81%, GEM window 80%). The 80 MHz build S8 then raised the Display score by about
20% over C5. Bring over the lessons in [FALCON_LESSONS.md](../Falcon030_rtl/docs/FALCON_LESSONS.md)
(SDR-1) too: route 80/32 MHz crossings through clk_cpu registers, and use 4-phase handshakes for
every RAM client.

## Status (24 Nov 2026, main)

*(This is the last ST-core status, 24 Nov 2026; the ST core is retired and the board now runs the Falcon core, see the root [README](../README.md).)* The last ST core was **F172** vC1 (speed `cf51baa`), which includes **F171** (`f6a5429`). Flash 0 then still held **F170**
(`8968788`); F171 and F172 were tested from SRAM only and were not written to flash.
clk_cpu030 Fmax 16.103 MHz / 43 levels (16 MHz target, margin 0.10 MHz; F171 was 16.400 MHz / 30 levels, F170
17.516 MHz / 32 levels), clk32_core 32.497 MHz, 46837 LUT + 5465 ALU, timing_pairs passes, Gowin V1.9.12.03.
Bitstream md5 `25da6102583779c79b944766fc1f3630`.
TOS 2.06 from SRAM reaches the GEM desktop and the A: window (`193628 bytes used in 7 items`).
EmuTOS 1.4 (desktop and A: window), LOOPTEST (325203 / 557103 / 1960784, matches F170/F171) and Linux
(`linux68k30.st` to `#`, `uname` prints Linux, 2.98 BogoMIPS; F171 3.07, F170 2.96, calibration jitter) were
verified on F172 vC1 from SRAM (24 Nov), and earlier that day on F171. F171 presents MOVE to `(An)` / `(An)+` /
`-(An)` in the EXECUTE clock (board survey 1266.0 to 1258.0). F172 keeps one MOVEM read in flight (`F172_RA_IGO`;
pop = 4 clocks/register, the manual, on all three bus models) and posts synchronous writes like DSACK writes
(`F172_SP`; `movem8_push_pop` SYNC 89 to 53, manual 58). Board/DSACK survey 1243 (async 1148, SYNC 1104; F171
1258, F170 1266, manual 1059, ratio 1.174); board `movem8_push_pop` 78 to 69. A 2-clock synchronous MOVEM push
write buffer is a later item and needs Fmax work first. Next, in order: the remaining memory MOVE gap
(`d16,d16` 12 against 8; `Dn,d16` 7 against 4), JSR/BSR/RTS, RTE, the bus bridge check, and the uncached
TT-RAM LOOPTEST check. ST front-page archive: [Identified to-do](../docs/README_ST_core_archive.md#identified-to-do).

## Status (24 Nov 2026, F170, history)

Current core: **F170** (speed `8968788`), in flash 0 (written 24 Nov 2026 06:33-06:35 UK, verified).
clk_cpu030 Fmax 17.516 MHz / 32 levels (16 MHz target; F169 was 16.008 MHz / 43 levels), clk32_core 35.461 MHz,
46274 LUT + 5464 ALU, timing_pairs passes, Gowin V1.9.12.03. Bitstream md5 `a44381ac65b79245c4c147d71eb7c18b`.
TOS 2.06 from SRAM and from flash 0 reaches the GEM desktop and the A: window (`193628 bytes used in 7 items`).
EmuTOS 1.4 (desktop and A: window) and Linux (`linux68k30.st` to `#`, `uname` prints Linux, 2.96 BogoMIPS) were
verified on F170 from SRAM (23 Nov). LOOPTEST ST-RAM 325203 and TT-RAM I-cache 1960784 match F166; TT-RAM caches
off is 557103 against F166's 558659 (0.28% slower, still to investigate). F170 starts an operand write from IDLE
via `PW_GO` after any cycle (`F170_WR_GO`) and chains a posted write's S5 into the next operand read
(`F170_RW_GO` / `F170_RW_Q`): memory-to-memory MOVE and RMW ALU ops each lose 2 clocks (17 of 98 survey rows
faster, none slower; total 1266.0 against the manual's 1059, ratio 1.195, F169 was 1290.5). LINK/UNLK is 14
(was 15).

## Status (23 Nov 2026, history)

Current core: **F169** (speed `7dbefeb`). Flash 0 still held **F166** (`f3a2574`); F169 was tested from
SRAM only and was not written to flash. clk_cpu030 Fmax 16.008 MHz / 43 levels (16 MHz target; F168 was
17.349 MHz / 35 levels), clk32_core 32.009 MHz, 46265 LUT + 5468 ALU, timing_pairs passes, Gowin V1.9.12.03.
Bitstream md5 `b85723aca57150a6f8e035a3828af4bc`. TOS 2.06 from SRAM reaches the GEM desktop and the A: window
(`193628 bytes used in 7 items`). EmuTOS 1.4 and Linux were last verified on F166 (19 Nov), not re-run on F169.
F167 cut `LINK`/`UNLK` from 20 clocks to 15 (manual 9). F167/F168 hung at the TOS 2.06 busy bee in user mode
(coincident UNMARK/AR_MARK_USED dropped MSBIT to the ISP, and UNLK SWITCH could write ALU_RESULT into SP);
F169 fixes that (MSBIT mark-over-unmark and `UNLK_SW` AR_IN_1 select) with no cycle change. Cycle survey vs the
MC68030 manual (98 rows): 1290.5 clocks against 1059 (7 faster, 19 equal, 72 slower).

## Status (19 Nov 2026, history)

Board build: **F166** (`f3a2574`): clk_cpu030 Fmax 16.738 MHz (16 MHz target), clk32 35.298 MHz,
46297 LUT + 5462 ALU, timing_pairs passes, Gowin V1.9.12.03. Bitstream md5 `36291d908317f90547bb86a730cbb717`.
Since F157x: Phase A (2-clock register ops, F162), early taken-branch decision with the CCR forwarded (F163), an
I-cache valid bit per word so calls to code at 4n+2 hit the cache (F164), faster memory-source reads
(`(An)` 9 to 7, `d16(An)` 11 to 9, `abs.L` 13 to 10, `#imm.L` 5, `CLR` mem 6 to 5) (F165), and MOVE
Dn-to-memory writes one clock faster (`(An)`/`(An)+`/`-(An)` 6 to 5, `d16(An)`/`d8(An,Xn)` 8 to 7, `abs.W`
8 to 7, `abs.L` 9 to 8; 9 of 98 survey rows faster, none slower) (F166). LOOPTEST ST-RAM 325203,
TT-RAM caches off 558659, I-cache 1960784 (F158 216684 / 1418439); Linux 2.95 BogoMIPS (2.11). GEMBENCH 6.31
under TOS 2.06 with BLITON + BLITFIX, against a blitter STE, was measured on F164: average 123%, CPU 169%,
display 90%. The `subq.l #1,Dn; bcc` loop is now 8 clocks, as in MC68030UM Section 11.

## Status (11 Nov 2026, history)

Board build: **F157x** (`3ff7c63`): clk_cpu030 Fmax 22.079 MHz, 46633 LUT + 5464 ALU, Gowin V1.9.12.03. EmuTOS 1.4
GEM with icons and working clicks; LOOPTEST TT-RAM I+D 1428571 loops/s (same as F156); Linux to BusyBox, 2.13 BogoMIPS;
GEMBench 4.03 (EmuTOS, ST Medium) Display 73% / CPU 198% / Average 107%. Phase A (F157a 2-clock MOVEQ/MOVEA/CMP/TST)
is off pending a fix (it emptied the desktop and broke clicks). What each F157 change does and fixes:
[ST front-page archive](../docs/README_ST_core_archive.md#what-works-now-9-nov-2026) and [`docs/BUGS.md`](../docs/BUGS.md).

Known issues / next (order of work in [docs/TODO.md](docs/TODO.md)): Phase A first, then the BogoMIPS /
taken-branch speedup. The Linux `subq.l #1,Dn; bcc` loop is 10.98 clocks per pass in sim with the I-cache on,
against 8 in MC68030UM Section 11; the board measures about 15 clocks (2.13 BogoMIPS at 16 MHz, about 4 expected).
After Phase A: evaluate the Bcc condition at issue when there is no flag hazard; start the I-cache lookup in the
flush clock, registering the displacement add (F157r failed timing_pairs); optional same-clock I-cache hit. Never
faster than the manual. The same refill path also affects bra.s, DBcc, JMP, JSR, RTS and BSR. About 4 clocks per
pass are lost only on the board. Notes: [docs/BOGOMIPS_LOOP.md](docs/BOGOMIPS_LOOP.md).

## Status (9 Nov 2026, history)

Board build: **F156** (speed overhaul merged, tag `bank-2026-11-09-f156`): clk_cpu030 20.401 MHz, clk32_core
34.731 MHz, 46537 LUT + 5352 ALU, timing_pairs passes. Two-word opcode decode after an I-cache restart is on, with the
TT-RAM I-cache hang fixed (F156). LOOPTEST from TT-RAM with the I-cache on: 1428571 loops/s (F155 1307189). Linux
BogoMIPS 2.13 (was 1.79). Build with Gowin V1.9.12.03. History: docs/SPEED_OVERHAUL.md, docs/HISTORY.md item 27.

## Status (31 Oct 2026, history)

Board build: **f121a** (main code with the F121 fix, merged into main as 9fe250b): clk_cpu030 20.19 MHz, clk32 34.21 MHz,
45636 LUT + 5317 ALU, timing_pairs passes (no failing clock pair).

- **FreeMiNT with memory protection, XaAES 1.7.0 and TeraDesk 4.08** run on EmuTOS 1.4 from an ACSI hard disk image on
  the SD card. The desktop menus work (F121). TeraDesk shows 3.76 MB ST-RAM and 13.9 MB TT-RAM free.
- **The 68030 PMMU is done** (branch `pmmu`, merged 31 Oct 2026): PMOVE for all MMU registers, transparent translation
  (TT0/TT1) with cache inhibit, the address translation cache and table walker (short and long descriptors, indirect
  descriptors, limits, supervisor pages), the MMU configuration exception, PFLUSH/PLOAD/PTEST, write-fault reruns
  from a format $A frame, and the MC68030UM table-search timing. Design and tests: [../docs/PMMU_DESIGN.md](../docs/PMMU_DESIGN.md),
  [../docs/PMMU_TESTING.md](../docs/PMMU_TESTING.md), [../docs/PMMU_PROGRESS.md](../docs/PMMU_PROGRESS.md).
- Main build: `build_st_helper.tcl` (`ST_HELPER_CART` off, no SD debug). Debug variants are in `debug_builds/` and
  retired scripts in `build_legacy/`. Gowin V1.9.12.03 and V1.9.12.04 both build it (only V1.9.12.03 is supported, see the warning in docs/BUILD.md) ([docs/BUILD.md](docs/BUILD.md)).
- TT-RAM (16 MB at `$01000000`, same single SDRAM module) and the I and D caches are on by default; always STE.
- TOS 2.06 + TT-RAM reaches the desktop; with BLITON + BLITFIX the blitter works too (GEMBENCH 6.31: 131%).
- The helper starts after a plain reload of the chip (F70 `flash_unstick.v`), and the TOS flash reader calibrates its
  own sample point at power-up (F85 `flash_cal.v`).

Known issues (order of work in [docs/TODO.md](docs/TODO.md)):
- TOS 2.06 black screen on a cold power-up (seen on tt26; TODO item 8), not retested.
- Serial AUX stall after a masked blit (TODO item 9).
- Placement sensitivity: always run timing_pairs before loading a build on the board.

Next: the **64 MHz SDRAM / TT-RAM speedup** on branch `sdram64` (started from d270586; it must be rebased onto main,
which has the F110 `sdram.v` fix, before work goes on; the branch was deleted on 9 Nov 2026; see [docs/SDRAM64_NOTES.md](docs/SDRAM64_NOTES.md)).

Fixes since 24 Oct 2026, in plain English: [../docs/BUGS.md](../docs/BUGS.md). Full history: [docs/HISTORY.md](docs/HISTORY.md).

### History: status as of 23 Oct 2026
Board build tt26 (d270586): worst slack +1.344 ns, clk32 33.44 MHz / clk_cpu030 24.09 MHz, 40308 LUT + 5042 ALU.
TOS 2.06 + TT-RAM reached the desktop on a warm boot; PMMU work then began on the `pmmu` branch.

### History: status as of 18 Oct 2026 (before TT-RAM)

The section below is kept as a record and is superseded by the status above.

Board build: `st_helper_hdn_f3a_7919eb3_p3.fs` (SHA256 56556195a0eedbee3a4a23b2978d05bbfe7a16ad41cbe6a46dd79168e211d78e;
main switches + `SD_WRITE_DEBUG` + CPU rework phase 2 with posted writes + prefetch stop at change of flow + option (a)
MOVEM overlap + data-fault fixes + 68030 I and D caches + MOVEM timing F1 (register-list priority encoder), F2
(MOVEM memory-to-register read-ahead) and F3 (MOVEM register-to-memory writes back to back), place 3; LUT 37,870 /
ALU 4,949 / Reg 15,663 / BSRAM 172; Fmax clk_cpu030 20.94 MHz, clk32_core 34.02 MHz, TNS 0), helper
`helper_companion_sdwlog_3ec6e20.bin`. Built from 7919eb3 (same HDL as f3-write-queue 304b885; the connector only
re-encoded two comment lines and the ALU file's line ends). Rollback order: F3a (this), then
`st_helper_hdn_f2_c4de2ec_p3.fs` (SHA256 f7d2672c0cd87ee585b1fe9a086436c914d1d70b98979c394a429b3cf7a796fb, 134%), then
`st_helper_hdn_dc_ff6af03_p3.fs` (SHA256
c9a160b6c34df3c28a97826b73198999a57cbe03be9961f8217cdbae1d41c39e, caches, 133%), then `st_helper_hdn_ic_47eba71_p3.fs`,
then `st_helper_hdn_oa_039c710_p3.fs` (SHA256 f543ebe4737b5d45abdbffecd211b418eacdf5528a6ec5ea2a6c57f001923ba6).

MOVEM timing (F1/F2 merged on main 18 Oct 2026, F3 on `f3-write-queue`; [docs/MOVEM_TIMING_F1_F2.md](docs/MOVEM_TIMING_F1_F2.md)):
- F1: the register list is walked by a priority encoder (8+4n like a 68030), no clocks for unused list positions.
- F2: a MOVEM read with more registers to come rolls from S5 straight into the next register's read; data or bus
  error is handed over only on the matching request (one request on the bus, as before). Reads now run back to back
  (GAP 1) so ST RAM catches every slot.
- F3: a MOVEM register-to-memory write's outcome is final in the S3 clock of its last portion (posted write); the
  control unit loads the next register there and the S5 edge rolls into its write (GAP 1, like the two words of a
  long). No queue or undo: a bus error can only hit the next write. 6.08 RAM 91 -> 101%.

Caches (merged on main 17 Oct 2026; [docs/ICACHE_DESIGN.md](docs/ICACHE_DESIGN.md), [docs/DCACHE_DESIGN.md](docs/DCACHE_DESIGN.md)):
- I and D cache per MC68030UM ch. 6: 256 B each, 16 lines x 4 long words, direct-mapped, tag = logical address + FC;
  CACR (EI/FI/CEI/CI, ED/FD/CED/CD/WA; burst bits stubbed) and CAAR; D cache write-through with write allocate; TAS/CAS
  read forced to miss; bus errors on fill-only cycles mark the entry invalid; no snooping (as a 030). D cache data
  and tags in RAM16; nothing swept by synthesis (syn_keep).
- CIIN is sampled per bus cycle and only stops that cycle's fill; hits keep working. It comes from a per-cycle decode
  in the bridge, TF536-style: every ST ROM/RAM/IO cycle is inhibited, only the reserved 030-side fast-RAM range
  `$01000000-$01FFFFFF` (not fitted yet) is cachable. CDIS (negated) and CACR are the only disables.
- GEMBENCH 133 / Display 89 / CPU 252 is unchanged with the caches on, as expected: nothing on the ST side is cachable
  until fast RAM exists. Open: D-Q2 (write allocate creating entries for ST-side writes; board check with a CACR-read
  program pending; the planned PMMU will mark I/O and ST-RAM cache-inhibited), A3 request queue deferred.
- Data-fault fixes ([docs/FAULT_FIXES.md](docs/FAULT_FIXES.md)): no program bus cycle after a data write fault; a write
  fault at an instruction boundary stacks the short $A frame.

GEMBench 4.03 (`gbref.st`; tables before 18 Oct 2026 called it "GEMBENCH 6" / "6.31"), ST Medium, STE reference
with Blitter and FPU unticked, ratio to a stock STE:

| build | RAM | ROM | Display | CPU | Average |
|---|---|---|---|---|---|
| F60 (CHK fix) | 48 | 60 | 31 | 120 | 61 |
| F63 (bridge + SDRAM early start) | 61 | 69 | 37 | 137 | 71 |
| F62d (prefetch queue + JSR fix) | 76 | 85 | 72 | 225 | 112 |
| p3 (early AS + F65 handoff + SD fixes) | 98 | 98 | 80 | 240 | 123 |
| phase 2 (S5->S0 handoff, Fmax, posted writes) | 115 | 115 | 89 | 251 | **132** |
| prefetch stop at change of flow (vchain) | 115 | 115 | 89 | 251 | **132** |
| option (a) steps 2/3, MOVEM overlap (oa_039c710) | 115 | 115 | 89 | 252 | **133** |
| fault fixes + I cache (ic_47eba71) | 115 | 115 | 89 | 252 | **133** |
| + D cache, RAM16 data (dc_ff6af03) | 115 | 115 | 89 | 252 | **133** |
| + MOVEM F1 priority encoder (f1_d696318) | 115 | 115 | 90 | 252 | **133** |
| + MOVEM F2 read-ahead (f2_c4de2ec) | 115 | 115 | 90 | 254 | **134** |
| + MOVEM F3 writes back to back (f3a_7919eb3) | 115 | 115 | 91 | 255 | **135** |

GEMBENCH 6.08 (`gb608.st`, exxos 2017; its title bar reads "GEMBENCH 6.31"), ST Medium, All Tests, ratio
ref/ours (per-test table in [docs/MOVEM_TIMING_F1_F2.md](docs/MOVEM_TIMING_F1_F2.md)):

| build | RAM | ROM | Blitting | Display | CPU | Average | vs STFM1048: Display / CPU / Average |
|---|---|---|---|---|---|---|---|
| dc_ff6af03 | 71 | 73 | 16 | 46 | 147 | 82 | not measured |
| f1_d696318 | 76 | 78 | 15 | 45 | 154 | 83 | 92 / 154 / 119 |
| f2_c4de2ec | 91 | 104 | 15 | 46 | 180 | 91 | 93 / 180 / 129 |
| f3a_7919eb3 | 101 | 104 | 15 | 46 | 186 | 92 | 94 / 186 / 132 |

Reference machines (6.08 sets): STE20608 = Atari STE, 68000 at 8 MHz on the 16-bit ST bus, TOS 2.06, blitter
enabled; STFM1048 = Atari ST(FM), 68000 at 8 MHz on the 16-bit ST bus, TOS 1.04, no blitter. Ours: 68030 core at
16 MHz on the same 8 MHz 16-bit ST bus (TF534-style bridge), TOS 2.06, caches on but nothing cachable.
**Blitter finding:** GEMBENCH 6 reports "BLiTTER NP" on our system, so TOS draws in software: against the blitter
STE the Display group is 46% (Blitting 15%), against the blitter-less ST it is 94% (Blitting 90%). The Display gap to
the STE reference is mostly the missing blitter, not the CPU (TODO.md).

Option (a): MOVEM register writes load the next register in the clock the write completes, MOVEM reads request the next
read one clock earlier ([docs/OPTION_A_DESIGN.md](docs/OPTION_A_DESIGN.md)); A3 (requests ahead of data) is deferred (DCACHE_DESIGN.md §4).

Prefetch: the queue no longer fetches past a taken/unconditional change of flow (as a 68030; [docs/PREFETCH_COF.md](docs/PREFETCH_COF.md)),
-2.7% ST cycles on branch-heavy code, GEMBENCH unchanged (ST-bus bound). Float Math: OK (12.37 s, 107%). Phase 2: [docs/PHASE2_DESIGN.md](docs/PHASE2_DESIGN.md). The old "float panic" was a corrupt test image, not the CPU
(docs/FALCON_LESSONS.md).

Works: cold boot, 4 MB memory test, desktop in low/medium res, GEMBENCH All Tests, SD floppy images mounted at
power-up (`atarist.ini`) or at runtime, with desktop saves (the swap corruption is fixed by `ST_FLOPPY_MEDIACH`), large
uploads through the helper, SD error recovery (`ST_SD_HARDEN`; a lost sector shows as a disk error in TOS).

Known issues (order of work in [docs/TODO.md](docs/TODO.md)):
- Intermittent "System halted!" after the cartridge self-test on warm resets/bare reloads; the helper `c` reset clears it
  (pinned in TODO.md). Always `c` after a flash.
- The blitter shows as disabled under EmuTOS.
- GEMBench 4.03 Display is ~10% short of a stock STE (91%; pinned in TODO.md): extra 030 fetch cycles on the ST bus.
  GEMBENCH 6 finds no blitter ("BLiTTER NP"), so its Display group is 46% of a blitter STE but 94% of an ST.
- The caches give no gain until 030-side fast RAM is fitted; F3 done (writes back to back), A3 deferred.
- Placement sensitivity: always check TNS and recovery/removal before flashing.

## Credits and thanks: Stephen J. Leary (TerribleFire)

The 68030-to-ST bus bridge in this build (`hdl/cpu030/cpu030_st_bridge.v`) is
modelled on **Stephen J. Leary's TerribleFire TF534** accelerator, in
particular the bus timing, arbitration and 6800-cycle logic from its Atari
build (`bus_top.v`, `arb.v`, `m6800.v`, `bus_delay.v`). The TF534 design is
(C) Stephen J. Leary and released under the GPL; the bridge keeps his credit
and the GPL-2 licence (see `LICENSE-NOTES.md`).

This phase of the work would have been much more difficult without him.
Having a proven, published design for fitting a 68030 to a real ST bus meant
we could follow hardware that is known to work, instead of guessing. Thank
you, Stephen, for the TerribleFire boards and for sharing their source.

- Discord: https://discord.gg/Q5zfusgnmH
- Forum: https://www.exxosforum.co.uk/forum/viewforum.php?f=65

## Video output: HDMI or DVI (read this before you compile)

This build does **not** use MiSTeryNano's original video output. The ST picture
goes through an on-chip frame buffer and out as a standard **640x480 at 60 Hz**
signal. There is a switch for the type of signal, and it matters for your
display.

**The switch** is in `hdl/tang/console138k/top.sv`, on the `hdmi_testpattern_640`
instance (`hdmi_tp`):

```
hdmi_testpattern_640 #(
    .DVI_OUTPUT ( 1 ),   // 1 = plain DVI, no audio (default); 0 = HDMI with audio
    .ST_VIDEO   ( 1 )    // 1 = ST picture (default); 0 = colour bars test pattern
) hdmi_tp ( ...
```

- **`DVI_OUTPUT = 1` (default): plain DVI.** Use this for a monitor with a DVI
  input, for example through a DVI-to-HDMI cable. DVI can't carry audio, so
  none is sent. HDMI TVs accept this too.
- **`DVI_OUTPUT = 0`: full HDMI** (with the HDMI info packets and an audio
  channel). Use this for an HDMI TV if you want sound through it. At the moment
  the audio channel carries only a 1 kHz test tone; the ST's own sound is not
  routed to it yet.
- **`ST_VIDEO = 0`** shows colour bars instead of the ST picture, to check a
  display or cable on its own.

**Why the switch exists:** full HDMI adds extra data (audio and info packets)
between the lines of the picture. A DVI monitor doesn't expect that data and
shows no picture at all. Our main test monitor only has a DVI input, so DVI
is the default, and HDMI stays one setting away for TVs.

**Why we did the HDMI work at all:** with the stock MiSTeryNano output on the
Tang Console 138K, our old TV said "invalid format" and the DVI monitor showed
no signal, although the same TV worked with a Tang Nano 20K. The stock output
sends the ST's own, non-standard timing. We replaced it with a standard
640x480 at 60 Hz mode (the basic mode almost every HDMI or DVI display must
accept), fed from a frame buffer so the ST side keeps its original timing.
The colour bars and the DVI mode were confirmed working on both the monitor
and the TV.

**Things to know:**

- Colour modes (low and medium resolution) are line-doubled and centred with
  black borders; mono (high resolution) is shown 1:1. The position can be
  tuned with `ST_H_OFS_COLOR`, `ST_H_OFS_MONO` and `ST_V_BORDER` in
  `hdmi_testpattern_640.sv`.
- The helper's OSD (`ST_HELPER_OSD`) is drawn over this output.
- To go back to the original MiSTeryNano video output (with OSD and ST audio),
  comment out `` `define HDMI_TESTPATTERN `` near the top of `top.sv`.

## Build option: on-screen diagnostic overlay (`DIAG_OVERLAY`, off by default)

The build has an optional **diagnostic overlay** that draws the 68030's state
straight onto the HDMI/DVI picture: three rows of coloured status squares
(video, reset, SDRAM, ROM, 030 bus activity, bus errors) and six rows of 32
"bit bars" (first bus error address, last bus cycle started by the 030 and its
type, the CPU pins, the bus bridge state, and the last program fetch address).
With it, a frozen CPU can be diagnosed from a photo or capture of the screen.

- **How to enable:** in `hdl/tang/console138k/top.sv`, uncomment
  `` `define DIAG_OVERLAY `` (near the top) and rebuild. Comment it out again
  for the normal build.
- **Why it is off by default:** it costs fabric and some timing margin and it
  covers part of the screen. It is a debugging tool, not a feature. With the
  define off, the debug wiring is unused and synthesis removes it, so the
  normal build is the same as without it.
- **What the bars and squares mean:** see [docs/DIAG_OVERLAY.md](docs/DIAG_OVERLAY.md).

## Build option: AE350 helper alongside the desktop (`ST_HELPER`, separate build)

`gw_sh build_st_helper.tcl` builds the ST desktop **with** the AE350 RISC-V
helper running next to it (`impl/pnr/st_helper.fs`). `debug_builds/build_tc138k.tcl` (the
desktop) does not set the define and is unchanged. Full description, register
map, expected output, risks and port plan: [docs/ST_HELPER.md](docs/ST_HELPER.md).

- **Goal:** the AE350 replaces the BL616 as the core's helper MCU, so the
  FPGA-Companion firmware (keyboard, mouse, OSD, floppy, hard disk) can run on
  it and the BL616 never has to be reflashed.
- **Flash: boot-then-release.** The 030 is held in reset while the AE350 boots
  from the SPI flash and copies its image (0x600000) into DDR3. Its firmware
  then sets GPIO[7:0] = 0xA5 ("done with flash"); once its CS# is idle (or,
  as on the real SoC, which leaves CS# asserted, once 0xA5 has been held for
  1 ms: BOOT $05) the flash pins switch **once, for good** to the ST and the
  030 is released, so TOS loads as usual. A timeout fallback (letters `X`/`T`/`C`/`K` on U15,
  or S1 held at power-up) boots the desktop without the helper. Unlike the
  988c846 runtime mux, the switch happens before the ST's flash controller
  leaves reset, and the ST's dual-I/O pads keep their own output enables.
- **Companion link:** after the handoff the AE350 bit-bangs the core's
  `mcu_spi` port (the BL616's port) on GPIO[0..2] (SS#, SCK, MOSI); MISO,
  the core's IRQ# and a "link up" flag reach the AE350 as UART2 CTS#, DCD#
  and DSR# (the SoC's flash SPI registers are not reachable from its CPU).
  Tested on the board 6 Oct 2026: `core status: 5C 42 ... link OK`.
  The BL616 is kept off the link (its inputs ignored, MISO tristated, IRQ held
  high).
- **Mailbox for the ST:** $FFFB00-$FFFB1F (unused on ST/STE/TT/Falcon),
  bridged to the helper's UART2 inside the FPGA. `helper_fw/st_test/`
  (`MBXTERM.PRG`, removed with `helper_fw/` on 30 Nov 2026, in git history) was a small terminal for it.
- **Serial:** U15 (BL616 USB serial, 115200 8N1) carries the AE350's UART2;
  typing in the same terminal reaches the helper through V14. `spi_irqn`
  moves to C22 in `atarist_st_helper.cst`.
- **ST-side test without disk or keyboard:** `ST_HELPER_CART` (debug opt-in, OFF
  by default since 22 Oct 2026: it calls EmuTOS-only addresses and hangs TOS 2.06;
  uncomment it in `build_st_helper_hdn.tcl`) adds a small self-test cartridge ROM at $FA0000 that TOS runs once
  at boot: it sends a line to the helper and shows the answer, then the
  desktop starts.
- **Firmware:** `helper_fw/companion/` (removed 30 Nov 2026; now `Falcon030_rtl/helper/companion/`, `build_companion.sh` on Linux, `.bat` on
  Windows), flashed at 0x0600000. See [`Falcon030_rtl/helper/README.md`](../Falcon030_rtl/helper/README.md).
- **USB keyboard/mouse:** `ST_HELPER_USB` (on in this build) is a USB host
  on both Console USB-A ports. The AE350 companion firmware
  (`helper_fw/companion/`) reads it. See docs/ST_HELPER.md 7b.
- **STE:** `ST_STE` (on in `build_st_helper.tcl`) forces the STE chipset
  (STE video/DMA sound/joypads, blitter) but keeps TOS in the ST ROM slot
  (flash 0x500000) instead of the MiSTeryNano STE offset. Extra 8 MB RAM stays
  on its own OSD setting. The SD switches (`ST_SD_WRITE_FIX`, `ST_FLOPPY_MEDIACH`,
  `ST_SD_HARDEN`, all on) are described in docs/BUILD.md.
- **030 caches:** always built (since 17 Oct 2026); `ST_030_CACHES` has no effect any more and the old
  experimental modules are gone. The 68030 I and D caches live inside WF68K30L (`wf68k30L_icache.vhd`,
  `wf68k30L_dcache.vhd`), CACR/CAAR via MOVEC as on a 030. The bridge drives CIIN from a per-cycle decode: every ST-side
  cycle is cache-inhibited, only the reserved fast-RAM range `$01000000-$01FFFFFF` is cachable. CDIS stays negated.
  See docs/ICACHE_DESIGN.md and docs/DCACHE_DESIGN.md.
- **Colour monitor:** `ST_COLOUR_MONITOR` (on in this build) holds the ST's
  mono-detect line high, so TOS boots in colour (low res; medium via
  Options > Change resolution). Delete its line in `build_st_helper.tcl` to
  get ST High (mono). The desktop build (`debug_builds/build_tc138k.tcl`) has no such
  define and stays mono.
- **OSD menu:** `ST_HELPER_OSD` (on in this build) puts the MiSTeryNano
  OSD (`st_helper_osd.v`) over the ST video in front of the HDMI frame
  buffer. The AE350 companion draws it with the original FPGA-Companion
  menu.c/osd_u8g2.c and u8g2. Press F12 to open it (Shift+F12 opens the
  system menu), or use `osd toggle` on the COM console. See
  docs/ST_HELPER.md 7d.
- **Why a separate build:** it changes the boot sequence and the flash pad
  path; the desktop build must keep booting TOS exactly as before.

## What this build is for

This folder is an Atari ST in which a 68030 replaces the 68000, built the way a
TerribleFire (TF) accelerator board is fitted to a real ST. It exists to give
the 030 CPU core a real desktop and real software to run **before** we move it
to the Falcon hardware. It is not meant to be the fastest or most compatible ST.

## The rules for this build

- **Correct, not patched.** The aim is to behave like a real 68030 on a real
  TF board. If a program fails on a real 68030 or TF-accelerated ST, it may
  fail here too. We don't add workarounds to make such software run.
- **The chipset stays stock.** The ST side (GST MCU, shifter, MFP, DMA,
  blitter, sound, floppy) keeps its normal 8 MHz timing. Only the CPU and the
  bus bridge change.
- **The CPU core must stay portable.** Anything that belongs to the 68030
  itself (instruction and data caches, CACR) goes **inside** the WF68K30L core
  in `hdl/cpu030/`, so the same core can move to the Falcon unchanged. Anything
  specific to the ST bus belongs in the bridge (`hdl/cpu030/cpu030_st_bridge.v`).
- **The 68000 stays available.** `ST_CPU_68000` (`debug_builds/build_st_68000.tcl`) builds the original fx68k
  68000 instead of the 030, for comparisons.

## Where it came from

A copy of `reference/misterynano_tc138k/` at commit `c2d695d` (stage 2: ST video through
an on-chip frame buffer to 640x480@60 DVI), made on 2026-09-30. New HDL work
happens here; `reference/misterynano_tc138k/` is kept as it was. File, module and output
names (`atarist_tc138k`) were left unchanged.

## Core limits

The PMMU is in (see Status). Still missing: no FPU, no cache burst fills, and no address error on odd word accesses,
so it is not yet a complete 68030. TOS 3/4 have not been tried since the PMMU went in. Use TOS 2.06, TOS 1.04 or EmuTOS 1.4. See `hdl/cpu030/README.md` for the bridge.

## Board

- Device: `GW5AST-LV138PG484AC1/I0` **Version C**
- Top: `hdl/tang/console138k/top.sv` (`module top`)
- Output name: `atarist_tc138k`
- **Tang SDRAM module required**, in J9 / SDRAM0 (`hdl/tang/mega138kpro/sdram.v`, CS0 tied low). This is the plug-in module, not the DDR3 on the SOM. Do not flash this bitstream with J9 empty.
- `reference/Hybrid030/` is the only tree that does **not** need that module. Every HDL build from here does, including this one, `reference/rigsdram/`, and the 030 splice.
- SPI flash: bitstream from 0, **TOS at 0x500000** (with `ST_STE` too), **helper firmware at 0x600000**. Only the bitstream changes between builds (op 53). Never bulk erase, and don't use Gowin Programmer's "SRAM Erase".

## Build

See [docs/BUILD.md](docs/BUILD.md): `gw_sh build_st_helper.tcl` (Windows or Linux), timing checks, op 53 flashing,
and the helper build. `debug_builds/build_tc138k.tcl` / `atarist_tc138k.gprj` are the old desktop build without the helper.

## Not in this tree

- Bitstreams, helper binaries and disk images (kept on the build box, `~/fpga_bitstreams`)
- TOS ROM images
- Nano 20K, Primer 25K, Mega 138K, Console 60K board tops

## Licence

This folder mixes code under several licences. See `LICENSE-NOTES.md` in
this folder for the full list, and for an open question about combining the
GPL-2-only bridge with GPL-3 code.
