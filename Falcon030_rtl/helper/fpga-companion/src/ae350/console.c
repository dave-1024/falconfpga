/*
  console.c - COM4 command line of the AE350 FPGA-Companion port.

  Falcon030 build (BLI-15): the remote console on UART2 (U15/V14 -> BL616
  USB serial). Every command ends with Enter. The F12 OSD menu is the same
  companion menu (falcon.xml); these commands reach it and the images from
  a PC (key/type/mouse/click/mount/reset are used to drive the board
  remotely). The Falcon core has one floppy (A:, image 0) and loads TOS from
  image 4; there is no B:, ACSI or $FFFB00 mailbox decode on the Falcon bus,
  so lines that are not commands are just echoed ("helper: got N bytes").

  Uses the unmodified FPGA-Companion sdc.c / sysctrl.c / inifile.c /
  config.c (Till Harbaum and the MiSTle-Dev contributors, Apache-2.0).
*/
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <stdint.h>
#include <ff.h>
#include <FreeRTOS.h>
#include <task.h>

#include "../mcu_hw.h"
#include "../sysctrl.h"
#include "../sdc.h"
#include "../config.h"
#include "../inifile.h"
#include "../menu.h"
#include "ae350_hw.h"
#include "falcon_ide.h"
#include "falcon_scsi.h"
#include "usbh.h"

/* Falcon core: image 0 = floppy A:, image 4 = TOS ROM (read by tos_loader.v) */
/* IDE1: images 2/3 = IDE master/slave hard-disk images (falcon_ide.v) */
/* SCSI1: images 5/6/7/1/8/9/10 = Falcon SCSI units 0-6 (falcon_scsi.v); the SCSI ID comes from falcon_scsi.c */
static const char *drive_name[11] = { "A:", "SCSI unit 3", "IDE0", "IDE1", "TOS", "SCSI unit 0", "SCSI unit 1", "SCSI unit 2",
                                      "SCSI unit 4", "SCSI unit 5", "SCSI unit 6" };


/* SD_WRITE_DEBUG core ring (sd_card.v SDC cmd 9): last n card writes */
static int sdw_read(unsigned idx, uint8_t *b) {
  mcu_hw_spi_begin();
  mcu_hw_spi_tx_u08(SPI_TARGET_SDC);
  mcu_hw_spi_tx_u08(9);
  mcu_hw_spi_tx_u08(idx & 63);
  for(int i = 0; i < 15; i++) b[i] = mcu_hw_spi_tx_u08(0);
  mcu_hw_spi_end();
  return (b[0] << 8) | b[1];
}
static void sdwlog(int n) {
  uint8_t b[15];
  unsigned wc = sdw_read(0, b), rc = (b[2] << 8) | b[3];
  printf("sdwlog: %u events, %u reads (16-bit counters)\r\n", wc, rc);
  if(n > 64) n = 64;
  if((unsigned)n > wc) n = wc;
  for(int i = n; i > 0; i--) {
    sdw_read((wc - i) & 63, b);
    unsigned long img = ((unsigned long)b[7] << 24) | (b[8] << 16) | (b[9] << 8) | b[10];
    unsigned long crd = ((unsigned long)b[11] << 24) | (b[12] << 16) | (b[13] << 8) | b[14];
    unsigned seq = (b[4] << 8) | b[5], t = b[6] >> 6, d = b[6] & 7;
    if(t == 0)      printf("#%u W core%s drv %u img %lu -> card %lu%s\r\n", seq, (b[6] & 0x20) ? " direct" : " mcu-map", d, img, crd,
                           (b[6] & 0x10) ? "  MOVED: image sector changed while the request waited" : "");
    else if(t == 1) {
      unsigned sub = (b[6] >> 3) & 7;
      static const char *sn[] = { "W MCU", "WERR (no token / busy timeout)", "CMD24 GIVE-UP", "READ TIMEOUT", "BAD DATA TOKEN", "?", "?", "?" };
      if(sub == 0) printf("#%u W MCU card %lu\r\n", seq, crd);
      else printf("#%u %s: sdcmd %lu sddat %lu wack %lx wretry %lu t24 %lu*256clk, sectoraddr %lu\r\n", seq, sn[sub],
                  img >> 28, (img >> 24) & 15, (img >> 20) & 15, (img >> 16) & 15, img & 0xffff, crd);
    }
    else if(t == 2) printf("#%u BASE drv %u old %lu -> new %lu\r\n", seq, d, img, crd);
    else            printf("#%u INSERT drv %u size %lu (old base %lu, now 0)\r\n", seq, d, crd, img);
  }
}

static void sdstate(void) {
  uint8_t b[15];
  mcu_hw_spi_begin();
  mcu_hw_spi_tx_u08(SPI_TARGET_SDC);
  mcu_hw_spi_tx_u08(10);
  unsigned st = mcu_hw_spi_tx_u08(0);   /* first byte back is the card status */
  for(int i = 0; i < 15; i++) b[i] = mcu_hw_spi_tx_u08(0);
  mcu_hw_spi_end();
  printf("sdstate: card status %02X, base A: %lu, base B: %lu, core_request %u, mcu_request %u, start bits %02X, rsector %lu\r\n",
         st, ((unsigned long)b[0] << 24) | (b[1] << 16) | (b[2] << 8) | b[3],
         ((unsigned long)b[4] << 24) | (b[5] << 16) | (b[6] << 8) | b[7], b[8], b[9], b[10],
         ((unsigned long)b[11] << 24) | (b[12] << 16) | (b[13] << 8) | b[14]);
}

static void sdrw(void) {
  uint8_t b[15];
  mcu_hw_spi_begin();
  mcu_hw_spi_tx_u08(SPI_TARGET_SDC);
  mcu_hw_spi_tx_u08(11);
  unsigned st = mcu_hw_spi_tx_u08(0);
  for(int i = 0; i < 15; i++) b[i] = mcu_hw_spi_tx_u08(0);
  mcu_hw_spi_end();
  printf("sdrw: card status %02X, sdcmd_stat %u, sddat_stat %u, wack %X, wretry %u, wfail %u, sectoraddr %lu\r\n",
         st, b[0] >> 4, b[0] & 15, b[1] >> 4, b[1] & 15, b[2] >> 7,
         ((unsigned long)b[3] << 24) | (b[4] << 16) | (b[5] << 8) | b[6]);
  printf("sdrw: max clocks in CMD24 %lu, WERR %u, CMD24 give-ups %u, read timeouts %u, bad tokens %u\r\n",
         ((unsigned long)b[7] << 24) | (b[8] << 16) | (b[9] << 8) | b[10], b[11], b[12], b[13], b[14]);
}

static void help(void) {
  printf("commands (end each with Enter):\r\n"
         "  osd <ev> ... OSD menu as the keyboard would drive it (F12 opens it):\r\n"
         "               toggle (F12) up down left right select (Enter) back (Esc) pgup pgdn\r\n"
         "  usb          USB keyboard/mouse status (Console USB-A ports, fabric host)\r\n"
         "  uh ...       new USB host engine on the first USB-A port ('uh help' lists its commands)\r\n"
         "  s            core status over the companion link (SYS target)\r\n"
         "  i            core IRQ line and pending sources\r\n"
         "  w / c        warm / cold reset the Falcon (R=1 keeps TOS; R=3 reloads TOS & clears warm-boot magic)\r\n"
         "  sd [init]    SD card and drive status [re-initialise the card]\r\n"
         "  ls [dir]     list an SD directory (default /sd)\r\n"
         "  mount a <file>  insert a floppy image (.st) in A:\r\n"
         "  eject a      remove the floppy image from A:\r\n"
         "  mount ide0|ide1 <file>  attach a hard-disk image to the IDE master/slave (h0/h1 too)\r\n"
         "  eject ide0|ide1  detach it;  ide  IDE images, ini strings and byte order\r\n"
         "  mount scsi0..scsi6 <file>  attach a disk image as that SCSI ID (unit N, or a free one of the 7)\r\n"
         "  eject scsi0..scsi6  detach it;  scsi  SCSI units, IDs and INQUIRY strings\r\n"
         "  mount tos <file>  load another 512K TOS/EmuTOS image (not saved; falcon.ini drive4= is)\r\n"
         "  sdlog on|off log every core SD request: SDLOG #n R/W drv img-lba -> card-lba, timeouts\r\n"
         "  scrc <f>     CRC32 of every 512 byte sector of /sd/<f> (read-only)\r\n"
         "  get <f> [off] [len]  hex dump of /sd/<f> (read-only, default 512 bytes)\r\n"
         "  sdwlog [n]   last n card writes / direct-map base sets / inserts (SD_WRITE_DEBUG core)\r\n"
         "  sdrw         sd_rw.v state, CMD24 time, WERR/give-up/timeout/bad-token counts (SD_WRITE_DEBUG core)\r\n"
         "  sdstate      core SD state: direct-map bases A/B, request states (SD_WRITE_DEBUG core)\r\n"
         "  save         write the menu settings and A: to /sd/falcon.ini (mounted at boot)\r\n"
         "  cfg          dump the core's XML config\r\n"
         "  spd [n]      bit-bang delay per half SCK period (default 2)\r\n"
         "  xml [n]      link test: read the core's gzip'd XML config n times (default 1)\r\n"
         "  key <k> ...  press keys on the Falcon via the core's HID target: a-z 0-9 ret esc\r\n"
         "               space tab bs del up down left right f1-f10 help undo, alt+x ctrl+x shift+x\r\n"
         "  type <text>  type text on the Falcon (letters, digits, space . - / ; : = , < > _ \\ [ ], UK layout)\r\n"
         "  mouse <dx> <dy>  move the mouse;  click [2]  left click (2 = double)\r\n"
         "  mdown / mup  press and hold / release the left button (mouse moves keep it held)\r\n"
         "  put <f> / h <hex> / pend  upload a file to /sd (PC script, hex lines)\r\n"
         "  crc <f>      size and CRC32 of /sd/<f>\r\n"
         "  zfill <f> <bytes>|<n>M  pad /sd/<f> with zeros to that size (hard-disk image after a head-only put)\r\n"
         "  bput <f> <baud> [r]  binary high-speed upload to /sd/<f> (any file name except falcon.ini/atarist.ini;\r\n"
         "               overwrites <f>; temporary baud, returns to 115200)\r\n"
         "  rm <f> / del <f>  delete file /sd/<f> (not falcon.ini/atarist.ini, not directories)\r\n"
         "  mv <src> <dst>  rename/move file /sd/<src> to /sd/<dst> (fails if <dst> exists; .ini files protected)\r\n"
         "  df           SD card free and total space\r\n"
         "  nvram load|save [f] | dump  load/save/dump Falcon 64-byte NVRAM (default /sd/nvram.bin)\r\n"
         "  ?            this help; other lines are echoed in upper case\r\n");
}

static int sd_ready(void) {
  if(sdc_get_cwd(0)) return 1;
  printf("SD card not mounted (see 'sd'; 'sd init' retries)\r\n");
  return 0;
}

static int parse_drive(const char *s) {
  if(!s) return -1;
  if(!strcasecmp(s, "a") || !strcasecmp(s, "a:") || !strcmp(s, "0")) return 0;
  if(!strcasecmp(s, "ide0") || !strcasecmp(s, "h0")) return 2;   /* IDE1 */
  if(!strcasecmp(s, "ide1") || !strcasecmp(s, "h1")) return 3;
  if(!strcasecmp(s, "tos") || !strcmp(s, "4")) return 4;        /* reloads TOS (tos_loader, CPU held) */
  /* BLI-15: no B: or ACSI on the Falcon core (sd_card only serves images 0 and 4) */
  return -1;
}

static void core_status(void) {
  unsigned char b0, b1, id, cb;
  mcu_hw_spi_begin();
  mcu_hw_spi_tx_u08(SPI_TARGET_SYS);
  mcu_hw_spi_tx_u08(SPI_SYS_STATUS);
  mcu_hw_spi_tx_u08(0);
  b0 = mcu_hw_spi_tx_u08(0);
  b1 = mcu_hw_spi_tx_u08(0);
  id = mcu_hw_spi_tx_u08(0);
  cb = mcu_hw_spi_tx_u08(0);
  mcu_hw_spi_end();
  printf("core status: %02X %02X id=%02X cb=%02X -> %s\r\n", b0, b1, id, cb,
         (b0 == 0x5C && b1 == 0x42) ? "link OK" : "no 5C 42, link FAIL");
}

static void irq_report(void) {
  unsigned msr = ae350_msr();
  unsigned char pend = sys_irq_ctrl(0);         /* ack nothing, read pending */
  printf("core IRQ# %s, pending sources %02X (bit0 sys, bit1 hid, bit3 sdc)\r\n",
         (msr & 0x80) ? "asserted" : "idle", pend);
}

static void st_reset(int cold) {
  printf(cold ? "Falcon cold reset via sysctrl R=3\r\n" : "Falcon reset via sysctrl R=1\r\n");
  sys_set_val('R', cold ? 3 : 1);
  vTaskDelay(pdMS_TO_TICKS(100));
  sys_set_val('R', 0);
}

static void sd_status(void) {
  unsigned char st;
  static const char *type[] = { "UNKNOWN", "SDv1", "SDv2", "SDHCv2" };
  mcu_hw_spi_begin();
  mcu_hw_spi_tx_u08(SPI_TARGET_SDC);
  mcu_hw_spi_tx_u08(SPI_SDC_STATUS);
  st = mcu_hw_spi_tx_u08(0);
  mcu_hw_spi_end();
  printf("SD (core sd_card.v): status %02X, card state %d (%s), type %s\r\n", st, st >> 4,
         ((st & 0xF0) == 0x80) ? "ready" : "not ready: no card, card not routed to the FPGA, or init failed",
         type[(st >> 2) & 3]);
  printf("FAT: %s\r\n", sdc_get_cwd(0) ? "mounted as /sd" : "not mounted");
  for(int d = 0; d < 11; d++) {                /* A:, SCSI u3, IDE0, IDE1, TOS, SCSI u0-u2, SCSI u4-u6 */
    char *n = sdc_get_image_name(d);
    printf("  drive %d %-11s %s%s%s\r\n", d, drive_name[d], n ? sdc_get_cwd(d) : "", n ? "/" : "", n ? n : "(empty)");
  }
}

static void sd_ls(const char *path) {
  DIR dir; FILINFO fno; int n = 0;
  if(!sd_ready()) return;
  if(!path) path = sdc_get_cwd(0);
  sdc_lock();
  FRESULT r = f_opendir(&dir, path);
  if(r != FR_OK) { sdc_unlock(); printf("ls %s: error %d\r\n", path, r); return; }
  printf("directory %s:\r\n", path);
  for(;;) {
    if(f_readdir(&dir, &fno) != FR_OK || !fno.fname[0]) break;
    const char *dot = strrchr(fno.fname, '.');
    const char *tag = "";
    if(dot && !strcasecmp(dot, ".st")) tag = "  [floppy: mount a]";
    else if(dot && !strcasecmp(dot, ".msa")) tag = "  [MSA: convert to .ST first]";
    else if(dot && (!strcasecmp(dot, ".img") || !strcasecmp(dot, ".hd") || !strcasecmp(dot, ".hdf")) &&
            fno.fsize > 4u*1024*1024) tag = "  [hard disk: mount ide0 / scsi0]";
    if(fno.fattrib & AM_DIR) printf("  %-40s  <DIR>\r\n", fno.fname);
    else printf("  %-40s %10lu%s\r\n", fno.fname, (unsigned long)fno.fsize, tag);
    n++;
  }
  f_closedir(&dir);
  sdc_unlock();
  printf("%d entries\r\n", n);
}

static void sd_mount(int drive, const char *file) {
  if(!sd_ready()) return;
  const char *dot = strrchr(file, '.');
  if(dot && !strcasecmp(dot, ".msa")) {
    printf("MSA images are compressed; the core reads raw sectors (.ST) like MiSTeryNano.\r\n"
           "Convert it on the PC first (e.g. Hatari: hmsa file.msa -> file.st).\r\n");
    return;
  }
  /* full path below /sd, or relative to the drive's current directory */
  char full[300];
  if(file[0] == '/') snprintf(full, sizeof(full), "%s", file);
  else snprintf(full, sizeof(full), "%s/%s", sdc_get_cwd(drive), file);
  if(strncasecmp(full, CARD_MOUNTPOINT "/", strlen(CARD_MOUNTPOINT) + 1)) {
    printf("path must be below %s\r\n", CARD_MOUNTPOINT);
    return;
  }
  sdc_set_default(drive, full);                 /* splits into cwd + name */
  char *n = sdc_get_image_name(drive);
  if(!n) { printf("bad file name\r\n"); return; }
  char name[strlen(n) + 1];
  strcpy(name, n);                              /* sdc_image_open frees its copy */
  if(sdc_image_open(drive, name) == 0)
    printf("drive %d (%s): %s mounted\r\n", drive, drive_name[drive], full);
  else
    printf("drive %d (%s): mounting %s FAILED (file missing?)\r\n", drive, drive_name[drive], full);
}

static void sd_eject(int drive) {
  if(!sd_ready()) return;
  sdc_image_open(drive, NULL);
  printf("drive %d (%s): ejected\r\n", drive, drive_name[drive]);
}

/* ---- HID target: what hid.c sends once USB HID (port step 4) exists.
   Until then these commands let the PC drive the ST's keyboard and mouse
   through the same frames (misc/hid.v: key code = USB HID usage, modifiers
   at 0x68+, bit 7 = released). ---- */
static void kbd_tx(uint8_t code) {
  mcu_hw_spi_begin();
  mcu_hw_spi_tx_u08(SPI_TARGET_HID);
  mcu_hw_spi_tx_u08(SPI_HID_KEYBOARD);
  mcu_hw_spi_tx_u08(code);
  mcu_hw_spi_end();
}

static int key_code(const char *k) {
  static const struct { const char *n; uint8_t c; } names[] = {
    {"ret",0x28},{"enter",0x28},{"esc",0x29},{"bs",0x2a},{"tab",0x2b},{"space",0x2c},
    {"del",0x4c},{"ins",0x49},{"home",0x4a},{"help",0x4b},{"undo",0x4e},
    {"right",0x4f},{"left",0x50},{"down",0x51},{"up",0x52},{".",0x37},{"-",0x2d},{"/",0x38},
    {";",0x33},{"=",0x2e},{",",0x36},{"[",0x2f},{"]",0x30},{"'",0x34},{"bslash",0x64},
    {NULL,0}
  };
  if(!k[1] && k[0] >= 'a' && k[0] <= 'z') return 0x04 + k[0] - 'a';
  if(!k[1] && k[0] >= '1' && k[0] <= '9') return 0x1e + k[0] - '1';
  if(!k[1] && k[0] == '0') return 0x27;
  if((k[0] == 'f' || k[0] == 'F') && k[1] >= '1' && k[1] <= '9') {
    int n = atoi(k + 1);
    if(n >= 1 && n <= 10) return 0x3a + n - 1;
  }
  for(int i = 0; names[i].n; i++) if(!strcasecmp(k, names[i].n)) return names[i].c;
  return -1;
}

/* one key with optional modifier prefixes ("alt+a", "shift+ctrl+x") */
static int key_press(const char *tok) {
  uint8_t mods[3]; int nm = 0;
  char t[24]; snprintf(t, sizeof(t), "%s", tok);
  char *k = t, *plus;
  while((plus = strchr(k, '+')) && plus[1]) {
    *plus = 0;
    if(!strcasecmp(k, "ctrl")) mods[nm++] = 0x68;
    else if(!strcasecmp(k, "shift")) mods[nm++] = 0x69;
    else if(!strcasecmp(k, "alt")) mods[nm++] = 0x6a;
    else return -1;
    k = plus + 1;
    if(nm == 3) break;
  }
  int c = key_code(k);
  if(c < 0) return -1;
  for(int i = 0; i < nm; i++) { kbd_tx(mods[i]); vTaskDelay(30); }
  kbd_tx((uint8_t)c); vTaskDelay(80);
  kbd_tx(0x80 | (uint8_t)c); vTaskDelay(30);
  for(int i = nm - 1; i >= 0; i--) { kbd_tx(0x80 | mods[i]); vTaskDelay(30); }
  vTaskDelay(50);
  return 0;
}

static void type_text(const char *s) {
  for(; *s; s++) {
    char k[16];
    if(*s >= 'A' && *s <= 'Z') snprintf(k, sizeof(k), "shift+%c", *s - 'A' + 'a');
    else if(*s == ' ') snprintf(k, sizeof(k), "space");
    /* UK Atari layout (EmuTOS uk, TOS 4.04 UK): shift+; = ':', shift+. = '>', shift+, = '<',
       '\\' is the ISO key left of Z (HID 0x64 -> Atari $60) */
    else if(*s == ':') snprintf(k, sizeof(k), "shift+;");
    else if(*s == '>') snprintf(k, sizeof(k), "shift+.");
    else if(*s == '<') snprintf(k, sizeof(k), "shift+,");
    else if(*s == '_') snprintf(k, sizeof(k), "shift+-");
    else if(*s == '\\') snprintf(k, sizeof(k), "bslash");
    else snprintf(k, sizeof(k), "%c", *s);
    if(key_press(k)) printf("cannot type '%c'\r\n", *s);
  }
}

/* mdown/mup: left button state held between console commands, so a GEM
   popup can be opened with mdown, moved over with mouse, picked with mup */
static uint8_t mouse_btns = 0;

static void mouse_tx(uint8_t btns, int8_t dx, int8_t dy) {
  mcu_hw_spi_begin();
  mcu_hw_spi_tx_u08(SPI_TARGET_HID);
  mcu_hw_spi_tx_u08(SPI_HID_MOUSE);
  mcu_hw_spi_tx_u08(btns);
  mcu_hw_spi_tx_u08((uint8_t)dx);
  mcu_hw_spi_tx_u08((uint8_t)dy);
  mcu_hw_spi_end();
}

/* hid.v plays the counts out as quadrature steps (one per ~1 ms), so big
   moves go in chunks */
static void mouse_move(int dx, int dy) {
  while(dx || dy) {
    int sx = dx > 60 ? 60 : dx < -60 ? -60 : dx;
    int sy = dy > 60 ? 60 : dy < -60 ? -60 : dy;
    mouse_tx(mouse_btns, (int8_t)sx, (int8_t)sy);
    dx -= sx; dy -= sy;
    vTaskDelay(80);
  }
}

static void mouse_click(int n) {
  for(int i = 0; i < n; i++) {
    mouse_tx(1, 0, 0); vTaskDelay(60);
    mouse_tx(0, 0, 0); vTaskDelay(80);
  }
}

/* Link integrity and speed test: SPI_SYS_READ_CFG streams the core's
   gzip'd atarist.xml (~1 KB) and puff() inflates it twice (size pass,
   then data pass), so a single wrong bit fails the inflate or changes the
   FNV-1a hash of the result. */
static void xml_test(int n) {
  static uint32_t ref_hash; static unsigned ref_len;
  int ok = 0;
  for(int i = 0; i < n; i++) {
    TickType_t t0 = xTaskGetTickCount();
    char *x = sys_get_config();
    TickType_t dt = xTaskGetTickCount() - t0;
    if(!x) { printf("xml %d: read/inflate FAILED (%lu ms)\r\n", i, (unsigned long)dt); continue; }
    uint32_t h = 2166136261u; unsigned len = 0;
    for(char *c = x; *c; c++, len++) h = (h ^ (unsigned char)*c) * 16777619u;
    vPortFree(x);
    if(!ref_len) { ref_len = len; ref_hash = h; }
    int same = (len == ref_len && h == ref_hash);
    ok += same;
    if(n == 1 || !same)
      printf("xml %d: %u bytes, hash %08lx, %lu ms at spd %u -> %s\r\n", i, len, (unsigned long)h,
             (unsigned long)dt, ae350_spi_div(), same ? "OK" : "MISMATCH");
  }
  if(n > 1) printf("xml: %d/%d OK at spd %u\r\n", ok, n, ae350_spi_div());
}


static void osd_events(const char *q) {
  static const struct { const char *n; unsigned long e; } ev[] = {
    {"toggle",MENU_EVENT_TOGGLE},{"f12",MENU_EVENT_TOGGLE},{"up",MENU_EVENT_UP},{"down",MENU_EVENT_DOWN},
    {"left",MENU_EVENT_LEFT},{"right",MENU_EVENT_RIGHT},{"select",MENU_EVENT_SELECT},{"enter",MENU_EVENT_SELECT},
    {"back",MENU_EVENT_BACK},{"esc",MENU_EVENT_BACK},{"pgup",MENU_EVENT_PGUP},{"pgdn",MENU_EVENT_PGDOWN},
    {"system",MENU_EVENT_SYSTEM},{NULL,0}
  };
  char tok[16];
  while(*q) {
    while(*q == ' ') q++;
    int i = 0;
    while(*q && *q != ' ' && i < 15) tok[i++] = *q++;
    tok[i] = 0;
    if(!i) break;
    int k;
    for(k = 0; ev[k].n && strcasecmp(tok, ev[k].n); k++);
    if(!ev[k].n) { printf("unknown osd event '%s'\r\n", tok); continue; }
    menu_notify(ev[k].e);
    vTaskDelay(60);                     /* main context: the menu task runs from rtos_poll */
    extern void rtos_poll(void);
    for(int n = 0; n < 20; n++) rtos_poll();
    if(ev[k].e <= MENU_EVENT_BACK) menu_notify(MENU_EVENT_KEY_RELEASE);
    for(int n = 0; n < 20; n++) rtos_poll();
    vTaskDelay(150);
  }
}

/* ---- file upload to the SD card (hex lines, acked, for a PC script) ----
   put <file>   create/overwrite /sd/<file> (refuses atarist.ini)
   h <hex>      append bytes (up to 64, 2 hex digits each); "h0" = 64 zeros
   pend         close; prints size and CRC32
   Each h line answers "k <total>" or "e <reason>"; echo is off meanwhile. */
static FIL up_f; static int up_open; static uint32_t up_len, up_crc;
static void up_crc_add(const uint8_t *b, unsigned n) {
  while(n--) { up_crc ^= *b++; for(int k = 0; k < 8; k++) up_crc = (up_crc >> 1) ^ (0xEDB88320u & -(up_crc & 1u)); }
}
static int hexv(int c) { return c >= '0' && c <= '9' ? c - '0' : c >= 'a' && c <= 'f' ? c - 'a' + 10 : c >= 'A' && c <= 'F' ? c - 'A' + 10 : -1; }
static void up_put(const char *name) {
  char path[96];
  if(!sd_ready()) return;
  if(!name || !*name || strchr(name, '/') || !strcasecmp(name, "atarist.ini")) { printf("e name\r\n"); return; }
  if(up_open) { f_close(&up_f); up_open = 0; }
  snprintf(path, sizeof(path), "%s/%s", CARD_MOUNTPOINT, name);
  if(f_open(&up_f, path, FA_WRITE | FA_CREATE_ALWAYS) != FR_OK) { printf("e open\r\n"); return; }
  up_open = 1; up_len = 0; up_crc = 0xFFFFFFFFu;
  printf("k 0\r\n");
}
static void up_hex(const char *q) {
  uint8_t b[64]; unsigned n = 0; UINT w;
  if(!up_open) { printf("e notopen\r\n"); return; }
  if(q[0] == '0' && !q[1]) { memset(b, 0, 64); n = 64; q++; }
  else while(q[0] && q[1] && n < 64) {
    int h = hexv(q[0]), l = hexv(q[1]);
    if(h < 0 || l < 0) { printf("e hex\r\n"); return; }
    b[n++] = (uint8_t)(h << 4 | l); q += 2;
  }
  if(*q) { printf("e len\r\n"); return; }
  if(f_write(&up_f, b, n, &w) != FR_OK || w != n) { printf("e write\r\n"); return; }
  up_crc_add(b, n); up_len += n;
  printf("k %lu\r\n", (unsigned long)up_len);
}
static void up_end(void) {
  if(!up_open) { printf("e notopen\r\n"); return; }
  f_close(&up_f); up_open = 0;
  printf("done %lu bytes crc32 %08lx\r\n", (unsigned long)up_len, (unsigned long)(up_crc ^ 0xFFFFFFFFu));
}


/* read-only image inspection: per-sector CRC32 list and hex dump */
static void up_scrc(const char *name) {
  char path[96]; static uint8_t b[512]; UINT r; FIL f; unsigned long s = 0;
  if(!sd_ready() || !name) return;
  snprintf(path, sizeof(path), "%s/%s", CARD_MOUNTPOINT, name);
  if(f_open(&f, path, FA_READ) != FR_OK) { printf("e open\r\n"); return; }
  while(f_read(&f, b, sizeof(b), &r) == FR_OK && r) {
    up_crc = 0xFFFFFFFFu; up_crc_add(b, r);
    printf("s %lu %08lx\r\n", s++, (unsigned long)(up_crc ^ 0xFFFFFFFFu));
  }
  f_close(&f);
  printf("done %lu sectors\r\n", s);
}
static void up_get(const char *name, unsigned long off, unsigned long len) {
  char path[96]; uint8_t b[32]; UINT r; FIL f;
  if(!sd_ready() || !name) return;
  snprintf(path, sizeof(path), "%s/%s", CARD_MOUNTPOINT, name);
  if(f_open(&f, path, FA_READ) != FR_OK) { printf("e open\r\n"); return; }
  if(f_lseek(&f, off) != FR_OK) { f_close(&f); printf("e seek\r\n"); return; }
  while(len && f_read(&f, b, len > 32 ? 32 : len, &r) == FR_OK && r) {
    printf("g %06lx ", off);
    for(UINT i = 0; i < r; i++) printf("%02x", b[i]);
    printf("\r\n"); off += r; len -= r;
  }
  f_close(&f);
  printf("done\r\n");
}
static void up_crcfile(const char *name) {
  char path[96]; static uint8_t b[512]; UINT r; FIL f;
  if(!sd_ready() || !name) return;
  snprintf(path, sizeof(path), "%s/%s", CARD_MOUNTPOINT, name);
  if(f_open(&f, path, FA_READ) != FR_OK) { printf("e open\r\n"); return; }
  up_crc = 0xFFFFFFFFu; up_len = 0;
  while(f_read(&f, b, sizeof(b), &r) == FR_OK && r) { up_crc_add(b, r); up_len += r; }
  f_close(&f);
  printf("done %lu bytes crc32 %08lx\r\n", (unsigned long)up_len, (unsigned long)(up_crc ^ 0xFFFFFFFFu));
}

/* IDE1: zfill <f> <size> - grow /sd/<f> with zero bytes to <size> bytes, or MB with an M suffix
   (never shrinks, never
   overwrites data). Lets a hard-disk image whose data sits in its first sectors be uploaded with
   put (only the head) and then padded on the card: an upload of all the zeros would take hours. */
static void up_zfill(const char *name, const char *mb) {
  char path[96]; static uint8_t z[4096]; UINT w; FIL f;
  if(!sd_ready() || !name || !mb) { printf("usage: zfill <file> <bytes>|<MB>M\r\n"); return; }
  char *e; unsigned long target = strtoul(mb, &e, 10);
  if(*e == 'M' || *e == 'm') target *= 1024ul * 1024ul;
  if(!target || (target & 511) || target > 2047ul * 1024ul * 1024ul) { printf("size: bytes (multiple of 512) or <n>M, max 2047M\r\n"); return; }
  snprintf(path, sizeof(path), "%s/%s", CARD_MOUNTPOINT, name);
  memset(z, 0, sizeof(z));
  sdc_lock();
  if(f_open(&f, path, FA_WRITE | FA_OPEN_EXISTING) != FR_OK) { sdc_unlock(); printf("e open (file must exist)\r\n"); return; }
  unsigned long size = f_size(&f);
  if(size >= target) { f_close(&f); sdc_unlock(); printf("already %lu bytes\r\n", size); return; }
  f_lseek(&f, size);
  unsigned long chunks = 0;
  while(size < target) {
    UINT n = (target - size) > sizeof(z) ? sizeof(z) : (UINT)(target - size);
    if(f_write(&f, z, n, &w) != FR_OK || w != n) { printf("e write at %lu\r\n", size); break; }
    size += n;
    if(!(++chunks & 1023)) printf("zfill %lu MB\r\n", size >> 20);   /* every 4 MB */
  }
  f_close(&f);
  sdc_unlock();
  printf("done %lu bytes\r\n", size);
}


/* ---- bput: high-speed binary upload to /sd (HSD1 protocol) ----------------
   bput <file> <baud> [r]
     Temporary high baud for one session only. Boot default stays 115200 8N1;
     the helper returns to 115200 on finish, abort, error, 8 s without valid
     traffic, or 20 s without completing the start handshake.
   Handshake: helper prints "bput: ready ...", switches, host switches and
     sends "HSD1GO"; helper answers 'G' (at high baud, or 115200 + "bput: echo"
     in echo mode) or, after 3 s, tries 115200 and answers 'g'.
   Frame (host -> helper): A5 5A type seq len:u16 payload[len] crc32:u32
     crc32 is zlib CRC32 of type, seq, len and payload. Replies: 'A' seq
     (payload accepted, next seq = seq+1), 'A' seq (duplicate: already done),
     'N' seq (bad frame: resend seq).
   Types: 1 DATA raw bytes; 2 ZERO u32 count; 3 DEFLATE: u32 rawlen (<=32768)
     + raw deflate stream; 4 END u32 size + u32 crc32 of the whole file;
     5 ABORT.
   hsd3: any /sd root file name can be written (an existing file is overwritten),
   except falcon.ini / atarist.ini; paths, subdirectories and '..' are refused. */
/* hsd3 name checks, defined below */
static int sd_file_name(const char *in, char *out, unsigned outsz, const char **why);
static int sd_protected_name(const char *bare);
#include <setjmp.h>
#include "../puff.h"
#define BP_IDLE_MS     8000u
#define BP_HS_MS       20000u
#define BP_MAXPAY      34816u
static uint8_t bp_pay[BP_MAXPAY];
static uint8_t bp_out[32768];
static uint32_t bp_crc_tab[256]; static int bp_crc_init;
static uint32_t bp_crc32(uint32_t c, const uint8_t *b, unsigned n) {
  if(!bp_crc_init) {
    for(uint32_t i = 0; i < 256; i++) { uint32_t v = i; for(int k = 0; k < 8; k++) v = (v >> 1) ^ (0xEDB88320u & -(v & 1u)); bp_crc_tab[i] = v; }
    bp_crc_init = 1;
  }
  while(n--) c = bp_crc_tab[(c ^ *b++) & 0xFF] ^ (c >> 8);
  return c;
}
static const uint8_t *bp_src; static unsigned long bp_src_len, bp_src_pos;
static unsigned char bp_getsrc(void) { return bp_src_pos < bp_src_len ? bp_src[bp_src_pos++] : 0; }

#define UCLK_HZ_BP 50000000ul
/* pick OSCR (8..32) and divisor for the smallest baud error */
static int bp_baud_params(unsigned long baud, unsigned *osc, unsigned *div, unsigned long *actual) {
  unsigned long bestd = 0xFFFFFFFFul; int found = 0;
  if(baud < 115200ul || baud > 4000000ul) return 0;
  for(unsigned o = 8; o <= 32; o++) {
    unsigned long d = (UCLK_HZ_BP + (baud * o) / 2) / (baud * o);
    if(d < 1 || d > 65535) continue;
    unsigned long a = UCLK_HZ_BP / (o * d);
    unsigned long e = a > baud ? a - baud : baud - a;
    if(e < bestd) { bestd = e; *osc = o; *div = (unsigned)d; *actual = a; found = 1; }
  }
  if(!found) return 0;
  /* within 2.5% */
  return bestd * 1000ul <= baud * 25ul;
}

static uint32_t bp_now(void) { return (uint32_t)xTaskGetTickCount(); }
static int bp_getc(uint32_t *last, uint32_t tmo) {
  for(;;) {
    int c = ae350_getc_nb();
    if(c >= 0) { *last = bp_now(); return c; }
    if((uint32_t)(bp_now() - *last) > tmo) return -1;
  }
}
static void bp_reply(uint8_t r, uint8_t seq) { ae350_putc_raw(r); ae350_putc_raw(seq); }

static void bp_put(const char *name, const char *bauds, int echo) {
  char path[96]; FIL f; UINT w;
  unsigned osc, div; unsigned long baud, actual;
  if(!sd_ready()) { printf("bput: e sd not ready\r\n"); return; }
  char bare[84]; const char *nwhy = NULL;
  if(!sd_file_name(name, bare, sizeof(bare), &nwhy)) { printf("bput: e name (%s)\r\n", nwhy); return; }
  if(sd_protected_name(bare)) { printf("bput: e name (%s is protected)\r\n", bare); return; }
  if(!bauds) { printf("usage: bput <hs_file> <baud> [r]\r\n"); return; }
  baud = strtoul(bauds, 0, 10);
  if(!bp_baud_params(baud, &osc, &div, &actual)) { printf("bput: e baud\r\n"); return; }
  snprintf(path, sizeof(path), "%s/%s", CARD_MOUNTPOINT, bare);
  name = bare;
  sdc_lock();
  {
    FILINFO fi;
    FRESULT sr = f_stat(path, &fi);
    if(sr == FR_OK && (fi.fattrib & (AM_DIR | AM_RDO))) {
      sdc_unlock(); printf("bput: e %s is a %s\r\n", bare, (fi.fattrib & AM_DIR) ? "directory" : "read-only file"); return; }
  }
  if(f_open(&f, path, FA_WRITE | FA_CREATE_ALWAYS) != FR_OK) { sdc_unlock(); printf("bput: e open\r\n"); return; }

  printf("bput: ready %s baud %lu (osc %u div %u)%s\r\n", name, actual, osc, div, echo ? " echo" : "");
  ae350_tx_flush();
  ae350_rx_keep_nul(1);
  if(!echo) ae350_uart_set(osc, div);
  ae350_rx_flush();

  /* handshake */
  const char *magic = "HSD1GO"; unsigned mi = 0; int hs = 0; uint32_t t_hs = bp_now(), last = bp_now(), t_try = bp_now();
  int at115 = echo; (void)t_try;
  while(!hs) {
    int c = ae350_getc_nb();
    if(c >= 0) { mi = (c == magic[mi]) ? mi + 1 : (c == magic[0] ? 1 : 0); if(mi == 6) { hs = 1; break; } }
    uint32_t el = bp_now() - t_hs;
    if(el > BP_HS_MS) break;
    if(!echo && !at115 && el > 3000u) { ae350_uart_default(); at115 = 1; ae350_rx_flush(); mi = 0; }
  }
  uint32_t fcrc = 0xFFFFFFFFu, flen = 0, nframes = 0, nnak = 0, nzero = 0, ndefl = 0;
  int status = -1; const char *why = "handshake timeout";
  uint8_t expect = 0, lastseq = 0; int have_last = 0;
  unsigned e0 = ae350_rx_errors();
  if(hs) {
    ae350_putc_raw(at115 ? 'g' : 'G');
    why = "ok";
    last = bp_now();
    for(;;) {
      /* seek sync A5 5A */
      int c, st = 0;
      while(st < 2) {
        c = bp_getc(&last, BP_IDLE_MS);
        if(c < 0) { why = "idle timeout"; goto out; }
        if(st == 0) st = (c == 0xA5) ? 1 : 0;
        else st = (c == 0x5A) ? 2 : (c == 0xA5 ? 1 : 0);
      }
      uint8_t h[4]; int bad = 0;
      for(int i = 0; i < 4; i++) { c = bp_getc(&last, BP_IDLE_MS); if(c < 0) { why = "idle timeout"; goto out; } h[i] = (uint8_t)c; }
      unsigned len = h[2] | (h[3] << 8);
      if(len > BP_MAXPAY) { bad = 1; len = 0; /* resync */ }
      uint32_t crc = bp_crc32(0xFFFFFFFFu, h, 4);
      for(unsigned i = 0; i < len; i++) { c = bp_getc(&last, BP_IDLE_MS); if(c < 0) { why = "idle timeout"; goto out; } bp_pay[i] = (uint8_t)c; }
      uint8_t cb[4];
      for(int i = 0; i < 4; i++) { c = bp_getc(&last, BP_IDLE_MS); if(c < 0) { why = "idle timeout"; goto out; } cb[i] = (uint8_t)c; }
      crc = bp_crc32(crc, bp_pay, len) ^ 0xFFFFFFFFu;
      uint32_t rxcrc = cb[0] | (cb[1] << 8) | ((uint32_t)cb[2] << 16) | ((uint32_t)cb[3] << 24);
      uint8_t type = h[0], seq = h[1];
      if(bad || rxcrc != crc) { nnak++; bp_reply('N', expect); last = bp_now(); continue; }
      if(have_last && seq == lastseq) { bp_reply('A', seq); last = bp_now(); continue; }    /* duplicate */
      if(seq != expect) { nnak++; bp_reply('N', expect); continue; }
      /* process */
      if(type == 1) {
        if(f_write(&f, bp_pay, len, &w) != FR_OK || w != len) { status = 2; why = "sd write"; bp_reply('E', seq); goto out; }
        fcrc = bp_crc32(fcrc, bp_pay, len); flen += len;
      } else if(type == 2 && len == 4) {
        uint32_t cnt = bp_pay[0] | (bp_pay[1] << 8) | ((uint32_t)bp_pay[2] << 16) | ((uint32_t)bp_pay[3] << 24);
        static uint8_t zb[4096]; static int zinit; if(!zinit) { memset(zb, 0, sizeof(zb)); zinit = 1; }
        nzero += cnt;
        while(cnt) {
          UINT n = cnt > sizeof(zb) ? sizeof(zb) : cnt;
          if(f_write(&f, zb, n, &w) != FR_OK || w != n) { status = 2; why = "sd write"; bp_reply('E', seq); goto out; }
          fcrc = bp_crc32(fcrc, zb, n); flen += n; cnt -= n;
        }
      } else if(type == 3 && len > 4) {
        unsigned long raw = bp_pay[0] | (bp_pay[1] << 8) | ((unsigned long)bp_pay[2] << 16) | ((unsigned long)bp_pay[3] << 24);
        unsigned long dl = sizeof(bp_out), sl = len - 4;
        bp_src = bp_pay + 4; bp_src_len = sl; bp_src_pos = 0;
        ndefl++;
        if(raw > sizeof(bp_out) || puff(bp_out, &dl, bp_getsrc, &sl) != 0 || dl != raw) { status = 3; why = "inflate"; bp_reply('E', seq); goto out; }
        if(f_write(&f, bp_out, (UINT)dl, &w) != FR_OK || w != dl) { status = 2; why = "sd write"; bp_reply('E', seq); goto out; }
        fcrc = bp_crc32(fcrc, bp_out, (unsigned)dl); flen += (uint32_t)dl;
      } else if(type == 4 && len == 8) {
        uint32_t sz = bp_pay[0] | (bp_pay[1] << 8) | ((uint32_t)bp_pay[2] << 16) | ((uint32_t)bp_pay[3] << 24);
        uint32_t fc = bp_pay[4] | (bp_pay[5] << 8) | ((uint32_t)bp_pay[6] << 16) | ((uint32_t)bp_pay[7] << 24);
        status = (sz == flen && fc == (fcrc ^ 0xFFFFFFFFu)) ? 0 : 1;
        if(status) why = "end crc/size mismatch";
        bp_reply('A', seq); goto out;
      } else if(type == 5) { status = 4; why = "abort"; bp_reply('A', seq); goto out; }
      else { nnak++; bp_reply('N', expect); continue; }
      nframes++;
      lastseq = seq; have_last = 1; expect = (uint8_t)(seq + 1);
      bp_reply('A', seq);
      last = bp_now();   /* hsd2: idle timer counts from the ACK, not from the last RX byte
                           (a long SD write, e.g. a 1 MiB zero run > 8 s, used to trip it) */
    }
  }
out:
  f_close(&f);
  /* final report at the session baud, then back to 115200 */
  {
    char msg[200];
    uint32_t ms = bp_now() - t_hs;
    snprintf(msg, sizeof(msg), "\r\nbput: %s (%s) %lu bytes crc32 %08lx frames %lu nak %lu zero %lu defl %lu rxerr %lu %lu ms\r\n",
             status == 0 ? "done" : "FAILED", why, (unsigned long)flen, (unsigned long)(fcrc ^ 0xFFFFFFFFu),
             (unsigned long)nframes, (unsigned long)nnak, (unsigned long)nzero, (unsigned long)ndefl,
             (unsigned long)(ae350_rx_errors() - e0), (unsigned long)ms);
    if(hs) { ae350_puts(msg); ae350_tx_flush(); }
    if(!echo) ae350_uart_default();
    ae350_rx_keep_nul(0);
    ae350_rx_flush();
    ae350_puts(msg);
  }
  sdc_unlock();
}


/* ---- hsd3: SD file management (rm/del, mv, df) and shared name checks ------
   Names are /sd root file names: "name", "/name" or "/sd/name". Subdirectories,
   '\', ':', other FAT-invalid characters, ".", ".." and trailing dots/spaces are
   refused, so no path can reach outside /sd or alias a protected file. */
static int sd_file_name(const char *in, char *out, unsigned outsz, const char **why) {
  const char *s = in;
  unsigned n;
  if(!s || !*s) { *why = "empty name"; return 0; }
  if(*s == '/') s++;
  if(!strncasecmp(s, "sd/", 3)) s += 3;
  n = (unsigned)strlen(s);
  if(!n) { *why = "empty name"; return 0; }
  if(n >= outsz || n > 80) { *why = "name too long"; return 0; }
  if(!strcmp(s, ".") || !strcmp(s, "..")) { *why = "'.' or '..' not allowed"; return 0; }
  for(unsigned i = 0; i < n; i++) {
    unsigned char ch = (unsigned char)s[i];
    if(ch < 0x20 || ch == 0x7f || strchr("/\\\":*?<>|", ch)) { *why = "path or invalid character"; return 0; }
  }
  if(s[0] == ' ' || s[n - 1] == ' ' || s[n - 1] == '.') { *why = "leading/trailing space or trailing dot"; return 0; }
  memcpy(out, s, n + 1);
  return 1;
}
static int sd_protected_name(const char *bare) {
  return !strcasecmp(bare, "falcon.ini") || !strcasecmp(bare, "atarist.ini");
}
static const char *fr_name(FRESULT r) {
  static const char *n[] = { "OK", "DISK_ERR", "INT_ERR", "NOT_READY", "NO_FILE", "NO_PATH", "INVALID_NAME", "DENIED",
                             "EXIST", "INVALID_OBJECT", "WRITE_PROTECTED", "INVALID_DRIVE", "NOT_ENABLED", "NO_FILESYSTEM",
                             "MKFS_ABORTED", "TIMEOUT", "LOCKED", "NOT_ENOUGH_CORE", "TOO_MANY_OPEN_FILES", "INVALID_PARAMETER" };
  return (unsigned)r < sizeof(n) / sizeof(n[0]) ? n[r] : "?";
}

static void sd_rm(const char *cmd, const char *name) {
  char bare[84], path[96]; const char *why = NULL; FILINFO fi; FRESULT r;
  if(!name) { printf("usage: %s <file>\r\n", cmd); return; }
  if(!sd_ready()) return;
  if(!sd_file_name(name, bare, sizeof(bare), &why)) { printf("%s: ERR invalid name '%s' (%s)\r\n", cmd, name, why); return; }
  if(sd_protected_name(bare)) { printf("%s: ERR %s is protected\r\n", cmd, bare); return; }
  snprintf(path, sizeof(path), "%s/%s", CARD_MOUNTPOINT, bare);
  sdc_lock();
  r = f_stat(path, &fi);
  if(r == FR_OK && (fi.fattrib & AM_DIR)) { sdc_unlock(); printf("%s: ERR %s is a directory\r\n", cmd, bare); return; }
  if(r == FR_OK) r = f_unlink(path);
  sdc_unlock();
  if(r == FR_OK) printf("%s: OK deleted %s (%lu bytes)\r\n", cmd, bare, (unsigned long)fi.fsize);
  else printf("%s: ERR %s FatFs %d (%s)\r\n", cmd, bare, (int)r, fr_name(r));
}

static void sd_mv(const char *src, const char *dst) {
  char bs[84], bd[84], ps[96], pd[96]; const char *why = NULL; FILINFO fi; FRESULT r;
  if(!src || !dst) { printf("usage: mv <src> <dst>\r\n"); return; }
  if(!sd_ready()) return;
  if(!sd_file_name(src, bs, sizeof(bs), &why)) { printf("mv: ERR invalid source name '%s' (%s)\r\n", src, why); return; }
  if(!sd_file_name(dst, bd, sizeof(bd), &why)) { printf("mv: ERR invalid destination name '%s' (%s)\r\n", dst, why); return; }
  if(sd_protected_name(bs)) { printf("mv: ERR %s is protected\r\n", bs); return; }
  if(sd_protected_name(bd)) { printf("mv: ERR %s is protected\r\n", bd); return; }
  if(!strcasecmp(bs, bd)) { printf("mv: ERR source and destination are the same\r\n"); return; }
  snprintf(ps, sizeof(ps), "%s/%s", CARD_MOUNTPOINT, bs);
  snprintf(pd, sizeof(pd), "%s/%s", CARD_MOUNTPOINT, bd);
  sdc_lock();
  r = f_stat(ps, &fi);
  if(r != FR_OK) { sdc_unlock(); printf("mv: ERR %s FatFs %d (%s)\r\n", bs, (int)r, fr_name(r)); return; }
  if(fi.fattrib & AM_DIR) { sdc_unlock(); printf("mv: ERR %s is a directory\r\n", bs); return; }
  r = f_stat(pd, &fi);
  if(r == FR_OK) {
    sdc_unlock();
    printf("mv: ERR %s already exists%s\r\n", bd, (fi.fattrib & AM_DIR) ? " (directory)" : "");
    return;
  }
  r = f_rename(ps, pd);
  sdc_unlock();
  if(r == FR_OK) printf("mv: OK %s -> %s\r\n", bs, bd);
  else printf("mv: ERR %s -> %s FatFs %d (%s)\r\n", bs, bd, (int)r, fr_name(r));
}

static void sd_df(void) {
  DWORD fre = 0; FATFS *fs = NULL; FRESULT r;
  if(!sd_ready()) return;
  sdc_lock();
  r = f_getfree(CARD_MOUNTPOINT, &fre, &fs);
  if(r != FR_OK || !fs) { sdc_unlock(); printf("df: ERR FatFs %d (%s)\r\n", (int)r, fr_name(r)); return; }
  {
    uint64_t tot_cl = fs->n_fatent > 2 ? (uint64_t)(fs->n_fatent - 2) : 0;
    uint64_t spc = fs->csize, ss = 512;          /* FF_MIN_SS == FF_MAX_SS == 512 */
    uint64_t clbytes = spc * ss;
    uint64_t tot_b = tot_cl * clbytes, fre_b = (uint64_t)fre * clbytes;
    const char *fst = fs->fs_type == FS_FAT12 ? "FAT12" : fs->fs_type == FS_FAT16 ? "FAT16" :
                      fs->fs_type == FS_FAT32 ? "FAT32" :
#if FF_FS_EXFAT
                      fs->fs_type == FS_EXFAT ? "exFAT" :
#endif
                      "?";
    sdc_unlock();
    printf("df: %s %s\r\n", CARD_MOUNTPOINT, fst);
    printf("  total %llu MiB (%llu KiB, %llu bytes)\r\n", (unsigned long long)(tot_b >> 20),
           (unsigned long long)(tot_b >> 10), (unsigned long long)tot_b);
    printf("  free  %llu MiB (%llu KiB, %llu bytes)\r\n", (unsigned long long)(fre_b >> 20),
           (unsigned long long)(fre_b >> 10), (unsigned long long)fre_b);
    printf("  used  %llu MiB (%llu KiB)\r\n", (unsigned long long)((tot_b - fre_b) >> 20), (unsigned long long)((tot_b - fre_b) >> 10));
    printf("  clusters: %lu free of %lu, %lu sectors (%lu KiB) per cluster, %lu-byte sectors\r\n",
           (unsigned long)fre, (unsigned long)tot_cl, (unsigned long)spc, (unsigned long)(clbytes >> 10), (unsigned long)ss);
  }
}


/* ---- BLI-112: persistent Falcon NVRAM to/from SD card (/sd/nvram.bin) ----- */
static int nvram_checksum_ok(const uint8_t buf[64]) {
  uint8_t sum = 0;
  for(int i = 14; i <= 61; i++) sum = (uint8_t)(sum + buf[i]);
  return buf[62] == (uint8_t)(~sum) && buf[63] == sum;
}

static int nvram_load_file(const char *name, int quiet) {
  char bare[84], path[96]; const char *why = NULL;
  if(!sd_file_name(name, bare, sizeof(bare), &why)) {
    if(!quiet) printf("nvram load: ERR invalid name '%s' (%s)\r\n", name, why);
    return 0;
  }
  if(sd_protected_name(bare)) {
    if(!quiet) printf("nvram load: ERR %s is protected\r\n", bare);
    return 0;
  }
  snprintf(path, sizeof(path), "%s/%s", CARD_MOUNTPOINT, bare);
  FIL f; UINT br = 0; uint8_t buf[64];
  sdc_lock();
  FRESULT r = f_open(&f, path, FA_READ | FA_OPEN_EXISTING);
  if(r != FR_OK) {
    sdc_unlock();
    if(!quiet) printf("nvram load: ERR open %s: FatFs %d (%s)\r\n", bare, (int)r, fr_name(r));
    return 0;
  }
  FSIZE_t sz = f_size(&f);
  if(sz == 64) r = f_read(&f, buf, 64, &br);
  f_close(&f);
  sdc_unlock();
  if(sz != 64 || r != FR_OK || br != 64) {
    printf("NVRAM: ignoring %s (size %lu, want 64)\r\n", bare, (unsigned long)sz);
    return 0;
  }
  if(!nvram_checksum_ok(buf)) {
    printf("NVRAM: ignoring %s (bad Atari NVRAM checksum %02x %02x)\r\n", bare, buf[62], buf[63]);
    return 0;
  }
  sys_nvram_write(buf);
  printf("NVRAM: loaded %s (64 bytes, checksum OK)\r\n", bare);
  return 1;
}

static int nvram_save_file(const char *name, int quiet) {
  char bare[84], path[96]; const char *why = NULL;
  if(!sd_file_name(name, bare, sizeof(bare), &why)) {
    if(!quiet) printf("nvram save: ERR invalid name '%s' (%s)\r\n", name, why);
    return 0;
  }
  if(sd_protected_name(bare)) {
    if(!quiet) printf("nvram save: ERR %s is protected\r\n", bare);
    return 0;
  }
  uint8_t buf[64];
  sys_nvram_read(buf);
  if(quiet && !nvram_checksum_ok(buf)) {
    printf("NVRAM: skipping auto-save (checksum invalid %02x %02x)\r\n", buf[62], buf[63]);
    return 0;
  }
  snprintf(path, sizeof(path), "%s/%s", CARD_MOUNTPOINT, bare);
  FIL f; UINT bw = 0;
  sdc_lock();
  FRESULT r = f_open(&f, path, FA_WRITE | FA_CREATE_ALWAYS);
  if(r == FR_OK) {
    r = f_write(&f, buf, 64, &bw);
    FRESULT rc = f_close(&f);
    if(r == FR_OK) r = rc;
  }
  sdc_unlock();
  if(r != FR_OK || bw != 64) {
    printf("NVRAM: ERR write %s: FatFs %d (%s)\r\n", bare, (int)r, fr_name(r));
    return 0;
  }
  printf("NVRAM: saved %s (64 bytes, checksum %s)\r\n", bare, nvram_checksum_ok(buf) ? "OK" : "INVALID");
  return 1;
}

static void nvram_dump(void) {
  uint8_t buf[64];
  sys_nvram_read(buf);
  for(int row = 0; row < 64; row += 16) {
    printf("  %02x:", row);
    for(int j = 0; j < 16; j++) printf(" %02x", buf[row + j]);
    printf("\r\n");
  }
  uint8_t sum = 0;
  for(int i = 14; i <= 61; i++) sum = (uint8_t)(sum + buf[i]);
  printf("NVRAM checksum: bytes[62..63]=%02x %02x (expected %02x %02x -> %s)\r\n",
         buf[62], buf[63], (uint8_t)(~sum), sum, nvram_checksum_ok(buf) ? "OK" : "INVALID");
}

void nvram_boot_load(void) {
  if(!ae350_link_up() || !sdc_get_cwd(0)) return;
  nvram_load_file("nvram.bin", 1);
}

void nvram_poll(void) {
  static TickType_t last_poll = 0;
  static TickType_t dirty_since = 0;
  static int dirty_pending = 0;
  if(!ae350_link_up() || !sdc_get_cwd(0)) return;
  TickType_t now = xTaskGetTickCount();
  if(!dirty_pending) {
    if((now - last_poll) < pdMS_TO_TICKS(500)) return;
    last_poll = now;
    if(sys_nvram_is_dirty()) {
      dirty_pending = 1;
      dirty_since = now;
    }
  } else {
    if((now - dirty_since) >= pdMS_TO_TICKS(2000)) {
      dirty_pending = 0;
      last_poll = now;
      nvram_save_file("nvram.bin", 1);
    }
  }
}

static void nvram_cmd(int argc, char **argv) {
  if(argc < 2) { printf("usage: nvram load [file] | save [file] | dump\r\n"); return; }
  if(!ae350_link_up()) { printf("companion link not up\r\n"); return; }
  if(!strcmp(argv[1], "dump")) { nvram_dump(); return; }
  if(!strcmp(argv[1], "load")) {
    if(!sd_ready()) return;
    nvram_load_file(argc > 2 ? argv[2] : "nvram.bin", 0);
    return;
  }
  if(!strcmp(argv[1], "save")) {
    if(!sd_ready()) return;
    nvram_save_file(argc > 2 ? argv[2] : "nvram.bin", 0);
    return;
  }
  printf("usage: nvram load [file] | save [file] | dump\r\n");
}

static void run_line(const char *line) {
  char *argv[4]; int argc = 0;
  char buf[160];
  snprintf(buf, sizeof(buf), "%s", line);       /* split a copy, echo the raw line */
  char *p = buf;
  while(argc < 4) {
    while(*p == ' ' || *p == '\t') p++;
    if(!*p) break;
    argv[argc++] = p;
    /* the last argument of mount keeps its spaces (long file names) */
    if(argc == 3 && !strcasecmp(argv[0], "mount")) break;
    while(*p && *p != ' ' && *p != '\t') p++;
    if(*p) *p++ = 0;
  }
  if(!argc) return;
  const char *c = argv[0];
  if(!strcmp(c, "h")) { up_hex(argc > 1 ? argv[1] : ""); return; }
  if(!strcmp(c, "put")) { sdc_log = 0; up_put(argc > 1 ? argv[1] : NULL); return; }
  if(!strcmp(c, "pend")) { up_end(); return; }
  if(!strcmp(c, "bput")) { bp_put(argc > 1 ? argv[1] : NULL, argc > 2 ? argv[2] : NULL, argc > 3 && !strcmp(argv[3], "r")); return; }
  if(!strcmp(c, "rm") || !strcmp(c, "del")) { sd_rm(c, argc > 1 ? argv[1] : NULL); return; }
  if(!strcmp(c, "mv")) { sd_mv(argc > 1 ? argv[1] : NULL, argc > 2 ? argv[2] : NULL); return; }
  if(!strcmp(c, "df")) { sd_df(); return; }
  if(!strcmp(c, "nvram")) { nvram_cmd(argc, argv); return; }
  if(!strcmp(c, "scrc")) { up_scrc(argc > 1 ? argv[1] : NULL); return; }
  if(!strcmp(c, "get")) { up_get(argc > 1 ? argv[1] : NULL, argc > 2 ? strtoul(argv[2], 0, 0) : 0, argc > 3 ? strtoul(argv[3], 0, 0) : 512); return; }
  if(!strcmp(c, "crc")) { up_crcfile(argc > 1 ? argv[1] : NULL); return; }
  if(!strcmp(c, "zfill")) { up_zfill(argc > 1 ? argv[1] : NULL, argc > 2 ? argv[2] : NULL); return; }
  int link = ae350_link_up();

  if(!strcmp(c, "?") || !strcasecmp(c, "help")) { help(); return; }
  if(!strcmp(c, "sdstate")) { sdstate(); return; }
  if(!strcmp(c, "sdrw")) { sdrw(); return; }
  if(!strcmp(c, "sdwlog")) { sdwlog(argc > 1 ? atoi(argv[1]) : 64); return; }
  if(!strcmp(c, "sdlog")) {
    if(argc > 1) sdc_log = !strcmp(argv[1], "on");
    printf("sdlog %s\r\n", sdc_log ? "on" : "off");
    return;
  }
  if(!strcmp(c, "spd")) {
    if(argc > 1) ae350_spi_set_div((unsigned)atoi(argv[1]));
    printf("bit-bang delay %u MSR reads per half period\r\n", ae350_spi_div());
    return;
  }
  if(!link && (!strcmp(c, "s") || !strcmp(c, "i") || !strcmp(c, "w") || !strcmp(c, "c") ||
               !strcmp(c, "sd") || !strcmp(c, "ls") || !strcmp(c, "mount") ||
               !strcmp(c, "eject") || !strcmp(c, "save"))) {
    printf("companion link not up (see boot messages)\r\n");
    return;
  }
  if(!strcmp(c, "osd")) {
    if(!link) { printf("companion link not up\r\n"); return; }
    const char *q = line; while(*q == ' ') q++; q += 3;
    osd_events(q); printf("ok\r\n"); return;
  }
  if(!strcmp(c, "s")) { core_status(); return; }
  if(!strcmp(c, "usb")) { if(link) usb_status(); else printf("companion link not up\r\n"); return; }
  if(!strcmp(c, "uh")) { if(link) usbh_console(line); else printf("companion link not up\r\n"); return; }
  if(!strcmp(c, "i")) { irq_report(); return; }
  if(!strcmp(c, "w") || !strcmp(c, "c")) { st_reset(c[0] == 'c'); return; }
  if(!strcmp(c, "sd")) {
    if(argc > 1 && !strcmp(argv[1], "init")) sdc_init();
    sd_status();
    return;
  }
  if(!strcmp(c, "ls")) { sd_ls(argc > 1 ? argv[1] : NULL); return; }
  /* SCSI1: mount/eject scsiN (N = SCSI ID 0..6) */
  if((!strcmp(c, "mount") || !strcmp(c, "eject")) && argc > 1 && !strncasecmp(argv[1], "scsi", 4)) {
    const char *a = argv[1] + 4;
    if(a[0] < '0' || a[0] > '6' || a[1]) { printf("SCSI ID must be 0..6 (scsi0..scsi6)\r\n"); return; }
    int id = a[0] - '0';
    if(!strcmp(c, "mount")) {
      if(argc < 3) { printf("usage: mount scsi0..scsi6 <file>\r\n"); return; }
      int u = falcon_scsi_unit_for_id(id, 1);
      if(u < 0) { printf("all 7 SCSI units are in use (eject one first)\r\n"); return; }
      printf("SCSI ID %d -> unit %d\r\n", id, u);
      sd_mount(falcon_scsi_drive(u), argv[2]);
    } else {
      int u = falcon_scsi_unit_for_id(id, 0);
      if(u < 0) { printf("no disk on SCSI ID %d\r\n", id); return; }
      sd_eject(falcon_scsi_drive(u));
      falcon_scsi_release(u);
    }
    return;
  }
  if(!strcmp(c, "mount")) {
    int d = parse_drive(argc > 1 ? argv[1] : NULL);
    if(d < 0 || argc < 3) { printf("usage: mount a|ide0|ide1|scsi0..6 <file>\r\n"); return; }
    sd_mount(d, argv[2]);
    return;
  }
  if(!strcmp(c, "eject")) {
    int d = parse_drive(argc > 1 ? argv[1] : NULL);
    if(d < 0) { printf("usage: eject a|ide0|ide1|scsi0..6\r\n"); return; }
    sd_eject(d);
    return;
  }
  if(!strcmp(c, "ide")) { falcon_ide_status(); return; }
  if(!strcmp(c, "scsi")) { falcon_scsi_status(); return; }
  if(!strcmp(c, "save")) {
    if(!sd_ready()) return;
    inifile_write("falcon.ini");                 /* BLI-15: never atarist.ini (ST core) */
    printf("settings written to %s/falcon.ini\r\n", CARD_MOUNTPOINT);
    return;
  }
  if(!strcmp(c, "key") || !strcmp(c, "type") || !strcmp(c, "mouse") || !strcmp(c, "click") ||
     !strcmp(c, "mdown") || !strcmp(c, "mup")) {
    if(!link) { printf("companion link not up (see boot messages)\r\n"); return; }
    if(!strcmp(c, "key")) {
      /* argv holds at most 3 tokens: walk the raw line instead */
      const char *q = line; while(*q == ' ') q++; q += 3;
      char tok[24];
      while(*q) {
        while(*q == ' ') q++;
        int i = 0;
        while(*q && *q != ' ' && i < 23) tok[i++] = *q++;
        tok[i] = 0;
        if(i && key_press(tok)) printf("unknown key '%s'\r\n", tok);
      }
    } else if(!strcmp(c, "type")) {
      const char *q = line; while(*q == ' ') q++; q += 4; if(*q == ' ') q++;
      type_text(q);
    } else if(!strcmp(c, "mouse")) {
      if(argc < 3) { printf("usage: mouse <dx> <dy>\r\n"); return; }
      mouse_move(atoi(argv[1]), atoi(argv[2]));
    } else if(!strcmp(c, "mdown")) {
      mouse_btns = 1; mouse_tx(1, 0, 0);
    } else if(!strcmp(c, "mup")) {
      mouse_btns = 0; mouse_tx(0, 0, 0);
    } else mouse_click(argc > 1 ? atoi(argv[1]) : 1);
    printf("ok\r\n");
    return;
  }
  if(!strcmp(c, "xml")) {
    if(!link) { printf("companion link not up (see boot messages)\r\n"); return; }
    xml_test(argc > 1 ? atoi(argv[1]) : 1);
    return;
  }
  if(!strcmp(c, "cfg")) {
    if(cfg) config_dump(); else printf("no core config loaded\r\n");
    return;
  }

  /* not a command: mailbox echo (v4 behaviour, used by the cartridge) */
  printf("helper: got %u bytes: ", (unsigned)strlen(line));
  for(const char *q = line; *q; q++) ae350_putc((*q >= 'a' && *q <= 'z') ? *q - 32 : *q);
  printf("\r\n");
}

static char line[160];
static unsigned n;

void console_init(void) {
  help();
  ae350_puts("> ");
}

void console_poll(void) {
  int c;
  while((c = ae350_getc_nb()) >= 0) {
    if(c == '\r' || c == '\n') {
      if(c == '\n' && n == 0) continue;           /* CR LF */
      line[n] = 0;
      if(!up_open) ae350_puts("\r\n");
      if(n) run_line(line);
      n = 0;
      if(!up_open) ae350_puts("> ");
    } else if(c == 8 || c == 127) {
      if(n) { n--; ae350_puts("\b \b"); }
    } else if(c >= 32) {
      if(!up_open) ae350_putc((char)c);
      if(n < sizeof(line) - 1) line[n++] = (char)c;
    }
  }
}
