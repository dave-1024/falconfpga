> **Historic (last body update 11 Nov 2026; banner 2 Dec 2026).** This file is a record of the
> ST-era agent context. It is not the current project state. Flash 0 then held the Falcon build
> **DMA1b** (helper **falcon1c**, clk_cpu030 16.056 MHz). Current state: the root
> [`CONTEXT.md`](../../../CONTEXT.md) and the front [`README.md`](../../../README.md); technical Falcon
> status: [`Falcon030_rtl/README.md`](../../../Falcon030_rtl/README.md). The sections below still
> describe the ST core as it stood in October–November 2026 (F157x and earlier) and should be
> read as history.

# Agent context: FalconFPGA (historic record)

Last body update: 2026-10-31 (main 8972091; board on f121a), with a later "Current state" block dated 2026-11-11. Owner: David Dunne (dave-1024).

## Goal
A 68030 Atari ST/STE on the Tang Console 138K (GW5AST-138), heading towards a Falcon-like machine.
Active core: `Atarist_030_wip/` = ST core (STE chipset) + WF68K30L 68030 (`hdl/cpu030`, Wolfgang Foerster,
CERN OHL v1.2) via the TF534-based bridge, plus the AE350 RISC-V helper (OSD, SD, floppy images).

## David's preferences (sensible defaults, not hard rules; check with David before anything hard to undo)
- **Flash (linserver):** check `pgrep programmer_cli` first (a hung programmer holds the cable); rescan with
  `programmer_cli --scan-cables` every time and use the single reported location. Wrap calls in `timeout -k 10`.
  Core = op 53 `--fsFile` (~300 s). TOS = op 56 `--mcuFile` at 0x500000; helper firmware = op 56 `--mcuFile
  --spiaddr 0x600000` (writing the helper there to restore it is fine). Bulk erase, the BL616 and other flash areas:
  ask David first. Always leave the board on a working build; then `--run 1` to reload. After a reload, if ttyUSB
  vanishes: `sudo modprobe ftdi_sio`; the helper port may come back as ttyUSB0 instead of ttyUSB1 (hc.py/up2.py
  still assume ttyUSB1).
- **No hacks:** fix root causes, cycle-correct like real hardware; no timing-constraint relaxing.
- **Switches are `define`s** (build tcl), each documented in docs/BUILD.md with default.
- **Keep credits/licence headers** (WF68K30L CERN OHL v1.2, TF534 GPL-2, others); mark our changes (Fnn tags + dated revision block).
- **No HDD drivers** (use floppy/SD paths as built).
- **Git:** normal merges to main, no force push/rebase of pushed work. Identity on commit/pull/merge:
  `git -c user.name="David Dunne" -c user.email="david@dunne.dev" ...`
- **Fixed bugs move from TODO to the "Bugs found" list in docs/FALCON_LESSONS.md.**
- Report times in UK time.

## Machines / access
- **linserver** `dave@100.97.139.11` (Tailscale; from the box via SOCKS `localhost:1055`, `nc -X 5 -x localhost:1055`).
  Gowin V1.9.12.03 `/opt/gowin`, programmer `/opt/gowin/Programmer/bin/programmer_cli` (root), repo `~/falconfpga`,
  bitstreams `~/fpga_bitstreams` (SHA256SUMS), tools `~/fpga_tools` (README, `grab.sh` = HDMI frame grab, gbref/gbsnap .st),
  flash scripts `~/flash_core.sh`, `~/flash_both.sh`. The FT2232 helper serial is usually ttyUSB1 (sometimes ttyUSB0 after a reload; unbound while programming; `sudo modprobe ftdi_sio`).
- **hc.sh** (helper console): `/workspace/gb/hc.sh` on the box, copy in repo `tools/hc.sh`. Usage `hc.sh "cmd1" "cmd2" ...` (`sleep N` allowed);
  sends helper commands over linserver's `/dev/ttyUSB1` (115200) via ssh/SOCKS and prints the reply.
- **Box**: repo clone `/workspace/falconfpga`, GHDL 6 at `/workspace/tools/ghdl/bin/ghdl`, m68k binutils `/workspace/tools/m68k-binutils/bin`.

## Current state (2026-11-11, UK)
- `main` = `speed` merged (F140-F157x). Board: flash 0 = **F157x** (`3ff7c63`): clk_cpu030 Fmax 22.079 MHz, 46633 LUT +
  5464 ALU, timing_pairs pass. Fallback: F156 (`~/fpga_bitstreams/st_helper_f156.fs` on linserver).
- Checks passed: EmuTOS desktop icons and clicks, LOOPTEST (= F156), Linux to BusyBox 2.13 BogoMIPS, GEMBench 4.03
  EmuTOS ST Medium 107% (Display 73 / CPU 198).
- Open: Phase A (F157a) off pending a fix; BogoMIPS / taken-branch (Linux delay loop 10.98 clocks per pass in sim
  against 8 in the manual; board ~15, 2.13 BogoMIPS) including the F157r change-of-flow refill; SD write path;
  [P1] dialog clicks; EmuTOS boots ST Low (switch to Medium for GEMBench, lost at a cold boot). The helper has no
  mkdir/rename/delete, so SD card tidy-ups are done on a PC (planned renames in the front README).
- Next (Monday 16 Nov 2026): fix and re-enable Phase A, then the BogoMIPS / taken-branch speedup (Bcc condition at
  issue, I-cache lookup in the flush clock, optional same-clock hit; apply the refill fix to bra.s, DBcc, JMP, JSR,
  RTS, BSR). About 4 clocks per pass are still unexplained on the board. Notes:
  `Atarist_030_wip/docs/BOGOMIPS_LOOP.md`.

## State on 2026-11-03 (history)
- `main` = db13859: `cmpm-fix` fast-forwarded (F122-F131 CPU fixes). `sdram64` untouched.
- Board: flash 0 = **f131**: clk_cpu030 21.230 / clk32_core 33.874 MHz, 45988 LUT + 5327 ALU, timing_pairs pass.
  Linux/m68k 6.18 boots to a BusyBox shell (dcache on; kernel workaround for user prefetch fault frames without FC/FB).
  f121a kept on linserver as fallback.
- Open: SD write path (FDD->HDD copy, C: in A: window, 15 Oct misdirected sector), board-only FC/FB flags, helper
  stale open transfer. Build only with Gowin V1.9.12.03 (V1.9.12.04 -> black screen / no sync, friend's report).
- Next: Linux kernel without debug prints, NetBSD/atari, SD write test, sdram64 rebase.

## State on 2026-10-31 (history)
- `main` = 8972091: PMMU merged (9fe250b), syn_keep on `ae350_flash_clk` restored for Gowin V1.9.12.04 (8972091).
- Board: flash 0 = **f121a** (F121 fix): clk_cpu030 20.19 / clk32 34.21 MHz, 45636 LUT + 5317 ALU, timing_pairs pass.
  EmuTOS 1.4 at 0x500000. FreeMiNT (memory protection on) + XaAES 1.7.0 + TeraDesk 4.08 from the ACSI image; desktop
  menus work; TeraDesk shows 13.9 MB TT-RAM free.
- Fixes since 24 Oct: PMMU stages 1-3, F70/F73 flash_unstick, F85/F86 flash_cal, F99 (SD images), F110 (SDRAM ST/TT
  arbitration), F112 (MFP transmitter), F116 and F121 (indexed EA hazards). List: `docs/BUGS.md`.

## Next steps
1. Monday 16 Nov 2026: fix and re-enable Phase A (split into OLAP / PIPE / QREF, find which empties the EmuTOS
   desktop, difftest vs F156, fix, re-gate).
2. Then the BogoMIPS / taken-branch speedup: evaluate the Bcc condition from the CCR at issue when there is no
   flag hazard; start the I-cache lookup in the flush clock, registering the displacement add (F157r failed
   timing_pairs); optional same-clock I-cache hit. Never faster than the manual. The same refill path also
   affects bra.s, DBcc, JMP, JSR, RTS and BSR. Investigate the ~4-clock board-vs-sim gap (sim with the ST memory
   model and timer interrupts, ST=1, IPL_MODE=3). Notes: `Atarist_030_wip/docs/BOGOMIPS_LOOP.md`.
3. Branch `sdram64` (64 MHz SDRAM / TT-RAM speedup, based on d270586): rebase onto main first (F110 changed
   `sdram.v`; expect conflicts in `sdram.v`, `top.sv`, the SDC, `build_sel.vh`). Notes in `docs/sdram64/` there.
4. Retest TOS 2.06 after a real power-cycle (TODO 8).

## State on 2026-10-23 (history)
- `main` = 38870e4. Main build `build_st_helper.tcl` (`ST_HELPER_CART` off, no SD debug); debug variants in
  `debug_builds/` (`build_st_helper_hdn.tcl` = main + `SD_WRITE_DEBUG`), retired scripts in `build_legacy/`.
  TT-RAM and the I/D caches on by default; always STE. CPU phase 2 (S5 handoff) merged.
- Last board build: **tt26** (`debug_builds/build_st_helper_hdn.tcl`, d270586): worst +1.344 ns, clk32 33.44 /
  clk_cpu030 24.09 MHz, 40308 LUT + 5042 ALU. TOS 2.06 + TT-RAM reached the desktop on a warm boot, Blitmode(-1) =
  $0002 (blitter found, off by default as on a 030). Open: TOS 2.06 black screen on cold power-up (TODO 8; EmuTOS fine).
- 24 Oct 2026: board back; tt26rmc2 flashed (PR #15 fixes). Blitter on works: BT12/16/17 pass, GEMBENCH 6.31 131%.
  Next: BLITFIX + boot floppy (TT-RAM driver, BLITON, BLITFIX).

## Next steps on 2026-10-23 (history)
1. `pgrep programmer_cli`, `--scan-cables`; flash tt26 (op 53), TOS 2.06 at 0x500000 (op 56 `--mcuFile`), helper
   firmware at 0x600000.
2. TOS 2.06 cold power-up test (TODO 8).
3. Blitter on: `Blitmode(1)`, expect `Blitmode(-1)` = $0003; visual check; GEMBENCH.
4. Restore EmuTOS at 0x500000.
5. Update the READMEs only if these pass.
6. PMMU work starts 26 Oct 2026.

## Older board state (2026-10-18 midday, UK; history)
- Core: `st_helper_hdn_f3a_7919eb3_p3.fs` (SHA256 56556195a0eedbee3a4a23b2978d05bbfe7a16ad41cbe6a46dd79168e211d78e; F1/F2 + F3
  back-to-back MOVEM writes, branch f3-write-queue 304b885 = same HDL as 7919eb3), location 4193. Cold boot `c` clean
  (2/2). GEMBENCH 6.08 vs STE20608: RAM 101%, ROM 104%, Display 46, CPU 186, Average 92; vs STFM1048: Display 94,
  CPU 186, Average 132. GEMBench 4.03: 135 / Display 91 / CPU 255. LUT 37,870, Fmax clk_cpu030 20.94 / clk32_core
  34.02 MHz, TNS 0.
  **Rollback order: F3a `st_helper_hdn_f3a_7919eb3_p3.fs`, then F2 `st_helper_hdn_f2_c4de2ec_p3.fs`, then
  `st_helper_hdn_dc_ff6af03_p3.fs`**.

## Previous board state (2026-10-18 morning, UK)
- Core: `st_helper_hdn_f2_c4de2ec_p3.fs` (SHA256 f7d2672c0cd87ee585b1fe9a086436c914d1d70b98979c394a429b3cf7a796fb;
  main = caches + MOVEM timing F1/F2, merged 18 Oct 2026; built from c4de2ec, same HDL tree), location 4193. Cold boot
  `c` clean (3/3). GEMBENCH 6.08 (gb608.st) vs STE20608: RAM 91%, ROM 104%, Display 46, CPU 180, Average 91; vs
  STFM1048: Display 93, CPU 180, Average 129. GEMBench 4.03 (gbref.st): 134 / Display 90 / CPU 254. LUT 38,034,
  Fmax clk_cpu030 22.33 / clk32_core 32.44 MHz, TNS 0.
  **Rollback order: F2 `st_helper_hdn_f2_c4de2ec_p3.fs`, then `st_helper_hdn_dc_ff6af03_p3.fs`** (below), then the
  older ones listed below.
- Note on names: `gbref.st` holds GEMBench 4.03 (older notes called its results "GEMBENCH 6"); `gb608.st` holds
  GEMBENCH 6.08 (title bar "GEMBENCH 6.31", reference sets SETS/*.GB6, loaded with File > Open Test).

## Previous board state (2026-10-17, evening UK)
- Core: `st_helper_hdn_dc_ff6af03_p3.fs` (SHA256 c9a160b6c34df3c28a97826b73198999a57cbe03be9961f8217cdbae1d41c39e;
  main = fault fixes + 68030 I and D caches, merged 17 Oct 2026), location 4193. Cold boot `c` clean, TOS 2.06 shows
  "Cache" ticked, GEMBENCH 133 / Display 89 / CPU 252 (unchanged as expected: only $01000000-$01FFFFFF is cachable,
  no fast RAM fitted). LUT 37,662, Fmax clk_cpu030 22.79 / clk32_core 33.78 MHz, TNS 0.
  Rollback order: `st_helper_hdn_ic_47eba71_p3.fs` (fault fixes + I cache, SHA256 da5f2238...6ce034, 133%), then
  `st_helper_hdn_oa_039c710_p3.fs` (SHA256 f543ebe4737b5d45abdbffecd211b418eacdf5528a6ec5ea2a6c57f001923ba6;
  option (a) steps 2/3, 133%), then `st_helper_hdn_oa_08e1cf8_p3.fs` (SHA256 3996f7cacab88d607d4d7c313b9fab28a0581248582a6b3537311951e48ae1fb),
  then `st_helper_hdn_pfcofvchain_db04754_p3.fs` (SHA256 f9f3742a50d56b6e1badce02fcbbb985e4de45cd67c079c6b36ba1e86ddff08b).
  **Always `c` after a flash/reload before testing.** Board checks: `hc.sh s` first; halt = 5 black grabs over ~40 s.
  Count a warm reset only if `w` answers "ST reset via sysctrl" (the first command after reloads can come back as the
  help text or the serial can go silent; op 1 reload restores it; TODO item 7).
- Previous board (de35f5f) results kept below.
- GEMBENCH 6 (gbref.st, ST Medium, STE reference, Blitter/FPU off), 16 Oct 2026:

  | Test | Time (s) | Ratio |
  |---|---|---|
  | GEM Dialog Box | 9.995 | 79% |
  | VDI Text | 14.175 | 99% |
  | VDI Text Effects | 25.730 | 94% |
  | VDI Small Text | 14.045 | 97% |
  | VDI Graphics | 26.105 | 72% |
  | GEM Window | 4.070 | 80% |
  | Integer Division | 2.695 | 667% |
  | Float Math | 12.370 | 107% |
  | RAM Access | 5.485 | 115% |
  | ROM Access | 5.480 | 115% |
  | Blitting | 9.635 | 91% |
  | VDI Scroll | 13.495 | 99% |
  | Justified Text | 14.155 | 97% |
  | VDI Enquire | 2.750 | 96% |
  | New Dialogs | 11.815 | 80% |
  | **Display / CPU / Average** | | **89% / 251% / 132%** |

- Helper: `helper_companion_sdwlog_3ec6e20.bin` (at 0x600000).
- Rollbacks: `st_helper_hdn_ph2fmax_5246d00_p3.fs` (SHA256 c74d9676..., phase 2 without posted writes, 132%),
  then `st_helper_hdn_berr_7e3660e_p3.fs` (F66, 123%), `st_helper_hdn_917668c_p3.fs`; all in `~/fpga_bitstreams`
  (SHA256SUMS). Helper `helper_companion_osd3.bin`; tag `rollback-2026-10-09-eas`.

## Branches
`main` is the truth (38870e4 on 23 Oct; tt-ram, movem-path, nocart, blitfix-shared, sync-leftovers merged and deleted) (all done work merged; `berr-nowb` F66 merged 15 Oct, `cpu-phase2` merged 16 Oct, `option-a` and
`caches` (contains `fault-fixes`) merged 17 Oct, `f1-movem-timing` merged 18 Oct). `f3-write-queue` (F3): done, merge approved by David 18 Oct. Feature branches (sd-harden, sd-mediach, sd-write-log, f65-handoff, berr-nowb ...) are merged or parked.

## Build
- Core: `cd Atarist_030_wip && QT_QPA_PLATFORM=offscreen /opt/gowin/IDE/bin/gw_sh build_st_helper.tcl` -> `impl/pnr/st_helper.fs`;
  check timing (TNS 0) before flashing; name the copy `st_helper_<tag>_<hash>_p<place>.fs`.
- Helper (ST era): `bash helper_fw/companion/build_companion.sh` -> `output/helper_companion.bin`. That folder was removed on 30 Nov 2026; the Falcon helper source is `Falcon030_rtl/helper/`.
- Tests: `hdl/cpu030/sim/rtl/run_rtl.sh` (must PASS, `GHDL=` to point at ghdl), `hdl/cpu030/sim/st/run_bus.sh`,
  `hdl/misc/sim/tb_sd_*.v`, `hdl/fdc1772/sim/run_sim.sh`.

## Doc map (paths from the repo root; layout tidied 23 Oct 2026)
README.md (top, beginner-friendly) · docs/README.md (index) · docs/HOWTO_BUILD.md · docs/TOS_COMPAT.md · docs/BUGS.md ·
Atarist_030_wip/README.md (status) · Atarist_030_wip/docs/: BUILD.md (build, switches, flash), TODO.md (order),
FALCON_LESSONS.md (rules learnt + Bugs found), HISTORY.md, design notes (PHASE2, CACHE_PLAN, ICACHE, DCACHE,
FAULT_FIXES, MOVEM_TIMING_F1_F2, TTRAM_DESIGN, ST_HELPER, SD_WRITE_DEBUG), notes/ · Atarist_030_wip/hdl/cpu030/README.md
+ license/ · (Atarist_030_wip/helper_fw/ was removed on 30 Nov 2026; see git history) · docs/history/ (agent/ retired workflow files, handoffs/, patches/,
investigations/ float_panic, prefetch_cof, phase2, ttram logs) · reference/ (rigsdram, misterynano_tc138k, Hybrid030) ·
tools/ · LICENSE, NOTICE.md, LICENSE-ORIGINAL.md · docs/history/handoff/ (this file; moved there from `handoff/` on 8 Dec 2026).

## Next-fix order as of 2026-10-17 (history; current order in docs/TODO.md and "Next steps" above)
1. Warm-reset halt: PINNED (TODO.md; branch warm-reset 65e8b32). Includes the halt on a bare reload without `c`, and
   the one-off halt noted during the fault-fixes testing (not reproduced).
2. ~~EmuTOS blitter greyed out~~: by design (EmuTOS skips the 24-bit blitter when TT-RAM is present), not an issue.
3. Helper port (AE350 companion).
4. D-Q2: board check of D cache write allocate (CACR-read program; with WA, ST-side aligned long writes allocate
   entries). Fallback CDIS.
5. 030-side fast RAM ($01000000-$01FFFFFF) so the caches have something to cache; then burst.
6. ~~F3~~ done (MOVEM writes back to back, f3-write-queue). Open from it: bus-error frame stage B ($0E) holds a
   stale BIW_2 (TODO.md); read->write gaps in copy loops; the general A3 request queue stays deferred.
7. 68030 PMMU: planned later step, in HDL inside the core (not on the AE350); its tables mark I/O and ST-RAM
   cache-inhibited like TT/Falcon, which resolves D-Q2.
8. Phase 2 follow-ups still open: stale bus-fault flag on a chained late BERR; clk_cpu030 decoder -> ADR_EFF path;
   clk32 blitter falling-edge path.
Pinned: the ~10% GEMBench 4.03 display gap (Display 90%); GEMBENCH 6 sees no blitter ("BLiTTER NP"), see TODO.md. Final stage: remove the ST/STE switch, STE only.

## Roadmap: future ground-up 030 core

Decision (David, 2026-11-04): push the current WF68K30L core as far as possible first. Once a functioning Falcon exists, if the CPU still lags, a separate project will build a brand-new drop-in, cycle-exact 68030 core.
- It uses the lessons learned here (prefetch queue/COF handling, early issue hazards such as the F141 group B board failure, IRQ_HOT gating, bus-error restart F122-F131) and the MC68030UM (section 11 timings, bus protocol) as the oracle.
- It must be a drop-in replacement: same top-level ports and ST/TT bridge interface as WF68K30L.
- Keep the speed harness reusable as its test bench: `hdl/cpu030/sim/speed` (tests.txt, gen.py, runall.sh, the broad timing table vs the manual), `sim/speed/irq`, `sim/speed/grpb` (random differential test) and `sim/rtl/run_rtl.sh`.
