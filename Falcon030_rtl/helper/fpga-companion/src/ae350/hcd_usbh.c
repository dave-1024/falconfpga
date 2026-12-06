/*
  hcd_usbh.c - TinyUSB host controller driver for the fabric USB host engine
  (hdl/usbh/usbh_sie.v, reached through usbh.c).

  The engine does one transaction per request, so the transfers TinyUSB asks for
  are run here, one transaction at a time, from hcd_usbh_task() in the main loop:
   - a transfer is cut into packets of the endpoint's size, with the data toggle
     kept per endpoint;
   - NAK means "ask again": control and bulk at once, an interrupt endpoint after
     its interval (never faster than USBH_MIN_INTERVAL_MS: every poll is a few
     companion-link frames);
   - no answer or a bad packet is tried three times, then the transfer fails;
   - a device that is low-speed behind a full-speed hub gets USBH_F_LS (PRE).
  There are no interrupts: every event is given to TinyUSB from the main loop.
*/
#include <stdio.h>
#include <string.h>
#include "tusb.h"
#include "host/hcd.h"
#include "usbh.h"

#define EP_MAX                48
#define USBH_MIN_INTERVAL_MS  8
#define PORT_POLL_MS          4
#define TRIES                 3
#define FAIL_BACKOFF_MS        100
#define BUDGET                6          /* transactions per hcd_usbh_task() call */

typedef struct {
  uint8_t  used, daddr, epnum, type, toggle, interval;
  uint16_t mps;
  /* the transfer in hand */
  uint8_t  active, is_setup, in, errors, addr_now;
  uint8_t *buf;
  uint16_t len, done;
  uint32_t due;                          /* not before this millisecond */
  uint32_t next_poll;                    /* interrupt endpoints: earliest next transaction */
  uint32_t logged;                       /* when a failure of this endpoint was last put in the log */
  uint8_t  setup[8];
} ep_t;

static ep_t eps[EP_MAX];
static uint8_t conn, root_ls, present, rr;
static uint32_t port_ms;
static unsigned stat_xact, stat_nak, stat_err;
/* failures by kind (index: engine result 2..5, 6 = engine gone, 0 = repeated IN packet dropped)
   and the last few, for the console */
static unsigned stat_kind[7];
static struct { uint32_t ms; uint8_t daddr, ep, res, xact; } stat_last[8];
static unsigned stat_lastn;

void usbh_log(const char *fmt, ...);
int hcd_usbh_connected(void) { return conn; }

static ep_t *ep_find(uint8_t daddr, uint8_t ep_addr) {
  uint8_t num = ep_addr & 0x0F;
  for(int i = 0; i < EP_MAX; i++) {
    ep_t *e = &eps[i];
    if(!e->used || e->daddr != daddr || e->epnum != num) continue;
    if(num == 0 || e->in == (ep_addr >> 7)) return e;
  }
  return NULL;
}

/* ---------------- controller ---------------- */
bool hcd_init(uint8_t rhport, const tusb_rhport_init_t *rh_init) {
  struct usbh_state s;
  (void)rhport; (void)rh_init;
  memset(eps, 0, sizeof(eps));
  conn = 0; port_ms = 0;
  present = (uint8_t)usbh_status(&s, NULL);
  if(present) usbh_ctrl(0, 0);
  return present;
}

void hcd_int_enable(uint8_t rhport) { (void)rhport; }
void hcd_int_disable(uint8_t rhport) { (void)rhport; }
void hcd_int_handler(uint8_t rhport, bool in_isr) { (void)rhport; (void)in_isr; }
uint32_t hcd_frame_number(uint8_t rhport) { (void)rhport; return tusb_time_millis_api(); }

/* ---------------- port ---------------- */
bool hcd_port_connect_status(uint8_t rhport) {
  struct usbh_state s;
  (void)rhport;
  if(!usbh_status(&s, NULL)) return false;
  root_ls = s.ls;
  return s.conn;
}

void hcd_port_reset(uint8_t rhport) { (void)rhport; usbh_ctrl(1, 0); }
void hcd_port_reset_end(uint8_t rhport) { (void)rhport; usbh_ctrl(0, 1); }

tusb_speed_t hcd_port_speed_get(uint8_t rhport) {
  struct usbh_state s;
  (void)rhport;
  if(usbh_status(&s, NULL)) root_ls = s.ls;
  return root_ls ? TUSB_SPEED_LOW : TUSB_SPEED_FULL;
}

void hcd_device_close(uint8_t rhport, uint8_t dev_addr) {
  (void)rhport;
  for(int i = 0; i < EP_MAX; i++)
    if(eps[i].used && eps[i].daddr == dev_addr) eps[i].used = 0;
}

/* ---------------- endpoints ---------------- */
bool hcd_edpt_open(uint8_t rhport, uint8_t daddr, tusb_desc_endpoint_t const *d) {
  (void)rhport;
  ep_t *e = ep_find(daddr, d->bEndpointAddress);
  if(!e) {
    for(int i = 0; i < EP_MAX && !e; i++) if(!eps[i].used) e = &eps[i];
    if(!e) return false;
    memset(e, 0, sizeof(*e));
    e->used = 1; e->daddr = daddr;
    e->epnum = d->bEndpointAddress & 0x0F;
    e->in = d->bEndpointAddress >> 7;
  }
  e->type = d->bmAttributes.xfer;
  e->mps = tu_edpt_packet_size(d);
  if(e->mps == 0 || e->mps > 64) e->mps = 64;
  e->interval = d->bInterval;
  return true;
}

bool hcd_edpt_close(uint8_t rhport, uint8_t daddr, uint8_t ep_addr) {
  (void)rhport;
  ep_t *e = ep_find(daddr, ep_addr);
  if(e) e->used = 0;
  return true;
}

bool hcd_setup_send(uint8_t rhport, uint8_t daddr, uint8_t const setup[8]) {
  (void)rhport;
  ep_t *e = ep_find(daddr, 0);
  if(!e) return false;
  memcpy(e->setup, setup, 8);
  e->active = 1; e->is_setup = 1; e->errors = 0; e->addr_now = 0;
  e->due = tusb_time_millis_api();
  return true;
}

bool hcd_edpt_xfer(uint8_t rhport, uint8_t daddr, uint8_t ep_addr, uint8_t *buffer, uint16_t buflen) {
  (void)rhport;
  ep_t *e = ep_find(daddr, ep_addr);
  uint32_t now = tusb_time_millis_api();
  if(!e) return false;
  e->buf = buffer; e->len = buflen; e->done = 0;
  e->is_setup = 0; e->errors = 0; e->addr_now = ep_addr;
  if(e->epnum == 0) {
    /* control: the data stage starts with DATA1 and alternates, the status stage (the other
       direction, or the only one if the request has no data) is always DATA1 */
    uint8_t data_in = e->setup[0] >> 7, has_data = (e->setup[6] | e->setup[7]) != 0;
    e->in = ep_addr >> 7;
    if(!has_data || e->in != data_in) e->toggle = 1;
    e->due = now;
  } else {
    e->due = ((int32_t)(e->next_poll - now) > 0) ? e->next_poll : now;
  }
  e->active = 1;
  return true;
}

bool hcd_edpt_abort_xfer(uint8_t rhport, uint8_t dev_addr, uint8_t ep_addr) {
  (void)rhport;
  ep_t *e = ep_find(dev_addr, ep_addr);
  if(!e || !e->active) return false;
  e->active = 0;
  return true;
}

bool hcd_edpt_clear_stall(uint8_t rhport, uint8_t dev_addr, uint8_t ep_addr) {
  (void)rhport;
  ep_t *e = ep_find(dev_addr, ep_addr);
  if(e) e->toggle = 0;
  return true;
}

/* ---------------- the work ---------------- */
static void finish(ep_t *e, xfer_result_t res) {
  e->active = 0;
  hcd_event_xfer_complete(e->daddr, e->addr_now, e->done, res, false);
}

/* the engine's answer was not OK and not NAK */
static void failed(ep_t *e, int r, uint32_t now) {
  stat_err++;
  stat_kind[(r >= 2 && r <= 5) ? r : 6]++;
  stat_last[stat_lastn % 8].ms = now; stat_last[stat_lastn % 8].daddr = e->daddr;
  stat_last[stat_lastn % 8].ep = (uint8_t)(e->epnum | (e->in << 7));
  stat_last[stat_lastn % 8].res = (uint8_t)((r >= 2 && r <= 5) ? r : 6);
  stat_last[stat_lastn % 8].xact = e->is_setup ? 0 : e->in ? 2 : 1;
  stat_lastn++;
  if(r == USBH_R_STALL) { finish(e, XFER_RESULT_STALLED); return; }
  if(r < 0 || ++e->errors >= TRIES) {
    /* a device that went away without a word (a DualShock 4 does it once after power-up): its
       driver asks again at once, and would do so a hundred times before the hub reports the
       port. Leave such an endpoint alone for a while. */
    if(e->type == TUSB_XFER_INTERRUPT) e->next_poll = now + FAIL_BACKOFF_MS;
    if((uint32_t)(now - e->logged) > 2000 || !e->logged) {      /* not every repeat of the same story */
      static const char *kn[7] = { "", "", "STALL", "no answer", "bad packet", "babble", "engine gone" };
      e->logged = now | 1;
      usbh_log("[%u] endpoint %02x %s: %s", e->daddr, e->epnum | (e->in << 7),
               e->is_setup ? "SETUP" : e->in ? "IN" : "OUT", kn[(r >= 2 && r <= 5) ? r : 6]);
    }
    finish(e, XFER_RESULT_FAILED);
    return;
  }
  e->due = now + 1;
}

static void one(ep_t *e, uint32_t now) {
  tuh_bus_info_t bi;
  unsigned char pkt[64];
  int flags = 0, r, n = 0, d1 = 0;
  uint32_t gap = (e->type == TUSB_XFER_INTERRUPT)
                 ? (e->interval > USBH_MIN_INTERVAL_MS ? e->interval : USBH_MIN_INTERVAL_MS) : 0;
  if(tuh_bus_info_get(e->daddr, &bi) && bi.speed == TUSB_SPEED_LOW && !root_ls) flags = USBH_F_LS;
  stat_xact++;
  e->next_poll = now + gap;
  if(e->is_setup) {
    r = usbh_xfer(USBH_SETUP, e->daddr, 0, flags, e->setup, 8, NULL, NULL, NULL);
    if(r == USBH_R_OK) { e->toggle = 1; e->done = 8; finish(e, XFER_RESULT_SUCCESS); }
    else failed(e, r, now);
  } else if(e->in) {
    r = usbh_xfer(USBH_IN, e->daddr, e->epnum, flags, NULL, 0, pkt, &n, &d1);
    if(r == USBH_R_OK) {
      e->errors = 0;
      if(d1 != e->toggle) { stat_kind[0]++; return; }   /* a repeat of what we have: ACKed, dropped */
      e->toggle ^= 1;
      int room = e->len - e->done, take = n < room ? n : room;
      if(take > 0) memcpy(e->buf + e->done, pkt, (size_t)take);
      e->done = (uint16_t)(e->done + take);
      if(n < e->mps || e->done >= e->len) finish(e, XFER_RESULT_SUCCESS);
    } else if(r == USBH_R_NAK) {
      stat_nak++;
      e->due = now + (gap ? gap : 1);
    } else failed(e, r, now);
  } else {
    n = e->len - e->done;
    if(n > e->mps) n = e->mps;
    r = usbh_xfer(USBH_OUT, e->daddr, e->epnum, flags | (e->toggle ? USBH_F_DATA1 : 0),
                  e->buf + e->done, n, NULL, NULL, NULL);
    if(r == USBH_R_OK) {
      e->errors = 0;
      e->toggle ^= 1;
      e->done = (uint16_t)(e->done + n);
      if(e->done >= e->len) finish(e, XFER_RESULT_SUCCESS);
    } else if(r == USBH_R_NAK) {
      stat_nak++;
      e->due = now + (gap ? gap : 1);
    } else failed(e, r, now);
  }
}

/* call from the main loop, with tuh_task() */
void hcd_usbh_task(void) {
  struct usbh_state s;
  uint32_t now = tusb_time_millis_api();
  int budget = BUDGET;
  if(!present) return;
  if((uint32_t)(now - port_ms) >= PORT_POLL_MS) {
    port_ms = now;
    if(!usbh_status(&s, NULL)) return;
    root_ls = s.ls;
    if(s.conn != conn) {
      conn = s.conn;
      usbh_log(conn ? "root port: device attached (%s speed)" : "root port: device gone", root_ls ? "low" : "full");
      if(conn) hcd_event_device_attach(0, false);
      else {
        usbh_ctrl(0, 0);                           /* no SOF for an empty port */
        hcd_event_device_remove(0, false);
      }
    }
  }
  if(!conn) return;
  /* control endpoints first, then the others; start after the endpoint served last */
  for(int pass = 0; pass < 2 && budget; pass++)
    for(int k = 0; k < EP_MAX && budget; k++) {
      ep_t *e = &eps[(rr + 1 + k) % EP_MAX];
      if(!e->used || !e->active || (pass == 0) != (e->epnum == 0)) continue;
      if((int32_t)(now - e->due) < 0) continue;
      one(e, now);
      rr = (uint8_t)(e - eps);
      budget--;
    }
}

void hcd_usbh_stats(unsigned *xact, unsigned *nak, unsigned *err, unsigned *open) {
  unsigned n = 0;
  for(int i = 0; i < EP_MAX; i++) n += eps[i].used;
  *xact = stat_xact; *nak = stat_nak; *err = stat_err; *open = n;
}

void hcd_usbh_print_failures(void) {
  static const char *kn[7] = { "repeated IN dropped", "?", "STALL", "TIMEOUT", "ERROR", "BABBLE", "engine gone" };
  static const char *xn[3] = { "SETUP", "OUT", "IN" };
  printf("  failures: %u TIMEOUT, %u ERROR (bad CRC / PID), %u BABBLE, %u STALL, %u engine gone; %u repeated IN packets dropped\r\n",
         stat_kind[3], stat_kind[4], stat_kind[5], stat_kind[2], stat_kind[6], stat_kind[0]);
  unsigned n = stat_lastn < 8 ? stat_lastn : 8;
  for(unsigned i = 0; i < n; i++) {
    unsigned k = (stat_lastn - n + i) % 8;
    printf("    at %lu ms: [%u] endpoint %02x %s: %s\r\n", (unsigned long)stat_last[k].ms, stat_last[k].daddr,
           stat_last[k].ep, xn[stat_last[k].xact], kn[stat_last[k].res]);
  }
}
