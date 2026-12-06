/*
  usbh.c - the AE350 side of the fabric USB host engine (hdl/usbh/usbh_sie.v behind
  st_helper_usbh.v): low and full speed, one transaction per request, on the
  Console's first USB-A port. The engine does everything that has a deadline in
  bit times; this file asks for transactions over the companion link (HID
  target, commands 0x41..0x43) and builds control transfers from them.

  For now it is reached from the console only ("uh ..."), to bring the engine up
  on the board and to try hubs by hand. The host stack goes on top of
  usbh_status / usbh_ctrl / usbh_xfer later.
*/
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#include "../mcu_hw.h"
#include "../spi.h"
#include "ae350_hw.h"
#include "usbh.h"
#include <FreeRTOS.h>
#include <task.h>

#define SPI_HID_USBH_STATUS 0x41
#define SPI_HID_USBH_CTRL   0x42
#define SPI_HID_USBH_XFER   0x43
#define USBH_MAGIC          0x5B

static const char *res_name[8] = { "OK", "NAK", "STALL", "TIMEOUT", "ERROR", "BABBLE", "?6", "?7" };

/* status; with data != NULL the IN payload of the last transaction too. 0 = no engine in this core */
int usbh_status(struct usbh_state *s, unsigned char *data) {
  unsigned char st, ri, fl, fh;
  memset(s, 0, sizeof(*s));
  mcu_hw_spi_begin();
  mcu_hw_spi_tx_u08(SPI_TARGET_HID);
  mcu_hw_spi_tx_u08(SPI_HID_USBH_STATUS);
  if(mcu_hw_spi_tx_u08(0) != USBH_MAGIC) { mcu_hw_spi_end(); return 0; }
  st = mcu_hw_spi_tx_u08(0);
  s->present = 1;
  s->conn = (st >> 7) & 1; s->ls = (st >> 6) & 1; s->busy = (st >> 5) & 1;
  s->sof = (st >> 4) & 1; s->reset = (st >> 3) & 1; s->result = st & 7;
  if(data) {
    ri = mcu_hw_spi_tx_u08(0);
    s->rx_data1 = ri >> 7; s->rx_len = ri & 0x7F;
    fl = mcu_hw_spi_tx_u08(0); fh = mcu_hw_spi_tx_u08(0);
    s->frame = fl | ((fh & 7) << 8);
    for(int i = 0; i < s->rx_len && i < 64; i++) data[i] = mcu_hw_spi_tx_u08(0);
  }
  mcu_hw_spi_end();
  return 1;
}

void usbh_ctrl(int reset, int sof) {
  mcu_hw_spi_begin();
  mcu_hw_spi_tx_u08(SPI_TARGET_HID);
  mcu_hw_spi_tx_u08(SPI_HID_USBH_CTRL);
  mcu_hw_spi_tx_u08((reset ? 1 : 0) | (sof ? 2 : 0));
  mcu_hw_spi_end();
}

/* One transaction. type USBH_SETUP / USBH_OUT / USBH_IN; flags USBH_F_DATA1 (SETUP / OUT data
   PID), USBH_F_LS (low-speed device behind a hub). out/len: SETUP / OUT payload. in, inlen,
   in_data1: IN payload (up to 64 bytes), its length and data PID.
   Returns the engine's result 0..5 (USBH_R_*), or -1 if the engine does not answer or never
   finishes. */
int usbh_xfer(int type, int addr, int ep, int flags, const unsigned char *out, int len,
              unsigned char *in, int *inlen, int *in_data1) {
  struct usbh_state s;
  unsigned char buf[64];
  if(type == USBH_IN) len = 0;
  if(len > 64) len = 64;
  mcu_hw_spi_begin();
  mcu_hw_spi_tx_u08(SPI_TARGET_HID);
  mcu_hw_spi_tx_u08(SPI_HID_USBH_XFER);
  mcu_hw_spi_tx_u08((type & 3) | (flags & (USBH_F_DATA1 | USBH_F_LS)));
  mcu_hw_spi_tx_u08(addr & 0x7F);
  mcu_hw_spi_tx_u08(ep & 0x0F);
  mcu_hw_spi_tx_u08(len);
  for(int i = 0; i < len; i++) mcu_hw_spi_tx_u08(out[i]);
  mcu_hw_spi_end();
  /* a transaction takes well under 2 ms, plus up to 1 ms if it had to wait for the SOF */
  TickType_t t0 = xTaskGetTickCount();
  for(;;) {
    if(!usbh_status(&s, NULL)) return -1;
    if(!s.busy) break;
    if((TickType_t)(xTaskGetTickCount() - t0) > 20) return -1;
  }
  if(type == USBH_IN && s.result == USBH_R_OK) {
    if(!usbh_status(&s, buf)) return -1;
    if(in) memcpy(in, buf, s.rx_len);
    if(inlen) *inlen = s.rx_len;
    if(in_data1) *in_data1 = s.rx_data1;
  } else if(inlen) *inlen = 0;
  return s.result;
}

/* a transaction that is repeated while the device says NAK, for up to ms milliseconds */
static int xfer_retry(int type, int addr, int ep, int flags, const unsigned char *out, int len,
                      unsigned char *in, int *inlen, int *in_data1, unsigned ms) {
  TickType_t t0 = xTaskGetTickCount();
  int r;
  for(;;) {
    r = usbh_xfer(type, addr, ep, flags, out, len, in, inlen, in_data1);
    if(r != USBH_R_NAK) return r;
    if((TickType_t)(xTaskGetTickCount() - t0) > ms) return r;
  }
}

/* Control transfer: SETUP, data stage (direction and length from the setup packet), status
   stage. flags: USBH_F_LS or 0. mps: the device's endpoint 0 packet size. data: wLength bytes
   to send, or room for wLength bytes. Returns the number of data bytes moved, or -(1 + result)
   of the transaction that failed (-1 - USBH_R_STALL for a STALL, -100 if the engine is gone);
   *stage says where: 0 setup, 1 data, 2 status. */
int usbh_control(int addr, int flags, int mps, const unsigned char *setup, unsigned char *data, int *stage) {
  int wlen = setup[6] | (setup[7] << 8), dir_in = setup[0] & 0x80, done = 0, r, n, d1, tog = 1, st = 0, rep = 0;
  flags &= USBH_F_LS;
  if(mps < 8) mps = 8;
  if(mps > 64) mps = 64;
  r = usbh_xfer(USBH_SETUP, addr, 0, flags, setup, 8, NULL, NULL, NULL);
  if(r == USBH_R_OK && wlen) {
    st = 1;
    while(done < wlen) {
      if(dir_in) {
        unsigned char pkt[64];
        r = xfer_retry(USBH_IN, addr, 0, flags, NULL, 0, pkt, &n, &d1, 500);
        if(r != USBH_R_OK) break;
        if(d1 != tog) {                               /* a repeat of the packet we already have */
          if(++rep > 8) { r = USBH_R_ERROR; break; }
          continue;
        }
        tog ^= 1;
        if(n > wlen - done) n = wlen - done;
        memcpy(data + done, pkt, n);
        done += n;
        if(n < mps) break;                            /* short packet: the device has no more */
      } else {
        n = wlen - done; if(n > mps) n = mps;
        r = xfer_retry(USBH_OUT, addr, 0, flags | (tog ? USBH_F_DATA1 : 0), data + done, n, NULL, NULL, NULL, 500);
        if(r != USBH_R_OK) break;
        tog ^= 1;
        done += n;
      }
    }
  }
  if(r == USBH_R_OK) {
    st = 2;                                           /* status stage: the other direction, DATA1, no data */
    if(dir_in && wlen) r = xfer_retry(USBH_OUT, addr, 0, flags | USBH_F_DATA1, NULL, 0, NULL, NULL, NULL, 500);
    else               r = xfer_retry(USBH_IN, addr, 0, flags, NULL, 0, NULL, &n, &d1, 500);
  }
  if(stage) *stage = st;
  if(r < 0) return -100;
  return r == USBH_R_OK ? done : -(1 + r);
}

/* ---------------- console: "uh ..." ---------------- */
static int cur_mps = 8;

static void uh_dump(const unsigned char *b, int n) {
  for(int i = 0; i < n; i++) printf("%02x%s", b[i], (i % 16 == 15 || i == n - 1) ? "\r\n" : " ");
}

static void show(void) {
  struct usbh_state s;
  unsigned char d[64];
  if(!usbh_status(&s, d)) { printf("USB host: not in this core (no 5B on HID cmd 0x41)\r\n"); return; }
  printf("USB host: %s%s, sof %s, bus reset %s, %s, frame %u, last result %s, last IN DATA%d len %d\r\n",
         s.conn ? "device attached" : "no device", s.conn ? (s.ls ? " (low speed)" : " (full speed)") : "",
         s.sof ? "on" : "off", s.reset ? "ON" : "off", s.busy ? "BUSY" : "idle", s.frame,
         res_name[s.result], s.rx_data1, s.rx_len);
}

/* bus reset, then SOF on and the 10 ms a device may take to recover */
static void bus_reset(unsigned ms) {
  usbh_ctrl(1, 0);
  vTaskDelay(ms);
  usbh_ctrl(0, 1);
  vTaskDelay(20);
}

static int hexbytes(char **tok, int ntok, unsigned char *b, int max) {
  int n = 0;
  for(int i = 0; i < ntok && n < max; i++) b[n++] = (unsigned char)strtoul(tok[i], NULL, 16);
  return n;
}

/* "8" or "8l": address, with l for a low-speed device behind a hub */
static int addr_arg(const char *s, int *flags) {
  char *e;
  int a = (int)strtoul(s, &e, 0);
  *flags = (*e == 'l' || *e == 'L') ? USBH_F_LS : 0;
  return a & 0x7F;
}

static void ctl(int addr, int flags, const unsigned char *setup, unsigned char *data) {
  int stage, n = usbh_control(addr, flags, cur_mps, setup, data, &stage);
  static const char *stn[3] = { "setup", "data", "status" };
  if(n < 0) {
    if(n == -100) printf("control: the engine does not answer\r\n");
    else printf("control: %s in the %s stage\r\n", res_name[(-n - 1) & 7], stn[stage]);
    return;
  }
  printf("control: ok, %d data byte%s\r\n", n, n == 1 ? "" : "s");
  if(n && (setup[0] & 0x80)) uh_dump(data, n);
}

void usbh_console(const char *line) {
  char buf[200], *tok[80];
  int nt = 0, flags, addr;
  unsigned char setup[8], data[256];
  snprintf(buf, sizeof(buf), "%s", line);
  for(char *p = buf; nt < 80; ) {
    while(*p == ' ' || *p == '\t') p++;
    if(!*p) break;
    tok[nt++] = p;
    while(*p && *p != ' ' && *p != '\t') p++;
    if(*p) *p++ = 0;
  }
  /* tok[0] is "uh" */
  if(nt < 2) { show(); usbh_stack_status(); return; }
  const char *c = tok[1];
  if(!strcmp(c, "log")) { usbh_log_print(); return; }
  if(!strcmp(c, "stack")) {
    if(nt > 2) usbh_stack_pause(strcmp(tok[2], "on") != 0);
    usbh_stack_status();
    return;
  }
  if(usbh_stack_running() && strcmp(c, "help")) {
    printf("the host stack is using the engine: 'uh stack off' first, 'uh stack on' when done\r\n");
    return;
  }
  if(!strcmp(c, "reset")) {
    bus_reset(nt > 2 ? strtoul(tok[2], NULL, 0) : 20);
    show();
  } else if(!strcmp(c, "sof")) {
    usbh_ctrl(0, nt > 2 && atoi(tok[2]));
    show();
  } else if(!strcmp(c, "mps")) {
    if(nt > 2) cur_mps = atoi(tok[2]);
    printf("endpoint 0 packet size for 'uh ctl': %d\r\n", cur_mps);
  } else if(!strcmp(c, "desc")) {
    /* reset, then the device descriptor from address 0: first 8 bytes, then all 18 */
    struct usbh_state s;
    if(!usbh_status(&s, NULL)) { printf("USB host: not in this core\r\n"); return; }
    if(!s.conn) { printf("no device attached\r\n"); return; }
    flags = (nt > 2 && (tok[2][0] == 'l' || tok[2][0] == 'L')) ? USBH_F_LS : 0;
    if(!flags) bus_reset(20);
    static const unsigned char gd8[8]  = { 0x80, 0x06, 0x00, 0x01, 0x00, 0x00, 0x08, 0x00 };
    static const unsigned char gd18[8] = { 0x80, 0x06, 0x00, 0x01, 0x00, 0x00, 0x12, 0x00 };
    int stage, n;
    cur_mps = 8;
    n = usbh_control(0, flags, 8, gd8, data, &stage);
    if(n < 8) { printf("device descriptor (8 bytes): failed, %d, stage %d\r\n", n, stage); show(); return; }
    cur_mps = data[7];
    printf("endpoint 0 packet size %d\r\n", cur_mps);
    ctl(0, flags, gd18, data);
    printf("USB %x.%02x, class %02x, VID %02x%02x PID %02x%02x, %d configuration(s)\r\n",
           data[3], data[2], data[4], data[9], data[8], data[11], data[10], data[17]);
  } else if(!strcmp(c, "ctl") && nt >= 11) {
    /* uh ctl <addr>[l] <8 setup bytes> [data bytes to send] */
    addr = addr_arg(tok[2], &flags);
    hexbytes(tok + 3, 8, setup, 8);
    memset(data, 0, sizeof(data));
    if(!(setup[0] & 0x80)) hexbytes(tok + 11, nt - 11, data, sizeof(data));
    if((setup[6] | (setup[7] << 8)) > (int)sizeof(data)) { printf("wLength over %d\r\n", (int)sizeof(data)); return; }
    ctl(addr, flags, setup, data);
  } else if(!strcmp(c, "in") && nt >= 4) {
    /* uh in <addr>[l] <ep>: one IN transaction */
    int n = 0, d1 = 0, r;
    addr = addr_arg(tok[2], &flags);
    r = usbh_xfer(USBH_IN, addr, atoi(tok[3]), flags, NULL, 0, data, &n, &d1);
    if(r < 0) printf("in: the engine does not answer\r\n");
    else if(r != USBH_R_OK) printf("in: %s\r\n", res_name[r]);
    else { printf("in: DATA%d, %d byte%s\r\n", d1, n, n == 1 ? "" : "s"); uh_dump(data, n); }
  } else if(!strcmp(c, "out") && nt >= 5) {
    /* uh out <addr>[l] <ep> <0|1 data PID> [bytes]: one OUT transaction */
    int r, n;
    addr = addr_arg(tok[2], &flags);
    n = hexbytes(tok + 5, nt - 5, data, 64);
    r = usbh_xfer(USBH_OUT, addr, atoi(tok[3]), flags | (atoi(tok[4]) ? USBH_F_DATA1 : 0), data, n, NULL, NULL, NULL);
    printf("out: %s\r\n", r < 0 ? "the engine does not answer" : res_name[r]);
  } else if(!strcmp(c, "poll") && nt >= 4) {
    /* uh poll <addr>[l] <ep> [n]: IN every 8 ms, print what carries data (default 250 polls) */
    int n = 0, d1 = 0, r, cnt = nt > 4 ? atoi(tok[4]) : 250, got = 0, naks = 0, other = 0;
    addr = addr_arg(tok[2], &flags);
    for(int i = 0; i < cnt; i++) {
      r = usbh_xfer(USBH_IN, addr, atoi(tok[3]), flags, NULL, 0, data, &n, &d1);
      if(r == USBH_R_OK) { got++; printf("DATA%d ", d1); uh_dump(data, n); if(!n) printf("\r\n"); }
      else if(r == USBH_R_NAK) naks++;
      else { other++; printf("%s\r\n", r < 0 ? "engine gone" : res_name[r]); if(other > 5) break; }
      vTaskDelay(8);
      ae350_rx_poll();
    }
    printf("poll: %d with data, %d NAK, %d other\r\n", got, naks, other);
  } else {
    printf("uh                 status of the USB host engine (first USB-A port) and of the stack\r\n"
           "uh log             what happened: devices coming and going, transfers that failed\r\n"
           "uh stack off|on    stop / restart the host stack; the commands below need it off\r\n"
           "uh reset [ms]      bus reset (default 20 ms), then SOF on\r\n"
           "uh sof 0|1         SOF / keep-alive off / on\r\n"
           "uh desc [l]        bus reset and device descriptor from address 0 (l: no reset, a\r\n"
           "                   low-speed device behind a hub)\r\n"
           "uh mps [n]         endpoint 0 packet size used by 'uh ctl' (set by 'uh desc')\r\n"
           "uh ctl <a>[l] <8 setup bytes> [data]   control transfer, bytes in hex\r\n"
           "uh in <a>[l] <ep>  /  uh out <a>[l] <ep> <0|1> [bytes]   one transaction\r\n"
           "uh poll <a>[l] <ep> [n]   n IN transactions 8 ms apart, shows the data\r\n");
  }
}
