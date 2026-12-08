# reference/: older trees kept for comparison

None of these is the live core. The verified, semi-stable Falcon core is on
[`main`](https://github.com/dave-1024/falconfpga), in [`Falcon030_rtl/`](../Falcon030_rtl/).
Build and flash from `main` only. Other branches are in-flight development and are not for
building. The ST/STE 68030 core in [`Atarist_030_wip/`](../Atarist_030_wip/) is retired for now.
Each tree below builds on its own and uses only paths inside its own folder.

How the project got here, including the hybrid and the DDR3 notes, is also summarised in
[`docs/FALCON_HISTORY.md`](../docs/FALCON_HISTORY.md).

| Folder | What it is | Why it is kept |
|---|---|---|
| [`rigsdram/`](rigsdram/) | The 68030 (wf68k30L) on an ST bus with the external SDRAM module in J9 (Sept 2026). | Known-good "oracle" for 030 + SDRAM behaviour. Do not rebuild without a reason. |
| [`misterynano_tc138k/`](misterynano_tc138k/) | Stock [MiSTeryNano](https://github.com/MiSTle-Dev/MiSTeryNano) ST (fx68k 68000) for the Tang Console 138K. | Reference for the stock ST core on this board (diffs, reset, video). |
| [`Hybrid030/`](Hybrid030/) | The first approach: Musashi 68030 emulator on the AE350 RISC-V plus FPGA fabric. | Frozen history; source of a few copied files. |

## `reference/rigsdram/` — 030 + external SDRAM oracle

The re-engineered wf68k30L plus a guest image that walks T0–T11 (BSRAM through vectors, including a
32 MB march). Last cold-and-warm silicon that is treated as known-good printed:

```
12345
RIGSDRAM GUEST
IMG=74D8E373
T0–T11 PASS
DONE P
```

`12345` is the healthy UART signature. `112345` only means the AUTO_WARM broker pulse fired late.
PnR uses **Replicate Resources = TRUE**. CPU target is **16 MHz**; current Fmax on that tree is
above that.

The instruction audit was run against a real **68030 in an Amiga A1200 + ACA1230-55N**. The A1200
overturned more than one paper argument about `$A`/`$B` boundaries — F38 looked fine in tests and
was still wrong. That machine is the oracle for CPU behaviour. Do not drop a fresh upstream
wf68k30L on top of this tree and expect the same results.

**Needs the Tang SDRAM module in J9.** Do not flash this bitstream with the socket empty.

## `reference/misterynano_tc138k/` — stock ST desktop on this board

Console-138K-only cut of [MiSTeryNano](https://github.com/MiSTle-Dev/MiSTeryNano) (upstream snapshot
`c8e4601`). CPU here is still **fx68k** (68000). Build with `gw_sh build_tc138k.tcl` from that
folder (Version C, JTAG-as-GPIO). This tree was never taken further than a reference snapshot, and was not proven as a desktop on the project's Console.
Do not splice the 030 into this folder. Do not flash it with J9 empty.

## `reference/Hybrid030/` — the first approach

See [Where it started](../docs/FALCON_HISTORY.md#where-it-started) for what the hybrid could do,
and the GUI pin-tick notes. SOM DDR3 faults measured on this board (write lane 4 dummy-beat
workaround, 64-bit read upper half dead, Extended AHB `HWDATA` upper 32 dead) are written up in
[`Hybrid030/AE350_ERRATA.md`](Hybrid030/AE350_ERRATA.md), with a short summary in
[docs/FALCON_HISTORY.md](../docs/FALCON_HISTORY.md#som-ddr3-faults). Those faults do **not** apply
to `rigsdram/` or `misterynano_tc138k/`; those trees do not use this IP.
