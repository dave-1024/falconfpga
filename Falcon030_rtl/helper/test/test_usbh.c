/*
  test_usbh.c - native test of the helper's USB host stack: TinyUSB, the host controller
  driver (ae350/hcd_usbh.c) and the HID glue (ae350/usbh_hid.c) with FPGA-Companion's real
  hid.c / hidparser.c, against emulated devices (usbh_emu.c) made from captures of the real
  ones. Build and run with run.sh. What hid.c would send to the core (keyboard, mouse and
  joystick events on the HID target) is caught here and counted.
*/
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdbool.h>
#include "tusb.h"
#include "usbh.h"
#include "usbh_emu.h"
#include <FreeRTOS.h>

int  usbh_stack_init(void);
void usbh_stack_poll(void);
void usbh_stack_status(void);
void hcd_usbh_stats(unsigned *xact, unsigned *nak, unsigned *err, unsigned *open);

/* ---------------- what the companion sends to the core ---------------- */
static unsigned char spi[16];
static int spin;
static int ev_kbd, ev_mouse, ev_joy, mouse_dx, mouse_dy;
void mcu_hw_spi_begin(void) { spin = 0; }
unsigned char mcu_hw_spi_tx_u08(unsigned char b) { if(spin < 16) spi[spin] = b; spin++; return 0; }
void mcu_hw_spi_end(void) {
  if(spin >= 3 && spi[0] == 1) {
    if(spi[1] == 1) ev_kbd++;
    if(spi[1] == 2 && spin >= 5) { ev_mouse++; mouse_dx += (signed char)spi[3]; mouse_dy += (signed char)spi[4]; }
    if(spi[1] == 3) ev_joy++;
  }
}

TickType_t xTaskGetTickCount(void) { return emu_ms; }
void vTaskDelay(TickType_t t) { emu_ms += t; }

/* ---------------- test frame ---------------- */
static int fails, checks;
static const char *DIR = "devices";
#define CHECK(c, ...) do { checks++; if(!(c)) { fails++; printf("  FAIL: "); printf(__VA_ARGS__); printf("\n"); } } while(0)

static void run(int ms) {
  for(int i = 0; i < ms; i++) {
    emu_ms++;
    for(int k = 0; k < 3; k++) usbh_stack_poll();
  }
}

static edev_t *load(const char *name) {
  char p[256];
  snprintf(p, sizeof(p), "%s/%s.txt", DIR, name);
  return emu_load(p);
}

static int mounted_count(void) {
  int n = 0;
  for(int a = 1; a <= CFG_TUH_DEVICE_MAX + CFG_TUH_HUB; a++) n += tuh_mounted((uint8_t)a);
  return n;
}

static int reports_left(edev_t *d) {
  int n = 0;
  for(int e = 1; e < 16; e++) n += d->in[e].n - d->in[e].pos;
  return n;
}

static void rewind_reports(edev_t *d) {
  for(int e = 1; e < 16; e++) { d->in[e].pos = 0; d->in[e].polls = 0; }
}

static void events_reset(void) { ev_kbd = ev_mouse = ev_joy = mouse_dx = mouse_dy = 0; }

static void no_leftovers(const char *what) {
  unsigned x, n, e, o;
  hcd_usbh_stats(&x, &n, &e, &o);
  CHECK(mounted_count() == 0, "%s: %d device(s) still mounted after everything was unplugged", what, mounted_count());
  CHECK(o == 0, "%s: %u endpoint(s) still open in the controller driver", what, o);
}

/* a device alone on the port: enumerated, every recorded report fetched, events reach hid.c */
static void single(const char *name, char kind, int quirk_setups, int quirk_naks) {
  edev_t *d = load(name);
  int e0 = emu_errors;
  printf("== %s on the port%s%s\n", name, quirk_setups ? ", ignores the first SETUP" : "", quirk_naks ? ", NAKs control data" : "");
  d->quirk_ignore_setups = quirk_setups; d->quirk_ctl_naks = quirk_naks;
  events_reset();
  emu_attach_root(d);
  run(7000);
  CHECK(d->configured, "not configured");
  CHECK(mounted_count() == 1, "%d devices mounted, want 1", mounted_count());
  CHECK(reports_left(d) == 0, "%d recorded report(s) never fetched", reports_left(d));
  if(kind == 'm') CHECK(ev_mouse > 0, "no mouse event reached hid.c");
  if(kind == 'k') CHECK(ev_kbd > 0, "no keyboard event reached hid.c");
  if(kind == 'j') CHECK(ev_joy > 0, "no joystick event reached hid.c");
  printf("   events: keyboard %d, mouse %d (dx %d dy %d), joystick %d\n", ev_kbd, ev_mouse, mouse_dx, mouse_dy, ev_joy);
  if(!strcmp(name, "01_mouse_ls")) {      /* buttons, dx, dy, wheel: what reaches the core is what the mouse sent */
    int sx = 0, sy = 0;
    for(int i = 0; i < d->in[1].n; i++) { sx += (signed char)d->in[1].data[i][1]; sy += (signed char)d->in[1].data[i][2]; }
    CHECK(sx == mouse_dx && sy == mouse_dy, "mouse movement: the reports add up to dx %d dy %d, hid.c sent dx %d dy %d", sx, sy, mouse_dx, mouse_dy);
  }
  emu_detach_root();
  run(800);
  no_leftovers(name);
  CHECK(emu_errors == e0, "%d protocol error(s) seen by the device side", emu_errors - e0);
  free(d);
}

/* four devices behind a hub, then one swapped while the others keep working */
static void hub_test(void) {
  edev_t *hub = emu_hub(), *m = load("01_mouse_ls"), *k = load("04_kbd_fs"), *c = load("05_combo_fs"), *p = load("07_pad_fs");
  edev_t *k2 = load("02_kbd_ls");
  int e0 = emu_errors;
  printf("== hub with a low-speed mouse, a full-speed keyboard, a combo dongle and a DualShock 4\n");
  k->quirk_ignore_setups = 1;
  events_reset();
  emu_hub_attach(hub, 0, c); emu_hub_attach(hub, 1, p); emu_hub_attach(hub, 2, m); emu_hub_attach(hub, 3, k);
  emu_attach_root(hub);
  run(12000);
  usbh_stack_status();
  CHECK(mounted_count() == 5, "%d devices mounted, want 5 (hub + 4)", mounted_count());
  CHECK(m->configured && k->configured && c->configured && p->configured, "not every device configured");
  CHECK(reports_left(m) + reports_left(k) + reports_left(c) + reports_left(p) == 0, "reports never fetched: mouse %d, keyboard %d, combo %d, pad %d",
        reports_left(m), reports_left(k), reports_left(c), reports_left(p));
  CHECK(ev_mouse > 0 && ev_kbd > 0 && ev_joy > 0, "events missing: keyboard %d, mouse %d, joystick %d", ev_kbd, ev_mouse, ev_joy);
  printf("   events: keyboard %d, mouse %d, joystick %d\n", ev_kbd, ev_mouse, ev_joy);

  printf("== unplug the mouse from the hub, plug a low-speed keyboard into its port\n");
  events_reset();
  emu_hub_detach(hub, 2);
  run(600);
  CHECK(mounted_count() == 4, "%d devices mounted after the unplug, want 4", mounted_count());
  k2->quirk_ctl_naks = 3;
  emu_hub_attach(hub, 2, k2);
  rewind_reports(c);
  run(6000);
  CHECK(mounted_count() == 5, "%d devices mounted after the plug, want 5", mounted_count());
  CHECK(k2->configured && reports_left(k2) == 0, "new keyboard: configured %d, %d report(s) left", k2->configured, reports_left(k2));
  CHECK(reports_left(c) == 0, "combo dongle stopped being polled: %d report(s) left", reports_left(c));
  CHECK(ev_kbd > 0, "no keyboard event from the new keyboard");

  printf("== unplug the hub\n");
  emu_detach_root();
  run(800);
  no_leftovers("hub");
  CHECK(emu_errors == e0, "%d protocol error(s) seen by the device side", emu_errors - e0);
}

/* the device goes away in the middle of its enumeration, then comes back */
static void flaky(void) {
  edev_t *d = load("03_mouse_fs");
  int e0 = emu_errors;
  printf("== device unplugged during enumeration, at different moments\n");
  for(int t = 100; t <= 400; t += 23) {
    emu_attach_root(d);
    run(t);
    emu_detach_root();
    run(700);
    no_leftovers("unplug during enumeration");
  }
  rewind_reports(d);
  emu_attach_root(d);
  run(7000);
  CHECK(d->configured && reports_left(d) == 0, "after all that, the device does not work: configured %d, %d report(s) left", d->configured, reports_left(d));
  emu_detach_root();
  run(800);
  no_leftovers("flaky");
  CHECK(emu_errors == e0, "%d protocol error(s) seen by the device side", emu_errors - e0);
}

/* a device that does not answer during its first enumeration at all: TinyUSB gives up, the
   port check in usbh_hid.c must bring it in a few seconds later. On the port and behind a hub. */
static void deaf(void) {
  extern unsigned usbh_wd_retries;
  edev_t *d = load("04_kbd_fs"), *hub = emu_hub(), *m = load("01_mouse_ls"), *k = load("02_kbd_ls");
  int e0 = emu_errors;
  unsigned w0 = usbh_wd_retries;
  printf("== device that stays silent through its first enumeration, on the port\n");
  d->quirk_deaf_setups = 12;
  emu_attach_root(d);
  run(2000);
  CHECK(mounted_count() == 0, "a deaf device was mounted");
  run(16000);
  CHECK(d->configured && mounted_count() == 1, "the device was not brought in later: configured %d, %d mounted", d->configured, mounted_count());
  CHECK(usbh_wd_retries > w0, "no retry was counted");
  CHECK(reports_left(d) == 0, "%d report(s) never fetched", reports_left(d));
  emu_detach_root();
  run(800);
  no_leftovers("deaf on the port");

  printf("== the same behind a hub, next to a device that works\n");
  k->quirk_deaf_setups = 12;
  emu_hub_attach(hub, 1, m); emu_hub_attach(hub, 3, k);
  emu_attach_root(hub);
  run(3000);
  CHECK(mounted_count() == 2 && m->configured && !k->configured, "after 3 s: %d mounted, mouse %d, keyboard %d", mounted_count(), m->configured, k->configured);
  run(20000);
  CHECK(mounted_count() == 3 && k->configured, "the keyboard was not brought in later: %d mounted, configured %d", mounted_count(), k->configured);
  CHECK(reports_left(k) == 0 && reports_left(m) == 0, "reports left: keyboard %d, mouse %d", reports_left(k), reports_left(m));
  emu_detach_root();
  run(800);
  no_leftovers("deaf behind a hub");
  CHECK(emu_errors == e0, "%d protocol error(s) seen by the device side", emu_errors - e0);
}

int main(int argc, char **argv) {
  if(argc > 1) DIR = argv[1];
  CHECK(usbh_stack_init(), "stack did not start");
  const char *only = argc > 2 ? argv[2] : "";
  if(!*only || !strcmp(only, "single")) {
    single("01_mouse_ls", 'm', 0, 0);
    single("02_kbd_ls", 'k', 0, 3);
    single("03_mouse_fs", 'm', 0, 0);
    single("04_kbd_fs", 'k', 1, 0);
    single("05_combo_fs", 'm', 0, 0);
    single("06_pad_ls", 'j', 2, 0);
    single("07_pad_fs", 'j', 0, 0);
  }
  if(!*only || !strcmp(only, "hub")) hub_test();
  if(!*only || !strcmp(only, "flaky")) flaky();
  if(!*only || !strcmp(only, "deaf")) deaf();
  extern unsigned usbh_tu_asserts;
  printf("RESULT: %d checks, %d failed, %d device-side protocol errors, %u TinyUSB assertion(s) failed, %u transactions in %u ms of bus time\n",
         checks, fails, emu_errors, usbh_tu_asserts, emu_transactions, (unsigned)emu_ms);
  return (fails || emu_errors) ? 1 : 0;
}
