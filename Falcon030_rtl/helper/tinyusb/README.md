# TinyUSB (host side) for the helper

This is a part of [TinyUSB](https://github.com/hathach/tinyusb) **0.21.0** (commit
`dae3f9a366bfcddbf9dcf1b48d7500286a849539`), MIT licence (`LICENSE`), unchanged:

- `src/tusb.c`, `src/tusb.h`, `src/tusb_option.h`, `src/common/`, `src/osal/osal.h`, `src/osal/osal_none.h`
- `src/host/` (the host core and the hub driver)
- `src/class/hid/hid.h`, `hid_host.c`, `hid_host.h`

The helper uses it as its USB host stack on the fabric host engine. The pieces that belong to
this project are in `fpga-companion/src/ae350/`: `tusb_config.h`, `hcd_usbh.c` (the host
controller driver), `usbh_hid.c` (HID interfaces to FPGA-Companion's `hid.c`).

To update: copy the same files from a newer TinyUSB release and run `test/run.sh`.
