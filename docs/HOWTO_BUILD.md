# How to build falconfpga

The step-by-step Falcon build and flash guide is
[`Falcon030_rtl/BUILD.md`](../Falcon030_rtl/BUILD.md). Clone **main** only. Other
branches are in-flight development and are not for building.

Build with Gowin EDA **V1.9.12.03** only (see the warning in that guide). TOS 4.04
is loaded from the SD card, not from flash. Flash the core at address 0 and the
helper (**falcon4+usbh7** — see [HELPER_GUIDE.md](HELPER_GUIDE.md)) at 0x600000. The core and the helper must be updated
together. Never touch the BL616, and do not use a bulk erase.

Overview and current status: the top [`README.md`](../README.md). Building from **main** gives
the 30 December 2026 release: the two video (VIDEL) fixes for Bad Mood's status bar and Atari's
*Mouse Accelerator 3*, the on-screen drive activity lights (F/I/S), the 68030 instruction
timing speed-ups of 28 and 29 December, and everything from the earlier releases (FalconLinux
6.12 LTS, persistent NVRAM, the fixed F12 OSD Reset, NetBSD 11.1/atari, Linux/m68k, the
built-in MC68882 FPU, the DSP56001, IDE, SCSI-2 and the USB host). The ready-to-flash build of
30 December 2026, with the **falcon4+usbh7** helper, is in [`falcon_built/`](../falcon_built/).
The default build includes the DSP, the FPU and the floppy drive sound (`FALCON_FPU=0` leaves
the FPU out). The core ends at about `0x503700` (`falcon.bin` 5,256,906 bytes), nearly 1 MB
below the `0x600000` limit where the helper firmware starts. Builds are tight on timing and
routing, so check the result before flashing (see [BUILD.md](../Falcon030_rtl/BUILD.md)).

The older step-by-step guide for the retired ST/STE 68030 core is kept as a record
at `docs/history/HOWTO_BUILD_ST_retired.md` inside the archive zip in [`Historic_retired_workbench/`](../Historic_retired_workbench/README.md).
