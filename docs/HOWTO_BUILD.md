# How to build falconfpga

The step-by-step Falcon build and flash guide is
[`Falcon030_rtl/BUILD.md`](../Falcon030_rtl/BUILD.md). Clone **main** only. Other
branches are in-flight development and are not for building.

Build with Gowin EDA **V1.9.12.03** only (see the warning in that guide). TOS 4.04
is loaded from the SD card, not from flash. Flash the core at address 0 and the
helper (**falcon3+usbh7**) at 0x600000. The core and the helper must be updated
together. Never touch the BL616, and do not use a bulk erase.

Overview and current status: the top [`README.md`](../README.md). A ready-to-flash
DSP39 build (DSP and USB host) is in [`falcon_built/`](../falcon_built/). The default build now includes the DSP; the core ends at `0x04FF900`, only about 1.8 KB below the `0x500000` limit.

The older step-by-step guide for the retired ST/STE 68030 core is kept as a record
at [`history/HOWTO_BUILD_ST_retired.md`](history/HOWTO_BUILD_ST_retired.md).
