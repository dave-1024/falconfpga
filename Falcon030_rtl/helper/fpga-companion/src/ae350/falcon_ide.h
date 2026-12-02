/*
  falcon_ide.h - IDE1: Falcon IDE hard-disk options for the AE350 helper (falcon.ini keys,
  IDENTIFY strings and byte order sent to the core). FalconFPGA, GPL-3.0-or-later.
*/
#ifndef FALCON_IDE_H
#define FALCON_IDE_H
#include <ff.h>

#define FALCON_IDE_DRIVE0 2           /* sd_card slot / companion drive of IDE unit 0 (master) */
#define FALCON_IDE_UNITS  2

int  falcon_ide_ini_line(char *line);           /* 1 if the line was an ideN... key */
void falcon_ide_ini_write(FIL *file);           /* write the ideN_* keys back */
void falcon_ide_attach(int unit, FIL *fil, const char *name);  /* before the core is told */
void falcon_ide_status(void);                   /* console 'ide' */
#endif
