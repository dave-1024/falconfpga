/*
  falcon_ide.c - IDE1: Falcon IDE hard-disk options for the AE350 helper.

  FalconFPGA, Falcon030_rtl/helper. Copyright (C) 2026 FalconFPGA project (dave-1024).
  SPDX-License-Identifier: GPL-3.0-or-later

  The Falcon core's IDE (hdl/peri/falcon_ide.v) serves IDE unit 0 from companion drive 2 and unit 1
  from drive 3: the same sector protocol as the floppy (sdc.c), so mounting, the link table, direct
  mapping and card writes are unchanged. This file adds what the floppy does not need:

    ide0=/sd/hd0.img        mount at boot (alias of drive2=; drive2= written by Save works too)
    ide0_model=<text>       IDENTIFY model, up to 40 characters (what HDX/AHDI/HDDRIVER show and check)
    ide0_serial=<text>      IDENTIFY serial number, up to 20 characters
    ide0_fw=<text>          IDENTIFY firmware revision, up to 8 characters
    ide0_swap=auto|0|1      data byte order: 0 = image holds the bytes as the Falcon sees them in
                            memory (Hatari images, Linux mkfs.fat images), 1 = raw dump of a real
                            Falcon disk (PC byte order). Default 0: raw sectors, no
                            look inside the image. auto (opt-in) = guess from sector 0
    (ide1... the same for the slave)

  Default model when ide0_model is not set: the image file name without the extension (Hybrid030
  FALCON.CFG HD0NAME rule). The strings and the swap flag go to the core with sysctrl command 11
  (hdl/misc/sysctrl.v) just before the image is reported as inserted, so the core has them before
  the guest can issue IDENTIFY DEVICE.
*/
#include <stdio.h>
#include <string.h>
#include <strings.h>
#include <ctype.h>
#include <stdlib.h>
#include <ff.h>

#include "../mcu_hw.h"
#include "../spi.h"
#include "../sdc.h"
#include "falcon_ide.h"

#define SPI_SYS_IDE_STR 11

static char ide_model[FALCON_IDE_UNITS][41];
static char ide_serial[FALCON_IDE_UNITS][21];
static char ide_fw[FALCON_IDE_UNITS][9];
static int  ide_swap_cfg[FALCON_IDE_UNITS] = { 0, 0 };     /* -1 auto (opt-in), 0 (default: raw sectors as-is), 1 */
static int  ide_swap_used[FALCON_IDE_UNITS];
static char ide_model_used[FALCON_IDE_UNITS][41];

static void copy_str(char *dst, const char *src, int max) {
  int n = 0;
  while(*src == ' ' || *src == '\t') src++;
  while(src[n] && n < max) { dst[n] = src[n]; n++; }
  dst[n] = '\0';
}

int falcon_ide_ini_line(char *line) {
  /* ideN=..., ideN_model=..., ideN_serial=..., ideN_fw=..., ideN_swap=... */
  if(strncasecmp(line, "ide", 3) || line[3] < '0' || line[3] > '1') return 0;
  int u = line[3] - '0';
  char *key = line + 4;
  char *eq = strchr(line, '=');
  if(!eq) return 0;
  char *val = eq + 1;
  while(*val == ' ' || *val == '\t') val++;
  *eq = '\0';
  /* trim the key */
  for(char *e = eq - 1; e >= key && (*e == ' ' || *e == '\t'); e--) *e = '\0';
  if(!*key) {
    if(*val) sdc_set_default(FALCON_IDE_DRIVE0 + u, val);
  } else if(!strcasecmp(key, "_model")) {
    copy_str(ide_model[u], val, 40);
  } else if(!strcasecmp(key, "_serial")) {
    copy_str(ide_serial[u], val, 20);
  } else if(!strcasecmp(key, "_fw")) {
    copy_str(ide_fw[u], val, 8);
  } else if(!strcasecmp(key, "_swap")) {
    ide_swap_cfg[u] = !strcasecmp(val, "auto") ? -1 : atoi(val) ? 1 : 0;
  } else return 0;
  return 1;
}

void falcon_ide_ini_write(FIL *file) {
  char str[64];
  int any = 0;
  for(int u = 0; u < FALCON_IDE_UNITS; u++) {
    if(ide_model[u][0] || ide_serial[u][0] || ide_fw[u][0] || ide_swap_cfg[u] != 0) {
      if(!any) f_puts("\n; IDE hard disks (the image itself is drive2= / drive3=)\n", file);
      any = 1;
    }
    if(ide_model[u][0])  { snprintf(str, sizeof(str), "ide%d_model=%s\n", u, ide_model[u]);  f_puts(str, file); }
    if(ide_serial[u][0]) { snprintf(str, sizeof(str), "ide%d_serial=%s\n", u, ide_serial[u]); f_puts(str, file); }
    if(ide_fw[u][0])     { snprintf(str, sizeof(str), "ide%d_fw=%s\n", u, ide_fw[u]);         f_puts(str, file); }
    if(ide_swap_cfg[u] != 0) { snprintf(str, sizeof(str), "ide%d_swap=%s\n", u, ide_swap_cfg[u] < 0 ? "auto" : "1"); f_puts(str, file); }
  }
}

/* Byte order from sector 0. The core's swap=0 hands the image bytes over in memory order.
   - DOS MBR signature 55 AA at 510 in file order: swap 0 (EmuTOS reads PC partitions this way);
     AA 55: the image is a raw dump of a disk written by a real Falcon -> swap 1.
   - Atari root sector: first partition entry at $1C6 (flag, then "GEM"/"BGM"/"XGM"/"RAW" id);
     in file order -> swap 0, byte-pairs swapped ("EG?M" style) -> swap 1. */
static int detect_swap(const unsigned char *s) {
  static const char *ids[] = { "GEM", "BGM", "XGM", "RAW", "LNX", "MIX", "UNX", "MAC", "F32" };
  if(s[510] == 0x55 && s[511] == 0xAA) return 0;
  if(s[510] == 0xAA && s[511] == 0x55) return 1;
  for(unsigned i = 0; i < sizeof(ids) / sizeof(ids[0]); i++) {
    if(!memcmp(s + 0x1C7, ids[i], 3)) return 0;
    /* swapped: bytes at $1C6..$1C9 become $1C7,$1C6,$1C9,$1C8 -> id[0] at $1C6, id[2] at $1C9 */
    if(s[0x1C6] == (unsigned char)ids[i][0] && s[0x1C9] == (unsigned char)ids[i][1] &&
       s[0x1C8] == (unsigned char)ids[i][2]) return 1;
  }
  return 0;
}

static void send_strings(int unit, int swap, const char *model, const char *serial, const char *fw) {
  unsigned char b[68];
  memset(b, ' ', sizeof(b));
  for(int i = 0; i < 40 && model[i]; i++)  b[i] = model[i];
  for(int i = 0; i < 20 && serial[i]; i++) b[40 + i] = serial[i];
  for(int i = 0; i < 8 && fw[i]; i++)      b[60 + i] = fw[i];
  mcu_hw_spi_begin();
  mcu_hw_spi_tx_u08(SPI_TARGET_SYS);
  mcu_hw_spi_tx_u08(SPI_SYS_IDE_STR);
  mcu_hw_spi_tx_u08((unsigned char)((swap ? 2 : 0) | (unit & 1)));
  for(int i = 0; i < 68; i++) mcu_hw_spi_tx_u08(b[i]);
  mcu_hw_spi_end();
}

/* called by sdc_image_open() for drives 2/3 with the file open and the SD lock held,
   before SPI_SDC_INSERTED tells the core about the image */
void falcon_ide_attach(int unit, FIL *fil, const char *name) {
  if(unit < 0 || unit >= FALCON_IDE_UNITS) return;
  int swap = ide_swap_cfg[unit];
  if(swap < 0) {
    static unsigned char sec[512];
    UINT br = 0;
    swap = 0;
    if(f_lseek(fil, 0) == FR_OK && f_read(fil, sec, 512, &br) == FR_OK && br == 512)
      swap = detect_swap(sec);
    f_lseek(fil, 0);
  }
  char model[41];
  if(ide_model[unit][0]) strcpy(model, ide_model[unit]);
  else {
    /* file name without the extension, like Hybrid030 (HD0.IMG -> HD0) */
    const char *base = strrchr(name, '/'); base = base ? base + 1 : name;
    int n = 0;
    while(base[n] && base[n] != '.' && n < 40) { model[n] = base[n]; n++; }
    model[n] = '\0';
    if(!n) strcpy(model, "FalconFPGA IDE disk");
  }
  char serial[21];
  if(ide_serial[unit][0]) strcpy(serial, ide_serial[unit]);
  else snprintf(serial, sizeof(serial), "FPGA-IDE-%d", unit);
  const char *fw = ide_fw[unit][0] ? ide_fw[unit] : "IDE1";
  send_strings(unit, swap, model, serial, fw);
  ide_swap_used[unit] = swap;
  strcpy(ide_model_used[unit], model);
  printf("IDE %d: model '%s', serial '%s', fw '%s', swap %d%s\r\n", unit, model, serial, fw, swap,
         ide_swap_cfg[unit] < 0 ? " (auto)" : "");
}

void falcon_ide_status(void) {
  for(int u = 0; u < FALCON_IDE_UNITS; u++) {
    char *n = sdc_get_image_name(FALCON_IDE_DRIVE0 + u);
    printf("IDE %d (%s): %s%s%s\r\n", u, u ? "slave" : "master",
           n ? sdc_get_cwd(FALCON_IDE_DRIVE0 + u) : "", n ? "/" : "", n ? n : "(empty)");
    printf("  ini: model '%s' serial '%s' fw '%s' swap %s\r\n", ide_model[u], ide_serial[u], ide_fw[u],
           ide_swap_cfg[u] < 0 ? "auto" : ide_swap_cfg[u] ? "1" : "0");
    if(n) printf("  sent to core: model '%s', swap %d\r\n", ide_model_used[u], ide_swap_used[u]);
  }
}
