# Boot floppy: TT-RAM + blitter for TOS 2.06 on the 68030 STE core

> **Note (8 Dec 2026):** written for the ST/STE 68030 core, and the notes below are from that work. The same floppy is described for the Falcon core's optional, experimental TT-RAM in [`docs/TT-RAM.md`](../../docs/TT-RAM.md).

`blitfix.st` (720 KB). AUTO folder, in this order (TOS runs AUTO programs in directory order):

1. `TTRAM.PRG` (ours, `ttram.s`): finds the 030-side TT-RAM at `$01000000` (512 KB steps until a bus error;
   refuses if `$01xxxxxx` mirrors ST-RAM, i.e. TT-RAM switched off), `Maddalt()`s it, sets `$5A4`/`$5A8`
   and adds an `_FRB` cookie (64 KB ST-RAM DMA bounce buffer, kept resident). No PMMU use (written before the core had a PMMU; the PMMU is on main since 9fe250b, but TTRAM.PRG still needs none),
   which is why agranlund's `fastram.prg` (builds a PMMU table) is not used. Skips itself if `Mxalloc(-1,1)` > 0.
2. `BLITON.PRG` (ours, `bliton.s`): `Blitmode(1)` if a blitter is present; prints the mode ($0003).
3. `BLITFIX.PRG`: agranlund's tftools blitfix (GPL-2.0, source and licence in `blitfix_src/`, prebuilt binary
   from tftools). It needs TT-RAM registered (`$5A8` magic + `$5A4`), so it runs after TTRAM. On TOS 2.06 it
   patches the VDI/line-A blit routines to fall back to software when an address is outside the blitter's
   24-bit range, and itself calls `Blitmode(1)` (so BLITON is a belt-and-braces print of the state).

Root: `BFTEST.PRG` (ours, `bftest.s`, header flags 7 = loads and mallocs in TT-RAM): GEM test, run from the
desktop. `vro_cpyfm` from a TT-RAM buffer (`Mxalloc(,1)`) to the screen and from the screen to a second TT-RAM
buffer with the blitter on; checks the pixels and that the ST-RAM alias (address & `$FFFFFF`) of the destination
is unchanged. Prints Blitmode, its basepage and buffer addresses, PASS/FAIL; waits for a key.

Under EmuTOS 1.4 (from the source, not yet tested on the board): TTRAM.PRG prints "already installed" because
EmuTOS registers TT-RAM itself; BLITON cannot switch the blitter on because EmuTOS hides it when TT-RAM is present
(bios/machine.c detect_blitter: the blitter only has 24-bit addressing); BLITFIX does not patch EmuTOS's drawing, it
only lets programs running in ST-RAM see the real blitter (blitfix.txt). So the floppy is safe with EmuTOS, EmuTOS stays
TT-RAM safe and its own drawing does not use the blitter. That is normal behaviour, not a bug.

Why: the STE blitter has 24 address bits on the ST bus and cannot reach TT-RAM; a blit from or to `$01xxxxxx`
would hit ST-RAM at the low 24 bits. Without BLITFIX (TTRAM + BLITON only) the TOS 2.06 desktop draws no icons
and bombs (2 bombs) on the board.

Build: `bash mk.sh ttram.s TTRAM.PRG`, `bash mk.sh bliton.s BLITON.PRG`, `bash mk.sh bftest.s BFTEST.PRG 7`
(GNU m68k as/ld/objcopy; code is PC-relative, no relocation table). Image: `mformat -C -f 720`, `mmd ::/AUTO`,
`mcopy` the three AUTO programs in the order above, then `BFTEST.PRG`.
