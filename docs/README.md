# Documentation index

**New here?** Start with the top [README](../README.md), then the Falcon core's
[README](../Falcon030_rtl/README.md) and the step-by-step
[BUILD.md](../Falcon030_rtl/BUILD.md). Build and flash from **main** only. Other branches are
in-flight development and are not for building. A ready-to-flash build of **23 December 2026** (FalconLinux 6.12 LTS & VIDEL `HDE=$008D` fix, persistent NVRAM, fixed F12 Reset, NetBSD 11.1/atari + X11 + GCC/g++, built-in MC68882 FPU, DSP56001, IDE, SCSI-2 and USB host, with the new **falcon4+usbh7** helper) is in [`falcon_built/`](../falcon_built/). The previous ST-era front page,
including its screenshots, is kept as [README_ST_core_archive.md](README_ST_core_archive.md). How
the Falcon core got here: [FALCON_HISTORY.md](FALCON_HISTORY.md). Release notes, recent fixes and speed work:
[CHANGELOG.md](CHANGELOG.md).

**Retired material is in one zip.** The old ST core (`Atarist_030_wip/`), the reference trees
(`reference/`) and the older history notes (`docs/history/`) were archived on 8 Dec 2026 in
[`Historic_retired_workbench/`](../Historic_retired_workbench/README.md) (a zip, with a short README). Where this index names
one of those paths without a link, it means the same path inside that zip.

## Using and building
- [HOWTO_BUILD.md](HOWTO_BUILD.md): short pointer to the Falcon build guide on `main`. The retired
  ST step-by-step guide is `docs/history/HOWTO_BUILD_ST_retired.md` (in the archive).
- `Atarist_030_wip/docs/BUILD.md` (in the archive): engineer's ST-era
  build guide (switches, defaults, flash map).
- [TOS_COMPAT.md](TOS_COMPAT.md): which TOS versions work on the retired ST core. The Falcon
  loads TOS 4.04 from the SD card.
- [TT-RAM.md](TT-RAM.md): the optional, experimental 16 MB of TT-RAM: how to switch it on, what
  works, and the compatibility note.
- Current on main (23 Dec 2026): adds the VIDEL `HDE=$008D` fix (**FalconLinux 6.12 LTS** boots cleanly via EmuTOS), **persistent Falcon NVRAM** (`/sd/nvram.bin`), **fixed F12 OSD System Reset**, and the new **falcon4+usbh7** helper (`rm`/`del`, `mv`, `df`, safe `bput`, `nvram load|save|dump`; see [HELPER_GUIDE.md](HELPER_GUIDE.md)). Earlier (21 Dec 2026): the **main** sources have the 21 December 68030 memory-manager (MMU), exception and timing fixes that let **NetBSD 11.1/atari** boot cleanly, with the DSP and the FPU built in. On the board, NetBSD reaches its login prompt, compiles and runs C programs with GCC 12.5.0, and runs the X11 desktop (with TT-RAM switched off; see [TT-RAM.md](TT-RAM.md)). The ready-to-flash download is now the 21 December 2026 build of main, with the NetBSD fixes and the ROM and vector-table write bus-error fix. LX1, the previous download (18 December 2026): **Linux/m68k now boots** to a BusyBox shell prompt, using the 68030 MMU, the 68882 FPU and the optional 16 MB TT-RAM (reached `#` on 3 of 3 cold boots of the untouched image; clk_cpu030 16.03 MHz). LX1 is the 16 Dec 2026 build **FPU2** plus four general 68030 corrections, with a built-in **MC68882 FPU** (TOS finds it
  by itself at boot, so software that checks for an FPU finds it), the fixes that let the Hmmm demo
  run through, a DSP loop fix that lets the Electric Night demo run through to its credits (16 Dec 2026), and the routing and timing fixes that made it fit, plus a faster CPU-to-FPU hand-over and 2-clock-faster word divides (GEMBENCH Float Math 96% to 103%, Integer Division 95% to 99%). It builds on
  P162 (12 Dec 2026: the 68030 and blitter speed-ups and the 68030 `(An)+` fix found with the Hmmm
  demo) and on the 11 December build, which added laoo's timing fix (pull request #29)
  and the fix that keeps the video interrupt raised until the processor answers it (this removed
  the long striped frames in demos). The helper is **falcon4+usbh7**.
  - The **DSP56001** is in this build: [the DSP page](../Falcon030_rtl/docs/DSP.md) says what has
    been checked and what is still being tested.
  - The left USB socket is the full-speed host with hub support; the right socket keeps the
    original low-speed host. The core and the helper must be updated together.
  - Also in this build: optional experimental 16 MB TT-RAM (off by default), YM2149 and DMA sound
    over HDMI (without the old crackle), the sound crossbar, IDE and SCSI-2 (EmuTOS + FAT image
    checked), FreeMiNT with XaAES and TeraDesk (also with TT-RAM on), the HDMI picture buffer in
    DDR3, all standard screen modes and the SD write fix.
  - The ready-to-flash zip in [`falcon_built/`](../falcon_built/) is the 23 December 2026 pair (with the new `falcon4+usbh7` helper), and
    the only prebuilt download kept (it replaced the LX1 zip of 18 Dec 2026, and the
    helper is unchanged).
  - See the top [README](../README.md), the [USB](../Falcon030_rtl/docs/USB.md),
    [IDE](../Falcon030_rtl/docs/IDE.md) and [SCSI](../Falcon030_rtl/docs/SCSI.md) user guides.
- [BUGS.md](BUGS.md): fixed and open bugs on the ST-era 68030 core, in plain English. Open
  items that still apply to the Falcon are also listed on the root README.
- [../Falcon030_rtl/README.md](../Falcon030_rtl/README.md):
  technical status of the Falcon core (build from `main`).
- `Atarist_030_wip/README.md` (in the archive): status of the retired ST core.

## Work in progress
- Current Falcon work and what's next (testing demanding DSP demos, a real 800×600 HDMI output,
  the Falcon's Jaguar-style joypad ports, HDX test): top [README](../README.md). Right now:
  **Sonolumineszenz** (Avena) now runs cleanly from start to END picture on the board, and a side-by-side
  check against Hatari on 11 December 2026 shows very close music and pictures, with the striped-frame
  freezes fixed (in main and in the ready-to-flash zip). Still being worked on: the 3D intro scenes last about
  twice as long as in Hatari, because the board draws their frames at about half Hatari's rate (most of that gap is Hatari being faster than a real Falcon; the board looks to be about 10 to 25 percent behind a real Falcon), and the Avena logo fades in and out (see [the DSP page](../Falcon030_rtl/docs/DSP.md));
  also done: the 68030 was profiled against Motorola's manual ([MC68030_CYCLE_PROFILE.md](../MC68030_CYCLE_PROFILE.md), [mc68030_profile.csv](../mc68030_profile.csv): 616 variants, 52% match or beat it), and the ST-RAM and TT-RAM bus cycles were sped up (see the [changelog](CHANGELOG.md#speed-work-done-on-the-processor-and-the-memory-bus));
  **hmmm** now works: a 68030 bug that crashed it while unpacking and a hand-over problem between the processor and the DSP are both fixed, and it runs through with its music (one rare restart back to the desktop is an older issue and is being investigated); **Electric Night** (Dune) now runs through to its credits. The 68030 and blitter speed-up scores FrontBench 2166 lastcount (2165 with the FPU) and GEMBENCH 6.31 blitting 104% against a stock Falcon030 (see the top README).
- `Atarist_030_wip/docs/TODO.md` (in the archive): ST-era open work, in order
  (historical; the ST core is retired for now).
- Engineering notes for this bench live in [`../CONTEXT.md`](../CONTEXT.md) and
  the archived ST-era notes (historic). They are not a user guide.
- PMMU (done 31 Oct 2026, on the ST test bed): [PMMU_DESIGN.md](PMMU_DESIGN.md), [PMMU_TESTING.md](PMMU_TESTING.md), [PMMU_PROGRESS.md](PMMU_PROGRESS.md).
- [../Falcon030_rtl/docs/FALCON_LESSONS.md](../Falcon030_rtl/docs/FALCON_LESSONS.md): living Falcon lessons and bugs found.
- [FALCON_LESSONS.md](FALCON_LESSONS.md): short historical file of pad-timing lessons from the PMMU/FreeMiNT work (F70, F102-F104, F112, F116, F121).
- `Atarist_030_wip/docs/HISTORY.md` (in the archive): change-by-change history of the 030 core.
- `Atarist_030_wip/docs/FALCON_LESSONS.md` (in the archive): ST-era lessons and bugs found (historical record).

## Design notes (68030 core)
The plain names below are in `Atarist_030_wip/docs/` inside the archive.
- Bus and bridge: PHASE2_DESIGN.md, EXACT_HANDOFF.md,
  BRIDGE_REVIEW.md, OPTION_A_DESIGN.md,
  PREFETCH_COF.md, MOVEM_TIMING_F1_F2.md,
  FAULT_FIXES.md, notes/TF536_NOTES.md, notes/RAM_PATH.md.
- Caches: CACHE_PLAN.md, ICACHE_DESIGN.md, DCACHE_DESIGN.md,
  [ttram/CACHE_AUDIT.md](ttram/CACHE_AUDIT.md).
- TT-RAM: TTRAM_DESIGN.md, [ttram/](ttram/README.md) (SDRAM headroom, timing map).
- Blitter: [BLITTER_SHARED_DIAG.md](BLITTER_SHARED_DIAG.md).
- Falcon v1 design note: [Falcon030_rtl/docs/DESIGN.md](../Falcon030_rtl/docs/DESIGN.md).
  DMA sound: [Falcon030_rtl/docs/DMA_SOUND_PLAN.md](../Falcon030_rtl/docs/DMA_SOUND_PLAN.md).
  IDE user guide: [Falcon030_rtl/docs/IDE.md](../Falcon030_rtl/docs/IDE.md); design notes:
  [Falcon030_rtl/docs/IDE_PLAN.md](../Falcon030_rtl/docs/IDE_PLAN.md).
  SCSI user guide: [Falcon030_rtl/docs/SCSI.md](../Falcon030_rtl/docs/SCSI.md); design notes:
  [Falcon030_rtl/docs/SCSI_PLAN.md](../Falcon030_rtl/docs/SCSI_PLAN.md).

## Helper (AE350) and debugging
- **[HELPER_GUIDE.md](HELPER_GUIDE.md)**: in-depth Helper (`falcon4+usbh7`) & USB-serial console guide (flashing, all commands, high-speed `bput`, persistent NVRAM, and F12 OSD menu).
- [../Falcon030_rtl/helper/README.md](../Falcon030_rtl/helper/README.md); older ST-era `ST_HELPER.md` and
  `notes/SPI_SDC.md` (in the archive).
- The helper source is `Falcon030_rtl/helper/` (helper **falcon4+usbh7**, 23 Dec 2026). The old ST
  helper copy in `Atarist_030_wip/helper_fw/` was removed; it is still in the git history (before
  merge 99d292b).
- ST-era (in the archive): `SD_WRITE_DEBUG.md`, `DIAG_OVERLAY.md`, `notes/DEBUG2.md`.

## History and reference
- [FALCON_HISTORY.md](FALCON_HISTORY.md): how the Falcon core got here (older screenshots, DDR3 notes, the STE test bed).
- [README_ST_core_archive.md](README_ST_core_archive.md): archived ST-era front page (25 Nov 2026).
- [`Historic_retired_workbench/`](../Historic_retired_workbench/README.md): the archive zip (and its README) holding `docs/history/` (dated handovers, old patches, investigations), `reference/` (rigsdram, misterynano_tc138k, Hybrid030) and `Atarist_030_wip/` (the retired ST core).
