# USB host with hubs (low and full speed)

This is the design and work record. What to plug in where, for users: [USB.md](USB.md).

Status on 6 Dec 2026: this host is in **main** (merged from `usb-fs-host`) and was in the
ready-to-flash USB1 zip of that day (that zip has since been replaced; the ready-to-flash zip in `falcon_built/` is now the 23 December 2026 (with helper `falcon4+usbh7`); earlier note: build, which has the same USB host and helper). Keyboards, mice and a pad behind a USB 2.0 hub drive the Falcon on
the board, from a build that meets timing (see [Timing](#timing)). **In the board's flash
since 6 Dec 2026.** Build and flash from **main** only.

The **left** USB-A port (`usb1`, pins H13/G13) is the new host. The **right** port (`usb2`,
M15/M16) keeps nand2mario's original low-speed core (`usb_hid_host.v`).

Commits: `3f2afd5` engine in simulation, `cf1935d` engine on the board, `de895dd` host stack
in the helper, `6bf02f2` retry, log, joystick tester; then the receiver fix, and the merge
to main with `place_option 3` on Gowin V1.9.12.03.

## What it is

The left USB-A port is a USB 1.1 host for low- and full-speed devices, directly or behind
hubs. The right port keeps the old low-speed core, so a low-speed keyboard there works as
before.

| Layer | Where | What it does |
|---|---|---|
| Engine | `hdl/usbh/usbh_sie.v`, `usbh_rx.v`, `usbh_tx.v` (48 MHz) | One SETUP / OUT / IN transaction per request: token, data, handshake, CRC5 / CRC16, bit stuffing, gaps, timeout. SOF or keep-alive every millisecond. Attach, detach and speed of the root port, bus reset. PRE for a low-speed device behind a hub. |
| Clock | `hdl/tang/console138k/gowin_pll_usb48/` | 48 MHz: 50 MHz x 24 / 25, VCO 1200 MHz (range of this FPGA 650 to 1300). Own PLL with `PLL_INIT` and a lock watchdog in `falcon_top.sv`. |
| Bridge | `hdl/tang/console138k/st_helper_usbh.v` | The engine behind the companion link (HID target), with the clk32 / clk48 crossings. |
| Engine access | `helper/fpga-companion/src/ae350/usbh.c`, `usbh.h` | `usbh_status`, `usbh_ctrl`, `usbh_xfer`, `usbh_control`, and the `uh` console commands. |
| Host controller driver | `ae350/hcd_usbh.c` | TinyUSB's HCD on `usbh_xfer`: packets, data toggles, NAK, three tries, PRE flag, 100 ms pause after a failed interrupt transfer. |
| Stack | `helper/tinyusb/` | TinyUSB 0.21.0 (commit `dae3f9a`), host side only, unchanged, MIT. |
| HID glue | `ae350/usbh_hid.c`, `ae350/tusb_config.h` | HID interfaces to FPGA-Companion's `hid.c` / `hidparser.c` (from the rp2040 port's callbacks); retry of ports with a device that was not set up; event log. |

Nothing changes below `hid.c`: events reach `hid.v` and the IKBD as before.

### Companion link commands (HID target, first byte 0x01)

| Command | Bytes |
|---|---|
| `0x41` status | every further byte clocks out: `0x5B`, status, rxinfo, frame low, frame high, RX buffer bytes 0..63. status: bit 7 attached, 6 low-speed, 5 busy, 4 SOF on, 3 bus reset, 2:0 result. rxinfo: bit 7 DATA1, 6:0 length. |
| `0x42` control | one byte: bit 0 bus reset (while 1), bit 1 SOF / keep-alive on |
| `0x43` transaction | flags, address, endpoint, length, then payload (SETUP / OUT). flags: 1:0 type (0 SETUP, 1 OUT, 2 IN), bit 6 DATA1, bit 7 low-speed device behind a hub |

Result codes: 0 OK, 1 NAK, 2 STALL, 3 TIMEOUT, 4 ERROR (bad CRC16 / PID / stuffing),
5 BABBLE (IN data over 64 bytes). An IN is ACKed whatever its toggle; the driver compares.

### Constraints

- `hdl/top/falcon.sdc`: `clk_usb48` (generated, x24 / 25), asynchronous to every other
  clock, false path to the `u_por48_sync` preset pins.
- `atarist_st_helper.cst`: `usb1_dp` / `usb1_dn` with `PULL_MODE=NONE DRIVE=4`. The board
  has 15k pull-downs and **0 ohm series resistors**; at the default 8 mA a hub on a plain
  cable missed 0.04 to 1.7 % of the host's tokens (TIMEOUT on IN, never a CRC error the
  other way, none with an analyzer in line). At 4 mA: none in 138 000 transactions. This
  FPGA has no slew-rate setting.

### Console (`uh`)

`uh` engine and stack status with the device list and failure counters; `uh log` the last
48 events; `uh stack off|on`. With the stack off: `uh reset`, `uh sof`, `uh desc [l]`,
`uh mps`, `uh ctl <addr>[l] <8 setup bytes> [data]`, `uh in`, `uh out`, `uh poll`
(`l` = low-speed device behind a hub).

## Tests

| Test | Command | Covers |
|---|---|---|
| Engine | `sim/run_usbh_all.sh` (52 runs, about a minute) | `tb_usbh_sie.v`: a device model answers as seven recorded devices did (`sim/usbh_scripts/`), on the port (`+mode=0/1`) and behind a hub (`+mode=2`), device clock error, turnaround up to 17 bit times, error cases, attach bounce / unplug, and all of it again through the bridge (`BRIDGE=1`) |
| Receiver | `sim/run_usbh_rx_replay.sh <dslogic .bin>` | recorded D+ / D- played into `usbh_rx.v`, compared packet by packet with `tools/usb/dsl_usb.py` (needs `uv` for numpy) |
| Receiver margin | `sim/run_usbh_rx_jitter.sh` (`sweep` for the margin) | random DATA packets with every edge moved, device clock off, D+ / D- apart (`usbh_rx_jitter.py`), full and low speed |
| Host stack | `helper/test/run.sh` (107 checks, needs Homebrew gcc) | TinyUSB + driver + glue + the real `hid.c`, natively, against devices emulated from the captures (`helper/test/devices/`) and a hub model: single devices with quirks, hub with four devices, hot plug, unplug during enumeration, devices silent through their first enumeration |

Tools in `tools/usb/`: `dsl_usb.py` (decode a DSLogic recording, make stimulus),
`upv_script.py` (capture to transaction script), `upv_device.py` (capture to device file).
`tools/joytest/`: `JOYTEST.TOS` shows the joystick ports as the IKBD reports them
(`build.sh` also makes a floppy image).

Captures are not in the repository: `/Volumes/Storage/falcon-builds/usb-captures/`
(`01`..`07` Mac as host; `10`..`12` this host with the hub; `dslogic/` raw line recordings).

## Proven on the board (core in SRAM)

- Full-speed and low-speed mouse on the port; USB 2.0 hub (TI 0451:8043, in a monitor)
  runs at full speed; behind it a low-speed mouse (PRE: low-speed bit rate, full-speed
  levels), a combo dongle, a full-speed keyboard dongle, a DualShock 4, a Xiaomi mouse
  dongle (after the receiver fix, see [Receiver margin](#receiver-margin)).
- Through the stack: both mice and both keyboards drive the desktop, F12 opens the menu,
  the pad is the joystick in port 1 (checked with JOYTEST), hot unplug / replug of devices
  and of the hub.
- A USB Packet Viewer between the board and the hub shows no bad host packet.

## Things found on the way

- **Devices.** Five of seven have more than one HID interface; mice use report IDs, one
  has 16 bit axes. The MonsGeek dongle (3151:4011) ignores the first SETUP after a pause.
  The DualShock 4 attaches 0.44 s after power and drops off the bus once after its first
  enumeration. The SNES pad (081f:e401) answers every poll with data.
- **TinyUSB on RISC-V.** A failed `TU_ASSERT` runs `ebreak`, which halts the AE350.
  `CFG_TUSB_DEBUG_BREAKPOINT` is a counter (`usbh_tu_assert_failed`), shown by `uh`.
- **TinyUSB enumerates once.** A device whose enumeration failed stays dead until it is
  unplugged; `usbh_hid.c` re-posts the attach event for a port that has had a device for
  5 s with nothing mounted (up to five times).
- **TinyUSB host runs one root port.** That is why the second USB-A port keeps the old core.
- **Console prints block.** `hid.c` / `hidparser.c` debug lines go to a blocking 115200 Bd
  UART; the AE350 build uses `-DHID_QUIET` (two marked edits in those files).
- **IKBD `$14`** (joystick event reporting) turns the mouse off; a program must send `$08`
  when it ends.
- **Only the first pad is used**, as the classic joystick in port 1. The Falcon's enhanced
  joypad ports are not wired to USB pads in this core.
- **Analyzer oddity, not resolved.** At forced full speed the UPV sometimes shows a missing
  SOF or a garbage packet right after low-speed (PRE) traffic. Which side is wrong was not
  established.
- **Not measured:** edges on the lines (only the error counters were compared).

## Timing

On Gowin **V1.9.12.03** (the version this project builds with), the USB host build of 6 Dec 2026 (before the DSP)
used **`place_option 3`**. That met timing when it was merged: `clk_cpu030` **16.65 MHz**, no negative slack on
any clock, and was board-booted. Builds with the DSP (the default since 7 Dec 2026) use `place_option 1` (see
[BUILD.md](../BUILD.md)); the LX1 build of 18 December 2026, with the DSP and the FPU, measured 16.03 MHz, and the 21 December 2026 main build measured 16.15 MHz. `build_falcon.tcl` chooses the setting. After a change of the
RTL, check the timing report; if `clk_cpu030` is short of 16 MHz, try another
`place_option` (0, 1, 2 or 3) and build again.

The notes below are the earlier search, mostly on Gowin Education **V1.9.11.03**, where
`place_option 3` missed the floor and `place_option 0` was used instead. Those numbers do
not apply to the V1.9.12.03 build on main.

What the V1.9.11.03 search showed (source `de895dd`, and the same with the receiver fix):

| Variant | `de895dd` | with the receiver fix |
|---|---|---|
| place_option 0 | 15.88 or 15.97 MHz (7 endpoints / 1.0 ns, or 1 / 0.1 ns) | **16.99 MHz, clean** |
| place_option 0 + debounce counter 18 bits | **16.10 MHz, clean** | **16.28 MHz, clean** |
| place_option 0 + area group for the host | 15.95 MHz (1 / 0.2 ns) | 15.78 MHz (13 / 6.3 ns) |
| place_option 1 | 15.85 or 15.80 MHz (5 / 1.1 ns, or 13 / 6.1 ns) | 15.88 MHz (5 / 1.3 ns) |
| place_option 1 + area group | **16.29 MHz, clean** | **16.13 MHz, clean** |
| place_option 1 + debounce counter 18 bits | **16.00 MHz, clean** | |
| place_option 2 | 15.76 MHz (25 / 11.1 ns) | 15.06 MHz (114) |
| place_option 2 + `CONN_DEBOUNCE` 96002 | **16.17 MHz, clean** | |
| place_option 0 or 1 + route_option 1 | 15.75, 15.77 MHz (15, 18) | |
| place_option 4 | 14.92 MHz (131) | |
| place_option 3 | 14.15 or 14.38 MHz (549 or 401) | |
| replicate_resources 0 | 12.42 MHz (2323) | |

- place_option 0, 1 and 2 are clearly better than 3, and about equal among themselves:
  which one comes out clean changes with every change of the source. **After a change of
  the RTL, check the timing report; if `clk_cpu030` is short, try place_option 1 and the
  variants below before anything else.**
- For one source and one setting the tool gives one of a few fixed results. Neutral edits (a
  constant in the USB code, a report line or a comment in the SDC) only pick among them.
  Changes that give a new starting point: an area group for the host in the cst
  (`GROUP usbh_grp = { "st_helper_usbh/*" }; GRP_LOC usbh_grp R[84:104]C[160:178];`, the
  corner next to the pins, where the tool puts the host anyway), or a real change of the
  netlist (the attach debounce counter one bit wider).
- route_option 1 and 2 and clock_route_order 1 do not help; `-opt_goal` does not exist in
  this version.
- This version of the tool does not list the failing paths: `report_timing` for the clock
  pairs of `clk_cpu030` (with `clk32_core`, `clk_cpu030_n`, `clk_sd80`) prints "Nothing to
  report" or paths with positive slack only.

### On upstream `main` of 6 Dec 2026 (`2abcdb9`)

That change merges into that `main` without conflicts and the merge builds, but with the same
tool no placement setting alone meets the floor. One combination of two constraints does.

| Source | place_option | clk_cpu030 | Negative setup slack |
|---|---|---|---|
| upstream `main` alone | 3 | 16.90 MHz | none |
| merge | 0 | 13.36 MHz | 1409 endpoints |
| merge | 1 | 12.84 MHz | 1895 |
| merge | 2 | 14.34 MHz | 271 |
| merge | 3 | 14.71 MHz | 675 |
| merge + area group + `RTC_CLK` off the clock lines | 3 | **16.09 MHz** | **none (clean, hold too)** |

The clean build has `clk32_core` 32.39 MHz and `clk_usb48` 94.15 MHz. Its margin is small
and it is not in the repository: the two lines for
`hdl/tang/console138k/atarist_st_helper.cst`, with `place_option 3` as upstream has it, are

```
CLOCK_LOC "RTC_CLK" LOCAL_CLOCK;
GROUP usbh_grp = { "st_helper_usbh/*" "u_por48_sync/*" };
GRP_LOC usbh_grp R[84:104]C[160:178];
```

On the board (loaded into SRAM, helper `falcon3+usbh7`): TOS starts, a full-speed mouse
dongle in the socket works, and so do the same dongle and a low-speed keyboard behind the
hub. No bad packets in 260 000 transactions. The hub, plugged in while the core was running,
answered three control transfers with STALL while it was being set up (7 s); that was not
seen with the core in flash, where the hub was there from power-on, and was not followed
up.

**The global clock lines.** The device has 8 primary and 8 long-wire (LW) global clock lines
and the design uses all 16. Without the host, `clk_cpu030_n` has an LW line. With the host,
`clk_usb48` gets that line and `clk_cpu030_n` goes to ordinary routing ("Global Clock
Signals" in `falcon.rpt.txt`). This is so in every build with the host, the one in the
board's flash included. `RTC_CLK` (the AE350's RTC clock, 10 MHz, one load: the pin of the
hard core) holds a whole primary line; the helper does not use the RTC (`FF_FS_NORTC`, the
wake-up output is not connected). With `CLOCK_LOC "RTC_CLK" LOCAL_CLOCK;` every other clock
has a line again.

**The lines are not the whole cause.** With all clocks on a line the merge still gives
12.85 to 15.21 MHz. The host's logic changes the placement of the rest, and the paths of
the 68030 are that sensitive (the same as in the table above for `de895dd`).

**The failing paths cannot be seen with Education V1.9.11.03.** Its summary counts the
endpoints with negative slack, but `report_timing` never lists them: in a build with 675 of
them, `report_timing -setup -max_paths 60` without any filter prints 60 paths from
`clk_cpu030` to `clk_cpu030`, the worst with 6.6 ns to spare, and not even the path of
`clk32_core` that has 0.05 ns. Paths between two different clocks are left out of every
list, and the failing ones must be among them.

V1.9.12.04 lists them. A build of the merge with it (place_option 3; for the report only,
its bitstreams hang the 68030) shows what these paths look like:

| Paths | Window | Data | Clock skew | Slack |
|---|---|---|---|---|
| `clk_cpu030` to `clk_cpu030` | 62.5 ns | 56.3 ns | about 0 | 6.0 ns |
| `clk_cpu030_n` to `clk_cpu030` | 31.25 ns | 17.8 ns | costs 6.9 ns | 6.5 ns |
| `clk_cpu030` to `clk_cpu030_n` | 31.25 ns | 24.3 ns | gives 4.7 ns | 11.6 ns |
| `clk_cpu030` to `clk32_core` | 31.25 ns | 24.4 ns | about 0 | 7.0 ns |
| `clk_sd80` to `clk_cpu030` | 12.5 ns | 8.4 ns | about 0 | 4.2 ns |

There too `clk_cpu030_n` has no global line and arrives about 7 ns late. On the half-period
paths from `clk_cpu030_n` to `clk_cpu030` that is 7 of 31 ns: the likely place of the 1 to
3 ns that are missing in the Education builds, but not proven, because the placement of the
two versions differs and the builds with `clk_cpu030_n` on a line fail as well. (The paths
from `clk_g` to `clk_cpu030` that V1.9.12.04 reports with up to 42 ns missing are static
signals of the PLL start-up, not real ones.)

What was tried on the merge (cst constraints; `CLOCK_LOC` is SUG1018 section 2.7):

| Constraint | place 0 | place 1 | place 2 | place 3 |
|---|---|---|---|---|
| none | 13.36 | 12.84 | 14.34 | 14.71 |
| area group for the host | 12.54 | 12.46 | 14.42 | 15.93 (1 endpoint, 0.3 ns) |
| `RTC_CLK` `LOCAL_CLOCK` | 13.45 | 12.85 | 13.77 | 15.21 |
| `RTC_CLK` `LOCAL_CLOCK` + area group | 13.71 | 12.45 | 14.53 | **16.09, clean** |
| `clk_usb48` `LOCAL_CLOCK` | | | | 15.23, hold on `clk_usb48` |
| `clk_usb48` `LOCAL_CLOCK` + area group | 12.42 | 12.26 | 14.52 | 15.98, hold on `clk_usb48` |
| the same, smaller area (`R[92:104]C[166:178]`) | | | 15.07 | 15.53, hold on `clk_usb48` |
| `clk_usb48` `LOCAL_CLOCK` + `clk_cpu030_n` `BUFG = CLK` | 13.27 | | | 14.79 |
| `clk_cpu030_n` `BUFG = CLK` | | | | 14.41, `clk_cpu030` loses its line |

- **`clk_usb48` must have a global line.** On ordinary routing its skew inside the host is
  0.4 to 1.0 ns and the data between neighbouring flip-flops takes 0.35 to 0.8 ns: 6 to 58
  endpoints with a hold violation (worst 0.31 ns in the best build). An area group does not
  cure it and a smaller one makes it worse.
- `BUFG` for `clk_cpu030_n` only moves the shortage to another clock.
- The maintainer's tool version (V1.9.12.03) may assign the lines and place the logic
  differently: these numbers are for Education V1.9.11.03 only.

On Gowin V1.9.12.03 (the main build), merged main with `place_option 3` alone meets timing (`clk_cpu030` 16.65 MHz) and was board-booted.

How the search is run (outside the repository):
`/Volumes/Storage/falcon-builds/timing-variants/` holds the patches and
`run_variants.sh NAME[+NAME] ...` (builds in parallel from `$REF`, default `de895dd`);
`~/Desktop/falcon-tools/timing_table.py '*_falcon_de895dd_*'` prints one line per build.
Two patches that touch the same lines cannot be combined (`seed*` with `rtlA` / `rtlB`).

## Receiver margin

A Xiaomi mouse dongle (2717:5070, full speed) behind the hub was the only device with bad
packets (result ERROR), and only while the mouse moved: 10 in 7313 reports, none in 450 000
idle polls. The three tries hid them. Cause: `usbh_rx.v` looked for the end of a packet at
the bit strobes and took one SE0 sample for it. While D+ and D- cross, one sample can show
both low; when an edge came one clock early, the strobe of the bit before it took exactly
that sample and the packet was cut short. A device with more jitter does it more often.

Fix: an SE0 ends a packet only when it lasts (two samples in a row at full speed, sixteen at
low speed), and it is looked for at every clock. With the fix on the board: **no bad packet
in 8921 reports** of the same mouse.

`sim/run_usbh_rx_jitter.sh` covers it (random DATA packets, every edge moved at random,
device clock off, D+ / D- up to 10 ns apart; the receiver before the fix fails three of its
cases), next to the 52 engine runs and the replay of the eight line recordings.

Still thin, not changed: counted between two detected level changes, a run of N bits is
accepted when it is 4N - 2 to 4N + 1 clocks long. With the one clock of sampling uncertainty
that is a guaranteed window of -41.7 ns to +20.8 ns, and USB allows +-18.5 ns between
consecutive transitions at a receiver plus the clock tolerance. In simulation: no error up
to +-20 ns on the intervals, 25 % of the packets bad at +-30 ns (`run_usbh_rx_jitter.sh
sweep`). Sampling one clock later is worse. A symmetric window needs samples on both clock
edges; not needed by any device seen so far.

## Board and tools

*This section records the development setup of 6 Dec 2026 (file names are of that day's builds). To flash today's build, follow [falcon_built/README.md](../../falcon_built/README.md).*

- Flash: helper `falcon3+usbh7` at 0x600000; core with the new host at 0 (ends 0x4A3400,
  verified): `falcon_de895dd_place0_rxse0_clean.fs`, which is `de895dd` plus the receiver fix
  and place_option 0, the same RTL as the commit after this document's. The way back:
  `falcon_080b1ae_gowin1.9.11.03Education.fs` (old host only) and `helper_companion_falcon3.bin` of the SCSI1b
  package.
- Cores for SRAM, in `/Volumes/Storage/falcon-builds/`: `falcon_de895dd_place0_rxse0_clean.fs`
  (the present source: receiver fix, place_option 0, 16.99 MHz, clean);
  `falcon_de895dd_place2_seed2_clean.fs` (clean, receiver before the fix);
  `falcon_cf1935d-dirty_gowin1.9.11.03Education.fs` (14.15 MHz, used before);
  `falcon_57577eb_place3_rtc_grp_clean.fs` (the merge with upstream `main` of 6 Dec 2026,
  16.09 MHz, clean: see Timing).
- `~/Desktop/falcon-tools/`: `helper_deploy.sh <helper.bin> <core.fs>` (flash helper, load
  core to SRAM), `helper_cmd.py` (console commands), `uh_watch.py` (failure counters over
  time), `uh_test.py` (enumeration by hand, stack off), `sd_put.py` (file to the SD card
  through the console), `timing_table.py`, `build_falcon_mac.sh`.
- Helper build: `colima start`, then `~/Desktop/falcon-helper-docker/build_helper.sh`.
- The helper console's USB serial bridge can go dead (no echo while the helper still runs)
  after many scripted readers; replugging the debugger cable brings it back.
- Signal tap for a logic analyzer: the CH32H417QEU6 board (P1 USB-C and P4 USB-A share
  D+ / D-; jumper P10 left or middle column; NRST to GND; probes on P5 pins 27 and 29).

## To do

1. Decide what the second USB-A port becomes (TinyUSB: one root port).
2. A pull request; PR #27 upstream still carries the fixes of the old core. (The guide for
   users is [USB.md](USB.md); README, BUILD.md and the helper README point to it.)
3. Optional: measure the line edges; enhanced joypad ports; pendrive (the engine and
   TinyUSB allow it, the companion link limits it to about 100 kB/s, not measured).
