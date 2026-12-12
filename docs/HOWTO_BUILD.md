# How to build falconfpga

The step-by-step Falcon build and flash guide is
[`Falcon030_rtl/BUILD.md`](../Falcon030_rtl/BUILD.md). Clone **main** only. Other
branches are in-flight development and are not for building.

Build with Gowin EDA **V1.9.12.03** only (see the warning in that guide). TOS 4.04
is loaded from the SD card, not from flash. Flash the core at address 0 and the
helper (**falcon3+usbh7**) at 0x600000. The core and the helper must be updated
together. Never touch the BL616, and do not use a bulk erase.

Overview and current status: the top [`README.md`](../README.md). A ready-to-flash
P162 build (68030 and blitter speed-ups, 68030 `(An)+` fix, laoo's timing fix, striped-frame fix, Sonolumineszenz and hard-disk fixes, floppy drive sound, DSP and USB host) is in [`falcon_built/`](../falcon_built/). The default build now includes the DSP and the floppy drive sound; the core ends at about `0x4D8300`, about 1 MB below the `0x600000` limit (the helper firmware).

The older step-by-step guide for the retired ST/STE 68030 core is kept as a record
at `docs/history/HOWTO_BUILD_ST_retired.md` inside the archive zip in [`Historic_retired_workbench/`](../Historic_retired_workbench/README.md).
