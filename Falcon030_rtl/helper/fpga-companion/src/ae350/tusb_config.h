/* tusb_config.h - TinyUSB as the USB host stack of the AE350 helper (helper/tinyusb, host
   only). The host controller is the fabric engine behind usbh.c: see hcd_usbh.c. No RTOS:
   everything runs from the main loop (usbh_stack_poll). */
#ifndef AE350_TUSB_CONFIG_H
#define AE350_TUSB_CONFIG_H

#define CFG_TUSB_MCU                OPT_MCU_NONE
#define CFG_TUSB_OS                 OPT_OS_NONE
#ifndef CFG_TUSB_DEBUG
#define CFG_TUSB_DEBUG              0
#endif

/* A failed TU_ASSERT must never stop the helper. TinyUSB's default on RISC-V is an `ebreak`
   instruction, which halts the AE350 for good (seen on the board, 6 Dec 2026: a noisy line,
   one assertion, a dead console). usbh_hid.c counts them instead; "uh" shows the count. */
#define CFG_TUSB_DEBUG_BREAKPOINT   usbh_tu_assert_failed

#define CFG_TUD_ENABLED             0
#define CFG_TUH_ENABLED             1
#define CFG_TUSB_RHPORT0_MODE       (OPT_MODE_HOST | OPT_MODE_FULL_SPEED)
#define CFG_TUH_MAX_SPEED           OPT_MODE_FULL_SPEED

/* the largest descriptor read while a device is set up: a DualShock 4 has a 499 byte HID
   report descriptor */
#define CFG_TUH_ENUMERATION_BUFSIZE 1024

#define CFG_TUH_HUB                 2       /* hubs, a hub on a hub included */
#define CFG_TUH_DEVICE_MAX          8       /* devices that are not hubs */
#define CFG_TUH_HID                 16      /* HID interfaces: keyboards and dongles have 2 or 3 */
#define CFG_TUH_HID_EPIN_BUFSIZE    64
#define CFG_TUH_HID_EPOUT_BUFSIZE   64
#define CFG_TUH_INTERFACE_MAX       8
#define CFG_TUH_CDC                 0
#define CFG_TUH_MSC                 0
#define CFG_TUH_VENDOR              0

#endif
