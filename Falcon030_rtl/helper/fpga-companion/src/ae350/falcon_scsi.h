/*
  falcon_scsi.h - SCSI1: Falcon SCSI-2 disks for the AE350 helper (falcon.ini keys, SCSI IDs and
  INQUIRY strings sent to the core). FalconFPGA, GPL-3.0-or-later.
*/
#ifndef FALCON_SCSI_H
#define FALCON_SCSI_H
#include <ff.h>

#define FALCON_SCSI_UNITS 7           /* core units 0..6 = companion drives 5, 6, 7, 1, 8, 9, 10 */
#define FALCON_SCSI_IDS   7           /* SCSI IDs 0..6 (7 is the Falcon itself) */

int  falcon_scsi_drive(int unit);               /* unit -> companion drive, -1 if none */
int  falcon_scsi_unit(int drive);               /* companion drive -> unit, -1 if not SCSI */
int  falcon_scsi_ini_line(char *line);          /* 1 if the line was a scsiN... key */
void falcon_scsi_ini_write(FIL *file);          /* write the scsiN_* keys back */
void falcon_scsi_attach(int unit, FIL *fil, const char *name);  /* before the core is told */
int  falcon_scsi_unit_for_id(int id, int claim);/* console: unit serving ID (claim: first free) */
void falcon_scsi_release(int unit);             /* console eject: the ID is free again */
void falcon_scsi_status(void);                  /* console 'scsi' */
#endif
