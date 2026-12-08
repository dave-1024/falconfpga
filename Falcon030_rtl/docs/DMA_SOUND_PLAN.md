# DMA sound and the sound crossbar (DMA1b)

Status: on `main` since 2 Dec 2026 (first flashed as **DMA1b**), and part of every build since, including the current **FDSND** build. Source: `hdl/peri/falcon_dmasnd.v` (`f05c153` + Falcon-exact rates in `b675cab`). This page is the 2 Dec 2026 record; the DSP's serial output (SSI) has since been connected to the crossbar, see [DSP.md](DSP.md). (The helper named here, falcon1c, is long superseded; the current helper is falcon3+usbh7.)

## What the Falcon has

The Falcon030 replaces the STe's DMA sound with a "crossbar" (matrix): sources (DMA playback, DSP
transmit, the external DSP port, the ADC) can be connected to destinations (DAC, DSP receive, external
port, DMA record). The YM2149 does not go to the speaker directly: it goes into the codec's ADC, and an
adder in front of the DAC mixes the ADC with whatever the crossbar sends to the DAC.

```
PSG (YM) --+-- ADC --(gain $8939)--+------------------+
mic -------+   ($8938 per channel) |                  |  adder ($8937)   DAC -> HDMI audio
                                   +-> crossbar --DAC-+--(atten $893A)-->
DMA play ($8900-$8921) -----------> crossbar (dest $8932, clocks $8930/$8934/$8935)
```

## Registers (byte addresses, all in $FFFF89xx)

| Address | Use | Implemented |
|---|---|---|
| $8900 | interrupt select: b0 play->GPIP7, b1 record->GPIP7, b2 play->Timer A, b3 record->Timer A | yes, reset $05 |
| $8901 | b0 play, b1 play loop, b4 record, b5 record loop, b7 select record registers | play yes; record stub |
| $8903/05/07 | frame start (24 bit, even) | yes, play and record sets |
| $8909/0B/0D | frame counter (current DMA address, read) | yes |
| $890F/11/13 | frame end (exclusive) | yes |
| $8920 | b1:0 play tracks - 1, b5:4 monitored track | yes |
| $8921 | b7 mono (8-bit only), b6 16-bit, b1:0 STe-compatible rate: on a real Falcon 12292/24585/49170 Hz (25.175 MHz/256/8,4,2); 6.25 kHz mutes. Hatari still uses 6258/12517/25033/50066 | yes, reset $03 |
| $8922 / $8924 | STe Microwire: $8922 reads 0, $8924 inverts what was written and flips back | yes |
| $8930 | crossbar source clocks/handshake (DMA play clock b2:1: 00 25.175 MHz, 01 external, 10 32 MHz) | clock used; rest read-back |
| $8932 | crossbar destinations (DAC source b14:13: 00 DMA, 01 DSP, 10 external, 11 ADC) | DAC source used; rest read-back |
| $8934 / $8935 | external / internal clock divider (0 = STe rates, else clock/256/(N+1)) | $8935 used |
| $8936 / $8937 | record tracks / adder input (b0 ADC, b1 crossbar) | $8937 used, reset 3 |
| $8938 / $8939 | ADC input per channel (b1 left, b0 right: 1 = PSG, 0 = mic) / ADC gain LLLLRRRR (+1.5 dB steps) | yes, reset $0300 |
| $893A | DAC attenuation, b11:8 left, b7:4 right (-1.5 dB steps) | yes |
| $893C | codec status | read-back, reset $2401 |
| $893E-$8943 | GPx direction / data (DSP connector) | read-back |

## How it works in the FPGA

* **Clock domain:** clk_32. The CPU reaches the registers through the same `io_ext` handshake as the
  blitter (`falcon_core.v` `sel_snd`); the module waits 4 clk_32 so the 030 write data has settled,
  does the access once, and holds `done` until the select drops.
* **Memory:** word reads on the SDRAM controller's DMA port, shared with the floppy DMA by a small owner
  mux in `falcon_soc.v` (floppy first, outputs registered so the 80 MHz controller still samples flops).
  A 16-word prefetch FIFO is refilled when it drops to 12. The port sits above the CPU in the
  controller's priority, so the CPU only loses the slots actually used: 16-bit stereo at 50 kHz is about
  100k reads/s at 75 ns each, under 1% of SDRAM time. 030 cycle timing itself is unchanged (reads only,
  so no cache or `buf2` invalidation is needed).
* **Frames:** the counter is the fetch address. At the end of a frame the loop bit (taken when play was
  started, as measured on a real Falcon) restarts from the start/end registers as they are *now*;
  without loop, $8901 bit 0 clears and the FIFO plays out. Writing 0 to bit 0 stops at once.
* **Sample clock:** a 28-bit phase accumulator on clk_32 makes the exact Falcon rates
  (25.175 MHz/256/(N+1) = 49170, 32780 ... Hz; 32 MHz/256/(N+1) = 62500 ... Hz). With $8935=0 the
  STe-compatible rates are also taken from 25.175 MHz (49170/24585/12292 Hz for $8921 bits 3/2/1;
  6.25 kHz mutes), as on a real Falcon and as Paula 2.2 assumes (12.3/24.6/49.2 kHz). Hatari still
  uses the STE/TT table (50066/25033/12517/6258 Hz) in that mode.
  Each tick consumes one frame: 2 x tracks words (16-bit), 2 x tracks bytes (8-bit stereo, high byte
  left) or 1 byte (8-bit mono). The monitored track goes to the DAC. 8-bit samples are scaled x64, as
  Hatari does.
* **Interrupts:** SNDINT (MFP GPIP7) and SOUNDINT (MFP Timer A input) are low while a frame plays, if
  enabled in $8900, and go high for 2 us at a loop restart (so AER picks start or end of frame).
* **DAC mix (62.5 kHz):** PSG x ADC gain (Hatari table: index 0 = x0.2, 15 = x2.67) per $8938 channel
  select, plus the crossbar DAC source, added per $8937, times the $893A attenuation, saturated to
  16 bits. Settings Hatari calls "DAC muted" (STe 6258 Hz with divider 0, dividers 6, 8, 10, 12-15)
  output silence, PSG included. The stereo result replaces the YM-only feed into the HDMI audio
  (Sound out = HDMI); the HDMI side picks the newest value at 48 kHz (sample and hold, no resampling
  filter yet). Sound out = Off is unchanged (pure DVI).
* **Stubs (as of 2 Dec 2026):** DMA record (runs until stopped, counter stays at the start), DSP (the DSP has since arrived, see the status line), external port,
  microphone (silent), external clock (no samples), handshake modes. Their registers read back.

## Level note

TOS 4.04 never writes $8939 at boot (only XBIOS `soundcmd`), so the PSG runs at gain index 0 = x0.2
(-14 dB) relative to the YM1 build, as on Hatari. Programs that call `soundcmd(LTGAIN/RTGAIN)` raise it.

## Sources

* Hatari `src/falcon/crossbar.c` (register meaning, reset values, measured loop/SNDINT behaviour,
  Falcon rate and volume tables, mute rules) and `src/ioMemTabFalcon.c` (register map). Hatari's
  `Crossbar_DetectSampleRate` still returns `Ste_SampleRates` (6258/12517/25033/50066 Hz) when the
  internal divider is 0; a real Falcon clocks that mode from 25.175 MHz, so we do not follow Hatari
  there.
* Atari Compendium, "The Falcon030 Sound System" (Devconnect prescaler 0 = STe/TT030 compatible
  rates; 6.258 kHz is not supported and Soundcmd SETPRESCALE 6.25 kHz mutes the sound system).
* Paula 2.2 (PAULA_E.TXT / HISTORY.TXT): F030 STE-compatible rates listed as 12.3 / 24.6 / 49.2 kHz
  versus STE 12.5 / 25 / 50 and TT 12.6 / 25.1 / 50.3, a ~35 cent pitch difference.
* Hatari `src/dmaSnd.c` and MiSTeryNano `gstmcu.v` / `gstshifter.v` (STe DMA: fetch-address counter,
  word FIFO, high byte = left), reference copy in `reference/misterynano_tc138k/` (now in the archive zip in `Historic_retired_workbench/`).
* TOS 4.04 XBIOS sound code ($E06200-$E06840): word accesses to $8902/$8936/$8938/$893A, which the
  register port supports.
* Atari Falcon030 Service Guide (SNDINT/SOUNDINT), as quoted in crossbar.c.

## Tests

* `sim/tb_dmasnd.v` (iverilog): register read-back and reset values, 16-bit stereo at 49170 Hz, end of
  frame, loop reload with new registers, 8-bit stereo, gain, mic select, attenuation, 6.25 kHz mute,
  STe-compatible 25/50 kHz tick counts at the Falcon 24585/49170 Hz rates. DONE, errs=0.
* `sim/dmasnd/dmatest.s` -> AUTO\DMATEST.PRG: 10 s DMA 16-bit stereo sine (L 1024 Hz, R 2049 Hz,
  -6 dBFS) through DMA play -> DAC, then 5 s YM 440 Hz. On the board, from flash: L 1024.4 Hz /
  R 2048.8 Hz, both -9.3 dBFS, 0 dips, 0 phase jumps, no held runs, crosstalk about -42 dB; YM 440 Hz
  at -30.1 dBFS, clean.

## Board results (flash DMA1 / DMA1b, 2 Dec 2026)

* **Isolation test** (`isotest.st`, four 5 s segments): YM 300 Hz + DMA 1200 Hz, then swapped, then
  each alone. Every segment had full capture coverage, 0 held-sample runs, 0 dips, 0 phase jumps.
  Combined levels matched the solo levels (YM -21.0 dBFS, DMA -9.3 dBFS); the unused tone sat at the
  noise floor (about -64 dBFS). Clean.
* **Choppiness** reported on the first MOD captures was a fault in the recording script
  (`-use_wallclock_as_timestamps` plus a small ALSA queue), not a gap in the core. There are no gaps
  in the sound reaching HDMI.
* **MODs at 25 kHz:** a real player (Paula 2.4) plays at the correct tempo and pitch on DMA1b, with
  the Falcon STE-compatible rates (24585 / 49170 / 12292 Hz). Tempo ratio vs a reference render was
  1.000 at 25 kHz, interpolate off.
* **50 kHz with interpolation** overloads the 16 MHz 030 (CPU load bar pegged, tempo around 0.58x).
  That is expected on a real unaccelerated Falcon; it is not a DMA or IRQ fault. Pitch/DMA rate stayed
  correct.
* **PSG digi** (`psgdigi3`, 8 kHz and 16 kHz 440 Hz sines, then a drum sample): clean on DMA1b, no
  bombs, no dropouts, no held samples, no clipping. Pitch 439.5 Hz at both rates (within about 0.1%
  of Hatari Falcon: 8 kHz -0.035%, 16 kHz +0.102%). A small second harmonic is from the YM volume
  curve.

## Next (decisions, 2 Dec 2026)

Sound playback is done: DMA at 49170 / 24585 / 12292 Hz, the YM2149, and YM sample playback,
all checked on the board.

- **Analogue (headphone / line) output:** parked for now. Sound is HDMI only.
- **48 kHz resampling into HDMI:** parked. Not critical, because current displays and capture
  devices play the native Falcon rates fine. Revisit only if a display has problems.
- **Recording:** the Tang Console has no audio input (a real input would need an add-on such
  as a Pmod). The plan is a built-in test tone on the record path: 500 Hz on one channel and
  1 kHz on the other, with an F12 menu option to swap left and right, so a record-then-playback
  check proves recording works and software that uses recording does not hang. Planned next
  after the TRAKPLAY crash investigation.
- **DSP:** separate work, for later. *(Done since: the DSP exists and its SSI is connected to the crossbar; see [DSP.md](DSP.md).)*
