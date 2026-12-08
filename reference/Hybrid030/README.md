# Hybrid030

Frozen hybrid scaffold: Musashi on the AE350 plus the REV11b HDL fabric.

> **Frozen copy (23 Oct 2026).** Kept as history only; not the live target. The live core is the Falcon core in [`Falcon030_rtl/`](../../Falcon030_rtl/) on `main`; the ST test bench [`Atarist_030_wip/`](../../Atarist_030_wip/) is retired. Some files (e.g. `riscv_ae350_soc.v`, the HDMI PLL) were copied from here into `Atarist_030_wip/` and changed there; edit those copies, not these.

**Binaries:** `Binaries/Binaries.zip` (Falcon030.fs + falcon_m28.bin) was removed from the current tree on 23 Oct 2026 (git holds source only). It is still in git history (before commit tidy-up); see [Binaries/README.md](Binaries/README.md). No support.

**GUI build of the HDL fails until two boxes are ticked.** Open Configuration → Place & Route → Dual-Purpose Pin. Tick **Use MSPI as regular IO** and **Use CPU as regular IO**. Leave JTAG, SSPI, READY and DONE unticked. Steps: [hybrid_falcon030/GUI.md](hybrid_falcon030/GUI.md). The CLI script `hybrid_falcon030/build_hybrid.tcl` sets them.

| Path | Role |
|---|---|
| [Binaries/README.md](Binaries/README.md) | **Flash and use.** Bitstream at 0x0, firmware at **0x0600000**. The Programmer box wants that leading 0. No support. |
| [hybrid_falcon030/GUI.md](hybrid_falcon030/GUI.md) | **GUI ticks** before Place & Route. Read this if you open the project in the IDE. |
| [HOWTO.md](HOWTO.md) | **SD card** — FAT32, `FALCON.CFG`, green LED |
| [AE350_ERRATA.md](AE350_ERRATA.md) | measured DDR3 / AHB dead lanes. Not our bugs. |
| `hybrid_falcon030/` | Gowin project + Verilog (`Falcon030.gprj`, `src/`) |
| `hybrid_musashi/` | C guest + `build_falcon_m28.bat` |

## SOM DDR3 — unpublished faults

The Gowin DDR3 IP on this SOM, used with the AE350, has dead lanes. These are not bugs in the HDL here. As of September 2026 they were not in Gowin's IP notes, not in Sipeed's board docs, and not in Sipeed's public repositories. They were not found described anywhere else either.

- Shared DDR3 **write lane 4** never completes, including on the vendor example granted alone. Tied off 14 July 2026. `falcon_wprobe` returned nothing.
- The **upper half of a 64-bit DDR3 read** is dead. Measured 11 July 2026: `fb_base` latched address-independent garbage while `magic[31:0]` validated. Lanes were cut to 32-bit, the width Gowin's own `DDR3_Shared` example validates.
- The **upper 32 bits of Extended AHB `HWDATA`** are dead. 32-bit transfers, even-word addresses, payload at +0 and +8. A write at +4 does not land.

There is no published workaround. Using the IP as documented does not work for those lanes. This tree did not fix the IP. It stopped using the dead parts. A real fix is to **write your own DDR3 controller**, or wait until Gowin learns of the faults and ships an updated IP. No such update existed when this was written.

The original note is the revision header of the bring-up top, `ae350_stage0_top.v`. Detail: [AE350_ERRATA.md](AE350_ERRATA.md).

## Board

**No Tang SDRAM module.** Guest RAM is the DDR3 on the 138K SOM, through the AE350. The plug-in module in J9 is not used here.

That module **is** required for `misterynano_tc138k/`, `rigsdram/`, and every HDL build after this hybrid (including the Falcon core, which needs one module in J9). Do not flash those with J9 empty.

Not the destination CPU. The project went on through `rigsdram/` and the ST test bench to the Falcon core in `Falcon030_rtl/`, which has its own 68030 core and no RISC-V. Not a product. No support.
