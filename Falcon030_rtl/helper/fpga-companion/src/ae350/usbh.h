/* usbh.h - the fabric USB host engine as the AE350 sees it (usbh.c, st_helper_usbh.v) */
#ifndef AE350_USBH_H
#define AE350_USBH_H

#define USBH_SETUP 0
#define USBH_OUT   1
#define USBH_IN    2

#define USBH_F_DATA1 0x40      /* SETUP / OUT: send DATA1 */
#define USBH_F_LS    0x80      /* the target is a low-speed device behind a hub (PRE) */

#define USBH_R_OK      0
#define USBH_R_NAK     1
#define USBH_R_STALL   2
#define USBH_R_TIMEOUT 3
#define USBH_R_ERROR   4
#define USBH_R_BABBLE  5

struct usbh_state {
  unsigned char present, conn, ls, busy, sof, reset, result, rx_data1, rx_len;
  unsigned frame;
};

int  usbh_status(struct usbh_state *s, unsigned char *data);
void usbh_ctrl(int reset, int sof);
int  usbh_xfer(int type, int addr, int ep, int flags, const unsigned char *out, int len,
               unsigned char *in, int *inlen, int *in_data1);
int  usbh_control(int addr, int flags, int mps, const unsigned char *setup, unsigned char *data, int *stage);
void usbh_console(const char *line);

#endif
