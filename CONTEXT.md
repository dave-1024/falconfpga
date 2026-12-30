# CONTEXT: external memory for catching up after a context reset

**Update this file whenever the project state changes.** Last full update: 23 Dec 2026. Current state is in this file and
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
  not for building. Helper source (**falcon4+usbh7**, Falcon-only) is `Falcon030_rtl/helper/`; flash at 0x600000 with op 56 (see `docs/HELPER_GUIDE.md`).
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

## Current state (23 Dec 2026)
Main now includes the 23 December 2026 verified release: VIDEL `HDE=$008D` fix (`falcon_videl_geom.v`, eliminating right-edge clipping in 320x240 high-colour Linux framebuffer mode), true cold reset `R[1]` + fixed F12 OSD System Reset (`osd/falcon.xml`, `osd/falcon_xml.hex`, `falcon_top.sv`, `falcon_soc.v`, `tos_loader.v`, `sysctrl.v`), persistent Falcon NVRAM bridge to `/sd/nvram.bin` (`falcon_nvram.v`, `sysctrl.v`, `falcon_core.v`, `falcon_soc.v`, `falcon_top.sv`), and the new **falcon4+usbh7** helper firmware (`Falcon030_rtl/helper/fpga-companion/src/`, adding `rm`/`del`, `mv`, `df`, safe general `bput` up to 3.125 Mbaud with `.ini` protection, and `nvram load|save|dump` + auto load/save). Release bitstream: `falcon.fs` 41,979,817 bytes (MD5 `445ca6f8f07e0aea21d804ffecc1dc7c`), `falcon.bin` 5,238,272 bytes (`0x4FEE00 < 0x600000`, MD5 `9bdbc2f8091f667b191c09162996100e`), helper `helper_companion_falcon4_usbh7.bin` 317,480 bytes (SHA-256 `07031621a63c50b85193c041ac9150e26fe245247cd7cdae0239f634c18085bb`); timing gates PASS (0 unrouted, 0.000 setup/hold TNS, `timing_pairs.py` rc=0, `clk_cpu030` 16.014 MHz, `clk32_core` 32.124 MHz, `clk_sd80` 91.569 MHz, `clk_hdmi640_pix` 26.756 MHz). Live board verified: FalconLinux (Linux 6.12.123 LTS via EmuTOS), NetBSD 11.1/atari (X11 + GCC/g++ 12.5.0), persistent NVRAM across cold resets/power cycles, fixed F12 OSD Reset, and all new `falcon4+usbh7` helper commands. Ready-to-flash zip: `falcon_built/falconfpga_tang138k_2026-12-23.zip` (replaces 2026-12-21). New doc: `docs/HELPER_GUIDE.md`.

### Earlier (21 Dec 2026)
Main is at 5e0cc7c (docs) on top of 3e7faec (21 Dec 2026), plus the ROM/vector write BERR fix (falcon_bus.v: writes to ROM and to the $000000-$000007 vector mirror now give BERR instead of being dropped; grp_din/grp_eack placement groups regenerated): general 68030 MMU, exception and HDMI timing fixes found with NetBSD. On the board, a full DSP + FPU build passed timing (clk_cpu030 16.15 MHz); TOS 4.04 reached the GEM desktop; NetBSD 11.1/atari booted cleanly to login:, compiled and ran C programs with GCC 12.5.0, and ran the monochrome X11 desktop (twm, xterm, xeyes, oclock, xcalc), with TT-RAM off. NetBSD with the 16 MB TT-RAM on fails in NetBSD's own pmap_bootstrap (memory-map overlap at 14+16 MB); not a core bug. With the BERR fix, the full DSP+FPU release build passed all gates (0 unrouted, TNS 0.000, timing_pairs ok, clk_cpu030 16.205 MHz, falcon.bin 5,212,052 bytes) and was flashed; TOS 4.04 reached the GEM desktop, and the unpatched atari-bootstrap on /sd/linux_small.img (CRC fa6b7bdc) reported Model: Falcon and booted Linux to the BusyBox # prompt (19:55 GMT). The ready-to-flash zip is now falcon_built/falconfpga_tang138k_2026-12-21.zip (falcon.fs md5 587788b0df8f0f9ef1122a064352934e, helper falcon3+usbh7, falcon.ini, README); it replaced the LX1 zip of 18 Dec 2026.

## Earlier state (18 Dec 2026)
Main now builds **LX1** (commit bd574f2, 18 Dec 2026): **Linux/m68k now boots.** A small Linux/m68k system (Linux 6.18.60, BusyBox shell) starts from an IDE hard-disk image and reaches its `#` prompt, using the 68030 MMU, the 68882 FPU and the optional 16 MB TT-RAM. LX1 is the 16 Dec 2026 FPU2 build (below) plus four general 68030 corrections: TT9 `wf68k30L_bus_interface.vhd` (function code held on the pins for the whole of an instruction-cache burst, so a TT-RAM instruction burst after an FPU access is no longer decoded as CPU space); BF1 `wf68k30L_control.vhd` (bit-field instructions wait while a data register they read is still in use, and dynamic bit-field instructions with a register offset select the right offset register); F174 `wf68k30L_control.vhd` (no opword issued while a data write fault is pending); F175 `wf68k30L_control.vhd` (address-register and stack-pointer updates held off on a data write fault). Placement and timing: `hdl/dsp/dsp_region.cst` widens the DSP region to R[26:100]C[96:178] and regenerates the grp_din names; `hdl/top/falcon.sdc` adds a 17.0 ns setup clock uncertainty on clk_hdmi640_pix (timing only).
Build LX1 (bf2h): 0 unrouted nets, setup and hold TNS 0.000, timing_pairs passes; clk_cpu030 16.03 MHz, clk32_core 32.09 MHz, clk_sd80 83.15 MHz, HDMI pixel clock 44.13 MHz measured from the worst path (the reported figure includes the 17.0 ns uncertainty); flash end about 0x4F8800. Bitstream `falcon_LX1.fs` 41,769,045 bytes, md5 `3ea673e798f2406d1f75b06b3b80101f`. Board (18 Dec): the untouched stock Linux image (`/sd/linux_f030_debug.img`, CRC 0ca86623) reached `#` on 3 of 3 cold boots with TT-RAM 16 MB on; shell and fork tests passed; TOS 4.04 still boots to the GEM desktop. The ready-to-flash zip is `falcon_built/falconfpga_tang138k_LX1_2026-12-18.zip` (falcon_LX1.fs, helper falcon3+usbh7, falcon.ini, README); it replaced the FPU2 zip. Open: VDI Graphics (92%) in GEMBENCH, the rare Hmmm restart, FPU follow-ups, DSP bug-hunting (see the front README).
**Docs audit (18 Dec 2026, David asked for a docs audit and cleanup):** stale FPU2-era "current" references updated to LX1 in the DSP page, DESIGN note, helper README, lessons log header and USB host record; front README clk_cpu030 corrected to 16.03 MHz and a duplicate Linux line removed; HOWTO_BUILD flash end corrected to about 0x4F8800; USB_HOST place_option corrected (DSP builds use 1); SCSI guide's old-zip note updated; internal fix codes removed from the public Falcon core README status. Link check over all .md files: 0 broken relative links or anchors. README inside the LX1 zip rebuilt from falcon_built/README.md.

## Earlier state (15-16 Dec 2026)
Main then built **FPU1** (15 Dec 2026): P162 plus the built-in **MC68882 FPU** (`hdl/fpu/`, own design from the Motorola MC68881/MC68882 manual; 68030-side co-processor sequencer `hdl/cpu030/wf68k30L_cpseq.vhd`; `FALCON_FPU=0` leaves it out; TOS finds it by itself at boot and sets the `_FPU` cookie), the DSP host-port hand-over fix (a word could be lost or sent twice when the 68030 and the DSP touched the host port on the same tick; transfers now wait one tick), and the routing/timing fixes that made it fit: the bus pre-compute (`falcon_bus.v`, both `mem_ack` outcomes pre-computed, no added latency, lockstep-checked), placement group names regenerated from each build's own netlist after any change (the busfix renamed `state_*_s1` to `state_*_s0`, which had silently emptied `grp_eack`), the core audit (AUD1-5: bitfield unit, An± shared adder, ALU operand mux, shared fast shifter, stack-pointer adders; about 6,000 LUT freed, no instruction slower, lockstep-checked), and `grp_cpseq` widened to R[40:100]C[40:99] in `hdl/dsp/dsp_region.cst`. The device is nearly full and routing is chaotic near the limit: small changes can fail to route (investigate before altering). Every build must pass four gates before flashing: fully routed, TNS 0, timing_pairs pass, bin below 0x600000.
falcon_FPU1.fs 41,514,069 bytes, md5 `e9c1aae69e41ea6a1c4b477b13eb14d0` (build c2b4), .bin ends 0x4F0B94, programmer end about 0x4F0C00; clk_cpu030 16.52 MHz, clk32_core 32.03 MHz, clk_sd80 90.36 MHz; 84,345 LUT, 8,524 ALU; worst setup slack +0.031 ns (clk32_core). Board (15 Dec): GEMBENCH 6.31 Display 102%, CPU 107%, average 104% (Float Math now runs on the FPU, 96%, and is included in CPU; earlier builds had no FPU and skipped it), blitting 2.070 s / 104%, VDI Scroll 5.995 s / 103%, RAM Access 16.910 s / 111%; FrontBench 2165 lastcount (P162 2166); Sonolumineszenz clean start to finish; our FPU test programs pass (FLINETST, FPUTEST); transcendentals within 1 ulp. **Hmmm now runs through** (5 test runs of about 10 minutes: 4 clean, 1 with a late hang: music stopped ~8 min, hang ~1 min later; still being watched). The ready-to-flash zip is `falcon_built/falconfpga_tang138k_FPU1_2026-12-15.zip` (falcon_FPU1.fs, helper falcon3+usbh7, falcon.ini, README); it replaced the P162 zip.
**Update (15 Dec 2026, later): main now builds FPU2.** FPU1 plus two general timing fixes: (1) BUS-A: `fpu68882_top.v` has a new output `fpu_ack` (= the cycle where `fpu_dsack_n` goes 00) and `falcon_bus.v` registers `cpu_dsack_n` on that same edge (S_IDLE and the late-DS write path), instead of seeing the registered `fpu_dsack_n` a clock later and registering it again; `din_r` still loads one clock later, negation unchanged; `falcon_core.v` wires it (0 when no FPU). Each CPU-to-FPU CIR cycle was one clock too long; every FPU instruction is about 2 clocks quicker (board LOWBENCH3 matches the glue simulation). (2) DIV: PAD_TABLE in `wf68k30L_alu.vhd` for .W DIVU/DIVS now K=5 (register) / 4 (memory) instead of 3 (the .L forms stay at 3); DIVU.W Dn 46 to 44, DIVS.W Dn 58 to 56, memory forms one less; 104 bit-exact regression cases old vs new. `hdl/dsp/dsp_region.cst` matches the flashed bitstream: group names regenerated for the new bus nets (din 112 names, eack 25) and `grp_cpseq` R[40:100]C[36:99]. Bitstream `falcon_FPU2.fs` 41,456,468 bytes, md5 `49942b8bd006ff69dc6c7a1c33c44f96`, .bin ends 0x4F00CA, programmer end about 0x4F0100; clk_cpu030 16.57 MHz, clk32_core 32.42 MHz, clk_sd80 91.21 MHz; worst setup slack +0.401 ns (clk32_core), against FPU1's +0.031; all four gates pass. Board (15 Dec, GEMBENCH 6.31, ST medium, caches on): Float Math 7.075 s / 103% (FPU1 7.605 s / 96%), Integer Division 5.715 s / 99% (5.970 s / 95%), Display 102%, CPU 110%, average 106% (104%); VDI Graphics 11.625 s / 92% unchanged; all other tests unchanged. FrontBench not re-run on FPU2. The ready-to-flash zip is `falcon_built/falconfpga_tang138k_FPU2_2026-12-15.zip` (falcon_FPU2.fs, helper falcon3+usbh7, falcon.ini, README); it replaced the FPU1 zip. The FPU1 paragraph above and its 48-clock hand-over note are the earlier state. **Open after FPU2:** VDI Graphics (92%: JMP (An), rotates, MOVEA, read-modify-write are a clock or more slower than a real 030), and three older divide-correctness differences (divide by zero, DIVS equal-magnitude opposite-sign, signed overflow at exactly 2^15 / 2^31).
**Update (16 Dec 2026): DSP DO-loop fix for Electric Night, in main.** `hdl/dsp/dsp56_core.v` (md5 `7a067c92882cfa335cc95ae9ef206961`): a one-word JSR at LA stacked LA+1 (loop ran one pass and fell out); a not-taken one-word Jcc/JScc at LA exited the loop. Both now use the loop start (SSH), as the existing 2-word cases do, except on the final pass. The LA compare is registered at icyc_pre (lsn1_r). BLI-67 3 us host wait unchanged. Bitstream build eln2r: `falcon_FPU2.fs` 41,364,479 bytes, md5 `c434daff047cecf55b92af7353190f74`, programmer end about 0x4EC300; clk_cpu030 16.201 MHz, clk32_core 32.005 MHz, clk_sd80 85.643 MHz, HDMI pix 46.330 MHz; worst setup +0.006 ns; all four gates pass. Board (16 Dec): Electric Night runs through to the credits; Sonolumineszenz passes (Avena logo fades in and out, diver end picture); FLINETST and FPUTEST 0 failures. Hmmm restarted once in 2 runs (also seen on c2b4 before this fix; separate older intermittent bug, under investigation). The ready-to-flash zip keeps the name `falcon_built/falconfpga_tang138k_FPU2_2026-12-16.zip` with the new bitstream.
**Docs cleanup (16 Dec 2026, approved by David 17:20 UK):** status tops of README.md, falcon_built/README.md and Falcon030_rtl/README.md rewritten into one current-status section each; repeated FPU/Hmmm passages merged; one Hmmm status (runs; one rare restart, an older issue, under investigation). Flash end 0x4EC300 and clk_cpu030 16.20 MHz made consistent across public docs; stale 0.4 ns margin claims replaced with plain wording (margin very small); Avena logo now described as fading in and out; stale Hmmm 'being worked on' line removed; FPU2 board results in Falcon030_rtl/README.md; dates updated to 16 Dec; passing branch mentions removed from BUILD.md, USB_HOST.md and the ST archive page (marked historical); MC68881/68882 manual credit added to falcon_built credits. README inside the ready-to-flash zip rebuilt; falcon_FPU2.fs unchanged (md5 c434daff047cecf55b92af7353190f74). No source changes.
**Open on the FPU:** the fixed co-processor hand-over cost (about 48 CPU clocks per FPU instruction, so short instructions such as FMOVE reg-reg are slower than a real 68882's table), a faster FTAN (not bit-exact, needs a decision), and a bit-for-bit comparison with a real 68882 (none available).

## Previous state (12 Dec 2026)
Main now builds **P162** (merged 12 Dec 2026): PR29 (below) plus the combined 68030 speed/timing work (write posting + 2-clock ADDX/SUBX), the faster blitter port (`falcon_blt_port.v`), the P162 fix for ADDA/CMPA/SUBA (An)+ post-incrementing on the previous instruction's overlapped-write acknowledge, and the SDRAM `rst_p` syn_preserve reset timing clean-up; `GROUP grp_din` refreshed (119 cells). falcon_P162.fs 40,345,269 bytes, md5 `254b19b4c2f04cd114666fa0affd41d6`, .bin ends 0x4CD320, programmer end 0x4CD400; TNS 0.000 setup/hold on all 56 clock rows, timing_pairs passes every pair, clk_cpu030 17.189 MHz, clk32_core 35.593 MHz, clk_sd80 102.492 MHz; 77,578 LUT, 7,409 ALU. Board (11 Dec): GEMBENCH 6.31 vs stock Falcon030 Display 102%, CPU 111%, average 106%, blitting 2.070 s / 104% (PR29 2.520 s / 85%), VDI Scroll 6.000 s / 103%, RAM Access 16.910 s / 111%; FrontBench 2166 lastcount; Sonolumineszenz clean start to finish (~6.7 min, to the diver picture); P162 flashed 11 Dec 23:21 UK, Hmmm unpacks with no bombs after the CPU fix. A second Hmmm bug, a silent hang at the start of the demo around the DSP upload / VBL handover, is under investigation (12 Dec). The ready-to-flash zip is `falcon_built/falconfpga_tang138k_P162_2026-12-12.zip` (falcon_P162.fs, helper falcon3+usbh7, falcon.ini, README); it replaced the PR29 zip.

## Earlier state (11 Dec 2026)
**main = be6d50049 (PR #29 merged, laoo's credits line)** before this docs update. It builds
**PR29**: laoo's PR #29 (merged as 7b5e11f on top of 092ac3d5a) plus the refreshed `GROUP grp_din` in `hdl/dsp/dsp_region.cst`
(117 cells, was 112; the PR renumbered post-synthesis falcon_bus LUT names, old list failed PnR with CT1135). PR #29: DR_DNZ / DR_DEC
select the register with DR_SEL_ADH_2 instead of DR_SEL_RD_2; STORE_DISPL for MOVEP memory to register comes from MOVEP_M2R_GO instead of
NEXT_FETCH_STATE; adds sim/romtest/dbcc_bfins.S and movep_bcc.S. Gowin V1.9.12.03 on Gaming-Laptop: timing gate passed, clk_cpu030 **16.891 MHz**,
clk32_core **35.795 MHz**, clk_sd80 **108.9 MHz**, levels 25, sdram/cpu_q -> din_r +5.543 ns; only negative row is the accepted report-only
u_tos_mnt/hold_s -> sdram/rst_s (-0.343 ns). 77,872 LUT, 7,394 ALU. Bitstream `falcon.fs` (40,705,631 bytes) md5 `5b88c57e21a41d89b7beb1800ef5918c`,
.bin ends at 0x4D8256, programmer reported end 0x4D8300. Flashed and verified on the board (11 Dec, 12:47-12:50 UK).
Board suite on PR29 (11 Dec): GEMBENCH 6.31 (TOS 4.04, ST medium 640x200x4, blitter on, D+I cache on, ST-RAM) Display 156%, CPU 283%, average 210%;
FrontBench 2155 lastcount; Sonolumineszenz start to finish with clean stereo audio; no freezes or glitches.
The ready-to-flash zip is `falcon_built/falconfpga_tang138k_PR29_2026-12-11.zip` (falcon_PR29.fs, helper falcon3+usbh7, falcon.ini, README); it replaced the VBLFIX zip.

Previous build, **VBLFIX** (build run name t150, source commit 2c31751b6): SONO (9 Dec: FDSND = DSP46 + floppy drive sound, plus the
Sonolumineszenz and hard-disk fixes) plus
- **P147:** the VBL interrupt request is latched until the level-4 IACK (the Falcon's COMBEL / ST GLUE behaviour). The core used to lose it when
  the CPU answered late, and Sonolumineszenz held striped frames for 0.3 to 1.4 s (t145). `hdl/top/falcon_irq_latch.v`.
- **P142-P145 memory speed-ups:** early post of aligned long ST-RAM writes, MOVE <mem>,(An) fast path, a speculative SDRAM read for byte/word reads
  with a word buffer to check (ST-RAM word read 5 -> 4 clocks).
- **Pass 150:** a small placement group (`grp_din` in `hdl/dsp/dsp_region.cst`) for falcon_bus `din_r` and its last two mux levels next to the SDRAM
  controller's `cpu_q` registers, which fixed the one failing path of t147 (-0.122 ns).
Gowin V1.9.12.03, timing met on every clock in Gowin's report; clk_cpu030 **16.012 MHz**, clk32_core **32.015 MHz**; 76,712 LUT, 7,391 ALU. Margins are tiny
(worst setup slack 0.015 ns on clk32_core, 0.025 ns on clk_cpu030). The explicit clock-pair checker `tools/timing/timing_pairs.py` lists one
quasi-static path with negative slack, clk32_core -> clk_sd80 `u_tos_mnt/hold_s -> sdram/rst_s` (-0.530 ns; Gowin's own TNS shows 0 for it); the board
boots and runs fine with it. Bitstream `falcon_VBLFIX.fs` (40,450,655 bytes) md5 `59317e0f0277b117d6cec8e2a0d56347`, ends at about `0x4D0650`
(0x4D0656 from the .bin size). Helper **falcon3+usbh7** (md5 `a9c7d17d5a9b4bf1c21a19964c1cbb09`) at 0x600000, unchanged. The only prebuilt download in the repo is
`falcon_built/falconfpga_tang138k_VBLFIX_2026-12-11.zip`, since replaced by the PR29 zip (the SONO zip of 9 Dec was removed; older zips are in git history and in
`~/repo_backups/falconfpga_backup_2026-12-08.zip` on linserver). TT-RAM is optional and off by default.

**Works (checked on the board):** TOS 4.04 to the GEM desktop; all standard screen modes; SD read/write; USB keyboard, mouse, hubs, gamepads (USB host by laoo);
IDE and SCSI-2 with EmuTOS (TOS 4.04 + HDX not tried); FreeMiNT + XaAES + TeraDesk; optional 16 MB TT-RAM; YM2149 and DMA sound over HDMI; floppy drive
click sound (F12 > Settings > Floppy sound); the DSP56001 (own design): DSPT1, DMA2DSP, 3K Fish, Maggie 26's 3D intro, DSP MOD player, Binliner plasma, ACE Tracker 2;
**Sonolumineszenz (Avena) runs start to END picture with audio.** Side-by-side with Hatari 2.5.0 (11 Dec): audio correlation 0.965, level within 0.2 dB, pictures match,
no multi-frame striped holds (4 single striped frames in the run). Open from that profile: the 3D intro scenes (landscape, dolphins, particles, head) last ~2x
longer than in Hatari (board ~38 s behind by the end of the intro). Found 11 Dec afternoon: the intro renders a fixed ~1,063 frames (190/238/288 per scene, triple-buffered flip at $740FA, no VBL wait), so duration follows frame rate; Hatari ~31 fps (the earlier "~8 updates/s" was its AVI saving every 6th VBL), board ~15 fps. ~50% of frame time in the ST-RAM loop at $1757FA (move.l/addx.l/adda.l/dbf), ~16-20% polling DSP $FFFFA202; that loop is 16 clocks in Hatari, ~22-26 on a real Falcon, 27-28 on the board, so the board is ~10-25% behind a real Falcon. Being investigated: addx/adda.l 4 -> 2 clocks, overlapped/posted long writes, DSP host-port wait share. Still open: the Avena logo
shows only the fade-out, 8 white-border frames (general 100 Hz VGA over HDMI fixed 30 Dec 2026), beetle flicker and magenta line not re-checked.

**68030 cycle profile:** `MC68030_CYCLE_PROFILE.md` and `mc68030_profile.csv`: 616 variants of 106 mnemonics timed in simulation against the MC68030 manual; 52% match or beat it.
The slower rest (traps and exceptions worst) and odd-word STERM corner cases are the to-do list for making the core as fast as a real 68030.

**In flight:** demo pacing and DSP bug-hunting against Hatari; 800x600 screen modes; Jaguar joypad ports from a USB gamepad (simulation only); more timing margin.
**Done on main (30 Dec 2026):** 100 Hz VGA modes over HDMI (BLI-66, merge `65474a7`, verified on board with Binliner VGA FREAKY/LANDSCAPE and VGA100T). (The 68882 FPU, BLI-60, is done and on main as of 15 Dec 2026.)
- A normal build takes 15 to 80 minutes; the same source can pass or fail timing depending on placement (front page says so). A build that fails its timing check is not flashed.

**Queue.** **hmmm** (Avena) now runs through (both bugs fixed; one late hang in five test runs is still being watched); then Electric Night, Beams, Lost Blubb, BadMooD. Other open items: BLI-42 test tone, BLI-59 joypad (local branch `joypad`), HDX/HDDRIVER test.
8 MB flash on David's board is a hardware fact (see Machines and access); the docs describe the layout (core at 0, helper at 0x600000).

## History (short)
- **3 Dec 2026:** flash 0 held **IDE1** (md5 `fd5bf70dc94ec76ca021549bd7b9d0f9`): DMA1b plus the Falcon IDE at `$F00000`; helper falcon2.
  YM2149 and DMA sound over HDMI, EmuTOS 1.4 with a FAT16 image on the SD card, all standard screen modes, FreeMiNT 1.19 boots. Earlier
  builds: **DMA1b** (2 Dec, md5 `b5dec0914827cabbc52c3103f3b66763`), **YM1**, **SD1**, **M1f**, **F1b** (the HDMI frame buffer moved to DDR3; clk_cpu030 17.35 MHz).
- **6-8 Dec 2026:** USB full-speed host with hubs (PR 28, laoo); DSP56001 in main as DSP39 then DSP46 (7 Dec; Maggie 26's 3D fix: a long
  subroutine call one instruction before the end of a DSP hardware loop must return to the loop start); floppy drive sound; FDSND (8 Dec).
- **9-11 Dec 2026:** SONO (9 Dec: Sonolumineszenz crash, scrolling-word and letterbox fixes, IDE-to-SCSI copy fix); VBL interrupt latch and memory speed-ups; VBLFIX (11 Dec),
  the 68030 cycle profile, and the first full Sonolumineszenz-versus-Hatari comparison.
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
