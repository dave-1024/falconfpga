# Notices

This repository is a collection. It does **not** have one license that covers every file. Headers inside each file win. This page is a map.

**Retired material.** `reference/`, `Atarist_030_wip/` and `docs/history/` are no longer unpacked in the tree. They are kept unchanged inside one zip, `Historic_retired_workbench/falconfpga_retired_workbench_2026-12-08.zip` (see its [README](Historic_retired_workbench/README.md)), and the rows below that name those paths describe the files in that zip. The licences and headers travel with the files.

David’s original files are **GPL-3.0-or-later**. See `LICENSE-ORIGINAL.md`.

| Path | Upstream | License (as shipped) |
|---|---|---|
| Original fabric, docs, own patches | David Dunne | **GPL-3.0-or-later** — `LICENSE-ORIGINAL.md` |
| `reference/misterynano_tc138k/` | [MiSTeryNano](https://github.com/MiSTle-Dev/MiSTeryNano) / MiSTery | Keep each component’s file. **fx68k** is GPL-3 — text is in `reference/misterynano_tc138k/fx68k/LICENSE` |
| `reference/rigsdram/` wf68k30L `*.vhd` | Wolfgang Foerster, Inventronik GmbH | **CERN OHL v1.2** (stated in the VHDL headers). This tree is a **modified** core; the header stays |
| `reference/Hybrid030/hybrid_musashi/` Musashi | Karl Stenerud | MIT-style — keep the block in `m68k.h` |
| `reference/Hybrid030/hybrid_musashi/emutos_rom.c` | [EmuTOS](https://github.com/emutos/emutos) `VERSION_1_4` | **GPL-2** — `reference/Hybrid030/hybrid_musashi/LICENSE.TXT` |
| `reference/Hybrid030/` original glue | David Dunne | **GPL-3.0-or-later** |
| `docs/history/patches/` that only edit upstream | this project | same as the file they patch |
| `Atarist_030_wip/` | MiSTeryNano + wf68k30L + TF534-style bridge | Mixed; see `Atarist_030_wip/LICENSE-NOTES.md` |
| `Falcon030_rtl/` | MiSTeryNano-derived peripherals, wf68k30L, FPGA-Companion helper, Falcon-native RTL | Mixed; the CPU is CERN OHL v1.2 (VHDL headers). Helper and many peripherals follow the same map as `Atarist_030_wip/LICENSE-NOTES.md` (in the archive). Falcon-native RTL is GPL-3.0-or-later unless a file header says otherwise |
| `Falcon030_rtl/hdl/dsp/` (the DSP56001) | Written for this project from the Motorola DSP56000 / DSP56001 manuals; no third-party code. `dsp56_u44.v` follows the Falcon's U44 gate-chip equations as read out by Lyndon Amsdon. The Motorola manuals are not in this repository | **GPL-3.0-or-later** unless a file header says otherwise |
| `Falcon030_rtl/helper/tinyusb/` | [TinyUSB](https://github.com/hathach/tinyusb) 0.21.0, Ha Thach and contributors (USB host stack of the helper, unchanged) | **MIT** — `Falcon030_rtl/helper/tinyusb/LICENSE` |
| `Falcon030_rtl/hdl/tang/console138k/usb_hid_host.v` | [nand2mario/usb_hid_host](https://github.com/nand2mario/usb_hid_host) (nand2mario, based on work by hi631); the low-speed host on the right USB socket | **Apache-2.0** (upstream `LICENSE`). The copy in this tree carries the upstream author header |
| `Atarist_030_wip/hdl/cpu030/cpu030_st_bridge.v` (ST test bench only) | Modelled on TF534 by Stephen J. Leary | **GPL-2.0-only** — the licence text is kept as `LICENSE-GPL2-TF534` next to it (and a copy in `Falcon030_rtl/hdl/cpu030/`). The Falcon build does not use the bridge |

## Not in this repository

- Atari TOS (any version). User supplies it on SD.
- Andes gcc, Cygwin DLLs, Gowin AE350 SDK.
- Game disks or IDE images (the only disk images here are the small `.st` test floppies the tools use, and the Linux floppy image `tools/linux/linux68k30.zip`, a historical ST-core test).
- Bitstreams, with one exception: `falcon_built/` holds a single ready-to-flash build of main (core bitstream, helper firmware and `falcon.ini`). It is built from the sources in this repository, with the licences above, and contains no Atari software.

## What we do not do

- Do not replace upstream headers with a single root `LICENSE` that claims the cores are ours. (The root `LICENSE`, added 23 Oct 2026, covers David's original work only and points here.)
- Do not drop `fx68k/LICENSE` or the CERN OHL comment in wf68k30L.
