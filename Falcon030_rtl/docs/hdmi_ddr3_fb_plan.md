# HDMI frame buffer in DDR3: scoping and staged plan

**Status (updated 8 Dec 2026):** done and on `main` since 2 Dec 2026 (first in flash as F1b, then DMA1b), and still in the current **FDSND** build. The HDMI frame
buffer lives in DDR3. The text below is the original scoping plan from 1 Dec 2026 (from tip
d144ce7 / AX2b build reports) and is kept as a record.

## 1. How video works now

- **Registers:** `videl_regs.v` (clk_cpu) gives geometry: `fb_base`, planes (0 = RGB565, 1/2/4/8), ST or Falcon palette, hdbl/vdbl, height, linebytes. ST palette: 16x12 registers. Falcon palette: 256x18 SDP BSRAM.
- **Native beam:** `falcon_videl_timing.v` (clk_32) drives DE (MFP Timer B), HBL, VBL, `vcount` and the VBL-latched `fb_base_l`.
  - VGA monitor: 1016 x 525 at 59.95 Hz, genlocked to the HDMI frame.
  - RGB monitor: forced 50 Hz (313 x 2048), free-running.
- **Fetch and decode:** `falcon_scanout.v` (clk_32) reads one 16-pixel group at a time from the J9 **SDRAM** through `falcon_sdram_fast.v`, on the scanout port (burst-2 words). It decodes to RGB through the palettes. There are two modes:
  - **VGA (direct, genlocked):** the next HDMI row is fetched at cx==0 into a 1024x24 ping-pong line buffer (`u_rgb`), read by clk_hdmi. No frame buffer is used and there is no latency.
  - **RGB (`use_fb`, height <= 240):** each native line is decoded at native time into **`u_fb` = 640x240x12-bit (RGB444) BSRAM**. HDMI reads it at 60 Hz. This is the only frame-rate converter, with a single buffer (tearing possible) and 12-bit colour only.
  - Guard: linebytes 0 or > 640 gives black, so 640-wide true colour (1280 B/line) and overscan cannot show.
- **HDMI:** fixed CEA VIC 1, 640x480@60, clk_hdmi 25.2 MHz (gowin_pll_hdmi 126 MHz, CLKDIV/5). `hdmi_640` runs in DVI mode with no audio. David's rule: HDMI 60 Hz only.
- **Overlays:**
  - `falcon_dbg_hud` (clk_hdmi, beam cx/cy, about 49 LUT) is mixed inside falcon_soc.
  - `falcon_osd_hdmi` (helper F12 menu, 1 KB buffer written in clk32 over SPI, 4x scale) sits after the soc and before `hdmi_640`.
  - Both key off the HDMI beam, so they do not care where the pixels come from.
- **Clocks:** clk_sd 80 MHz, clk_32, clk_cpu030 16 MHz (all from pll_160m, phase-locked), clk_hdmi 25.2 MHz (own PLL), DDR3 clocks (AE350 PLLs).

## 2. Resources (AX2b, falcon_v1_AX2b PnR and synthesis reports)

| | Used | Of device |
|---|---|---|
| LUT+ALU | 52,779 (47,648 LUT) | 40% logic |
| Registers | 22,877 | 17% |
| CLS | 37,702 | 55% |
| **BSRAM** | **166 / 340** | 49% |
| DSP | 12 / 298 | |
| PRIMARY clocks | **8 / 8** | 100% |
| LW clocks | **8 / 8** | 100% |

BSRAM by instance (synthesis):
- **scanout `u_fb` = 120 blocks** (72% of all BSRAM in use, 35% of the device). It also has 18 LUT.
- `u_rgb` 2, `u_fpal` 1, I-cache 2, OSD 1, AE350 SoC 12, and the rest (floppy/sector/IKBD/ROMs) about 28.

**Moving `u_fb` out frees about 120 BSRAM (166 -> about 46-50).** The DDR3 path adds about 2-6 blocks (line FIFOs).

## 3. DDR3 today

- **The DDR3 is already instantiated.** It is Gowin's DDR3 controller inside `RiscV_AE350_SOC_Top` (`u_riscv_ae350_ddr3_top/u_ddr3_memory_ahb_top`):
  - x16 DQ, ADDR[13:0], BA[2:0], so the controller reaches 256 MB.
  - DDR3_MEMORY_CLK 200 MHz with a 1:4 PHY (DDR3-800), so the pins peak at **1.6 GB/s**.
- Its only user today is the **helper** (AE350 RISC-V, ST_HELPER build). The firmware runs from DDR3 (`ae350-ddr.ld`) and is used for the OSD, HID, SD and floppy.
- No Falcon RAM is in DDR3: ST-RAM/TT-RAM is the J9 SDRAM (W9825G6KH, 16-bit, 80 MHz).
- **Two fabric user ports already exist on the SoC top and are tied off** in `falcon_top.sv`:
  - `lane4` = write port: 32-bit data, 4-bit mask, 28-bit address, burstcount 8-bit, wr_go/wr_wait/wr_done.
  - `lane5` = read port: 32-bit, rd_go/rd_rdy/rd_valid.
  - Both are clocked by `clk_lane4/5` = DDR3_RW_CLK (50 MHz, LW net), so each port tops out at **200 MB/s**.
- **Hybrid030 drove lane5 on silicon** (`reference/Hybrid030/.../falcon_video.v` (now in the archive zip in `Historic_retired_workbench/`) v6.2). Its proven rules:
  - burstcount must be a multiple of 4;
  - the largest proven burst is 160 beats (640 B);
  - re-issuing rd_go one clock after the last beat wedged the read engine, so it waits 1024 clk_rw (about 20 us) between bursts.
  - At that pacing lane5 gives only **about 32 MB/s**. The real safe gap is unknown and is the first thing to measure.
- **SDRAM side (unchanged by this job):**
  - One slot is 6 clk_sd = 75 ns, burst-2 = 4 B, so the peak is about 53 MB/s, shared by CPU, blitter, DMA and scanout.
  - Priority: refresh > scanout > floppy DMA > loader > CPU.
  - The pixel data always comes from the SDRAM, so a DDR3 frame buffer does **not** reduce SDRAM video reads.

### Bandwidth per Falcon mode (source reads from SDRAM, average over a line)

| Mode | Bytes/line | Line time | SDRAM read | Share of SDRAM slots |
|---|---|---|---|---|
| VGA 640x480 4bpp (TOS desktop, works now) | 320 | 31.8 us | 10 MB/s | about 19% |
| VGA 640x480 8bpp / 320x480 true colour | 640 | 31.8 us | 20 MB/s | about 38% |
| RGB/TV 640x200/400 true colour | 1280 | 64 us | 20 MB/s | about 38% |
| RGB/TV overscan 768 true colour | 1536 | 64 us | 24 MB/s | about 45% |
| ST low/med/high (2/4/1 planes) | 160 | 64 / 31.8 us | 2.5-5 MB/s | under 10% |

True colour costs CPU time on the real Falcon too. If CPU speed drops in those modes, longer SDRAM bursts for the scanout port (BL4/8, open-page) are a separate later step.

### DDR3 frame buffer traffic (HDMI 640x480@60)

| Format | Write (native rate) | Read (HDMI) |
|---|---|---|
| 16 bpp (RGB565) | 15-22 MB/s (640x240 to 768x576i) | 37 MB/s (18 MB/s if 240-line modes read each line once and repeat it from the line FIFO) |
| 32 bpp (RGB888/666) | 30-44 MB/s | 74 MB/s |

Both fit the 200 MB/s lanes and the 1.6 GB/s pins. They do **not** fit Hybrid's 20 us-gap pacing (about 32 MB/s), so the lane gap must be measured first.

A buffer is 640x576x4 B = 1.5 MB. Triple buffering is under 5 MB, placed high in DDR3, away from the helper image (check `helper_companion.map`).

## 4. Which architecture

- **(A) HDMI reads Falcon RAM directly (today's VGA path).**
  - Works only when the native timing equals the HDMI timing (VGA 60 Hz, genlocked). It is already done, cheap, and adds no latency.
  - It cannot do 50 Hz RGB/TV modes, interlace or overscan without a frame buffer.
- **(B) DDR3 frame buffer, MiSTer `ascal`-style (recommended for RGB/TV modes).**
  - The existing native-time decoder writes finished RGB lines through lane4.
  - An HDMI-side reader prefetches lines through lane5 into a small dual-clock BSRAM FIFO (2-4 lines), then repeats or centres them for 640x480@60.
  - Double or triple buffering swaps at native VBL. That removes tearing, and 50->60 Hz becomes a repeat of 1 frame in 5.
  - Overlays stay on the HDMI beam, unchanged.
- **Recommendation: a hybrid of A and B.**
  - Keep the genlocked VGA direct path (it has no latency, and it is how Timer B palette splits line up today).
  - Replace only `u_fb` (the RGB-monitor converter) with the DDR3 buffer.
  - Later, optionally route VGA through DDR3 too, if one path is wanted.
- **How other cores do it:**
  - MiSTer `ascal` buffers every core's video in DDR3 (Avalon, triple buffer, polyphase scaler, low-lag option) and outputs fixed HDMI.
  - MiSTeryNano (Tang ST cores, `reference/misterynano_tc138k`) uses a BSRAM scandoubler (`scandoubler.v` / `video2hdmi.v`). HDMI follows ST timing, so there is no frame buffer. The tc138k variant has a BSRAM `st_framebuffer.v`.
  - Hybrid030 kept the whole Falcon screen in DDR3 and read it with lane5 (decode-on-fetch). That is our closest silicon precedent for the lanes.

## 5. Fmax: is video on the clk_cpu030 critical path?

**No.** The AX2b worst clk_cpu030 paths (slack 0.16-0.24 ns at 16 MHz, Fmax 16.015 MHz) are all inside the 030: `I_BUS_IF/RETRY_s6` -> `I_ADDRESSREGISTERS/ADR_EFF_I_[19..31]`, 47-59 logic levels.

Other clocks:
- clk32_core 34.6 MHz (constraint 32), clk_sd80 106.8 (80), hdmi 39.7 (25.2).
- The tightest paths overall are clk_sd `sdram/vq2_x -> vid_q2` (+0.058 ns) and `dq_x -> dma_q` (+0.059). These are register-to-register routes in the SDRAM controller's scanout and DMA data and stay with or without a DDR3 frame buffer.

Freeing 120 BSRAM may ease placement and congestion a little (CLS is at 55%), but **expect no direct clk_cpu030 gain**. Do not count on it.

A separate lever, noted only: clk_cpu030 (and clk_pixel, clk_sd) run on **LW (long-wire) clock nets** because all 8 PRIMARY clock nets are used (clk_g, tmds_clock, and the AE350 DDR_CLK/AHB/APB/RTC/DDR3_CLK_IN/ddr_clk). Getting the CPU clock onto a PRIMARY net would lower skew, but it is a different job.

The new DDR3-side logic sits on DDR3_RW_CLK (already an LW net), with CDC through BSRAM FIFOs. It needs **no new clock**, which matters because no PRIMARY or LW nets are free.

## 6. Staged plan (one board test per step)

Each step is one build (about 17-20 min), timing_pairs with clk_cpu030 ≥ 16 MHz, then a board test. The fallback is AX2b (`falcon_AX2b.fs`, md5 85de0bc4).

1. **L1, lane probe (diagnostic build, no Falcon change):**
   - A small lane4 writer fills a test pattern at a high DDR3 address after `ddr3_init`. A lane5 reader reads it back in 160-beat bursts while sweeping the inter-burst gap (1024 -> 256 -> 64 -> 16 -> 4).
   - HUD shows: bursts OK, errors, wedges, MB/s.
   - Board check: the helper (OSD, HID, floppy) still works while the lanes run.
   - *Pass:* at least 80 MB/s sustained read with no wedge, and the helper is unaffected.
   - Effort: about 1 day.
2. **L2, test-pattern scanout:** the HDMI reader (lane5 -> line FIFO -> clk_hdmi) shows the DDR3 pattern on a HUD/OSD toggle, with the normal picture otherwise. *Pass:* a stable picture for 30 minutes, no underruns (counter on HUD). About 1 day.
3. **F1, replace `u_fb`:** in RGB-monitor mode the decoder writes 640x240 lines to DDR3 (same 12-bit content at first, packed into 16-bit). The reader replaces the BSRAM read. *Pass:* BSRAM about 46-50, ST low/med on an RGB monitor setting look identical, the FrontBench Timer B split is in the same place, desktop OK. About 1-2 days.
4. **F2, double or triple buffering + 16/24-bit colour:** swap at native VBL (no tearing). Store RGB565 or 24-bit, as the L1 bandwidth allows. *Pass:* no tear on scrolling demos; Falcon 18-bit palette gradients smooth.
5. **M1, new modes on RGB/TV:**
   - Raise the 640-byte linebytes guard (decoder and line memory to 1536 B). Allow 640 true colour (1280 B/line), 768 overscan (crop or centre into 640, or scale later), and 400/480-line interlace (weave the two fields in the buffer).
   - Test with TOS's Set Video dialog and a few known demos/GEM apps. Watch CPU speed (SDRAM share up to about 45%).
   - Effort: 2-4 days.
6. **M2, VGA Falcon modes on the direct path:** check 640x480 8bpp, 320x480/240 true colour, and 320x240 doubled through the existing genlocked path (they fit 640 B/line). Fix whatever breaks there. Moving VGA onto DDR3 too is optional.
7. **Later, optional:**
   - SDRAM scanout bursts (BL4/8) if true colour slows the CPU too much.
   - An HDMI 720x576@50 output to avoid the 50->60 judder (needs David's OK, since the rule is HDMI 60 Hz only).

## Risks

- **lane4/lane5 behaviour:** an encrypted Gowin IP with no documentation here. Hybrid saw a wedge on back-to-back issue, and the write lane was never proven on silicon. Mitigation: L1 first, plus timeouts and a watchdog that falls back to black or the direct path.
- **The helper shares the DDR3 controller:** the frame-buffer traffic may slow the helper (OSD, USB HID latency, floppy). L1 measures this.
- **DDR3 init time:** no picture until DDR3 trains. Keep the VGA direct path working without DDR3.
- **Timing:** new logic on DDR3_RW_CLK (50 MHz, LW), and the CDC paths need false-path/max-delay constraints (David's OK needed for constraint changes). clk_cpu030 has only 0.016 MHz of margin, so any placement change can push it under 16 MHz, though nothing here touches the CPU.
- **Timer B splits on RGB modes:** palettes are applied at native decode time. That already works with `u_fb` and stays the same.
- **Rough effort:** about 1-2 weeks of builds and board time for steps 1-6.

## L1 result (1 Dec 2026, diag build D3P2, branch diag-ddr3probe c1f670a)

Blueprint: Hybrid030 `falcon_video.v` v6.2 (lane5 handshake, burst class, gated on DDR3 init) and `falcon_hid_ahb.v` (EXTM AHB master).

Build `falcon_D3P2.fs` (md5 db444317): V1.9.12.03, 0 errors, timing_pairs pass, no negative slack. Fmax:
- clk_cpu030 17.231 MHz
- clk32 37.1, clk_sd 122.2, hdmi 40.7, ddr3_rw 66.0, ahb 66.5

Resources: BSRAM 174/340, FF 27,156. No constraint changes. Every crossing goes through 3-flop synchronisers or a held snapshot.

Board test: SRAM load, TOS 4.04 running with the helper. All of the following were measured with zero data errors and zero timeouts:

| Test | Result |
|---|---|
| lane5 read, 128-beat bursts, gap 1024 / 256 / 64 / 32 / 16 / 8 / 4 / 2 clk | 20.3 / 52.4 / 89.8 / 98.2 / 105.2 / 108.6 / 108.6 / **110.9 MB/s** |
| lane5 soak at gap 2 (with AHB soak writes running) | 110.9 MB/s for 118 windows (~158 s), 0 errors, 0 timeouts |
| EXTM AHB write: single 32-bit / INCR16 32-bit / single 64-bit / INCR16 64-bit | 9.1 / 14.7 / 18.2 / **29.5 MB/s**, all read back correctly by lane5 (the 64-bit upper half works) |
| lane4 write, 4 x 16 beats | wr_done arrives (8 pulses for 4 bursts, no timeouts, wr_wait never seen), **but none of the data was found at the expected address** |
| Helper during the soak | OSD open/close fine, keyboard (alt+a), floppy A: window on fbst.st |

Conclusions:
- The read side passes with room to spare. Hybrid's 20 us gap is not needed: back-to-back reissue at gap 2 is clean.
- The write side is the bottleneck. AHB INCR16 64-bit gives about 30 MB/s, which is enough for 16-bit 640x240/288 frame buffer writes (15-22 MB/s) but not for 32-bit.
- lane4 accepts writes, but the address mapping is unknown. Next probe, L1b: scan for a lane4 signature at other address scalings (x2, x4, and the 28-bit wrap).
