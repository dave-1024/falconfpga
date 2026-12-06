/*
  usbh_emu.c - the fabric USB host engine as the helper sees it (usbh_status, usbh_ctrl,
  usbh_xfer of ae350/usbh.h), with emulated devices behind it, for the native test of the
  host stack (test_usbh.c). No bits: one call is one transaction and the device answers as
  the engine would report it.

  A device comes from a file made by tools/usb/upv_device.py from a capture of the real
  thing: its descriptors answer the standard and HID requests, its recorded reports come
  out of its interrupt endpoints in order. A hub is built in (descriptors of a TI
  TUSB8041, four ports). What a device was never seen to answer gets a STALL.

  The emulator also watches the host: wrong data toggles in control transfers, a PRE that
  is missing or not wanted, transactions to a port that is not enabled. Those are counted
  in emu_errors and printed.
*/
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "usbh_emu.h"
#include "usbh.h"

int emu_errors;
uint32_t emu_ms;
unsigned emu_transactions;
static edev_t *root;
static int bus_reset, sof_on;

static void err(const char *what, edev_t *d) {
  emu_errors++;
  printf("EMU ERROR at %u ms: %s (%s)\n", (unsigned)emu_ms, what, d ? d->name : "-");
}

/* ---------------- devices ---------------- */
static int hexline(char *p, uint8_t *b, int max) {
  int n = 0;
  char *e;
  for(;;) {
    long v = strtol(p, &e, 16);
    if(e == p) break;
    if(n < max) b[n] = (uint8_t)v;
    n++; p = e;
  }
  return n;
}

edev_t *emu_load(const char *path) {
  FILE *f = fopen(path, "r");
  static char line[8192];
  if(!f) { printf("cannot open %s\n", path); exit(2); }
  edev_t *d = calloc(1, sizeof(*d));
  const char *b = strrchr(path, '/');
  snprintf(d->name, sizeof(d->name), "%s", b ? b + 1 : path);
  d->every = 3;
  while(fgets(line, sizeof(line), f)) {
    if(!strncmp(line, "speed ", 6)) d->ls = !strncmp(line + 6, "low", 3);
    else if(!strncmp(line, "dd ", 3)) hexline(line + 3, d->dd, 18);
    else if(!strncmp(line, "cfg ", 4)) d->cfglen = hexline(line + 4, d->cfg, sizeof(d->cfg));
    else if(!strncmp(line, "str ", 4)) {
      char *e; int i = (int)strtol(line + 4, &e, 10);
      if(i >= 0 && i < 8) d->strl[i] = hexline(e, d->str[i], 255);
    } else if(!strncmp(line, "rd ", 3)) {
      char *e; int i = (int)strtol(line + 3, &e, 10);
      if(i >= 0 && i < 4) d->rdlen[i] = hexline(e, d->rd[i], sizeof(d->rd[i]));
    } else if(!strncmp(line, "in ", 3)) {
      char *e; int i = (int)strtol(line + 3, &e, 10);
      if(i > 0 && i < 16 && d->in[i].n < EMU_REPORTS) {
        d->in[i].len[d->in[i].n] = (uint8_t)hexline(e, d->in[i].data[d->in[i].n], 64);
        d->in[i].n++;
      }
    }
  }
  fclose(f);
  return d;
}

edev_t *emu_hub(void) {
  static const uint8_t dd[18] = { 0x12, 0x01, 0x10, 0x02, 0x09, 0x00, 0x00, 0x40, 0x51, 0x04, 0x43, 0x80, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01 };
  static const uint8_t cfg[25] = { 0x09, 0x02, 0x19, 0x00, 0x01, 0x01, 0x00, 0xe0, 0x00, 0x09, 0x04, 0x00, 0x00, 0x01, 0x09, 0x00,
                                   0x00, 0x00, 0x07, 0x05, 0x81, 0x03, 0x01, 0x00, 0xff };
  edev_t *d = calloc(1, sizeof(*d));
  snprintf(d->name, sizeof(d->name), "hub");
  memcpy(d->dd, dd, 18); memcpy(d->cfg, cfg, 25); d->cfglen = 25;
  d->is_hub = 1; d->nports = 4;
  return d;
}

static void dev_reset(edev_t *d) {
  d->addr = 0; d->pending_addr = -1; d->configured = 0; d->stage = 0;
  d->setups_to_ignore = d->quirk_ignore_setups;
  for(int i = 0; i < 16; i++) { d->in[i].toggle = 0; }
  if(d->is_hub)
    for(int p = 0; p < d->nports; p++) {
      d->port[p].status = 0;
      d->port[p].change = 0;
    }
}

void emu_attach_root(edev_t *d) { root = d; if(d) { d->parent = NULL; dev_reset(d); } }
void emu_detach_root(void) { root = NULL; }

void emu_hub_attach(edev_t *hub, int port, edev_t *d) {
  hub->port[port].child = d;
  d->parent = hub;
  dev_reset(d);
  if(hub->port[port].status & 0x100) {             /* powered: the hub sees it at once */
    hub->port[port].status |= 1 | (d->ls ? 0x200 : 0);
    hub->port[port].change |= 1;
  }
}

void emu_hub_detach(edev_t *hub, int port) {
  hub->port[port].child = NULL;
  if(hub->port[port].status & 1) hub->port[port].change |= 1;
  hub->port[port].status &= 0x100;
}

/* the device that would answer at this address, if the host can reach it */
static edev_t *find(edev_t *d, int addr) {
  if(!d) return NULL;
  if(d->addr == addr) return d;
  if(d->is_hub && d->configured)
    for(int p = 0; p < d->nports; p++)
      if(d->port[p].child && (d->port[p].status & 2)) {
        edev_t *r = find(d->port[p].child, addr);
        if(r) return r;
      }
  return NULL;
}

/* ---------------- control requests ---------------- */
static void answer(edev_t *d, const uint8_t *b, int n) {
  int wlen = d->setup[6] | (d->setup[7] << 8);
  if(n > wlen) n = wlen;
  if(n > (int)sizeof(d->resp)) n = sizeof(d->resp);
  memcpy(d->resp, b, (size_t)n);
  d->resplen = n;
}

static void dev_setup(edev_t *d) {
  uint8_t rt = d->setup[0], rq = d->setup[1], vl = d->setup[2], vh = d->setup[3];
  int idx = d->setup[4] | (d->setup[5] << 8), wlen = d->setup[6] | (d->setup[7] << 8);
  uint8_t t[8] = { 0 };
  d->stall = 0; d->resplen = 0; d->resppos = 0;
  if(rt == 0x80 && rq == 6) {
    if(vh == 1) answer(d, d->dd, 18);
    else if(vh == 2) answer(d, d->cfg, d->cfglen);
    else if(vh == 3 && vl < 8 && d->strl[vl]) answer(d, d->str[vl], d->strl[vl]);
    else d->stall = 1;
  } else if(rt == 0x81 && rq == 6) {
    if(vh == 0x22 && idx < 4 && d->rdlen[idx]) answer(d, d->rd[idx], d->rdlen[idx]);
    else d->stall = 1;
  } else if(rt == 0x00 && rq == 5) d->pending_addr = vl & 0x7F;
  else if(rt == 0x00 && rq == 9) d->pending_cfg = vl;
  else if(rt == 0x80 && rq == 8) { t[0] = (uint8_t)d->configured; answer(d, t, 1); }
  else if((rt & 0x7F) <= 2 && rq == 0) answer(d, t, 2);                 /* GET_STATUS */
  else if((rt & 0x7F) <= 2 && (rq == 1 || rq == 3)) ;                   /* CLEAR / SET_FEATURE */
  else if(rt == 0x21 && (rq == 0x0a || rq == 0x0b || rq == 0x09)) {     /* SET_IDLE, SET_PROTOCOL, SET_REPORT */
    if(rq == 0x0b) d->protocol = vl;
    if(rq == 0x09) d->set_reports++;
  } else if(rt == 0xa1 && rq == 3) { t[0] = (uint8_t)d->protocol; answer(d, t, 1); }
  else if(d->is_hub && rt == 0xa0 && rq == 6) {                         /* TinyUSB asks with wValue 0 */
    static const uint8_t hd[9] = { 0x09, 0x29, 0x04, 0x09, 0x00, 0x32, 0x00, 0x00, 0xff };
    answer(d, hd, 9);
  } else if(d->is_hub && rt == 0xa0 && rq == 0) answer(d, t, 4);
  else if(d->is_hub && rt == 0xa3 && rq == 0 && idx >= 1 && idx <= d->nports) {
    t[0] = (uint8_t)d->port[idx - 1].status; t[1] = (uint8_t)(d->port[idx - 1].status >> 8);
    t[2] = (uint8_t)d->port[idx - 1].change;
    answer(d, t, 4);
  } else if(d->is_hub && rt == 0x23 && (rq == 1 || rq == 3) && idx >= 1 && idx <= d->nports) {
    int f = vl | (vh << 8), p = idx - 1;
    edev_t *c = d->port[p].child;
    if(rq == 3 && f == 8) {                                             /* PORT_POWER */
      d->port[p].status |= 0x100;
      if(c && !(d->port[p].status & 1)) { d->port[p].status |= 1 | (c->ls ? 0x200 : 0); d->port[p].change |= 1; }
    } else if(rq == 3 && f == 4) {                                      /* PORT_RESET */
      if(c) { dev_reset(c); d->port[p].status |= 2; d->port[p].change |= 0x10; }
    } else if(rq == 1 && f == 16) d->port[p].change &= ~1;              /* C_PORT_CONNECTION */
    else if(rq == 1 && f == 20) d->port[p].change &= ~0x10;             /* C_PORT_RESET */
    else if(rq == 1 && f == 17) d->port[p].change &= ~2;
    else if(rq == 1 && f == 1) d->port[p].status &= ~2;                 /* PORT_ENABLE off */
    else if(rq == 1 && f == 8) d->port[p].status = 0;
  } else if(d->is_hub && (rt == 0x20) && (rq == 1 || rq == 3)) ;
  else d->stall = 1;
  (void)wlen;
}

/* ---------------- the engine ---------------- */
int usbh_status(struct usbh_state *s, unsigned char *data) {
  (void)data;
  memset(s, 0, sizeof(*s));
  s->present = 1;
  s->conn = root != NULL; s->ls = root && root->ls;
  s->sof = (unsigned char)sof_on; s->reset = (unsigned char)bus_reset;
  s->frame = emu_ms & 0x7FF;
  return 1;
}

void usbh_ctrl(int reset, int sof) {
  if(reset && !bus_reset && root) dev_reset(root);
  bus_reset = reset; sof_on = sof;
}

int usbh_xfer(int type, int addr, int ep, int flags, const unsigned char *out, int len,
              unsigned char *in, int *inlen, int *in_data1) {
  edev_t *d;
  int mps0, n;
  emu_transactions++;
  if(inlen) *inlen = 0;
  if(!root || bus_reset) return USBH_R_TIMEOUT;
  d = find(root, addr);
  if(!d) return USBH_R_TIMEOUT;
  if(!sof_on) err("transaction with SOF off", d);
  if(((flags & USBH_F_LS) != 0) != (d->ls && !root->ls)) {
    err((flags & USBH_F_LS) ? "PRE to a device that is not low-speed behind a hub" : "no PRE to a low-speed device behind a hub", d);
    return USBH_R_TIMEOUT;
  }
  mps0 = d->dd[7];
  if(ep == 0) {
    if(type == USBH_SETUP) {
      if(d->setups_to_ignore > 0) { d->setups_to_ignore--; return USBH_R_TIMEOUT; }
      if(d->quirk_deaf_setups > 0) { d->quirk_deaf_setups--; return USBH_R_TIMEOUT; }
      if(len != 8 || (flags & USBH_F_DATA1)) err("SETUP not 8 bytes of DATA0", d);
      memcpy(d->setup, out, 8);
      dev_setup(d);
      n = d->setup[6] | (d->setup[7] << 8);
      d->stage = !n ? 3 : (d->setup[0] & 0x80) ? 1 : 2;
      d->ctl_toggle = 1; d->nak_left = d->quirk_ctl_naks; d->outpos = 0;
      return USBH_R_OK;
    }
    if(type == USBH_IN) {
      if(d->stage == 1 || d->stage == 3) {
        if(d->stall) { d->stage = 0; return USBH_R_STALL; }
        if(d->nak_left > 0) { d->nak_left--; return USBH_R_NAK; }
        d->nak_left = d->quirk_ctl_naks;
        if(d->stage == 3) {                                             /* status */
          if(in_data1) *in_data1 = 1;
          if(d->pending_addr >= 0) { d->addr = d->pending_addr; d->pending_addr = -1; }
          if(d->pending_cfg) { d->configured = d->pending_cfg; d->pending_cfg = 0; }
          d->stage = 0;
          return USBH_R_OK;
        }
        n = d->resplen - d->resppos;
        if(n > mps0) n = mps0;
        if(in) memcpy(in, d->resp + d->resppos, (size_t)n);
        if(inlen) *inlen = n;
        if(in_data1) *in_data1 = d->ctl_toggle;
        d->ctl_toggle ^= 1; d->resppos += n;
        return USBH_R_OK;
      }
      err("IN on endpoint 0 with no control transfer waiting for it", d);
      return USBH_R_TIMEOUT;
    }
    /* OUT */
    if(d->stage == 2) {
      if(d->stall) { d->stage = 0; return USBH_R_STALL; }
      if(((flags & USBH_F_DATA1) != 0) != d->ctl_toggle) err("control OUT data with the wrong toggle", d);
      if(len > mps0) err("control OUT packet longer than the endpoint's size", d);
      d->ctl_toggle ^= 1; d->outpos += len;
      if(d->outpos >= (d->setup[6] | (d->setup[7] << 8))) d->stage = 3;
      return USBH_R_OK;
    }
    if(d->stage == 1) {                                                 /* status of an IN request */
      if(len != 0 || !(flags & USBH_F_DATA1)) err("status stage not a zero-length DATA1", d);
      d->stage = 0;
      return USBH_R_OK;
    }
    err("OUT on endpoint 0 with no control transfer waiting for it", d);
    return USBH_R_TIMEOUT;
  }
  if(!d->configured) { err("transaction to an endpoint of a device that is not configured", d); return USBH_R_TIMEOUT; }
  if(type == USBH_OUT) return USBH_R_OK;
  if(type != USBH_IN) return USBH_R_TIMEOUT;
  if(d->is_hub) {
    uint8_t m = 0;
    if(ep != 1) return USBH_R_TIMEOUT;
    for(int p = 0; p < d->nports; p++) if(d->port[p].change) m |= (uint8_t)(2 << p);
    if(!m) return USBH_R_NAK;
    if(in) in[0] = m;
    if(inlen) *inlen = 1;
    if(in_data1) *in_data1 = d->in[1].toggle;
    d->in[1].toggle ^= 1;
    return USBH_R_OK;
  }
  d->in[ep].polls++;
  if(d->in[ep].pos >= d->in[ep].n || (d->in[ep].polls % d->every)) return USBH_R_NAK;
  n = d->in[ep].len[d->in[ep].pos];
  if(in) memcpy(in, d->in[ep].data[d->in[ep].pos], (size_t)n);
  if(inlen) *inlen = n;
  if(in_data1) *in_data1 = d->in[ep].toggle;
  d->in[ep].toggle ^= 1; d->in[ep].pos++;
  return USBH_R_OK;
}
