# Project history

Records kept for reference. Nothing here describes the current state; for that see the top [README](../../README.md)
and the root [`CONTEXT.md`](../../CONTEXT.md). The older [`handoff/CONTEXT.md`](handoff/CONTEXT.md) is itself historic.

- [`handoff/`](handoff/): the retired ST-era agent handoff folder (`CONTEXT.md`, the patch-handoff `README.md`). It used to sit at the
  top of the repository and was moved here on 8 Dec 2026; paths written inside these older files such as `handoff/done/` refer to the old place.
  (The ST core has its own, separate [`Atarist_030_wip/handoff/`](../../Atarist_030_wip/handoff/).)

- [`HOWTO_BUILD_ST_retired.md`](HOWTO_BUILD_ST_retired.md): the old step-by-step build guide for the retired ST/STE 68030 core.
  The current Falcon guide is [`Falcon030_rtl/BUILD.md`](../../Falcon030_rtl/BUILD.md) on `main`.
- [`agent/`](agent/): the retired Grok chat / watcher workflow files (`BUILD_REQUEST.md`, `BUILD_REPORT.md`,
  `SYNC_FOR_GROK_CHAT.md`, `AGENT_PROTOCOL.md`).
- [`handoffs/`](handoffs/): dated handovers and reviews (9-12 Oct 2026).
- [`patches/`](patches/): September 2026 patches for the rigsdram / MiSTeryNano bring-up (H48, MN).
- [`investigations/`](investigations/): debugging write-ups with their scripts, sims and screen grabs:
  `float_panic/` (a corrupt test image, not the CPU), `prefetch_cof/` (prefetch stop at change of flow),
  `phase2/` (GEMBENCH grabs), `ttram/` (TT-RAM bring-up logs, 21-22 Oct 2026).
- Change-by-change history of the 030 core: [`Atarist_030_wip/docs/HISTORY.md`](../../Atarist_030_wip/docs/HISTORY.md).
