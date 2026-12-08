# CONTEXT: external memory for catching up after a context reset

**Update this file whenever the project state changes.** Current state is in this file and the front [`README.md`](README.md). The older agent handoff at [`docs/history/handoff/CONTEXT.md`](docs/history/handoff/CONTEXT.md) is historic.

## Goal
A cycle-exact 68030 (WF68K30L, Wolfgang Foerster) as a full Atari Falcon on the Tang Console 138K
(GW5AST-138), with TOS 4.04 from the SD card, HDMI 640x480@60, and native Falcon VGA 60 / RGB 50
timing. clk_cpu030 must stay at or above 16 MHz. The ST/STE 68030 test bed in `Atarist_030_wip/`
is retired for now.


## Repo layout and key docs
- `Falcon030_rtl/`: the Falcon core. Build and flash from **main** (`gw_sh Falcon030_rtl/build_falcon.tcl` from the repo root, Gowin V1.9.12.03 only). Other branches are in-flight development and are not for building. Helper source (**falcon3+usbh7**, Falcon-only) is `Falcon030_rtl/helper/`; flash at 0x600000 with op 56.
- `Atarist_030_wip/`: the ST/STE 68030 core, retired for now. Main build was `build_st_helper.tcl` (cart off, no SD debug);
  `debug_builds/` (e.g. `build_st_helper_hdn.tcl` = main + `SD_WRITE_DEBUG`), `build_legacy/` (retired scripts).
- Docs: [`docs/history/handoff/CONTEXT.md`](docs/history/handoff/CONTEXT.md) (historic ST-era state) · `Atarist_030_wip/docs/TODO.md` (work order) ·
  `Atarist_030_wip/docs/HISTORY.md` · `Atarist_030_wip/docs/FALCON_LESSONS.md` (lessons, bugs found) · `docs/TOS_COMPAT.md` (top-level `docs/`) ·
  `Atarist_030_wip/docs/BUILD.md` (switches, defaults, flash map).
- Docs index: `docs/README.md`; Falcon build guide `Falcon030_rtl/BUILD.md`; how the core got here `docs/FALCON_HISTORY.md`;
  history (retired agent files, dated handoffs, patches, investigations such as float_panic/prefetch_cof) in `docs/history/`.
- Reference trees under `reference/` (see `reference/README.md`): `rigsdram/` (030 + SDRAM oracle, do not rebuild),
  `misterynano_tc138k/` (stock fx68k ST), `Hybrid030/` (frozen history).
- `tools/` (hc.sh, up2.py); root `LICENSE` (GPL-3.0 for original work) + `NOTICE.md`.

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

## David's working preferences (defaults, not rules; ask before anything hard to undo)
- Correctness fixes go in with no switch, each with a FALCON_LESSONS entry.
- clk_cpu030 at 16 MHz or above; report Fmax and LUT/ALU for every build.
- Credit contributors; keep licence headers.
- One SDRAM module (J9). Caches on by default. (ST-era rule: TT-RAM on and always STE. On the Falcon core the optional 16 MB TT-RAM is **off** by default and is switched on in the F12 menu.)
- Finish the current queue before starting new work. Keep tokens lean.
- Keep CUPS on linserver working.
- PR flow: push a branch, give David the compare link, he opens the PR, then merge it with the GitHub tool. Keep main current.
- ST core only: the main tcl is the board build; variants are in `Atarist_030_wip/debug_builds/`, retired ones in `Atarist_030_wip/build_legacy/`. The Falcon build is `Falcon030_rtl/build_falcon.tcl`.
- Bulk erase, BL616, other flash areas: check with David first (writing the helper at 0x600000 to restore it is fine).

## Current state (8 Dec 2026)
Main (c5998a9 and later) builds **FDSND**: the DSP46 build (own DSP56001 design, in main since 7 Dec) plus the optional
floppy drive sound (BLI-70, requested by Łukasz Jokiel; F12 > Settings > Floppy sound, helper option `E`, off after
power-on). Gowin V1.9.12.03, timing met on every clock, clk_cpu030 **16.46 MHz**, bitstream `falcon_FDSND.fs` md5
`31dacbd3f4693c90a58f9e2b2c259ab9`, ends at `0x4FBC00`. Helper **falcon3+usbh7** (md5 `a9c7d17d5a9b4bf1c21a19964c1cbb09`)
at 0x600000. The only prebuilt download in the repo is `falcon_built/falconfpga_tang138k_FDSND_2026-12-08.zip` (the DSP-free
USB1 zip and any older ones were removed on 8 Dec 2026; they are in the backup `~/repo_backups/falconfpga_backup_2026-12-08.zip` on linserver
and on David's laptop). TT-RAM is optional and off by default. IDE and SCSI-2 work with EmuTOS (TOS 4.04 + HDX not
tried). Checked on the board: ACE Tracker 2 (loads, takes mouse clicks, played a song, 7 Dec), Maggie 26's 3D intro,
DSP MOD player, Binliner plasma, floppy clicks (8 Dec).
In flight: **Sonolumineszenz** (Avena): the picture freezes on the first 3D scene while the music plays on; the DSP
replay matched Hatari (519,559 operations), so the 68030-to-DSP handshake is the suspect (BLI-67, peek debug builds
failed timing). The DSP placement box `hdl/dsp/dsp_region.cst` overlaps the 68030 and is silently dropped by the tools;
David approved the fix on 8 Dec; the placement is being corrected (new box R2-62 C2-80, on local branch `dsp-region`, in progress, not on main yet).
Queued next demo: **hmmm**, then Electric Night, Beams, Lost Blubb, BadMooD. Other open items: BLI-66 letterbox,
BLI-42 test tone, BLI-59 joypad (local branch `joypad`), BLI-60 FPU, HDX/HDDRIVER test.
8 MB flash on David's board is a hardware fact (see Machines and access); the docs describe the layout (core at 0, helper at 0x600000).

## State on 3 Dec 2026 (history)
Flash 0 then held **IDE1** (md5 `fd5bf70dc94ec76ca021549bd7b9d0f9`, falcon `d70111a`, merged to `main`):
DMA1b plus the Falcon IDE at `$F00000`. Helper **falcon2** was at 0x600000 (md5
`bceae4867df15e411aebd7f6aed6aabe`). YM2149 and DMA sound play over HDMI (Sound out defaults to HDMI,
`var A=1`). EmuTOS 1.4 UK, with a FAT16 image on the SD card, listed C:, read and wrote a file
(checked on the board, 3 Dec 2026). TOS 4.04 + HDX has not been tried yet. Helper uploads no longer
jam the card, and fragmented floppy images mount reliably. All the standard Falcon screen modes
work on RGB and VGA, including a 320×200 true-colour GEM desktop; the debug rows are off;
clk_cpu030 Fmax **16.302 MHz**; cycle counts unchanged; bitstream end `0x0488200`. FreeMiNT 1.19
boots (MMU test passed). Linux does not (the loader starts, then returns). The F12 menu's Reset
option does not work yet. Sound playback is done (DMA at 49170/24585/12292 Hz, YM, and YM sample
playback, checked on the board). Analogue out and 48 kHz resampling are parked (2 Dec 2026): sound
is HDMI only; revisit 48 kHz only if a display has problems. Next: SCSI-2 (the Falcon's SCSI-2 port,
same approach as IDE), then the HDX/AHDI test on TOS 4.04, then recording with a built-in test tone
(500 Hz / 1 kHz, one tone per channel, F12 option to swap left/right); the board has no audio input.
(Update 7 Dec 2026: the DSP is now in main as DSP46, see Falcon030_rtl/docs/DSP.md.) At the time the DSP was separate, later, then overscan and custom resolutions. The Falcon has no ACSI port.
User guide: `Falcon030_rtl/docs/IDE.md`. Its ready-to-flash zip (IDE1, 3 Dec) has since been replaced and is no longer in the repo. Earlier: **DMA1b** (2 Dec 2026, md5
`b5dec0914827cabbc52c3103f3b66763`, helper falcon1c, Fmax 16.056 MHz, end `0x0497A00`); **YM1** (md5
`fca166f2eae47df02d0cca00436db01f`); **SD1** (md5 `01753cef74b0829b9526f0496453b2df`, end
`0x0487700`, helper falcon1b, Fmax 16.556 MHz); **M1f** (md5 `210dea44eb359bbc767f3733b6c82ef8`);
**F1b** (md5 `6dce60e91893f949f53170cd5d795961`): the HDMI frame buffer is in DDR3 (RGB-monitor
mode; BSRAM 64 of 340) and the WF68K30L timing fix gives clk_cpu030 17.35 MHz with cycle counts
unchanged. The summary below is older history.

## Earlier state (summary, 25 Nov 2026)
At that time live work was the Falcon core on branch `falcon`. Flash 0 held **7f0611e**: TOS 4.04 from the SD card
reached the GEM desktop; clk_cpu030 Fmax 17.548 MHz; HDMI 640x480@60 with native VGA 60 / RGB 50
timing; FrontBench lastcount 1079 (VGA) / 1319 (RGB 50). The tree was self-contained as of `ce97945`
(not flashed; same timing as 7f0611e). Data cache work was in progress. The ST core was retired for now.
Details: front [`README.md`](README.md).


## State (summary, 31 Oct 2026, history)
main = 8972091 (9fe250b merged `pmmu`; 8972091 restored the `syn_keep` on `ae350_flash_clk` for Gowin V1.9.12.04).
The 68030 PMMU is done. FreeMiNT with memory protection + XaAES 1.7.0 + TeraDesk 4.08 run on EmuTOS 1.4 from the ACSI
image; desktop menus work after F121. Flash 0 then held **f121a**: clk_cpu030 20.19 / clk32 34.21 MHz, 45636 LUT + 5317 ALU.
Rule: timing_pairs must pass before any board load. Next: 64 MHz SDRAM / TT-RAM speedup on branch `sdram64`
(based on d270586; rebase onto main first, see `docs/sdram64/REBASE_NOTE.md` on that branch).
Details: [`docs/history/handoff/CONTEXT.md`](docs/history/handoff/CONTEXT.md); fixes: [`docs/BUGS.md`](docs/BUGS.md).

## Still-true background (from the Sept 2026 file)
- SOM DDR3 faults (see `docs/FALCON_HISTORY.md` and `reference/Hybrid030/AE350_ERRATA.md`): 64-bit
  read upper half dead; extended AHB HWDATA upper 32 dead; write lane 4 was thought dead, then
  re-measured 1 Dec 2026 — it works if two dummy beats are sent first. Unmapped Falcon IO must bus error.
- PnR: Replicate Resources = TRUE, device version C. Git holds source only (no `.fs`, `impl/`, ROMs or images).

History: until 28 Sep 2026 this file was a base64 block for the retired watcher flow (MiSTeryNano bring-up, Nano HDMI,
rigsdram oracle); see git history.
