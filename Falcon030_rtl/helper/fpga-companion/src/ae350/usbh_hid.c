/*
  usbh_hid.c - the USB host stack of the AE350 helper: TinyUSB (helper/tinyusb) on the
  fabric host engine (hcd_usbh.c), with its HID interfaces given to FPGA-Companion's own
  hid.c / hidparser.c, as the rp2040 port does (rp2040/mcu_hw.c: this is its
  tuh_hid_*_cb code without the Pico parts). Keyboards, mice and gamepads on the first
  USB-A port, directly or behind hubs.

  usbh_stack_init() once, usbh_stack_poll() from the main loop.
*/
#include <stdio.h>
#include <stdarg.h>
#include <string.h>
#include "tusb.h"
#include "host/hub.h"
#include "host/hcd.h"
#include "../hid.h"
#include "../hidparser.h"
#include "../debug.h"
#include "usbh.h"
#include <FreeRTOS.h>
#include <task.h>

#define MAX_HID_DEVICES CFG_TUH_HID

static struct {
  uint8_t dev_addr;                     /* 0xff: free */
  uint8_t instance;
  uint16_t vid, pid;
  uint32_t reports;
  hid_state_t state;
  hid_report_t rep;
} hid_device[MAX_HID_DEVICES];

static int stack_up, stack_paused;
unsigned usbh_tu_asserts;                /* failed TinyUSB assertions since start */

void usbh_tu_assert_failed(void) { usbh_tu_asserts++; }

void hcd_usbh_task(void);
void hcd_usbh_stats(unsigned *xact, unsigned *nak, unsigned *err, unsigned *open);
void hcd_usbh_print_failures(void);
int  hcd_usbh_connected(void);
void usbh_log(const char *fmt, ...);

uint32_t tusb_time_millis_api(void) { return (uint32_t)xTaskGetTickCount(); }

/* the map of a known gamepad (usb_controller_maps.h), as in rp2040/mcu_hw.c */
static const UsbGamepadMap *find_usb_gamepad_map(uint16_t vid, uint16_t pid, int version_optional) {
  const UsbGamepadMap *fallback = NULL;
  for(size_t i = 0; i < kUsbGamepadMapsCount; i++) {
    const UsbGamepadMap *m = &kUsbGamepadMaps[i];
    if(m->vid == vid && m->pid == pid) {
      if(version_optional >= 0) {
        if(m->version == (uint16_t)version_optional) return m;
      } else if(!fallback) fallback = m;
    }
  }
  return fallback;
}

static const char *type_name(int t) {
  static const char *n[] = { "none", "mouse", "keyboard", "joystick", "consumer" };
  return (t >= 0 && t <= 4) ? n[t] : "?";
}

void tuh_hid_mount_cb(uint8_t dev_addr, uint8_t instance, uint8_t const *desc_report, uint16_t desc_len) {
  uint16_t vid = 0, pid = 0;
  int idx;
  tuh_vid_pid_get(dev_addr, &vid, &pid);
  for(idx = 0; idx < MAX_HID_DEVICES && hid_device[idx].dev_addr != 0xff; idx++) ;
  if(idx == MAX_HID_DEVICES) {
    usb_debugf("[%u] %04x:%04x interface %u: no free HID entry", dev_addr, vid, pid, instance);
  } else if(!desc_report || !desc_len) {
    usb_debugf("[%u] %04x:%04x interface %u: no report descriptor, ignored", dev_addr, vid, pid, instance);
  } else {
    memset(&hid_device[idx], 0, sizeof(hid_device[idx]));
    hid_device[idx].dev_addr = 0xff;
    if(parse_report_descriptor(desc_report, desc_len, &hid_device[idx].rep, NULL)) {
      hid_device[idx].dev_addr = dev_addr;
      hid_device[idx].instance = instance;
      hid_device[idx].vid = vid; hid_device[idx].pid = pid;
      if(hid_device[idx].rep.type == REPORT_TYPE_JOYSTICK) {
        const UsbGamepadMap *map = find_usb_gamepad_map(vid, pid, -1);
        hid_device[idx].state.joystick.js_index = hid_allocate_joystick();
        hid_device[idx].rep.map = map;
        hid_device[idx].rep.map_found = map != NULL;
        hid_device[idx].rep.map_checked = 1;
      }
      usb_debugf("[%u] %04x:%04x interface %u: %s (report descriptor %u bytes, protocol %u)", dev_addr, vid, pid,
                 instance, type_name(hid_device[idx].rep.type), desc_len, tuh_hid_interface_protocol(dev_addr, instance));
    } else
      usb_debugf("[%u] %04x:%04x interface %u: nothing usable in its report descriptor (%u bytes)", dev_addr, vid, pid, instance, desc_len);
  }
  /* reports are asked for even if nobody takes them, so the endpoint does not stay armed in the device */
  if(!tuh_hid_receive_report(dev_addr, instance))
    usb_debugf("[%u] interface %u: cannot ask for reports", dev_addr, instance);
}

void tuh_hid_umount_cb(uint8_t dev_addr, uint8_t instance) {
  usb_debugf("[%u] interface %u gone", dev_addr, instance);
  for(int idx = 0; idx < MAX_HID_DEVICES; idx++)
    if(hid_device[idx].dev_addr == dev_addr && hid_device[idx].instance == instance) {
      if(hid_device[idx].rep.type == REPORT_TYPE_KEYBOARD) {      /* let go of every key it held */
        unsigned char none[8] = { 0 };
        kbd_parse(&hid_device[idx].rep, &hid_device[idx].state.kbd, none, 8);
      }
      if(hid_device[idx].rep.type == REPORT_TYPE_JOYSTICK)
        hid_release_joystick(hid_device[idx].state.joystick.js_index);
      hid_device[idx].dev_addr = 0xff;
    }
}

void tuh_hid_report_received_cb(uint8_t dev_addr, uint8_t instance, uint8_t const *report, uint16_t len) {
  for(int idx = 0; idx < MAX_HID_DEVICES; idx++)
    if(hid_device[idx].dev_addr == dev_addr && hid_device[idx].instance == instance) {
      hid_device[idx].reports++;
      hid_parse(&hid_device[idx].rep, &hid_device[idx].state, report, len);
    }
  if(report && !tuh_hid_receive_report(dev_addr, instance))
    usb_debugf("[%u] interface %u: cannot ask for the next report", dev_addr, instance);
}

void tuh_mount_cb(uint8_t daddr) {
  uint16_t vid = 0, pid = 0;
  tuh_vid_pid_get(daddr, &vid, &pid);
  usb_debugf("[%u] %04x:%04x mounted (%s speed)", daddr, vid, pid, tuh_speed_get(daddr) == TUSB_SPEED_LOW ? "low" : "full");
  usbh_log("[%u] %04x:%04x mounted", daddr, vid, pid);
}

void tuh_umount_cb(uint8_t daddr) { usb_debugf("[%u] removed", daddr); usbh_log("[%u] removed", daddr); }

/* ---------------- event log ---------------- */
#define LOG_N 48
static struct { uint32_t ms; char txt[60]; } logbuf[LOG_N];
static unsigned logn;

void usbh_log(const char *fmt, ...) {
  va_list ap;
  va_start(ap, fmt);
  logbuf[logn % LOG_N].ms = tusb_time_millis_api();
  vsnprintf(logbuf[logn % LOG_N].txt, sizeof(logbuf[0].txt), fmt, ap);
  va_end(ap);
  logn++;
}

void usbh_log_print(void) {
  unsigned n = logn < LOG_N ? logn : LOG_N;
  printf("USB host log (%u event%s, the last %u):\r\n", logn, logn == 1 ? "" : "s", n);
  for(unsigned i = 0; i < n; i++) {
    unsigned k = (logn - n + i) % LOG_N;
    printf("  %7lu.%03lu s  %s\r\n", (unsigned long)(logbuf[k].ms / 1000), (unsigned long)(logbuf[k].ms % 1000), logbuf[k].txt);
  }
}

/* ---------------- devices that are plugged in but were never set up ----------------
   TinyUSB tries an enumeration once (each control transfer three times, each transaction
   three times in hcd_usbh.c). If that fails the device stays dead until somebody unplugs it:
   seen with a keyboard dongle that ignores SETUPs for a while and with a DualShock 4 that
   answers with broken packets while it restarts itself. So every hub port, and the root
   port, is looked at in turn: a port that has had a device for WD_GRACE_MS without any
   device mounted on it gets a new attach event, up to WD_TRIES times per plug-in. */
#define WD_PERIOD_MS 500
#define WD_GRACE_MS  5000
#define WD_TRIES     5
#define WD_PORTS     7

static struct { uint32_t since; uint8_t tries; } wd[CFG_TUH_HUB][WD_PORTS], wd_root;
static uint8_t wd_ports[CFG_TUH_HUB];           /* ports each hub has (found by asking), 0 = not known */
static uint8_t wd_hub, wd_port = 1, wd_busy;
static uint32_t wd_ms;
unsigned usbh_wd_retries;

static int mounted_at(uint8_t hub, uint8_t port) {
  tuh_bus_info_t bi;
  for(uint8_t a = 1; a <= CFG_TUH_DEVICE_MAX + CFG_TUH_HUB; a++)
    if(tuh_mounted(a) && tuh_bus_info_get(a, &bi) && bi.hub_addr == hub && (hub == 0 || bi.hub_port == port)) return 1;
  return 0;
}

static void wd_port_cb(tuh_xfer_t *x) {
  uint8_t hub = (uint8_t)(x->user_data >> 8), port = (uint8_t)x->user_data, h = (uint8_t)(hub - CFG_TUH_DEVICE_MAX - 1);
  hub_port_status_response_t st;
  uint32_t now = tusb_time_millis_api();
  wd_busy = 0;
  if(h >= CFG_TUH_HUB || port < 1 || port > WD_PORTS) return;
  if(x->result != XFER_RESULT_SUCCESS) {          /* no such port: the hub has fewer */
    if(x->result == XFER_RESULT_STALLED && port > 1) wd_ports[h] = (uint8_t)(port - 1);
    return;
  }
  if(!hub_port_get_status_local(hub, port, &st)) return;
  if(!st.status.connection) { wd[h][port - 1].since = 0; wd[h][port - 1].tries = 0; return; }
  if(mounted_at(hub, port)) { wd[h][port - 1].since = 0; return; }
  if(!wd[h][port - 1].since) { wd[h][port - 1].since = now | 1; return; }
  if((uint32_t)(now - wd[h][port - 1].since) < WD_GRACE_MS || wd[h][port - 1].tries >= WD_TRIES) return;
  wd[h][port - 1].tries++; wd[h][port - 1].since = now | 1;
  usbh_wd_retries++;
  usbh_log("hub [%u] port %u: device there but not set up, try %u", hub, port, wd[h][port - 1].tries);
  hcd_event_t ev = { .rhport = 0, .event_id = HCD_EVENT_DEVICE_ATTACH, .connection = { .hub_addr = hub, .hub_port = port } };
  hcd_event_handler(&ev, false);
}

static void wd_task(void) {
  uint32_t now = tusb_time_millis_api();
  if((uint32_t)(now - wd_ms) < WD_PERIOD_MS) return;
  wd_ms = now;
  /* the root port */
  if(!hcd_usbh_connected()) { wd_root.since = 0; wd_root.tries = 0; }
  else if(mounted_at(0, 0)) wd_root.since = 0;
  else if(!wd_root.since) wd_root.since = now | 1;
  else if((uint32_t)(now - wd_root.since) >= WD_GRACE_MS && wd_root.tries < WD_TRIES) {
    wd_root.tries++; wd_root.since = now | 1;
    usbh_wd_retries++;
    usbh_log("root port: device there but not set up, try %u", wd_root.tries);
    hcd_event_device_attach(0, false);
  }
  /* one port of one hub per turn */
  if(wd_busy) return;
  for(int k = 0; k < CFG_TUH_HUB; k++) {
    uint8_t h = (uint8_t)((wd_hub + k) % CFG_TUH_HUB), hub = (uint8_t)(CFG_TUH_DEVICE_MAX + 1 + h);
    if(!tuh_mounted(hub)) { wd_ports[h] = 0; memset(wd[h], 0, sizeof(wd[h])); continue; }
    if(h != wd_hub) { wd_hub = h; wd_port = 1; }
    if(hub_port_get_status(hub, wd_port, NULL, wd_port_cb, ((uintptr_t)hub << 8) | wd_port)) wd_busy = 1;
    wd_port++;
    if(wd_port > (wd_ports[h] ? wd_ports[h] : WD_PORTS)) { wd_port = 1; wd_hub = (uint8_t)((h + 1) % CFG_TUH_HUB); }
    return;
  }
}

/* ---------------- start, main loop, console ---------------- */
int usbh_stack_init(void) {
  struct usbh_state s;
  for(int i = 0; i < MAX_HID_DEVICES; i++) hid_device[i].dev_addr = 0xff;
  if(!usbh_status(&s, NULL)) {
    printf("USB host: this core has no host engine, the stack stays off\r\n");
    return 0;
  }
  tusb_rhport_init_t init = { .role = TUSB_ROLE_HOST, .speed = TUSB_SPEED_FULL };
  tuh_hid_set_default_protocol(HID_PROTOCOL_REPORT);
  stack_up = tusb_init(0, &init) ? 1 : 0;
  printf("USB host: engine found, stack %s (TinyUSB, hubs, HID)\r\n", stack_up ? "started" : "FAILED to start");
  return stack_up;
}

void usbh_stack_poll(void) {
  if(!stack_up || stack_paused) return;
  hcd_usbh_task();
  tuh_task();
  wd_task();
}

/* the console's raw "uh" commands need the engine to themselves */
void usbh_stack_pause(int on) { stack_paused = on; }
int usbh_stack_running(void) { return stack_up && !stack_paused; }

void usbh_stack_status(void) {
  unsigned x, n, e, o;
  if(!stack_up) { printf("USB host stack: not running\r\n"); return; }
  hcd_usbh_stats(&x, &n, &e, &o);
  printf("USB host stack: %s, %u transactions, %u NAK, %u failed, %u endpoints open\r\n",
         stack_paused ? "PAUSED (uh stack on)" : "running", x, n, e, o);
  hcd_usbh_print_failures();
  if(usbh_wd_retries) printf("  %u time(s) a device that was plugged in but not set up was tried again ('uh log')\r\n", usbh_wd_retries);
  if(usbh_tu_asserts) printf("  %u assertion(s) failed inside TinyUSB (it gave up on something and went on)\r\n", usbh_tu_asserts);
  for(int a = 1; a <= CFG_TUH_DEVICE_MAX + CFG_TUH_HUB; a++) {
    uint16_t vid = 0, pid = 0;
    tuh_bus_info_t bi;
    if(!tuh_mounted((uint8_t)a) || !tuh_vid_pid_get((uint8_t)a, &vid, &pid)) continue;
    tuh_bus_info_get((uint8_t)a, &bi);
    printf("  [%d] %04x:%04x %s speed", a, vid, pid, bi.speed == TUSB_SPEED_LOW ? "low" : "full");
    if(bi.hub_addr) printf(", hub [%u] port %u", bi.hub_addr, bi.hub_port);
    printf("%s\r\n", a > CFG_TUH_DEVICE_MAX ? ", hub" : "");
    for(int i = 0; i < MAX_HID_DEVICES; i++)
      if(hid_device[i].dev_addr == a)
        printf("      interface %u: %s, %lu reports\r\n", hid_device[i].instance, type_name(hid_device[i].rep.type),
               (unsigned long)hid_device[i].reports);
  }
}
