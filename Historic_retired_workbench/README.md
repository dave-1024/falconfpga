# Historic_retired_workbench: retired, kept for the record

Nothing here is live and nothing here is needed to build the Falcon core. The Falcon core is in
[`Falcon030_rtl/`](../Falcon030_rtl/). Build and flash from **main** only; see the front
[README](../README.md) and [`Falcon030_rtl/BUILD.md`](../Falcon030_rtl/BUILD.md).

Archived on 8 December 2026 as one zip, with every file unchanged:

**`falconfpga_retired_workbench_2026-12-08.zip`** (733 files, 18,633,210 bytes unpacked; zip 8,262,495 bytes, md5 `449bdb124382a2d49b2f986bb7027023`)

| Folder in the zip | What it is |
|---|---|
| `reference/` | The three older trees: `Hybrid030/`, `rigsdram/`, `misterynano_tc138k/`. |
| `Atarist_030_wip/` | The retired ST/STE 68030 core, the test bed that came before the Falcon core. |
| `docs/history/` | Dated handovers, September 2026 patches, debugging write-ups, the old ST build guide. |

Paths in the live docs such as `reference/Hybrid030/...` or `Atarist_030_wip/docs/HISTORY.md` mean
the same path inside the zip. To read them, unzip it anywhere. The files in the zip refer to each
other with their original relative links, so they work once unzipped.

## Stages, from start to retirement

1. **Hybrid scaffold (`Hybrid030/`, from July 2026; added to the repo 25 Sep).** Fabric on the FPGA plus C modules on the board's
   AE350 RISC-V, with Musashi as the guest 68030. It booted TOS 4.04, ran ST games and survived a 36-hour
   POV-Ray soak. The DDR3 faults on this board were measured here (`AE350_ERRATA.md`). Frozen after this.
2. **Re-engineered 030 on SDRAM (`rigsdram/`, from 24 Sep 2026).** The wf68k30L core, heavily fixed and
   audited opcode by opcode against a real 68030 (Amiga A1200 with ACA1230-55N), running with the
   external SDRAM module. Kept as the known-good oracle for 030 + SDRAM behaviour.
3. **Stock ST on this board (`misterynano_tc138k/`, from 25 Sep 2026).** The unmodified MiSTeryNano ST core
   (fx68k 68000) for the Tang Console 138K, kept for comparison. The H48 and MN patches (24-25 Sep) belong
   to the rigsdram and MiSTeryNano bring-up.
4. **ST/STE 68030 test bed (`Atarist_030_wip/`, from 30 Sep 2026).** A copy of MiSTeryNano with the
   68000 replaced by the 030 behind a TerribleFire-style bus bridge. TOS 2.06 booted and GEMBench was
   used to tune speed. Along the way: the float-panic investigation (a corrupt test image, not the CPU),
   prefetch and MOVEM work, TT-RAM (21-22 Oct), the PMMU (done 31 Oct) and the lessons written for a
   Falcon core (14 Oct). The last ST status is 24 Nov 2026 (F172).
5. **Falcon core takes over (from 24 Nov 2026).** `Falcon030_rtl/` started on 24 Nov. The ST core was
   marked retired on 25 Nov and left untouched; whatever the Falcon needed from it was copied into
   `Falcon030_rtl/`.
6. **Archived (8 Dec 2026).** The reference trees, the ST core and the history notes moved into this zip.

## Left out on purpose

The Grok chat / watcher workflow files (`docs/history/agent/` and the old patch-handoff folder
`docs/history/handoff/`) are not in the zip. They were the build request and report handshake used
from 24 Sep 2026 to bring up the early builds, and have not been used for a long time.
They remain in git history.
The notes inside the zip may still mention them.

Related: [`docs/FALCON_HISTORY.md`](../docs/FALCON_HISTORY.md) (how the project got here),
[`Falcon030_rtl/docs/FALCON_LESSONS.md`](../Falcon030_rtl/docs/FALCON_LESSONS.md) (lessons, kept live).
