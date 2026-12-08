> **Historical (ST core, 3 Nov 2026).** Working note for the retired ST/STE 68030 core in `Atarist_030_wip/` (now in the archive zip in `Historic_retired_workbench/`), kept as a record. Board and build states named below are not current; the Falcon core is described in the root [`README.md`](../README.md).

# SD write-path bug (Łukasz: A:->C: copy works once, then wrong data / C: in A: window) — 3 Nov 2026

Branch sd-write (worktree /workspace/sdbug/repo, from main 528aea1).

## Phase 1 (read-only)
- dma.v, acsi.v, floppy.v, sdcmd_ctrl.v, mcu_spi.v identical to stock misterynano_tc138k.
- Ours vs stock: sd_rw.v WRITE_FIX/HARDEN, sd_card.v HARDEN sector latch + debug ring, fdc1772 crc_err,
  ST_FLOPPY_MEDIACH, AE350 bit-banged helper link, and the 030 core (D-cache, TT-RAM).
- Latent (also in stock): FDC and ACSI share one SD port with no ownership: sd_busy/sd_done/sd_rd_byte_strobe go to
  both; drive = lowest pending bit but rsector/inbyte mux = is_acsi (last requester); dma.v WRITE_START_SD takes any
  sd_busy as its ack. fdc1772 write-sector raises INTRQ before the posted SD write runs. An overlap would mix images.
- D-cache: WF68K30L dcache follows MC68030: CIIN ignored on writes, so with CACR.WA a write miss to ST-RAM allocates.
  Nothing snoops DMA -> stale lines after floppy/ACSI DMA. Stock 68000 has no cache.

## Phase 2 board test (f131 in flash, EmuTOS 256K, 22:06-22:20 UK)
tools/sdrace/sdrace.s (AUTO prg): 40x Flopwr(trk79) -> DMAwrite(ACSI lba 64+) -> read both back.
Results written to sdrace.hd lba 100 (read back with helper `get`).
| mode | floppy readback errors /40 | ACSI errors |
| A caches on (EmuTOS CACR, WA set), no gap | 40 | 0 |
| B caches on, 0.5 s gap | 40 | 0 |
| C CACR=0 | 1 (run 2) / 0 (run 1) | 0 |
| D caches on, WA cleared | 0 | 0 |
| E caches on, CACR.CD after each Floprd | 35 (data = an OLD sector from 27 iterations earlier) |
| T Floprd into TT-RAM buffer (EmuTOS _FRB) | ok, ST alias untouched |
Card image always had the right data (helper get): writes fine, CPU reads stale cache. E shows the stale
copy happens inside EmuTOS's floppy path (its own buffer), not in our buffer.

## Fix (F132)
wf68k30L_top.vhd generic WA_ADR_HI; bridge sets 1: write-allocate only for $01xxxxxx (TT/fast RAM).
ST-side writes still update hits; no ST entry can be created, so DMA'd ST-RAM stays coherent.
Workaround without a rebuild: clear CACR bit 13 (WA).

## Re: "ST-RAM is CIIN so staleness is unlikely" (22:25 UK)
- CIIN only stops READ fills. wf68k30L_dcache.vhd header line 24 (WR_*): "with WA set and FD clear a miss
  allocates an aligned long word ... CIIN is not looked at" (= MC68030UM 6.1.2: CIIN ignored on writes).
  So any CPU long write to ST-RAM with CACR.WA=1 creates a valid line; later reads of that address hit it
  (lookup does not check CIIN either) even after DMA rewrote the RAM.
- Board proof is direct: buffers were ST-RAM (program loaded in ST, DMA can't reach TT-RAM anyway, 24-bit),
  WA on -> 40/40 stale, WA off -> 0/40, CACR=0 -> 0-1/40.
- TT-RAM / DMA: DMA and blitter are 24-bit ST bus only. EmuTOS bounces TT-RAM transfers through _FRB
  (mode T: TT buffer got correct data, ST alias untouched). TTRAM.PRG installs _FRB for TOS 2.06, but the TOS 2.06
  ROM floppy driver does not use _FRB: a TT-flagged program reading floppy into a TT-RAM buffer on TOS 2.06 would
  DMA into the ST alias. Secondary risk only; ROM desktop/GEMDOS buffers are ST-RAM.

## 22:35 UK f132 build + SRAM load
- build_st_helper.tcl (main) has ST_SD_WRITE_FIX, ST_FLOPPY_MEDIACH, ST_SD_HARDEN all enabled: Łukasz's build has them.
- f132 (c4f0a0f): clk_cpu030 20.869 MHz, clk32_core 36.139 MHz, 46083 LUT + 5331 ALU, timing_pairs rc=0, md5 d1357caf.
  Loaded to SRAM 22:35 UK (rc=0, flash still f131). Board reloaded atarist.ini (A: gbref.st).
- sdrace re-run on f132 NOT done: the Tailscale SOCKS proxy dropped before remount.
  Next: tsr.sh; mount a sdrace3.st; mount h0 sdrace.hd; c; after ~4 min `get sdrace.hd 51200 256`.
  Expect mode A/B fd=0.

## 22:41 UK f132 verification (SRAM f132, flash f131)
sdrace3.st A:, sdrace.hd h0, cold boot 22:41. Results (lba 100): A 0/40, B 0/40, C 0/40, D 0/40, E 0/40 floppy errors,
ACSI 0, T ok. (f131: A 40, B 40, E 35.) Fix confirmed.
RTL regression run_rtl.sh on sd-write: PASS rc=0 (23:18 UK); simall (process(all) copy): PASS rc=0.
Note: tb030 uses WA_ADR_HI default -1 (MC68030 behaviour); the board setting (1) is only covered by the board test.
