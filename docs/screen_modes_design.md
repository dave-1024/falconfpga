# Screen modes: register-driven picture geometry (BLI-55, design)

Status (updated 8 Dec 2026): **done, and in main.** This page is the original design (written on branch
`screenmodes1`, no longer on the remote); it described a first step in which the matching RTL block `falcon_videl_geom.v`
was wired in with its outputs unused. Since then the picture placement has been switched over to the Videl
registers: the border registers place the picture on the HDMI screen, pictures wider than 640 columns are
shrunk to fit, other tall ones are cropped, and overscan and custom screen sizes work. See
[Falcon030_rtl/README.md](../Falcon030_rtl/README.md) ("Register-driven picture geometry") for the result. A
true 800x600 HDMI output did not work on the board, so the HDMI picture stays 640x480. The model is
`tools/videl_geom.py`. The sections below are the design as written; wording such as "outputs unused" or
"no behaviour change" describes that first step.

## 1. Which registers say how big the picture is

| Register | Address | Meaning for geometry |
|---|---|---|
| HHT | $FF8282 | horizontal counter total; one line is HHT + 2 counter ticks |
| HBB / HBE | $FF8284 / $FF8286 | horizontal border begin / end (left border ends at HBE) |
| HDB / HDE | $FF8288 / $FF828A | horizontal display begin / end; HDB bit 9 = display starts in the previous line |
| VDB / VDE | $FF82A8 / $FF82AA | vertical display begin / end (half-lines unless interlaced) |
| VMODE | $FF82C2 | bit 0 line doubling, bit 1 interlace |
| VWRAP | $FF8210 | words per line (stride only, not the visible width) |
| SPSHIFT / ST $8260 | $FF8266 / $FF8260 | colour depth; which shifter was written last (`st_shifter`) |

TOS and EmuTOS write HDB/HDE *early* by pipeline delays that depend on colour depth and monitor
(TOS 4 `bios/vtg.c`, tables D1TAB/D2TAB). So a plain HDE − HDB is not the width.

## 2. Width rule (Falcon-shifter modes)

Reversing the TOS 4 delay calculation:

```
L    = HHT + 2
HDBI = (HDB & $3FF) - (L + 512 if HDB bit 9 else 0) + D1[idx] + 1
HDEI = HDE + D2[idx];   if HDEI <= HDBI: HDEI += L
width = (HHT + HDEI - HDBI) * ppp
ppp  = 2 for VGA 80-column (except VGA 80-column true colour), else 1
idx  = (VGA ? $10 : 0) | (80 columns ? $08 : 0) | depth code
left border (h-offset) = HDBI - HBE
```

Height is the existing rule: (VDE − VDB), halved unless VMODE bit 1 (interlace), halved again if
VMODE bit 0.

Checked against all 141 unique rows of the EmuTOS 1.4 Videl tables
(`tools/emutos_videl_tables.txt`): see section 3.

## 3. ST shifter vs Falcon shifter

Decision: when the ST shifter path is active, the geometry stays exactly as the current RTL does it:
fixed widths 320 (ST low) / 640 (ST medium, ST high), borders from the existing fixed timing. The
HDB/HDE rule applies only to Falcon-shifter modes.

The ST shifter path is: all 2bpp modes, and ST-compatible modes (mode bit 7) that use the STE
hardware timing (HHT $3E on TV/RGB, $17 on VGA, $1A for ST high on a mono monitor). ST-compatible
1bpp modes on a colour monitor get Falcon-computed registers from TOS and count as Falcon.

Result on the 141 EmuTOS rows (self-test in `tools/videl_geom.py --selftest`):

- Falcon: 82/82 width and height correct (320/640, overscan 384/768).
- ST: 59/59 match the current RTL's fixed ST widths.

## 4. Where the picture sits in the HDMI 640×480 output

The HDMI output is fixed at 640×480. Vertically the scanout already centres the picture
(`vtop = (480 − height) / 2`). Horizontally it always decodes 640 columns from the left of the line.

- Pictures up to 640 wide (320 doubled, 384, 640): centre them horizontally, with
  `(640 − width) / 2` border columns on the left. The h-offset from section 2 says where the
  left border starts in Videl ticks; for now centring is the plan.
- Pictures wider than 640 (768 overscan, BlowUP-style modes such as 832): crop first, showing the
  left 640 columns. Showing them fully needs the scanout decode to run past column 640 and
  DDR3 lines longer than 640 pixels (the RGB-monitor path stores 640 pixels per line). That is a
  later step.

## 5. Clock-domain crossings (CDC) in the video path

| # | Crossing | Touched by this work? |
|---|---|---|
| 1 | videl_regs (clk_cpu030) → vtim `_q` flops (clk_32): vft/vdb/vdbl/height | no |
| 2 | fb_base/linebytes → clk_32 via falcon_fb_base_x dual-clock BSRAM | no |
| 3 | planes/st_shifter/hdbl/vdbl/height/linebytes → soc `_s32` flops (clk_32) → scanout | no (the geometry block adds its own clk_32 input stage of the same kind, see below) |
| 4 | scanout fs_tgl (clk_pixel) → vtim 3-flop sync | no |
| 5 | scanout vtop (clk_pixel) → vtim hdmi_vtop | no |
| 6 | clk_pixel → clk_32 syncs in scanout (vs/hs/tb) | no |
| 7 | line-fetch port scanout ↔ falcon_sdram_fast | no |
| 8 | scanout RGB line buffer clk_32 write / clk_pixel read | no (later: wider lines) |
| 9 | ddr3_fb capture buffer and FIFO to clk_pixel | no (later: DDR3 lines beyond 640) |

The geometry block runs on clk_32 and registers all its inputs once on clk_32, the same
quasi-static landing-flop style as the existing `_s32` and `_q` stages. The Videl timing registers
are written rarely and are stable for whole frames. No new kind of crossing is added.

Now wired (RTL step): `videl_regs` has new outputs `geom_hbe`, `geom_hdb`, `geom_hde`, `geom_vde`,
`geom_vmode` (HHT = `dbg_hht`, VDB = `nat_vdb`), passed through `falcon_core` to `soc`. In `soc` they
are registered once on clk_32 in `geom_*_s32` flops next to the TT1b `_s32` stage (row 3 above, same
quasi-static pattern, no new kind of crossing) and feed `falcon_videl_geom` (5 clk_32 pipeline
stages). Its outputs width / height / hoff / st_path are unused: no behaviour change.

The model also needs the Vsetmode word (VGA, 80-col, bpp, ST-compat), which is not a hardware
register. `soc` rebuilds it: VGA = ~mon_rgb (helper option V); bpp code from `planes`; ST-compat =
`st_shifter` (approximate); 80-col = virtual line width `linebytes*8/bpp >= 512`. Checked in Python
against all 141 EmuTOS rows + blowup416: 0 mismatches. Caveats: a virtual screen wider than the
visible line (stride > picture) or a VGA/RGB option that differs from the monitor would give the
wrong word.
