/* usbh_emu.h - emulated USB devices behind the host engine's functions (usbh_emu.c) */
#ifndef USBH_EMU_H
#define USBH_EMU_H
#include <stdint.h>

#define EMU_REPORTS 160

typedef struct dev {
  char name[40];
  int ls;
  uint8_t dd[18], cfg[512], str[8][256], rd[4][700];
  int cfglen, strl[8], rdlen[4];
  struct {
    uint8_t data[EMU_REPORTS][64], len[EMU_REPORTS];
    int n, pos, toggle, polls;
  } in[16];
  /* how it behaves */
  int every;                    /* an interrupt endpoint has data on every N-th poll (default 3) */
  int quirk_ignore_setups;      /* SETUPs it does not answer after a reset */
  int quirk_ctl_naks;           /* NAKs before each control IN packet */
  int quirk_deaf_setups;        /* SETUPs it does not answer at all, counted once (not per reset) */
  /* state */
  int addr, pending_addr, pending_cfg, configured, protocol, set_reports;
  int setups_to_ignore, nak_left;
  uint8_t setup[8], resp[1200];
  int resplen, resppos, outpos, stage, stall, ctl_toggle;
  /* hub */
  int is_hub, nports;
  struct { struct dev *child; int status, change; } port[4];
  struct dev *parent;
} edev_t;

extern int emu_errors;
extern uint32_t emu_ms;
extern unsigned emu_transactions;

edev_t *emu_load(const char *path);
edev_t *emu_hub(void);
void emu_attach_root(edev_t *d);
void emu_detach_root(void);
void emu_hub_attach(edev_t *hub, int port, edev_t *d);
void emu_hub_detach(edev_t *hub, int port);

#endif
