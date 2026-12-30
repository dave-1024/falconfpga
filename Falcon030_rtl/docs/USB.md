# Using USB keyboards, mice and gamepads

The Tang Console has two USB-A sockets. With the core and the helper from 6 Dec 2026 they are
not the same any more:

| Socket | What you can plug in |
|---|---|
| **Left** (`usb1`) | A keyboard, a mouse or a gamepad, low speed or full speed, **or a USB hub** with several of them. This is the new full-speed host (TinyUSB, written by laoo). Wireless dongles work, and so do dongles that are a keyboard and a mouse at once. A bus-powered hub (one with no power supply of its own) has also been used successfully in short tests. |
| **Right** (`usb2`) | One low-speed keyboard or mouse, as before (nand2mario's original host). No hub, no full-speed devices. |

Most cheap wired keyboards and mice are low speed. Wireless dongles, gaming keyboards and
gamepads are usually full speed: before this change the core did not see them at all.

If you are not sure which socket is which, plug a hub or a dongle in: it only works in the
**left** socket. The helper console also tells you (see [If a device does not work](#if-a-device-does-not-work)).

## What you need

- The **core** with the new USB host (commit `9bf969e` or later) **and** the **helper** that
  goes with it. The helper prints its name on its console when it starts:
  `FPGA-Companion for the AE350 (falcon4+usbh7, ...)` (the helper in the current 30 December 2026 release, first shipped on 23 December 2026; the earlier `falcon3+usbh7` also has the USB host stack). See [docs/HELPER_GUIDE.md](../../docs/HELPER_GUIDE.md). How to build and flash both
  is in [../BUILD.md](../BUILD.md).
- The two must match for the left socket to work. A new helper with an older core says
  `USB host: this core has no host engine` and behaves like the old helper. A new core with
  an older helper leaves the left socket dead; the right one still works.

## Keyboards and mice

Plug them in, with the board on or off. Devices can be added and removed while the Falcon
runs. Several keyboards and several mice can be connected at once: they all type and they all
move the same pointer. **F12** on any keyboard opens the on-screen menu.

A device that needs a moment after power-on (some wireless dongles do) is tried again a few
seconds later, up to five times. If it still does not appear, unplug it and plug it in again.

## Gamepads

The **first** gamepad that is plugged in is the Atari joystick in **port 1** (the port next to
the mouse port, the one games use). The stick or the direction pad gives the four directions
and the pad's buttons give fire (which button depends on the pad). A second gamepad is not used yet, and the Falcon's
enhanced joypad ports (the two 15-pin sockets of a real Falcon) are not connected to USB
gamepads in this core.

Two things to know about gamepads:

- **The pad must be in its HID mode** (often called DInput, or "D" on a mode switch). A pad in
  XInput mode presents itself as an Xbox 360 controller (`045e:028e`), which is not a HID
  device, and it is not used.
- **Pads the helper knows by their USB ID are read through a table of button maps** (it comes
  with FPGA-Companion, generated from the SDL game controller database). If the entry of a pad
  is incomplete, a part of the pad does nothing. Known case: the 8BitDo NEOGEO pad works on
  its cable (`2dc8:9025`), but through its 2.4 GHz dongle (`2dc8:9026`) only the buttons work,
  not the directions, because that entry has no direction pad and no stick. If fire works and
  the directions do not, or the other way round, this is the likely reason: report the pad's
  USB ID.

To check a gamepad, run `JOYTEST.TOS` from [`tools/joytest/`](../tools/joytest/). It shows
what the Falcon's keyboard processor reports for both joystick ports. While it runs, moving the
mouse shows up as joystick movement in port 0: on an Atari the mouse and joystick 0 share that
port, so this is normal. `build.sh` in that
folder makes the program and a floppy image `JOYTEST.ST` with it (it needs `m68k-elf-gcc` and
`mtools`); mount the image as A: from the F12 menu. Leave the program with Esc.

## Hubs

USB 2.0 hubs work, including the hub inside a monitor, and a hub behind a hub (two hubs at
most). Up to eight devices can be connected through hubs at once. A device with several
functions (a keyboard that is also a media-key device, a combined keyboard and mouse dongle)
counts as one device.

The board limits the current of its USB-A sockets to 500 mA. That is enough for a keyboard and
a mouse, but not for a gamepad that charges its battery from the cable next to other devices.
Use a hub with its own power supply if you connect more than two or three things.

## What does not work

- **USB memory sticks, disks, and anything that is not a keyboard, a mouse or a gamepad.** The
  port is a host for input devices only.
- **High-speed-only devices.** The port runs at full speed (12 Mbit/s). Keyboards, mice and
  gamepads do not need more; a USB 2.0 hub switches down by itself.
- **A hub or a full-speed device in the right socket.**
- Old USB 1.1 hubs have not been tried.

## Devices that were tried

On the board, through a USB 2.0 hub (Texas Instruments, `0451:8043`, built into a monitor).
The two mice were also tried directly in the socket.

| Device | USB ID | Speed | Result |
|---|---|---|---|
| Logitech wired mouse | `046d:c077` | low | works |
| Xiaomi wireless mouse dongle | `2717:5070` | full | works |
| Wireless keyboard and mouse dongle | `248a:8367` | full | works (keyboard and mouse) |
| MonsGeek keyboard dongle | `3151:4011` | full | works |
| Sony DualShock 4 (on its cable) | `054c:05c4` | full | works as the joystick in port 1 |
| Logitech wired keyboard | `046d:c34b` | low | works |
| SNES-style gamepad | `081f:e401` | low | works as the joystick in port 1 |
| 8BitDo NEOGEO pad, on its cable | `2dc8:9025` | full | works as the joystick in port 1 |
| 8BitDo NEOGEO pad, through its dongle | `2dc8:9026` | full | buttons only (see [Gamepads](#gamepads)) |

These tests were done on 6 Dec 2026, on the build before the DSP was added. The USB host and helper are the same in later builds (the helper is now `falcon4+usbh7`); since then, mouse clicks were seen working in ACE Tracker 2 on the DSP build (7 Dec), but the table above has not been re-run on it.

If you try another device, the two numbers the helper console prints for it (see below) are
the useful thing to report, whether it works or not.

## If a device does not work

The helper has a text console on the board's USB serial port (115200 8N1; see
[../BUILD.md](../BUILD.md), "First boot"). Two commands show what the USB host sees:

- **`uh`** prints whether something is attached to the left socket, the list of devices with
  their USB IDs and what each was recognised as (keyboard, mouse, joystick), how many reports
  each has sent, and a count of failed transfers. A report counter that goes up when you
  move the mouse or press a key means the device reaches the helper.
- **`uh log`** prints the last 48 events with their times: devices that came and went, and
  transfers that failed.

What to look at:

- `uh` says **`no device`** with something plugged in: it is in the right socket, or the
  cable or the hub has no contact.
- The device is listed, but every one of its interfaces is **`none`**: it is not a keyboard,
  mouse or gamepad the helper understands. (One `none` next to a `keyboard` or a `mouse` is
  normal: many devices have an extra function, such as media keys, that is not used.)
- The device is missing from the list, and `uh log` shows a hub port with
  **`device there but not set up`**: the device did not answer when it was plugged in. Unplug
  it and plug it in again.
- The failure counters go up while everything works: a few are normal when devices are
  plugged and unplugged. Many of them with one device, all the time, are worth reporting,
  with the output of `uh` and `uh log`.

How the host is built, its tests and what was found on the way:
[USB_HOST.md](USB_HOST.md).
