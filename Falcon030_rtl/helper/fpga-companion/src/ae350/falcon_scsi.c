/*
  falcon_scsi.c - SCSI1: Falcon SCSI-2 disks for the AE350 helper.

  FalconFPGA, Falcon030_rtl/helper. Copyright (C) 2026 FalconFPGA project (dave-1024).
  SPDX-License-Identifier: GPL-3.0-or-later

  The Falcon core's SCSI port (hdl/peri/falcon_scsi.v, an NCR 5380 behind the DMA chip) serves up to
  seven disks, one per SCSI ID 0..6 like a full SCSI bus. Core unit 0..6 reads companion drive 5, 6, 7,
  1, 8, 9 and 10, with the same sector protocol as
  the floppy and IDE (sdc.c), so mounting, link tables, direct mapping and card writes are unchanged.
  Each unit answers on one SCSI ID (0..6; the Falcon is ID 7). Modelled on falcon_ide.c.

    scsi0=/sd/disk.img      mount at boot as SCSI ID 0 (on unit 0; another free unit if that is taken)
    scsi0_vendor=<text>     INQUIRY vendor, up to 8 characters
    scsi0_product=<text>    INQUIRY product, up to 16 characters (default: image file name)
    scsi0_rev=<text>        INQUIRY revision, up to 4 characters
    scsi0_wp=1              write protect (WRITE commands fail with DATA PROTECT)
    scsi0_unit=<0..6>       optional: pin the ID to a core unit (Save writes it when ID != unit)
    (scsi1 ... scsi6 the same; the number is the SCSI ID)

  An image picked in the F12 menu (SCSI 0: .. SCSI 6: = units 0..6) without a scsiN= line takes the
  unit number as its ID if that is free, else the lowest free ID. The ID, write protect flag and
  strings go to the core with sysctrl command 12 (hdl/misc/sysctrl.v) just before the image is
  reported as inserted, so the core answers INQUIRY correctly from the first command.
*/
#include <stdio.h>
#include <string.h>
#include <strings.h>
#include <stdlib.h>
#include <ff.h>

#include "../mcu_hw.h"
#include "../spi.h"
#include "../sdc.h"
#include "falcon_scsi.h"

#define SPI_SYS_SCSI_CFG 12

static const int unit_drive[FALCON_SCSI_UNITS] = { 5, 6, 7, 1, 8, 9, 10 };

static char vendor[FALCON_SCSI_IDS][9];
static char product[FALCON_SCSI_IDS][17];
static char rev[FALCON_SCSI_IDS][5];
static char wprot[FALCON_SCSI_IDS];
static signed char unit_id[FALCON_SCSI_UNITS] = { -1, -1, -1, -1, -1, -1, -1 };   /* ID served by each unit */
static signed char id_unit_pin[FALCON_SCSI_IDS] = { -1, -1, -1, -1, -1, -1, -1 };
static char sent_product[FALCON_SCSI_UNITS][17];

int falcon_scsi_drive(int unit) {
  return (unit >= 0 && unit < FALCON_SCSI_UNITS) ? unit_drive[unit] : -1;
}

int falcon_scsi_unit(int drive) {
  for(int u = 0; u < FALCON_SCSI_UNITS; u++) if(unit_drive[u] == drive) return u;
  return -1;
}

static void copy_str(char *dst, const char *src, int max) {
  int n = 0;
  while(*src == ' ' || *src == '\t') src++;
  while(src[n] && n < max) { dst[n] = src[n]; n++; }
  while(n > 0 && (dst[n-1] == ' ' || dst[n-1] == '\t' || dst[n-1] == '\r' || dst[n-1] == '\n')) n--;
  dst[n] = '\0';
}

static int unit_busy(int u) {
  return unit_id[u] >= 0 || sdc_get_image_name(unit_drive[u]) != NULL;
}

/* unit that serves this ID; claim: if none, take the pinned unit or the first free one */
int falcon_scsi_unit_for_id(int id, int claim) {
  if(id < 0 || id >= FALCON_SCSI_IDS) return -1;
  for(int u = 0; u < FALCON_SCSI_UNITS; u++) if(unit_id[u] == id) return u;
  if(!claim) return -1;
  int p = id_unit_pin[id];
  if(p >= 0 && p < FALCON_SCSI_UNITS && unit_id[p] < 0) { unit_id[p] = id; return p; }
  /* seven units for seven IDs: unit N normally serves ID N (F12 'SCSI N:') */
  if(!unit_busy(id)) { unit_id[id] = id; return id; }
  for(int u = 0; u < FALCON_SCSI_UNITS; u++)
    if(!unit_busy(u)) { unit_id[u] = id; return u; }
  return -1;
}

void falcon_scsi_release(int unit) {
  if(unit >= 0 && unit < FALCON_SCSI_UNITS) unit_id[unit] = -1;
}

int falcon_scsi_ini_line(char *line) {
  /* scsiN=..., scsiN_vendor=, scsiN_product=, scsiN_rev=, scsiN_wp=, scsiN_unit= (N = SCSI ID 0..6) */
  if(strncasecmp(line, "scsi", 4) || line[4] < '0' || line[4] > '6') return 0;
  int id = line[4] - '0';
  char *key = line + 5;
  char *eq = strchr(line, '=');
  if(!eq) return 0;
  char *val = eq + 1;
  while(*val == ' ' || *val == '\t') val++;
  *eq = '\0';
  for(char *e = eq - 1; e >= key && (*e == ' ' || *e == '\t'); e--) *e = '\0';
  if(!*key) {
    char v[256];
    copy_str(v, val, sizeof(v) - 1);
    if(*v) {
      int u = falcon_scsi_unit_for_id(id, 1);
      if(u >= 0) sdc_set_default(unit_drive[u], v);
      else printf("falcon.ini: scsi%d: no free SCSI unit\r\n", id);
    }
  } else if(!strcasecmp(key, "_vendor")) {
    copy_str(vendor[id], val, 8);
  } else if(!strcasecmp(key, "_product")) {
    copy_str(product[id], val, 16);
  } else if(!strcasecmp(key, "_rev")) {
    copy_str(rev[id], val, 4);
  } else if(!strcasecmp(key, "_wp")) {
    wprot[id] = atoi(val) ? 1 : 0;
  } else if(!strcasecmp(key, "_unit")) {
    int u = atoi(val);
    if(u >= 0 && u < FALCON_SCSI_UNITS) {
      id_unit_pin[id] = u;
      /* a unit whose image came from a driveN= line takes this ID */
      if(unit_id[u] < 0) {
        int taken = 0;
        for(int k = 0; k < FALCON_SCSI_UNITS; k++) if(unit_id[k] == id) taken = 1;
        if(!taken) unit_id[u] = id;
      }
    }
  } else return 0;
  return 1;
}

void falcon_scsi_ini_write(FIL *file) {
  char str[64];
  int any = 0;
  for(int id = 0; id < FALCON_SCSI_IDS; id++) {
    int u = falcon_scsi_unit_for_id(id, 0);
    int pin = (u >= 0 && u != id && sdc_get_image_name(unit_drive[u])) ? u : -1;
    if(!(vendor[id][0] || product[id][0] || rev[id][0] || wprot[id] || pin >= 0)) continue;
    if(!any) f_puts("\n; SCSI disks (the image itself is drive5= drive6= drive7= drive1= drive8= drive9= drive10= for units 0-6)\n", file);
    any = 1;
    if(pin >= 0)      { snprintf(str, sizeof(str), "scsi%d_unit=%d\n", id, pin);        f_puts(str, file); }
    if(vendor[id][0]) { snprintf(str, sizeof(str), "scsi%d_vendor=%s\n", id, vendor[id]); f_puts(str, file); }
    if(product[id][0]){ snprintf(str, sizeof(str), "scsi%d_product=%s\n", id, product[id]); f_puts(str, file); }
    if(rev[id][0])    { snprintf(str, sizeof(str), "scsi%d_rev=%s\n", id, rev[id]);       f_puts(str, file); }
    if(wprot[id])     { snprintf(str, sizeof(str), "scsi%d_wp=1\n", id);                  f_puts(str, file); }
  }
}

static void send_cfg(int unit, int id, int wp, const char *v, const char *p, const char *r) {
  unsigned char b[28];
  memset(b, ' ', sizeof(b));
  for(int i = 0; i < 8 && v[i]; i++)  b[i] = v[i];
  for(int i = 0; i < 16 && p[i]; i++) b[8 + i] = p[i];
  for(int i = 0; i < 4 && r[i]; i++)  b[24 + i] = r[i];
  mcu_hw_spi_begin();
  mcu_hw_spi_tx_u08(SPI_TARGET_SYS);
  mcu_hw_spi_tx_u08(SPI_SYS_SCSI_CFG);
  mcu_hw_spi_tx_u08((unsigned char)((wp ? 0x80 : 0) | ((unit & 7) << 4) | (id & 7)));
  for(int i = 0; i < 28; i++) mcu_hw_spi_tx_u08(b[i]);
  mcu_hw_spi_end();
}

/* called by sdc_image_open() for drives 5/6/7/1 with the file open and the SD lock held,
   before SPI_SDC_INSERTED tells the core about the image */
void falcon_scsi_attach(int unit, FIL *fil, const char *name) {
  (void)fil;
  if(unit < 0 || unit >= FALCON_SCSI_UNITS) return;
  int id = unit_id[unit];
  if(id < 0) {
    /* picked in the menu or by driveN=: the unit number if free, else the lowest free ID */
    int used[FALCON_SCSI_IDS] = { 0 };
    for(int u = 0; u < FALCON_SCSI_UNITS; u++) if(u != unit && unit_id[u] >= 0) used[(int)unit_id[u]] = 1;
    if(!used[unit]) id = unit;
    else for(int i = 0; i < FALCON_SCSI_IDS; i++) if(!used[i]) { id = i; break; }
    if(id < 0) id = unit;
    unit_id[unit] = id;
  }
  char p[17];
  if(product[id][0]) strcpy(p, product[id]);
  else {
    /* file name without the extension, like the IDE model default */
    const char *base = strrchr(name, '/'); base = base ? base + 1 : name;
    int n = 0;
    while(base[n] && base[n] != '.' && n < 16) { p[n] = base[n]; n++; }
    p[n] = '\0';
    if(!n) strcpy(p, "SCSI DISK");
  }
  const char *v = vendor[id][0] ? vendor[id] : "FALCFPGA";
  const char *r = rev[id][0] ? rev[id] : "SCS1";
  send_cfg(unit, id, wprot[id], v, p, r);
  strcpy(sent_product[unit], p);
  printf("SCSI ID %d (unit %d): vendor '%s', product '%s', rev '%s'%s\r\n", id, unit, v, p, r,
         wprot[id] ? ", write protected" : "");
}

void falcon_scsi_status(void) {
  for(int u = 0; u < FALCON_SCSI_UNITS; u++) {
    int d = unit_drive[u];
    char *n = sdc_get_image_name(d);
    if(unit_id[u] >= 0) printf("SCSI unit %d (drive %d) ID %d: ", u, d, unit_id[u]);
    else printf("SCSI unit %d (drive %d) ID -: ", u, d);
    printf("%s%s%s\r\n", n ? sdc_get_cwd(d) : "", n ? "/" : "", n ? n : "(empty)");
    if(n && unit_id[u] >= 0) printf("  sent to core: product '%s'%s\r\n", sent_product[u], wprot[(int)unit_id[u]] ? ", wp" : "");
  }
  for(int id = 0; id < FALCON_SCSI_IDS; id++)
    if(vendor[id][0] || product[id][0] || rev[id][0] || wprot[id] || id_unit_pin[id] >= 0)
      printf("  ini scsi%d: vendor '%s' product '%s' rev '%s' wp %d unit %d\r\n", id, vendor[id], product[id],
             rev[id], wprot[id], id_unit_pin[id]);
}
