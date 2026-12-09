# CONTEXT: external memory for catching up after a context reset

**Update this file whenever the project state changes.** Last full update: 8 Dec 2026, 12:15 UK. Current state is in this file and
the front [`README.md`](README.md). Retired material (the ST core, the reference trees, the old handoff notes) is in one zip,
[`Historic_retired_workbench/`](Historic_retired_workbench/README.md); paths in this file such as `reference/` or
`Atarist_030_wip/` mean the same path inside that zip. The Grok chat / watcher handshake files are gone from the tree (git history only).

## Goal
A cycle-exact 68030 (WF68K30L, Wolfgang Foerster) as a full Atari Falcon on the Tang Console 138K
(GW5AST-138), with TOS 4.04 from the SD card, HDMI 640x480@60, and native Falcon VGA 60 / RGB 50
timing. clk_cpu030 must stay at or above 16 MHz. The ST/STE 68030 test bed (`Atarist_030_wip/`, now archived) is retired.

## Repo layout and key docs
- `Falcon030_rtl/`: the Falcon core, self-contained (no file of the build is read from the archive). Build and flash from **main**
  (`gw_sh Falcon030_rtl/build_falcon.tcl` from the repo root, Gowin V1.9.12.03 only). Other branches are in-flight development and are
  not for building. Helper source (**falcon3+usbh7**, Falcon-only) is `Falcon030_rtl/helper/`; flash at 0x600000 with op 56.
- `falcon_built/`: the one ready-to-flash download of main (core, helper, `falcon.ini`).
- `Historic_retired_workbench/`: the archive zip `falconfpga_retired_workbench_2026-12-08.zip` (8,262,495 bytes, md5 `449bdb124382a2d49b2f986bb7027023`) plus a short README with the stages,
  8 Dec 2026. It holds `reference/` (`rigsdram/` 030 + SDRAM oracle, `misterynano_tc138k/` stock fx68k ST, `Hybrid030/` frozen history),
  `Atarist_030_wip/` (the retired ST/STE 68030 core: its `docs/HISTORY.md`, `docs/TODO.md`, `docs/BUILD.md`, `docs/FALCON_LESSONS.md`,
  `debug_builds/`, `build_legacy/`) and `docs/history/` (dated handovers, patches, investigations such as float_panic/prefetch_cof,
  the old ST build guide). The ST-era `CONTEXT.md` and the Grok chat / watcher files were removed, not archived.
- Docs: index `docs/README.md`; Falcon build guide `Falcon030_rtl/BUILD.md`; how the core got here `docs/FALCON_HISTORY.md`;
  **living lessons** `Falcon030_rtl/docs/FALCON_LESSONS.md`; DSP page `Falcon030_rtl/docs/DSP.md`; `docs/TOS_COMPAT.md`, `docs/BUGS.md`
  (ST-era, plain English); USB `Falcon030_rtl/docs/USB.md` and `USB_HOST.md`; IDE, SCSI, DMA sound, screen modes, HDMI/DDR3 plans in
  `Falcon030_rtl/docs/`.
- `tools/` (hc.sh, up2.py, `timing/` with `timing_pairs.py`); root `LICENSE` (GPL-3.0 for original work) + `NOTICE.md` (it covers the
  archived trees too).

## Machines and access
- **linserver** `dave@100.97.139.11` over Tailscale (from the box: SOCKS5 `localhost:1055`, ssh `ProxyCommand nc -X 5
  -x localhost:1055 %h %p`). Gowin V1.9.12.03 in `/opt/gowin` (V1.9.12.04 builds main too, but its output has given a black screen with no HDMI sync, so do not use it); repo `~/falconfpga`; bitstreams `~/fpga_bitstreams`
  (SHA256SUMS); tools `~/fpga_tools` (`grab.sh` HDMI grab). sudo password in env `LINSERVER_PASSWORD`.
- **Flashing:** `pgrep programmer_cli` first (a hung one holds the cable); `programmer_cli --scan-cables`, use the
  single reported location; wrap in `timeout -k 10`. Then `--run 1` to reload.
- **Flash map (Falcon):** core at 0 (op 53 `--fsFile`); helper firmware at 0x600000 (op 56 `--mcuFile --spiaddr 0x600000`).
  TOS 4.04 is loaded from the SD card (default `TOS404.IMG`), not from flash. The 0x500000 slot is the unused ST TOS
  area and is no longer reserved: the core image may grow up to the helper at 0x600000 (6 MB, 6,291,456 bytes).
  David's board has 8 MB flash (XTX, JEDEC ID 0x0B4017, read 2026-12-07), so flash ends at 0x800000; the helper stays at 0x600000. Never bulk-erase; never touch the BL616.
- **USB quirks:** after a reload ttyUSB can vanish: `sudo modprobe ftdi_sio`. The helper port can come back as
  ttyUSB0 instead of ttyUSB1 (hc.py/up2.py still hard-code ttyUSB1). Helper serial: 115200 baud.
- **Box quirks:** userspace tailscaled can get stuck (ping works, TCP 22 times out at the SOCKS proxy): restart it with
  its existing state. The box sometimes loses its ssh client: reinstall and recreate `~/.ssh/config` (Host linserver
  as above).

- **Gaming-Laptop** (David's Windows laptop, i9): David allowed builds on it (8 Dec 2026). Use **Gowin V1.9.12.03**
  (`C:\Dev\Gowin\Gowin_V1.9.12.03_x64`, the one on PATH). The other install, `Gowin_V1.9.12_x64`, has an empty `gw_sh.exe` and cannot run.
  Builds go in `C:\Users\dave_\fpga_builds\<name>` (run.cmd, build.log, drive.log ending ALLDONE). Windows may restart the laptop and
  drop a build: treat that build as lost and run it again. It uses more than one core; linserver is a 4-core N95 and one build uses one thread.

## David's working preferences (defaults, not rules; ask before anything hard to undo)
- Correctness fixes go in with no switch, each with a FALCON_LESSONS entry.
- clk_cpu030 at 16 MHz or above; report Fmax and LUT/ALU for every build. Only builds that pass the timing gate are flashed
  (`paths.py` rc=0, every TNS zero including hold, every clock pair incl. clk_sd80->clk_32 setup, clk_cpu030 >= 16, clk32_core >= 32, levels <= 25).
  No seed sweeps; do not relax a constraint to pass.
- Credit contributors; keep licence headers. Public docs: non-technical to low-mid technical, build from main only, David Dunne is not listed in credits.
- One SDRAM module (J9). Caches on by default. On the Falcon core the optional 16 MB TT-RAM is **off** by default (F12 menu).
- Finish the current queue before starting new work. Keep tokens lean. Keep CUPS on linserver working.
- PR flow: push a branch, give David the compare link, he opens the PR, then merge it with the GitHub tool. Keep main current.
- Bulk erase, BL616, other flash areas: check with David first (writing the helper at 0x600000 to restore it is fine).
- Do not strip working features to free up routing (asked and dropped 8 Dec 2026: little or no effect on the Sonolumineszenz work).

## Current state (8 Dec 2026, 12:15 UK)
**main = f0522a6.** It builds **FDSND**, the ready-to-flash build: the DSP46 build (own DSP56001 design, in main since 7 Dec) plus the
optional floppy drive sound (BLI-70, requested by Łukasz Jokiel; F12 > Settings > Floppy sound, helper option `E`, off after power-on).
The floppy clicks are merged and documented. Gowin V1.9.12.03, timing met on every clock, clk_cpu030 **16.46 MHz**, bitstream
`falcon_FDSND.fs` md5 `31dacbd3f4693c90a58f9e2b2c259ab9`, ends at `0x4FBC00`. Helper **falcon3+usbh7** (md5
`a9c7d17d5a9b4bf1c21a19964c1cbb09`) at 0x600000. The only prebuilt download in the repo is
`falcon_built/falconfpga_tang138k_FDSND_2026-12-08.zip` (the DSP-free USB1 zip and older ones were removed on 8 Dec 2026; they are in the
backup `~/repo_backups/falconfpga_backup_2026-12-08.zip` on linserver and on David's laptop). TT-RAM is optional and off by default.
IDE and SCSI-2 work with EmuTOS (TOS 4.04 + HDX not tried). Checked on the board: ACE Tracker 2 (loads, takes mouse clicks, played a song,
7 Dec), Maggie 26's 3D intro, DSP MOD player, Binliner plasma, floppy clicks (8 Dec).

**9 Dec 2026: Sonolumineszenz (Avena) now runs all the way through on the board, to its END picture, and does not crash. It is awaiting visual inspection beside Hatari.** The notes below are the earlier investigation.

**Sonolumineszenz (Avena) is still not fixed on the board.** The picture freezes on the first 3D scene while the music plays on (DSP46),
or hangs in the white load phase (P91b). The DSP replay matched Hatari (519,559 operations), so the DSP is not the suspect.
- *Cause under test:* the demo's host code reads DSP replies without waiting for RXDF (word reads at `$7463C`, `$1757E2` and others), and our
  faster WF68K30L (1-cycle ALU, hardware multiplier) can reach the next byte cycle before the DSP has put the next word in RX, so it reads a
  stale word and host and DSP both wait forever. Timing-dependent, so the hang point moves between builds. Not yet proven on the board.
- *Local fix* **00f2ff5** (branch `dsp-region`, worktree `/workspace/p91/wt`, not pushed): in `falcon_bus` state S_DSPW a host read of HA5-7 with
  RXDF=0 (or write with TXDE=0) holds DSACK until the flag is set, at most 48 clk_cpu (3 us). Sim: new `+RXWAIT` test passes with the fix and
  fails 7/8 with `-DBLI67_NO_HWAIT`; the default bench and `+DMA2DSP` still pass.
- *The DSP placement box* in `hdl/dsp/dsp_region.cst` (old R26-100 C106-178) overlaps the 68030 and was silently dropped by the tools
  (gw_sh always passes `-no_cst_warning` to place-and-route). Approved by David on 8 Dec.
- *Builds on 8 Dec (none flashed):*
  P91b (HUD, region R2-62 C2-80, no fix): routed, **passed** the gate and is the build on the board (clk_cpu030 16.016, clk32_core 32.048);
  hung in the white phase with the CPU spinning in the TXDE poll loop, which showed the cause.
  P93 / P93h (region + host-wait fix) and P96 / P96h (the same again; Gowin is deterministic, identical reports): routed but **failed the timing gate**
  (P93/P96: clk_cpu030 15.02, clk32_core 28.31; P93h/P96h: SDRAM write-data path clk_sd80->clk_32 -1.570 ns because the PLL source clock took a
  long route, plus ddr3_rw_clk -0.121).
  P95 / P95h (a second box for the 68030 as well) **failed to route** (about 3,000 unrouted nets); the tight two-box floorplan was dropped.
- *Now building:* **P97** started 12:02 UK on linserver (no HUD, release candidate) and **P97h** started 12:04 UK on Gaming-Laptop (with the HUD).
  Both drop the DSP region constraint (FDSND's `dsp_region.cst`) and keep the host-wait fix (local branch `p97-fdsnd-cst` 73faa5ff1, worktree
  `/workspace/p97/wt`). Neither had finished at 12:14 UK. When they do: run the gate, flash only a passing build, then SPACE on the title screen
  of `/sd/sono76.st` and watch for about 6 minutes.
- *Board:* still on **P91b** (HUD build, md5 `5a748312a625bbcfffd12a98915e7bae`), hung in the Sonolumineszenz white load phase; BOARD_LOCK free.
  Working notes: `/workspace/p76/NOTES.md` (box, not in git).
- A normal build takes 25 to 80 minutes; the same source can pass or fail timing depending on placement (front page says so).

**Queue.** **hmmm** (Avena) is queued until Sonolumineszenz works; then Electric Night, Beams, Lost Blubb, BadMooD. Other open items: BLI-66
letterbox, BLI-42 test tone, BLI-59 joypad (local branch `joypad`), BLI-60 FPU, HDX/HDDRIVER test.
8 MB flash on David's board is a hardware fact (see Machines and access); the docs describe the layout (core at 0, helper at 0x600000).

## History (short)
- **3 Dec 2026:** flash 0 held **IDE1** (md5 `fd5bf70dc94ec76ca021549bd7b9d0f9`): DMA1b plus the Falcon IDE at `$F00000`; helper falcon2.
  YM2149 and DMA sound over HDMI, EmuTOS 1.4 with a FAT16 image on the SD card, all standard screen modes, FreeMiNT 1.19 boots. Earlier
  builds: **DMA1b** (2 Dec, md5 `b5dec0914827cabbc52c3103f3b66763`), **YM1**, **SD1**, **M1f**, **F1b** (the HDMI frame buffer moved to DDR3; clk_cpu030 17.35 MHz).
- **6-8 Dec 2026:** USB full-speed host with hubs (PR 28, laoo); DSP56001 in main as DSP39 then DSP46 (7 Dec; Maggie 26's 3D fix: a long
  subroutine call one instruction before the end of a DSP hardware loop must return to the loop start); floppy drive sound; FDSND (8 Dec).
  Repo cleanup on 8 Dec (USB1 zip and unreferenced screenshots removed, docs re-read), then this archive of the retired material.
- **25 Nov 2026:** the Falcon core (`Falcon030_rtl/`, started 24 Nov) took over; the ST core was retired. Flash 0 then held **7f0611e**
  (TOS 4.04 from SD to the GEM desktop, clk_cpu030 17.548 MHz, FrontBench lastcount 1079 VGA / 1319 RGB 50).
- **31 Oct 2026:** the 68030 PMMU was done on the ST test bed (FreeMiNT with memory protection, XaAES, TeraDesk). The ST history, bugs and
  lessons are in the archive; the living lessons are `Falcon030_rtl/docs/FALCON_LESSONS.md`.
- **Until 28 Sep 2026** this file was a base64 block for the retired watcher flow (MiSTeryNano bring-up, Nano HDMI, rigsdram oracle); see git history.

## Still-true background
- SOM DDR3 faults (see `docs/FALCON_HISTORY.md` and `reference/Hybrid030/AE350_ERRATA.md` in the archive): 64-bit read upper half dead; extended
  AHB HWDATA upper 32 dead; write lane 4 works if two dummy beats are sent first (re-measured 1 Dec 2026). Unmapped Falcon IO must bus error.
- PnR: Replicate Resources = TRUE, device version C. Git holds source only (no `.fs`, `impl/`, ROMs or images); the two exceptions are
  `falcon_built/*.zip` and the archive zip in `Historic_retired_workbench/`.
