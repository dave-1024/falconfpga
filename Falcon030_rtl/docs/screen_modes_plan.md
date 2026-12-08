# Falcon screen modes: inventory and plan (modes branch, 1 Dec 2026)

**Status (2 Dec 2026):** done and in **DMA1b** on `main` (board results from M1f, below). All the
standard Falcon screen modes work on RGB and VGA, including a 320×200 true-colour GEM desktop; the
debug rows are off. The heading and plan list below are the original 1–2 Dec 2026 notes from the
modes work and are kept as a record.

**Later (by 8 Dec 2026):** the items this page lists as not covered (overscan, custom sizes, register-driven horizontal geometry) were done after it was written. Screen modes that games and demos set up themselves are now placed on the HDMI picture the way a real Falcon places them, and a picture too big for the screen is shrunk to fit (see the front-page README and [DESIGN.md](DESIGN.md)). The "today" sections below describe the 1–2 Dec state, not the current one. All of it is in the current **FDSND** build.

Starting point: F1b (origin/falcon 58945a8). The RGB-monitor modes with at most 240 lines go through the DDR3 frame buffer
(`falcon_ddr3_fb.v`); everything else uses the direct, genlocked HDMI-row path in `falcon_scanout.v`.

## How a mode reaches HDMI today

- `videl_regs.v` turns the registers into planes (0 = true colour, 1/2/4/8), `hdbl`, `vdbl`, `height`, `linebytes`.
  - `height = (VDE-VDB)/2` (halved again for VGA double-scan). The interlace bit is ignored, so a 400-line interlaced picture reads as 200 lines.
  - `hdbl = linebytes < planes*80`. For true colour `hdbl` is forced to 0, so 320-wide true colour is fetched as 640 words (the right half shows the next line).
- RGB monitor with height <= 240: native-time decode into DDR3 (F1/F2). RGB with height > 240: HDMI-row fetch, not tied to the native beam, so raster effects and Timer B do not line up.
- `linebytes == 0 || > 640` gives black (Hybrid030 M11d guard). That blocks 640-wide true colour (1280 B) and true-colour overscan.
- **SDRAM fetch is the real limit.** The scanout fetches one 16-pixel group (1/2/4/8 words, or 1 word per true-colour pixel), then decodes it (one column per clk32), then fetches the next group. It never overlaps the two.
  - Measured in simulation (copy of `sim/tb_sdram_fast.v`, scanout port only): **13.0 clk32 per burst-2 request = 4 bytes per 408 ns, about 9.8 MB/s**. The 4-phase clk32/clk_sd handshake costs this, not the 75 ns SDRAM slot.
  - Line time is about groups x (requests x 13 + 16 or 32 columns + 3) clk32. Budget: 2048 clk32 per RGB native line (64 us), 1016 per VGA HDMI row (31.75 us), 2032 for a line-doubled VGA line.

## Board results: M1f (modes 95dafea, 2 Dec 2026)

M1f = M1e with the debug readout rows switched off (`DBG_HUD = 0` in `falcon_soc.v`; nothing else changed, CPU
sources byte-identical). `falcon_M1f.fs` md5 210dea44eb359bbc767f3733b6c82ef8: 0 errors, timing_pairs rc=0, no
negative slack (TNS 0 on every clock), Fmax clk_cpu030 16.318 MHz (57 levels), clk32 32.535, sd80 118.839, hdmi 69.143.
Written to flash 0 (op 53 end 0x04AB000, op 66 verify OK), cold boot: desktop without the bottom rows, both alerts OK.
MODETEST spot check on the flashed build: RGB r00, r04, r08, r10, r12, r14, r17 and VGA v00, v04, v08, v11, v13, v15
all as in M1e (the VGA frames were taken with the on-screen menu open on top).

## Board results: M1e (modes 41a733e, 2 Dec 2026)

Build M1e (`falcon_M1e.fs` md5 c908075a9b1ae1e0bd29c12fffa5cf71): 0 errors, timing_pairs rc=0, no negative slack
(TNS 0 on every clock), Fmax clk_cpu030 17.269 MHz, clk32 37.06, sd80 122.60, hdmi 32.79. CPU cycle counts identical
to the base (speed/runall cmp). Same picture checks on the SRAM-loaded build: TOS desktop, Drive D: alert, Save Desktop
alert, FrontBench Timer B split OK, FrontBench count 1981 (M1b 1983, F1b 1945).
M1e was then written to flash 0 (verify OK) and cold-booted from flash: desktop, both alerts and the FrontBench split
again OK, FrontBench count 1970 (run-to-run noise; M1b from flash gave 1983 and 1968).

Test program: `modetest.s` (AUTO folder, `Setscreen` per mode, label top-left, colour bars / 256-colour gradient / true-colour
R/G/B/grey ramps), checked against Hatari 2.5 first. The small debug HUD rows at the bottom of every frame (M1e and earlier) were the existing
diagnostic overlay, not part of the picture; M1f removes them.

| # | Monitor | Mode (VsetMode) | Result |
|---|---|---|---|
| r00 | RGB | 320x200 16c ($0022) | Works |
| r01 | RGB | 320x200 256c ($0023) | Works |
| r02 | RGB | 320x200 true colour ($0024) | Works |
| r03 | RGB | 320x200 4c ($0021) | Works |
| r04 | RGB | 640x200 2c ($0028) | Works |
| r05 | RGB | 640x200 4c ($0029) | Works |
| r06 | RGB | 640x200 16c ($002A) | Works |
| r07 | RGB | 640x200 256c ($002B) | Works |
| r08 | RGB | 640x200 true colour ($002C) | Works |
| r09 | RGB | 640x400i 2c ($0128) | Works |
| r10 | RGB | 640x400i 16c ($012A) | Works |
| r11 | RGB | 320x400i 256c ($0123) | Works |
| r12 | RGB | 640x400i 256c ($012B) | Works |
| r13 | RGB | 320x400i true colour ($0124) | Works |
| r14 | RGB | 640x400i true colour ($012C) | Works |
| r15 | RGB | ST low ($00A2) | Works |
| r16 | RGB | ST medium ($00A9) | Works |
| r17 | RGB | ST high ($01A8) | Works |
| v00 | VGA | 320x240 16c ($0112) | Works |
| v01 | VGA | 320x240 256c ($0113) | Works |
| v02 | VGA | 320x240 true colour ($0114) | Works |
| v03 | VGA | 320x240 4c ($0111) | Works |
| v04 | VGA | 640x480 2c ($0018) | Works |
| v05 | VGA | 640x480 4c ($0019) | Works |
| v06 | VGA | 640x480 16c ($001A) | Works |
| v07 | VGA | 640x480 256c ($001B) | Works |
| v08 | VGA | 320x480 16c ($0012) | Works |
| v09 | VGA | 320x480 256c ($0013) | Works |
| v10 | VGA | 320x480 true colour ($0014) | Works |
| v11 | VGA | 640x240 16c ($011A) | Works |
| v12 | VGA | 640x240 256c ($011B) | Works |
| v13 | VGA | ST low ($0092) | Works |
| v14 | VGA | ST medium ($0099) | Works |
| v15 | VGA | ST high ($0098) | Works |

All 34 tested standard modes work on the board (18 RGB, 16 VGA). The VGA desktop after the mode run is also correct.
Not covered at the time of this test (overscan and custom modes were added later, see the note at the top): 640x480 true colour on VGA (not a Falcon mode on VGA), overscan / custom (BlowUP-style) resolutions,
and register-driven horizontal geometry (still the heuristic below). Those stay on the list for after sound, IDE and SCSI.

What it took (modes branch): M0b/M0d SDRAM line fetch in 4-word bursts that the CPU can still overtake (sim 48.4-48.8 MB/s
under heavy CPU + DMA, CPU wait no worse than before); M0c 2-bank VGA line buffer; M1a interlace height from VMODE bit 1;
M1b planes after Hatari `VIDEL_getScreenBpp`; M1c DDR3 picture only while `fb_on` (VGA passes the live scanout through);
M1d line-doubled VGA 240-line modes; M1e CPU timing fix (time-borrow latch path) to get clk_cpu030 back above 16 MHz.

The inventory below is the 1 Dec estimate before this work; the table above replaces its Status column.

## Inventory (estimates from the formula above unless marked "board")

| Monitor | Mode | Bytes/line | Path | Est. clk32/line | Status |
|---|---|---|---|---|---|
| RGB | ST low 320x200x16 | 160 | DDR3 fb | ~1220 / 2048 | **Works (board)**: desktop, alerts, FrontBench split |
| RGB | ST medium 640x200x4 | 160 | DDR3 fb | ~1280 / 2048 | **Works (board)**: GEMBENCH |
| RGB | ST high 640x400 mono | 80 | HDMI-row fetch (height > 240) | ~1280 / 1016 | Probably underruns; not native-timed. Not tested |
| RGB | Falcon 320/640 x200, 2/4/16 colours | 40-320 | DDR3 fb | <= 1800 | Should work; F1 showed only 12-bit colour (F2 fixes). Not tested |
| RGB | 320x200x256 | 320 | DDR3 fb | ~1740 / 2048 | Should work, tight. Not tested |
| RGB | 640x200x256 | 640 | DDR3 fb | ~2840 / 2048 | **Broken**: fetch too slow (underrun) |
| RGB | 320x200 true colour | 640 | DDR3 fb | > 5000 | **Broken**: 1 request per pixel, plus the hdbl bug |
| RGB | 640x200 true colour | 1280 | guard | - | **Broken**: black (guard) |
| RGB | Interlace x400 (all depths) | 40-1280 | HDMI-row fetch | - | **Broken/unsynced**: interlace ignored, wrong path |
| RGB | Overscan 384/768 x 240/480 | 192-1536 | DDR3 fb / guard | - | Partly: cropped to 640, heights > 240 and TC overscan broken |
| VGA | ST low/medium (doubled) | 160 | direct | ~1220-1280 / 2032 | Works (board, ST low before F1) |
| VGA | 320x240x256 (doubled) | 320 | direct | ~1740 / 2032 | **Works (board, 25 Nov)**, palette fix since |
| VGA | 640x480 2/4/16 colours | 80-320 | direct | ~1280-1800 / 1016 | Probably underruns (TOS's VGA desktop mode). Needs a board check |
| VGA | ST high 640x400 | 80 | direct | ~1280 / 1016 | Probably underruns. Needs a board check |
| VGA | 320x480x256, 640x480x256 | 320-640 | direct | 1740-2840 / 1016 | **Broken**: fetch too slow |
| VGA | 320x240/480 true colour | 640 | direct | > 5000 | **Broken**: rate and the hdbl bug |

## DDR3 budget (F2 format: 4 B per pixel, 640 pixels stored per line)

Measured: lane4 90.5 MB/s alone; lane5 92.6 MB/s while lane4 runs at 90.5.

| Picture | lane4 write (native 50 Hz) | lane5 read (HDMI 60 Hz, each native line read once) |
|---|---|---|
| 200 lines (ST/Falcon low/med, doubled) | 25.6 MB/s | 30.7 MB/s |
| 240 lines (overscan) | 30.7 | 36.9 |
| 400 interlaced (200 per field, shown progressive) | 25.6 | 61.4 |
| 480/576 interlaced overscan (shown cropped to 480) | 30.7-36.9 | 73.7 |
| VGA 480 lines if VGA ever goes through DDR3 (60 Hz write) | 73.7 | 73.7 |

Every RGB mode fits both lanes with room to spare. VGA through DDR3 would be about 80% of each lane, so VGA stays on the
direct genlocked path (zero latency, already raster-correct). The limit for the heavy modes is the SDRAM fetch, not DDR3.

## Plan (smallest first; one build and board test each)

1. **F2 (done, in DMA1b):** full colour in the DDR3 buffer.
   - 24-bit RGB, one pixel per 32-bit word: the 18-bit Falcon palette and RGB565 reach HDMI unrounded.
   - FIFO tagged by native line, so a doubled line is read once.
   - Triple buffering: no tearing between the 50 Hz native and 60 Hz HDMI frames.
   - `sim/video/tb_ddr3_fb.v` PASS for TRIPLE 0/1 x VDBL 0/1: errors 0, tears 0, underflows 0.
2. **M0, SDRAM scanout burst (needs David's OK: SDRAM controller change).**
   - A scanout request in `falcon_sdram_fast.v` returns 8 words (open-page READs on consecutive clocks), with one request queued ahead. Target at least 35 MB/s.
   - The scanout fetches the whole source line into a 2-bank raw line BSRAM (Hybrid030 v6: fetch one line, then decode). It decodes line N while fetching N+1.
   - CPU, floppy DMA and the ST timing are untouched. This unblocks every "Broken: fetch too slow" row.
3. **M1, RGB modes:**
   - True-colour `hdbl` from the real width (HDB/HDE and VCO, or linebytes/2 for TC), not forced to 0.
   - Raise the guard to 1536 B. Decoder and line memory go to 1536 B (raw line BSRAM 768 words per bank).
   - Interlace: height x2 when VCO/VMODE says interlace. Field f writes native rows 2n+f, and the HDMI side shows 400 lines progressive (no doubling). The writer fills both fields into the same buffer before it counts as a complete frame.
   - Overscan: centre-crop 768 to 640 (later: optional scale), heights up to 288/576.
   - RGB pictures over 240 lines then also go through DDR3 (`fb_on` = RGB monitor, any height).
   - **Requirement (David, 1 Dec 2026): Videl behaviour and geometry come from the registers, not mode tables.**
     - Register behaviour follows Hybrid030 first (hardware-checked against a real Falcon; note its Videl registers
       were AE350 software and only its scanout was RTL), cross-checked against the AURA "Falcon Hardware Registers"
       document (saved copy: `/workspace/falcon_refs/neperos_qs4f.txt` / `.html`, not in git).
     - Picture geometry is computed from the actual Videl timing registers: HHT/HBB/HBE/HDB/HDE/HSS ($8282-$828C),
       VFT/VBB/VBE/VDB/VDE/VSS ($82A2-$82AC), VCO $82C0 / VMODE $82C2, line width $8210 and line offset $820E
       (plus hscroll $8264/$8265). No fixed per-mode tables, so overscan and custom resolutions used by games and
       demos (ScreenBlaster / BlowUP style modes) work, within the HDMI 640x480 frame and the bandwidth limits.
     - Scope (David, 1 Dec 2026 20:32 UK): do the groundwork now, i.e. make the scanout geometry register-driven
       for the standard TOS modes (same pictures as today, now computed from the registers). Tweaking and testing
       overscan and custom demo / game / BlowUP resolutions comes AFTER sound, IDE and SCSI (David 20:33 UK), but
       stays on the list.
     - State today (M0): see "What is register-driven today" below.
4. **M2, VGA modes on the direct path:** with M0 the 640x480 2/4/16/256-colour and 320x240/480 TC modes fit the 31.75 us row. Board-check each through TOS Set Video. VGA through DDR3 stays optional.
5. **Board test set per step:** TOS Set Video for each depth and width, FrontBench split (RGB), GEMBENCH (CPU share), a TC picture (colour ramp) and a 256-colour gradient.

## What was register-driven on 1 Dec 2026 (M0; superseded, see the note at the top)

- `videl_regs.v`: register file after Hatari `videl.c` and the Hybrid030 IO whitelist (`falcon_m28.c`); it outputs the
  same fields the Hybrid030 mailbox carried into `falcon_video.v`. All $8280-$82C3 timing words are stored and read
  back as written, but only VDB, VDE, VFT and VMODE bit 0 are used.
- From registers: screen base ($8201/03/0D, latched at VBL), depth (SPSHIFT $8266 bits 8/4/10, else ST shift mode
  $8260), line length (VWRAP $8210 x 2 = linebytes), picture height ((VDE - VDB) half-lines, halved again with
  VMODE bit 0), picture start (VDB/2 on RGB, with a fixed +29 line offset when VFT says NTSC), native line doubling
  (VMODE bit 0).
- Heuristic / fixed: horizontal doubling (`hdbl`) is guessed from linebytes vs planes (true colour: < 1024 B);
  HDMI doubling when height <= 240; output width always 640 HDMI pixels; line offset $820E and hscroll
  $8264/$8265 are stored but not applied; HHT/HBB/HBE/HDB/HDE/HSS and VBB/VBE/VSS are ignored.
- Beam (`falcon_videl_timing.v`): fixed per monitor type, not from the registers. VGA 1016 clk32 x 525 lines,
  genlocked to HDMI; RGB forced to 50 Hz, 2048 x 313, whatever VFT says; active length fixed (812 / 1280 clk32).
