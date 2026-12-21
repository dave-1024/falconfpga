# TT-RAM: an optional 16 MB add-on (EXPERIMENTAL)

**TT-RAM** is 16 MB of extra memory at address `$01000000`. Only the 68030 processor can reach it.
It is an **optional add-on** and it is **experimental**: it is **off by default**, and with it off
the core behaves like a normal Falcon. Nothing else in the core depends on it.

What has been checked on the board so far (all of it on the merged main build with TT-RAM switched on from the menu, 5 December 2026; the same checks were first passed on the earlier TT8c build, 4 December 2026):

- FreeMiNT with XaAES and the TeraDesk desktop boots with TT-RAM on and shows about 13.9 MB of
  TT-RAM free, next to about 13.9 MB of normal ST-RAM.
- A TT-RAM stress test written for this project (TT8TEST: code, stacks, file reads and program
  loading in TT-RAM, with the processor's caches on) finishes with no errors.
- TOS 4.04 still boots to the desktop with TT-RAM off (5 December 2026, merged main build).

What has **not** been tested is noted where it comes up below.

## Switching it on

1. Press **F12** to open the on-screen menu.
2. Open **Settings** and move to **TT-RAM (exp)**.
3. Choose **16MB EXPERIMENTAL**. (**Off** is the default.)
4. Restart the Falcon so that TOS starts up again and can find the memory.

You can also set it in `falcon.ini` with the line `var T=1`. This is the same kind of line as
`var A=1` for sound; we have only tried the menu on the board, so treat the `falcon.ini` line as
untested.

While you are testing, please don't use the menu's **Save settings** item.

## FreeMiNT

FreeMiNT (with XaAES and TeraDesk) works with TT-RAM on. It finds the memory by itself and
reports it as free memory in TeraDesk. Earlier versions of this core hung or crashed FreeMiNT
with TT-RAM on; that is fixed. FreeMiNT does not need the AUTO-folder tools below.

## NetBSD

**NetBSD 11.1/atari does not work with TT-RAM switched on.** Run NetBSD with TT-RAM switched
**off** (the default, 14 MB of normal Falcon memory). With TT-RAM off, NetBSD boots to its login
prompt and runs the X11 desktop.

**This is a bug in NetBSD itself, not in the FalconFPGA core.** When NetBSD starts, it draws up a
map of the memory it can use. With 14 MB of normal memory plus 16 MB of TT-RAM (30 MB in total),
two parts of that map overlap, and NetBSD stops while it starts up (the problem is in NetBSD's
`pmap_bootstrap` code). With more TT-RAM the overlap does not happen: in the Hatari emulator, for
example, NetBSD works when it is set up with 32 MB of TT-RAM (46 MB in total).

If a future feature adds more TT-RAM, for example with a second SDRAM module, NetBSD with TT-RAM
would probably work.

## A compatibility note: some programs and TT-RAM

Some programs misbehave when TT-RAM is switched on: they may crash, show a messed-up screen, or
play no sound. **This is not a bug in the core.** The same programs would misbehave on a real
Falcon fitted with a fast-RAM (accelerator) board.

The reason is that some of the Falcon's chips can only reach the normal Falcon memory (ST-RAM):

- the **blitter**, which copies graphics on screen;
- **DMA sound**, which plays samples and music;
- the **video** chip, which reads the screen from memory;
- the **disk DMA**, which moves data for the hard disk and floppy.

If a program puts one of those buffers (a screen, a sound sample or a disk buffer) in TT-RAM, or
simply assumes that all memory is ST-RAM, that chip cannot reach it, and the program breaks.

**What to do:**

- Switch TT-RAM **off** for those programs, or
- Use the program's **program flags** (small utilities such as the TOS program-flags tools or
  `prgflags`) to tell TOS to load that program into ST-RAM only.

Programs that are written to use TT-RAM properly can run from it and use the extra memory.

## The AUTO-folder tools: TTRAM, BLITON and BLITFIX

A ready-made floppy image, [`tools/blitfix/blitfix.st`](../tools/blitfix/blitfix.st), has an
`AUTO` folder with three small programs. TOS runs the programs in the AUTO folder at start-up, in
the order they are stored there:

1. **TTRAM.PRG** (written for this project)
2. **BLITON.PRG** (written for this project)
3. **BLITFIX.PRG** (agranlund's free `tftools` blitfix, GPL-2.0)

The order matters, because BLITFIX needs TT-RAM to be registered first, and TTRAM is the program
that registers it.

### TTRAM.PRG: the TT-RAM driver

The Falcon's TOS 4.04 was written for a machine with no fast RAM, so it does not look for memory
at `$01000000`. Without help, TOS would never know the 16 MB is there, and programs could not use
it. (On real Atari machines with fast RAM, such as the TT, a driver program does this job too.)

TTRAM.PRG is that driver. At start-up it:

- checks whether any TT-RAM has already been registered (for example by EmuTOS). If so, it prints
  "already installed" and does nothing more;
- measures how much memory is at `$01000000`, and notices if TT-RAM is switched off;
- tells TOS about it with the TOS call `Maddalt()` ("add alternate RAM"), and fills in the two
  system values that record where the extra memory ends (`$5A4` and `$5A8`);
- adds a 64 KB buffer in ST-RAM, called `_FRB`, that can be used to copy data between TT-RAM and
  the chips that can only reach ST-RAM. TTRAM.PRG then stays in memory so this buffer remains
  available.

After this, programs that ask TOS for memory from TT-RAM (`Mxalloc`) can get it.

### BLITON.PRG: switching the blitter on

BLITON.PRG asks TOS whether a blitter is present and, if so, switches it on (`Blitmode(1)`). It
then prints the blitter's state on screen.

It is there because TOS 2.06 leaves the blitter switched off when it finds a 68030, so it has to be
switched on by hand. We have not recorded whether TOS 4.04 does the same, so we don't know whether
BLITON is needed under TOS 4.04. It is included to be on the safe side.

### BLITFIX.PRG: keeping the blitter away from TT-RAM

The blitter, like the other chips above, can only reach ST-RAM. If the blitter is on and TOS or a
program asks it to draw using memory in TT-RAM, the blitter uses the matching address in ST-RAM
instead, which gives wrong pictures or crashes. BLITFIX stops this. It is a standard tool, also
used on real accelerated Atari machines, and it does nothing if TT-RAM is not registered, so it is
safe to leave in the AUTO folder when TT-RAM is off.

What BLITFIX does depends on the TOS version:

- **TOS 2.06 / 3.06** (the ST/STE versions): BLITFIX patches TOS's own drawing routines so that
  they use the processor instead of the blitter whenever the memory is outside the blitter's
  reach.
- **TOS 4.04** (the Falcon): BLITFIX uses its "simple" mode. It switches the blitter off for TOS
  and ignores requests to switch it back on. When a program asks whether there is a blitter,
  BLITFIX only says "yes" if the program is running in ST-RAM. So programs in ST-RAM can still use
  the blitter, while programs in TT-RAM are told there isn't one. If NVDI or Warp9 (graphics
  accelerators) starts, BLITFIX also tells it there is no blitter, so it doesn't crash.

**The "safe text" option.** BLITFIX has a built-in option called safe text, which is on by default.
It makes bold, slanted, outlined and scaled text be drawn by the processor instead of the blitter,
which is slower. On the old ST/STE version of this core, running TOS 2.06, this made the **VDI
Text Effects** score in GEMBENCH drop a lot with BLITFIX installed. This option belongs to the
TOS 2.06 / 3.06 patches above; from reading BLITFIX's source, the simple mode used for TOS 4.04
does not use these patches. **We have not measured GEMBENCH with BLITFIX on the Falcon core with
TOS 4.04, so we can't say what, if anything, it costs there.**

## EmuTOS or TOS 4.04?

- **EmuTOS 1.4** finds TT-RAM by itself (its welcome screen lists the extra "Alt-RAM"), so it does
  not need TTRAM.PRG, which just prints "already installed". EmuTOS also knows the blitter cannot reach
  TT-RAM, and hides the blitter when TT-RAM is present, so BLITON cannot switch it on. Under
  EmuTOS, BLITFIX does not change how EmuTOS draws; it only lets programs running in ST-RAM see the
  real blitter. No blitter under EmuTOS with TT-RAM is normal behaviour, not a bug.
  (The part about the blitter comes from reading the programs' source code, and has not been
  tested on the board.)
- **TOS 4.04** needs TTRAM.PRG so that it knows about the TT-RAM. **We have not yet tested
  TTRAM.PRG, BLITON and BLITFIX together under TOS 4.04 on the Falcon core with TT-RAM on**, so
  treat that combination as untested.

## Hard-disk drivers and the blitter

Some hard-disk drivers can use the blitter to speed up disk transfers (for example HDDriver has
such an option). Because the blitter cannot reach TT-RAM, leave that option off when TT-RAM is on.
BLITFIX does not cover it. This is the same advice owners of real accelerated Ataris are given
([Badwolf on exxos's forum](https://www.exxosforum.co.uk/forum/viewtopic.php?start=560&t=5934)).

## Credits

- **agranlund**: BLITFIX (`tftools`), GPL-2.0. The source and licence are in
  [`tools/blitfix/blitfix_src/`](../tools/blitfix/blitfix_src/).
