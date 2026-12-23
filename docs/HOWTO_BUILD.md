# How to build falconfpga

The step-by-step Falcon build and flash guide is
[`Falcon030_rtl/BUILD.md`](../Falcon030_rtl/BUILD.md). Clone **main** only. Other
branches are in-flight development and are not for building.

Build with Gowin EDA **V1.9.12.03** only (see the warning in that guide). TOS 4.04
is loaded from the SD card, not from flash. Flash the core at address 0 and the
helper (**falcon4+usbh7** — see [HELPER_GUIDE.md](HELPER_GUIDE.md)) at 0x600000. The core and the helper must be updated
together. Never touch the BL616, and do not use a bulk erase.

Overview and current status: the top [`README.md`](../README.md). Building from **main** now also includes the 23 December 2026 updates (FalconLinux 6.12 LTS & VIDEL `HDE=$008D` fix, persistent NVRAM, fixed F12 OSD Reset, new `falcon4+usbh7` helper, plus the 21 December NetBSD 11.1/atari fixes). A ready-to-flash
build of 23 December 2026 (NetBSD 11.1/atari boots on it, with the ROM write bus-error fix; Linux/m68k boots on it; the built-in MC68882 FPU with its faster hand-over and divides, which TOS finds by itself at boot; the Hmmm fixes, the DSP loop fix; the 68030 and blitter speed-ups; laoo's timing fix; Sonolumineszenz and hard-disk fixes; floppy drive sound; DSP, IDE, SCSI-2 and USB host) is in [`falcon_built/`](../falcon_built/). The default build includes the DSP, the FPU and the floppy drive sound (`FALCON_FPU=0` leaves the FPU out); the core ends at `0x4FEE00`, about 1 MB below the `0x600000` limit (the helper firmware). Builds are tight on timing and routing, so check the result before flashing (see [BUILD.md](../Falcon030_rtl/BUILD.md)).

The older step-by-step guide for the retired ST/STE 68030 core is kept as a record
at `docs/history/HOWTO_BUILD_ST_retired.md` inside the archive zip in [`Historic_retired_workbench/`](../Historic_retired_workbench/README.md).
