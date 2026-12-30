// falcon_scanout.v - FAL_01: port of Hybrid030 falcon_video.v onto the SDRAM arbiter + ST HDMI
//
// FalconFPGA, Falcon030_rtl. Copyright (C) 2026 FalconFPGA project (dave-1024).
// SPDX-License-Identifier: GPL-3.0-or-later
//
// Decode-on-fetch from Hybrid030 falcon_video.v v6.2, but the line memories
// are explicit SDP BSRAM (falcon_sdp_ram, syn_ramstyle = "block_ram", the
// same style as st_fb_ram). The first v1 coding (a 640x16 rawbuf with eight
// combinational ports, plus dual-clock 640x24 rgbbuf0/1 without the
// attribute) synthesised as 62136 LUT / 16586 FF / 5 BSRAM and made the
// first full build fail PR0004 at 88% CLS.
//
// clk_32 fetches one native 16-pixel group (1/2/4/8 words, or one RGB565
// word) through falcon_sdram_arb.v, holds the plane words in eight
// registers, and writes finished RGB888 into a 1024x24 ping-pong BSRAM
// (bank in addr[9]). The clk_pixel side is a linear reader at 640x480@60
// (CEA VIC 1), two-cycle latency like Hybrid. The 256x18 Falcon palette is
// also SDP BSRAM with a synchronous read; the 16-entry ST palette stays as
// registers. Geometry comes from videl_regs.v.
//
// Prefetch: at cx==0 of display line cy, request the NEXT row's native line
// into bank ndrow[0]. That is a full HDMI line (31.8 us, ~1016 clk32) and
// is the correct bank/line for TOS 640x480 (vdbl=0). The earlier trigger
// (H_TOT-8, current nline into the next-row bank) was an off-by-one.
//
// M0 (Dec 2026): the 1-2 word scanout requests are gone. Each native line is read in one go by
// falcon_sdram_fast's line-fetch port (8-word bursts) into a 2-bank raw line buffer, and the next line is
// prefetched into the other bank while this one is decoded. The decoder loads the next 16-pixel group's
// words from the raw buffer while it emits the current group. True colour is 16 words per group.
// Guard: linebytes == 0 or > 1536 yields black (was 640).
// v1 needs the TOS boot modes (640x480 4-plane VGA, ST modes doubled).
// BLI-55 (screenmodes1): GEOM_PLACE centres non-stock Falcon-shifter pictures in the 640x480 HDMI output, using
// the falcon_videl_geom outputs geom_width/geom_height/geom_st_path (clk_32). See the GEOM_PLACE block below.
module falcon_scanout #(
    parameter integer GEOM_PLACE = 1,
    parameter integer GEOM_VCROP = 1,
    parameter integer GEOM_POS = 1,     // BLI-55 S27: position from the Videl border registers (geom_xsh/ysh)
    parameter integer GEOM_FIT = 1      // BLI-55 S48: fit (scale) pictures wider than 640 / taller than 480 instead of cropping
) (
    input  wire        clk_32,
    input  wire        clk_pixel,
    input  wire        reset,
    // geometry (videl_regs, clk_cpu / treated as false-path or loosely timed)
    input  wire [23:0] fb_base,
    input  wire [3:0]  planes,          // 0 = RGB565, 1/2/4/8 = bitplanes
    input  wire        st_shifter,      // 1 = ST palette ($FF8240) for 1/2/4 planes, 0 = Falcon palette
    input  wire        hdbl, vdbl,
    input  wire [9:0]  height,          // native visible lines
    input  wire [11:0] linebytes,
    input  wire [11:0] lineoff_b,       // BLI-55 S7: $FF820E line offset in bytes (memory stride = linebytes + lineoff_b)
    input  wire [3:0]  hscroll,         // BLI-77: $FF8265 fine horizontal scroll (bitplane modes; clk_32 copy)
    input  wire        vquad,           // BLI-77: RGB native line doubling (VMODE bit 0): 4 HDMI rows per native line (fb mode)
    // BLI-55 GEOM_PLACE: falcon_videl_geom outputs (clk_32, quasi-static, stable for whole frames)
    input  wire [11:0] geom_width,      // visible pixels (native)
    input  wire [10:0] geom_height,     // visible lines (native); not used yet (vertical centring stays on height)
    input  wire        geom_st_path,    // 1 = ST shifter path: never placed
    input  wire signed [11:0] geom_xsh, // BLI-55 S27: picture centre offset from the TOS position, HDMI columns (clk_32)
    input  wire signed [11:0] geom_ysh, // BLI-55 S27: same, HDMI rows (clk_32)
    // VID-SPLIT step 3: RGB monitor = native-time decode into a 640x240x12 frame buffer
    input  wire        use_fb,          // mon_rgb (quasi-static); fb used when also height <= 240
    input  wire        nat_go,          // clk_32 pulse: decode native picture line nat_line now
    input  wire        base_ld,         // BLI-55 S25: clk_32 pulse, falcon_videl_timing reloaded fb_base (VGA first-line prefetch)
    input  wire [23:0] vc_base,         // live start-of-line video counter from falcon_videl_timing (clk_32)
    input  wire        vc_dirty,        // 1 = CPU wrote $FF8205/07/09 mid-frame; use vc_base instead of fb_base + line*stride
    input  wire [9:0]  nat_line,
    // ST palette write (from videl_regs, clk_cpu; sampled in clk_32)
    input  wire        stpal_we,
    input  wire [3:0]  stpal_wa,
    input  wire [11:0] stpal_wd,
    // Falcon palette write
    input  wire        fpal_we,
    input  wire [7:0]  fpal_wa,
    input  wire [17:0] fpal_wd,
    // SDRAM arbiter word port (clk_32)
    output wire        ram_req,         // M0: unused (tied 0), the line-fetch port below replaces it
    output wire        ram_rd2,
    output wire [23:1] ram_a,
    input  wire        ram_ack,
    input  wire [15:0] ram_q,
    input  wire [15:0] ram_q2,
    // M0 line fetch (falcon_sdram_fast lf_*): whole native line into raw bank lf_bank
    output reg         lf_tgl = 1'b0,
    output reg  [23:4] lf_a = 20'd0,
    output reg  [6:0]  lf_n = 7'd0,
    output reg         lf_bank = 1'b0,
    input  wire        lf_done_tgl,
    output reg  [10:0] lf_ra = 11'd0,
    input  wire [15:0] lf_q,
    // HDMI 640x480 (clk_pixel)
    output reg  [9:0]  cx, cy,
    output wire        hsync, vsync, de,
    output wire [7:0]  vr, vg, vb,
    // interrupts / VIDEL counter (levels in clk_32, synced from pixel timing)
    output reg         vbl, hbl,
    output reg         tb_de,           // MFP TBI (Timer B event count): ST-style DE, one line per native line, see below
    output reg  [23:0] vcount,
    output reg         underrun,
    output wire [9:0]  vtop_o,          // VID-SPLIT: picture top row, for the native timing genlock
    output wire [9:0]  vbot_o,
    output reg         fs_tgl,          // VID-SPLIT: toggles at HDMI frame start (cx 0, cy 0), clk_pixel
    // F1: pixel stream for the DDR3 RGB-monitor buffer (clk_32); HDMI flag
    output wire        fb_we_o,
    output wire [9:0]  fb_x_o,
    output wire [23:0] fb_d_o,          // F2: finished RGB888
    output wire [9:0]  fb_line_o,
    output wire        fb_on_o,         // fbm32 (clk_32)
    output wire        fb_hdmi_o,       // fbm, clk_pixel (2-stage)
    output wire [191:0] dbg_pal,        // HUD debug: ST palette copy as displayed, entry 0 in [11:0]
    output reg  [31:0]  dbg_probe,      // HUD debug (BLI-9): {Falcon pal, 3'b0, pixel index 3:0, RGB} at native line 100, col 320
    output reg  [23:1]  dbg_probe_a     // HUD debug (BLI-9 dlg6): word address of the first plane word of that pixel group
);
    // CEA VIC 1: 640x480@60, 25.2 MHz, negative syncs
    localparam [9:0] H_ACT = 10'd640, H_FP = 10'd16, H_SYNC = 10'd96, H_BP = 10'd48;
    localparam [9:0] H_TOT = 10'd800;
    localparam [9:0] V_ACT = 10'd480, V_FP = 10'd10, V_SYNC = 10'd2,  V_BP = 10'd33;
    localparam [9:0] V_TOT = 10'd525;

    // --------------- pixel timing ---------------
    wire hs_l = (cx >= (H_ACT+H_FP)) && (cx < (H_ACT+H_FP+H_SYNC));
    wire vs_l = (cy >= (V_ACT+V_FP)) && (cy < (V_ACT+V_FP+V_SYNC));
    assign hsync = ~hs_l;               // negative polarity
    assign vsync = ~vs_l;
    assign de    = (cx < H_ACT) && (cy < V_ACT);

    always @(posedge clk_pixel) begin
        if (reset) begin cx <= 10'd0; cy <= 10'd0; end
        else if (cx == H_TOT-10'd1) begin
            cx <= 10'd0;
            cy <= (cy == V_TOT-10'd1) ? 10'd0 : cy + 10'd1;
        end else cx <= cx + 10'd1;
    end

    // native line for this display row, centred in 480 if height*vdbl < 480
    wire [9:0] nlines = (height == 10'd0) ? 10'd480 : height;
    // BLI-77: an RGB picture with native line doubling (VMODE bit 0, 15 kHz) shows each native line on two monitor
    // lines, each of which is two HDMI rows, so 4 HDMI rows per native line (Sonolumineszenz 384x100: 400 rows, was 200).
    wire [9:0] disp_h = vquad ? {nlines[7:0], 2'b00} : vdbl ? {nlines[8:0], 1'b0} : nlines;
    // BLI-55 S27 (item b): vertical position from the Videl VDB/VDE/VBB/VBE (falcon_videl_geom ysh: the picture centre
    // offset from where the TOS tables put it, as on a monitor set up for TOS; 0 for every TOS mode). The picture is
    // moved by ysh rows but kept on the 480 rows: a picture <= 480 rows stays whole (clamped to 0..480-disp_h), a taller
    // one is cropped (vskip clamped to 0..disp_h-480, even), like GEOM_VCROP. Falcon-shifter pictures only. ysh is
    // quasi-static (clk_32, changes only with Videl register writes) and is re-registered in clk_pixel.
    reg signed [11:0] ysh_p1 = 12'sd0, ysh_p = 12'sd0;
    always @(posedge clk_pixel) begin
        ysh_p1 <= ((GEOM_POS != 0) && !geom_st_path && (geom_width != 12'd0)) ? geom_ysh : 12'sd0;
        ysh_p  <= ysh_p1;
    end
    wire signed [12:0] vy0   = $signed({3'd0, V_ACT}) - $signed({3'd0, disp_h});           // 480 - disp_h
    wire signed [12:0] vyh   = (vy0 < 13'sd0) ? -((-vy0) >>> 1) : (vy0 >>> 1);              // centred top (as before)
    wire signed [12:0] vy1   = vyh + $signed({ysh_p[11], ysh_p});                            // wanted top row
    wire signed [12:0] vtop_s = (vy0 <= 13'sd0) ? 13'sd0 : (vy1 < 13'sd0) ? 13'sd0 : (vy1 > vy0) ? vy0 : vy1;
    wire signed [12:0] vsk_s  = (vy0 >= 13'sd0) ? 13'sd0 : (vy1 > 13'sd0) ? 13'sd0 : (vy1 < vy0) ? -vy0 : -vy1;
    // Pipeline quasi-static vertical window bounds on clk_pixel (cuts ysh_p -> vy1 -> vtop -> u_osd -> u_hdmi path).
    reg  [9:0] vtop = 10'd0, vbot = 10'd480, vsk_r = 10'd0;
    always @(posedge clk_pixel) begin
        vtop  <= vtop_s[9:0];
        vbot  <= vtop_s[9:0] + (disp_h >= V_ACT ? V_ACT : disp_h);
        vsk_r <= vsk_s[9:0];
    end
    assign vtop_o = vtop;
    assign vbot_o = vbot;
    always @(posedge clk_pixel) begin
        if (reset) fs_tgl <= 1'b0;
        else if (cx == 10'd0 && cy == 10'd0) fs_tgl <= ~fs_tgl;
    end

    // At cx==0 of line cy, prefetch the NEXT display row into its bank.
    wire [9:0] next_cy = (cy == V_TOT-10'd1) ? 10'd0 : (cy + 10'd1);
    wire       nin_pic = (next_cy >= vtop) && (next_cy < vbot);
    // BLI-55 S21 (GEOM_VCROP): a picture taller than the 480 HDMI rows (e.g. 640x512/800x600 overscan or custom
    // modes) is centre-cropped vertically, as wide pictures are centre-cropped horizontally; before it showed the
    // top 480 rows. vskip is kept even so a vdbl line pair is never split. Pictures <= 480 rows: vskip 0 (unchanged).
    // BLI-55 S48 (GEOM_FIT): a placed Falcon picture taller than 480 rows (disp_h > 480, e.g. BLOWUP 416x276 doubled
    // = 552) is FITTED instead of cropped: HDMI row r (0..479) shows native line floor(r * nlines / 480), stepped by
    // a per-row accumulator (vf_line/vf_acc = the line of the row fetched last, updated at cx == 0 for next_cy).
    // Only for line-doubled pictures (nlines <= 480: every native line shown on 1 or 2 rows); taller undoubled ones
    // (512/600 lines) would skip lines, defeat the next-line prefetch and decode late, so they stay centre-cropped.
    // A row fetches when its native line differs from the previous row's. Line-buffer bank = a toggle per fetched
    // line (vf_bank), not the line parity, because a step of 2 lines (nlines > 480) would reuse the bank being read.
    // vfit32 comes from clk_32 (plc_f, quasi-static, frame value) and is re-registered here like ysh.
    reg        vfit_p1 = 1'b0, vfit_p = 1'b0;
    wire       vfit_c32;
    always @(posedge clk_pixel) begin vfit_p1 <= vfit_c32; vfit_p <= vfit_p1; end
    wire       vfit    = (GEOM_FIT != 0) && vfit_p && (disp_h > V_ACT) && (nlines <= V_ACT);   // no line skipping: line-doubled tall pictures only
    reg  [9:0] vf_line = 10'd0;
    reg  [9:0] vf_acc  = 10'd0;
    reg        vf_bank = 1'b0, vf_rpar = 1'b0, vf_npar = 1'b0;
    wire [10:0] vf_a1  = {1'b0, vf_acc} + {1'b0, nlines};
    wire [1:0]  vf_inc = (vf_a1 >= 11'd960) ? 2'd2 : (vf_a1 >= 11'd480) ? 2'd1 : 2'd0;
    wire [10:0] vf_a2  = vf_a1 - ((vf_inc == 2'd2) ? 11'd960 : (vf_inc == 2'd1) ? 11'd480 : 11'd0);
    wire        vf_first = (next_cy == vtop);
    wire [9:0]  vf_nline = vf_first ? 10'd0 : (vf_line + {8'd0, vf_inc});
    wire        vf_new   = vf_first || (vf_inc != 2'd0);
    wire        vf_nbank = vf_new ? ~vf_bank : vf_bank;
    always @(posedge clk_pixel) begin
        if (cx == 10'd0 && nin_pic) begin
            vf_line <= vf_nline;
            vf_acc  <= vf_first ? 10'd0 : vf_a2[9:0];
            vf_bank <= vf_nbank;
            vf_npar <= vf_nbank;          // bank of next_cy's line (read from cx = H_TOT-2 of this row on)
        end
        if (cx == H_TOT-10'd1) vf_rpar <= vf_npar;   // bank of the row being read
    end
    wire [9:0] vskip_u = (disp_h > V_ACT) ? vsk_r : 10'd0;   // S27: centre crop moved by ysh
    wire [9:0] vskip   = (GEOM_VCROP != 0 && !vfit) ? {vskip_u[9:1], 1'b0} : 10'd0;
    wire [9:0] ndrow   = nin_pic ? (next_cy - vtop + vskip) : 10'd0;
    wire [9:0] nnline  = vfit ? vf_nline : vdbl ? {1'b0, ndrow[9:1]} : ndrow;
    wire       nfetch  = nin_pic && (vfit ? vf_new : (!vdbl || !ndrow[0]));

    reg        fetch_tgl;
    reg [9:0]  fetch_line;
    reg        fetch_odd;
    // TBI (FB-1): the ST/Falcon Timer B counts DE falling edges, one per displayed native
    // line, none in the border or blanking. hbl (every 31 kHz hsync, 523 per frame) made
    // FrontBench's 168-line panel split land at native line 48. Palettes are applied when a
    // native line is decoded, one HDMI row before its first copy, so the DE pulse is made in
    // the row that fetches/decodes the line: a palette write from the Timer B ISR then has a
    // full row (~38 us) before the next native line is decoded. de_fetch falls at cx == H_ACT.
    reg        fetch_row;
    always @(posedge clk_pixel) begin
        if (reset) fetch_row <= 1'b0;
        else if (cx == 10'd0) fetch_row <= nfetch;
    end
    wire de_fetch_l = (cx < H_ACT) && ((cx == 10'd0) ? nfetch : fetch_row);  // no 1-px glitch at cx 0
    always @(posedge clk_pixel) begin
        if (reset) fetch_tgl <= 1'b0;
        else if (cx == 10'd0 && nfetch) begin
            fetch_line <= nnline;
            fetch_odd  <= vfit ? vf_nbank : nnline[0];   // [M1d] bank = native line parity (vdbl: rows 2n/2n+1 share bank n&1); S48 fit: per-fetch toggle
            fetch_tgl  <= ~fetch_tgl;
        end
    end

    // --------------- clk_32: palettes, fetch, decode ---------------
    reg [11:0] pal [0:15];
    integer pi;
    // SDR-1 S8e: ST palette write re-registered in clk_32 first (S8d hold -0.045 ns clk_cpu stpal_wd -> pal RAM). The
    // clk_cpu write pulse is two clk_32 long, so the delayed copy writes the same entry, one clk_32 later.
    reg        stpal_we_r = 1'b0;
    reg [3:0]  stpal_wa_r = 4'd0;
    reg [11:0] stpal_wd_r = 12'd0;
    always @(posedge clk_32) begin
        stpal_we_r <= stpal_we; stpal_wa_r <= stpal_wa; stpal_wd_r <= stpal_wd;
        if (reset) begin
            for (pi = 0; pi < 16; pi = pi + 1) pal[pi] <= 12'd0;
        end else if (stpal_we_r) pal[stpal_wa_r] <= stpal_wd_r;
    end

    // SDR-1 S8f: Falcon palette write re-registered in clk_32 before the palette RAM, like the ST palette (S8e hold -0.017 ns
    // clk_cpu fpal_wd -> RAM). The clk_cpu pulse is two clk_32 long; the copy writes the same entry one clk_32 later.
    reg        fpal_we_r = 1'b0;
    reg [7:0]  fpal_wa_r = 8'd0;
    reg [17:0] fpal_wd_r = 18'd0;
    always @(posedge clk_32) begin fpal_we_r <= fpal_we; fpal_wa_r <= fpal_wa; fpal_wd_r <= fpal_wd; end

    genvar gp;
    generate for (gp = 0; gp < 16; gp = gp + 1) begin : g_dpal
        assign dbg_pal[gp*12 +: 12] = pal[gp];
    end endgenerate

    // Falcon palette: SDP BSRAM, both ports on clk_32, registered read.
    // F2 fix: the read address is the live idx8 of the compute column (dcol), so the stage-A edge
    // registers that column's entry and stage B (S_PIX) writes it. With raddr = fpal_ra (idx8
    // registered at stage A) the entry arrived one clock late: every Falcon-palette pixel showed its
    // left neighbour's colour (8-plane and SPSHIFT 1/4-plane modes, VGA and RGB; tb_scanout_fb.v).
    // fpal_ra is kept for the HUD probe only.
    wire [17:0] fpal_q;
    reg  [7:0]  fpal_ra;
    wire [7:0]  idx8;
    falcon_sdp_ram #(.DEPTH(256), .AW(8), .DW(18)) u_fpal (
        .wclk(clk_32), .we(fpal_we_r), .waddr(fpal_wa_r), .wdata(fpal_wd_r),
        .rclk(clk_32), .raddr(idx8), .rdata(fpal_q)
    );

    // Ping-pong RGB line buffer: 2048x24 SDP, bank in addr[10], dual clock.
    // M0b: was 1024 deep with the bank in addr[9]; {bank, 10-bit column} was cut to the column, so the two banks
    // were one buffer and the VGA decode of row n+1 overwrote row n while HDMI was still reading it (tb_scanout_fb
    // VGA: row 0 showed line 1 from x~108 on; the README "single-buffer artefact on VGA").
    reg         rgb_we;
    reg  [10:0] rgb_wa;
    reg  [23:0] rgb_wd;
    wire [10:0] rgb_ra;
    wire [23:0] rgb_rd;
    falcon_sdp_ram #(.DEPTH(2048), .AW(11), .DW(24)) u_rgb (
        .wclk(clk_32), .we(rgb_we && !fbm_l), .waddr(rgb_wa), .wdata(rgb_wd),
        .rclk(clk_pixel), .raddr(rgb_ra), .rdata(rgb_rd)
    );

    // CDC of the fetch toggle
    reg [2:0] tgl_s;
    always @(posedge clk_32) tgl_s <= {tgl_s[1:0], fetch_tgl};
    wire fetch_go_h = tgl_s[1] != tgl_s[2];

    // ---- VID-SPLIT step 3: RGB frame buffer (640 x 240 x 12 bit, SDP BSRAM) ----
    // In fb mode the fetch/decode engine runs on the native beam (falcon_videl_timing
    // line_go at the start of each native picture line), so palette writes land on the
    // native line they were made on, and finished pixels go to row nat_line of the frame
    // buffer. The HDMI reader (640x480@60) line-doubles the buffer; no lock, single
    // buffer, an occasional tear is accepted (David 25 Nov). VGA keeps the HDMI-row fetch.
    reg  fbm32;
    always @(posedge clk_32) fbm32 <= use_fb && (height != 10'd0) && (height <= 10'd240);
    wire        fetch_go   = fbm32 ? nat_go : fetch_go_h;
    wire [9:0]  go_line    = fbm32 ? nat_line : fetch_line;
    wire        go_odd     = fbm32 ? 1'b0 : fetch_odd;
    reg         fbm_l;
    // latched geometry for this line
    reg [23:0] base_l;
    reg [3:0]  planes_l;
    reg        hdbl_l, vdbl_l, odd_l, ok_l, fpal_l;
    reg [11:0] lb_l;
    reg [11:0] lineoff_l = 12'd0;   // BLI-55 S7
    reg [4:0]  hsb_l = 5'd0;        // BLI-77: extra stride bytes of this line (one group when hscroll != 0)
    reg [9:0]  nline_l;
    wire [11:0] lb_now = linebytes;
    // BLI-55 S22: no upper guard any more. A line longer than the raw bank can hold (> 1536 B, e.g. 800-pixel true
    // colour = 1600 B) or a wide (centre-cropped) picture fetches only the window it shows (nb_use, st_now below);
    // before, linebytes > 1536 gave a black picture.
    wire        lb_ok  = (lb_now != 12'd0);

    localparam S_IDLE=3'd0, S_LFW=3'd1, S_GW=3'd2, S_PRIME=3'd3, S_PIX=3'd4, S_FILL=3'd5, S_BL=3'd6, S_BR=3'd7;
    // S_BL / S_BR (GEOM_PLACE): left / right side border in the border colour
    reg [2:0]  st;
    reg [9:0]  dcol, dcol_w;
    // F1: u_fb (640x240x12 BSRAM) is gone. Decoder still runs at native time
    // and exposes the 12-bit pixels; ddr3_f1 writes them to DDR3.
    assign fb_we_o   = rgb_we && fbm_l;
    // F2 fix: the column that goes with rgb_we/rgb_wd is the REGISTERED write address. The old
    // combinational (st == S_FILL ? dcol : dcol_w) was one clock ahead: every column got its left
    // neighbour and the first column of each group was never written (F2 board: stripe every 32 px;
    // F1's 2-pixel packing hid it on flat colours). sim/video/tb_scanout_fb.v.
    assign fb_x_o    = rgb_wa[9:0];
    assign fb_d_o    = rgb_wd;          // F2: full 24 bits (F1 sent the top nibbles)
    assign fb_line_o = nline_l;
    assign fb_on_o   = fbm32;
    assign ram_req = 1'b0;
    assign ram_rd2 = 1'b0;
    assign ram_a   = 23'd0;
    reg [23:1] line_a;
    reg        wrbuf;
    reg        busy_line;
    reg [15:0] pw   [0:15];         // words of the group being emitted
    reg [15:0] pw_n [0:15];         // words of the next group (loaded from the raw buffer meanwhile)
    reg [23:0] rgb_np;
    integer    wi;

    // words in one 16-pixel native group (true colour: one word per pixel, 16 words)
    function [4:0] wpg_f(input [3:0] pl);
        wpg_f = (pl == 4'd0) ? 5'd16 : pl[3] ? 5'd8 : pl[2] ? 5'd4 : (pl == 4'd2) ? 5'd2 : 5'd1;
    endfunction
    // bytes to fetch for one line: linebytes, or what 640 display columns decode if that is more (as the old
    // word-by-word fetch, which read on past linebytes)
    function [11:0] nb_f(input [3:0] pl, input hd, input [11:0] lb);
        reg [11:0] need;
        begin
            need = (hd ? 12'd40 : 12'd80) * {7'd0, wpg_f(pl)};
            nb_f = (lb > need) ? lb : need;
        end
    endfunction
    wire [4:0] words_per_grp = wpg_f(planes_l);


    // --------------- BLI-55 GEOM_PLACE: centre non-stock Falcon-shifter pictures in HDMI 640x480 ---------------
    // All clk_32. geom_* come from falcon_videl_geom (clk_32): no new crossing here. Placement is decided once per
    // frame at VBL (vbl_rise) and latched per decoded line at fetch_go, so a line never changes mid-decode.
    //   pic_dw   = geom_width * (hdbl ? 2 : 1)  = picture width in HDMI columns (hdbl = scanout pixel doubling)
    //   stock    = geom_width in {320, 640} and geom_height in {200, 240, 400, 480}
    //   place    = GEOM_PLACE && !geom_st_path && !stock && geom_width != 0
    //   pic_dw <= 640: left border plc_left = (640 - pic_dw)/2 output columns, picture plc_act = pic_dw columns,
    //                  source starts at source column 0
    //   pic_dw >  640: centre crop: no border, plc_act = 640, source starts at plc_skip = (pic_dw - 640)/2
    //   !place:   plc_left = 0, plc_skip = 0, plc_act = 640 (exactly the old decode)
    // hdbl: borders and the crop offset are kept even, so a doubled pixel pair is never split.
    // Source display column of output column x (inside the picture) = x - plc_left + plc_skip.
    // Wider than 640: the source starts plc_skip columns in, i.e. grp_skip whole 16-pixel groups (the raw-buffer
    // read index rix is advanced by grp_skip groups) plus a sub-group remainder src_off (0..31 display columns),
    // which is added to dcol for the source column. dcol itself stays the OUTPUT column (line-buffer address).
    wire        gpl_stock_w = (geom_width == 12'd320) || (geom_width == 12'd640);
    wire        gpl_stock_h = (geom_height == 11'd200) || (geom_height == 11'd240) ||
                              (geom_height == 11'd400) || (geom_height == 11'd480);
    // BLI-55 S27 (item b): geom_xsh (Videl HDB/HDE/HBB/HBE, 0 for every TOS mode) moves the picture: a picture
    // <= 640 columns stays whole (left border clamped to 0..640-pic_dw), a wider one is cropped (plc_skip clamped to
    // 0..pic_dw-640). A stock-size picture is placed too when xsh != 0.
    wire signed [11:0] gpl_xsh  = (GEOM_POS != 0) ? geom_xsh : 12'sd0;
    wire        gpl_place   = (GEOM_PLACE != 0) && !geom_st_path && (!(gpl_stock_w && gpl_stock_h) || (gpl_xsh != 12'sd0)) && (geom_width != 12'd0);
    wire [12:0] gpl_dw      = hdbl ? {geom_width, 1'b0} : {1'b0, geom_width};
    wire        gpl_wide    = (gpl_dw > 13'd640);
    wire signed [14:0] gx0  = $signed(15'd640) - $signed({2'd0, gpl_dw});                  // 640 - pic_dw
    wire signed [14:0] gxh  = (gx0 < 15'sd0) ? -((-gx0) >>> 1) : (gx0 >>> 1);               // centred (as before)
    wire signed [14:0] gx1  = gxh + $signed({{3{gpl_xsh[11]}}, gpl_xsh});                   // wanted left column
    wire signed [14:0] gxl  = (gx1 < 15'sd0) ? 15'sd0 : (gx1 > gx0) ? gx0 : gx1;            // pic_dw <= 640
    wire signed [14:0] gxs  = (gx1 > 15'sd0) ? 15'sd0 : (gx1 < gx0) ? -gx0 : -gx1;          // pic_dw >  640
    wire [12:0] gpl_left_u  = gxl[12:0];
    wire [12:0] gpl_skip_u  = gxs[12:0];
    wire [9:0]  gpl_left    = !gpl_place || gpl_wide ? 10'd0 : (hdbl ? {gpl_left_u[9:1], 1'b0} : gpl_left_u[9:0]);
    wire [9:0]  gpl_skip    = !gpl_place || !gpl_wide || gpl_fit ? 10'd0 : (hdbl ? {gpl_skip_u[9:1], 1'b0} : gpl_skip_u[9:0]);
    // BLI-55 S48 (GEOM_FIT): a wide picture (pic_dw > 640, e.g. BLOWUP 416x276 doubled = 832, 768x480) is no longer
    // centre-cropped but FITTED: the whole source line is decoded (plc_act = pic_dw source columns from column 0) and the
    // writer keeps 640 of them, evenly spread (Bresenham on the write side, so the line buffer and the DDR3 fb mode both
    // get 640 columns). Doubled modes keep every native pixel (each shown 1 or 2 columns wide); undoubled ones drop one
    // column in pic_dw/(pic_dw-640). Only if the whole line fits the raw bank (<= 1536 B) and 6-bit group count (<= 1008).
    wire [11:0] gpl_nbf     = nb_f(planes, hdbl, linebytes);
    wire        gpl_fit     = (GEOM_FIT != 0) && gpl_place && gpl_wide && (gpl_dw <= 13'd1008) && (gpl_nbf <= 12'd1536);
    wire [10:0] gpl_act     = gpl_fit ? gpl_dw[10:0] : (!gpl_place || gpl_wide) ? 11'd640 : gpl_dw[10:0];
    // native-pixel offset of the source start, in 16-pixel groups + remainder
    wire [9:0]  gpl_nat0    = hdbl ? {1'b0, gpl_skip[9:1]} : gpl_skip;
    wire [5:0]  gpl_gskip   = gpl_nat0[9:4];
    reg         plc_f = 1'b0;             // placed (non-stock Falcon) picture this frame
    reg  [9:0]  plc_left = 10'd0, plc_skip = 10'd0;
    reg  [10:0] plc_act = 11'd640;
    reg  [5:0]  plc_gskip = 6'd0;
    // BLI-55 S22: window fetch. A wide placed picture fetches from its first shown group (plc_gsb bytes into the line)
    // and only what 640 output columns decode plus one group (the sub-group start), not the whole line.
    reg         plc_wide = 1'b0;
    reg  [10:0] plc_gsb = 11'd0;          // bytes of the skipped whole groups (gskip * words_per_group * 2)
    reg         plc_fit = 1'b0;           // S48: fitted wide picture this frame
    assign      vfit_c32 = plc_f;         // S48: placed picture -> eligible for the vertical fit (clk_pixel re-registers)
    reg  [5:0]  plc_ngrp = 6'd40;         // S48: 16-pixel groups to load per line when fitted
    always @(posedge clk_32) if (reset || vbl_rise) begin
        plc_fit   <= gpl_fit;
        plc_ngrp  <= hdbl ? (gpl_dw[10:5] + {5'd0, (gpl_dw[4:0] != 5'd0)}) : (gpl_dw[9:4] + {5'd0, (gpl_dw[3:0] != 4'd0)});
        plc_f     <= gpl_place;
        plc_left  <= gpl_left;
        plc_skip  <= gpl_skip;
        plc_act   <= gpl_act;
        plc_gskip <= gpl_gskip;
        plc_wide  <= gpl_place && gpl_wide && !gpl_fit;
        plc_gsb   <= {5'd0, gpl_gskip} * {6'd0, wpg_f(planes)} * 11'd2;
    end
    reg         plc_l = 1'b0;             // per decoded line
    // S48 GEOM_FIT per-line state: fit_l = this line is fitted; ocol = next output column (line-buffer / fb column);
    // facc = Bresenham accumulator (source column s is kept when facc + 640 >= end_l, i.e. 640 of end_l columns kept)
    reg         fit_l = 1'b0;
    reg  [5:0]  ngrp_l = 6'd40;
    reg  [9:0]  ocol = 10'd0;
    reg  [10:0] facc = 11'd0;
    wire [11:0] facc_n   = {1'b0, facc} + 12'd640;
    wire        fit_keep = (facc_n >= {1'b0, end_l});
    wire [9:0]  ocol_n   = fit_keep ? ocol + 10'd1 : ocol;   // output columns written after this source column
    reg  [9:0]  left_l = 10'd0, skip_l = 10'd0;
    reg  [10:0] end_l = 11'd640;          // first output column after the picture
    reg  [9:0]  src_off = 10'd0;          // source display column of output column left_l, mod 32/16 (sub-group)
    reg  [5:0]  gs_l = 6'd0;              // whole 16-pixel groups skipped at the source start
    wire [10:0] src_c = {1'b0, dcol}   - {1'b0, left_l} + {1'b0, src_off};   // source display column, compute column
    wire [10:0] src_w = {1'b0, dcol_w} - {1'b0, left_l} + {1'b0, src_off};   // source display column, written column
    // border colour = palette entry 0 (Falcon border), from the palette this mode displays: Falcon palette if
    // fpal_l (8 planes, or 1/4 planes after an SPSHIFT write), else the STe-rotated ST palette.
    reg  [11:0] stpal0 = 12'd0;
    reg  [17:0] fpal0  = 18'd0;
    always @(posedge clk_32) begin
        if (stpal_we_r && stpal_wa_r == 4'd0) stpal0 <= stpal_wd_r;
        if (fpal_we_r && fpal_wa_r == 8'd0)   fpal0  <= fpal_wd_r;
    end
    wire [11:0] b12   = {strot4(stpal0[11:8]), strot4(stpal0[7:4]), strot4(stpal0[3:0])};
    wire [23:0] bord_st = {b12[11:8], b12[11:8], b12[7:4], b12[7:4], b12[3:0], b12[3:0]};
    wire [23:0] bord_fp = {fpal0[17:12], fpal0[17:16], fpal0[11:6], fpal0[11:10], fpal0[5:0], fpal0[5:4]};
    wire [23:0] bord_rgb = fpal_l ? bord_fp : bord_st;

    // decode of the CURRENT compute column (dcol) from the latched plane words
    wire [9:0] nat_x  = hdbl_l ? {1'b0, src_c[9:1]} : src_c;       // GEOM_PLACE: src_c = source display column
    wire [3:0] pk     = nat_x[3:0];
    assign     idx8   = { (planes_l>4'd7) ? pw[7][15-pk] : 1'b0,
                          (planes_l>4'd6) ? pw[6][15-pk] : 1'b0,
                          (planes_l>4'd5) ? pw[5][15-pk] : 1'b0,
                          (planes_l>4'd4) ? pw[4][15-pk] : 1'b0,
                          (planes_l>4'd3) ? pw[3][15-pk] : 1'b0,
                          (planes_l>4'd2) ? pw[2][15-pk] : 1'b0,
                          (planes_l>4'd1) ? pw[1][15-pk] : 1'b0,
                          (planes_l>4'd0) ? pw[0][15-pk] : 1'b0 };
    wire [15:0] tcw   = pw[pk];
    wire [23:0] c565  = { tcw[15:11], tcw[15:13], tcw[10:5], tcw[10:9], tcw[4:0], tcw[4:2] };
    // ST palette at $FF8240 is STe-encoded (....rRRR gGGG bBBB, bit 3 = LSB).
    // Hybrid030 falcon_m28.c strot12 linearises it before the mailbox; the
    // scanout then nibble-replicates. Apply the same rotation here so mid
    // greys ($555->$AAA, $333->$666) and the TOS 4.04 desktop colours are
    // physical intensity. Readback of $FF8240 stays raw (videl_regs).
    function [3:0] strot4;
        input [3:0] n;
        begin
            strot4 = {n[2:0], n[3]};   // ((n & 7) << 1) | (n >> 3)
        end
    endfunction
    wire [11:0] p12   = pal[idx8[3:0]];
    wire [11:0] p12l  = {strot4(p12[11:8]), strot4(p12[7:4]), strot4(p12[3:0])};
    wire [23:0] cpal  = { p12l[11:8], p12l[11:8], p12l[7:4], p12l[7:4], p12l[3:0], p12l[3:0] };
    wire [23:0] f_rgb = { fpal_q[17:12], fpal_q[17:16],
                          fpal_q[11:6],  fpal_q[11:10],
                          fpal_q[5:0],   fpal_q[5:4] };
    wire [23:0] rgb_final = fpal_l ? f_rgb : rgb_np;

    // last display column of this group (the column being written, dcol_w); 16 native pixels for every depth
    wire last_in_grp = hdbl_l ? (src_w[4:0] == 5'd31) : (src_w[3:0] == 4'd15);   // GEOM_PLACE: on the source column

    // ---- M0 line fetch bookkeeping ----
    // One prefetch tag: the line (start byte address + fetch length) last requested, its bank and pf_v. A line is
    // used once: taking it clears the tag and requests the next line (start + linebytes) into the other bank.
    wire        lf_busy = (lf_done_tgl != lf_tgl);
    reg         pf_v = 1'b0, pf_bank = 1'b0, dec_bank = 1'b0;
    reg  [35:0] pf_key = 36'd0;
    reg  [35:0] key_l;              // {line start byte address, fetch bytes} of the line being decoded
    reg  [12:0] lf_wd = 13'd0;      // watchdog: a fetch lost to a controller reset must not block forever
    reg  [2:0]  vsf_s = 3'b000;
    always @(posedge clk_32) vsf_s <= {vsf_s[1:0], vs_l};
    wire        vbl_rise = vsf_s[1] && !vsf_s[2];
    // BLI-55 S7: line n starts at fb_base + n*(linebytes + $FF820E offset); original multiplier form kept.
    // BLI-77: fine horizontal scroll (Hatari conv_gen.c ConvGen_ConvertWithoutZoom / BitplaneLineTo32bpp): in bitplane
    // modes a non-zero $FF8265 makes the Videl read one more 16-pixel group per line (the stride grows by planes words)
    // and the line starts hscroll pixels into its first group. True colour ignores it. Without it Sonolumineszenz's
    // 8-plane scroller (VWRAP $C0 + $820E $178, 1 px per frame) sheared by 16 px per line on 15 frames of 16.
    wire [3:0]  hs_now  = (planes == 4'd0) ? 4'd0 : hscroll;
    wire [4:0]  wpg_now = wpg_f(planes);
    wire [4:0]  hsb_now = (hs_now == 4'd0) ? 5'd0 : {wpg_now[3:0], 1'b0};
    wire [12:0] stride_now = {1'b0, lb_now} + {1'b0, lineoff_b} + {8'd0, hsb_now};
    wire [12:0] stride_l   = {1'b0, lb_l} + {1'b0, lineoff_l} + {8'd0, hsb_l};
    wire [11:0] nb_now = nb_f(planes, hdbl, lb_now) + {7'd0, hsb_now};
    wire        win_on = plc_wide || (nb_now > 12'd1536);
    wire [11:0] nb_win = (hdbl ? 12'd42 : 12'd82) * {7'd0, wpg_f(planes)};   // 640 columns + one group, bytes
    wire [11:0] nb_use = win_on ? nb_win : nb_now;
    wire [10:0] gsb_use = plc_wide ? plc_gsb : 11'd0;
    // BLI-55 S23: a fetch_go that arrives while the FSM is still busy with the previous line (late decode: a slow line
    // fetch, the VCROP first-line case, a mode change) was silently lost: that row then showed the previous frame's line
    // and 'underrun' (set only for a go in S_IDLE with busy_line, which never coincide) stayed 0. Now the go is held in
    // go_pend with its line/bank and underrun is set (sticky); the held line starts as soon as the FSM is back in S_IDLE,
    // so it is decoded late instead of dropped. A decode is shorter than an HDMI row / native line, so the lateness
    // shrinks and the next line is on time again. A newer go replaces a held one (the held one is already a row late).
    reg         go_pend = 1'b0, pend_odd = 1'b0, pend_vcd = 1'b0;
    reg  [9:0]  pend_line = 10'd0;
    reg  [23:0] pend_base = 24'd0;
    reg  [7:0]  und_cnt = 8'd0;     // held gos since reset, saturating (bench/HUD visibility; underrun itself is sticky)
    wire        sel_go   = fetch_go || go_pend;
    wire [9:0]  sel_line = fetch_go ? go_line : pend_line;
    wire        sel_odd  = fetch_go ? go_odd  : pend_odd;
    wire        sel_vcd  = fetch_go ? vc_dirty : pend_vcd;
    wire [23:0] sel_vcb  = fetch_go ? vc_base  : pend_base;
    wire [23:0] line_st  = sel_vcd ? sel_vcb : (fb_base + sel_line * stride_now);
    wire [23:0] st_now   = line_st + {13'd0, gsb_use};
    wire [23:0] nxt_st = key_l[35:12] + {11'd0, stride_l};
    // BLI-55 S22 (GEOM_VCROP): the VBL prefetch must load the FIRST DISPLAYED native line (vskip, or vskip/2 with vdbl),
    // not line 0. With line 0 prefetched, the first cropped line was fetched late, its decode ran into the next row's
    // fetch_go (lost while st != S_IDLE), and that chain dropped every odd line: odd rows showed the previous frame's
    // last line (tb_scanout_place 640x600: row 1 = native line 539). Registered (quasi-static inputs, one multiplier).
    wire [9:0]  v0_line = vdbl ? {1'b0, vskip[9:1]} : vskip;
    reg  [23:0] pf0_st = 24'd0;
    always @(posedge clk_32) pf0_st <= fb_base + v0_line * stride_now + {13'd0, gsb_use};
    // group loader: raw word index rix_c + 0..wpg-1 of bank dec_bank into pw_n; read data is 2 clk_32 after lf_ra
    reg         ld_on = 1'b0, pwn_full = 1'b0, c1_v = 1'b0, c2_v = 1'b0;
    reg  [4:0]  ld_j;
    reg  [3:0]  c1_j, c2_j;
    reg  [9:0]  rix, rix_c;
    reg  [5:0]  g_left;             // groups still to start loading in this line

    always @(posedge clk_32) begin
        if (reset) begin
            st <= S_IDLE;
            underrun <= 1'b0; busy_line <= 1'b0; go_pend <= 1'b0; und_cnt <= 8'd0;
            rgb_we <= 1'b0; fpal_ra <= 8'd0;
            pf_v <= 1'b0; ld_on <= 1'b0; pwn_full <= 1'b0; c1_v <= 1'b0; c2_v <= 1'b0;
            lf_tgl <= lf_done_tgl;      // forget a fetch in flight (watchdog covers one that completes later)
            lf_wd <= 13'd0;
        end else begin
            rgb_we <= 1'b0;
            // watchdog
            if (lf_busy) lf_wd <= lf_wd + 13'd1; else lf_wd <= 13'd0;
            if (lf_wd == 13'h1FFF) begin lf_tgl <= lf_done_tgl; pf_v <= 1'b0; end
            // group loader
            c2_v <= c1_v; c2_j <= c1_j;
            if (ld_on && ld_j < words_per_grp) begin
                lf_ra <= {dec_bank, rix_c + {5'd0, ld_j}};
                c1_v  <= 1'b1; c1_j <= ld_j[3:0];
                ld_j  <= ld_j + 5'd1;
            end else c1_v <= 1'b0;
            if (c2_v) begin
                pw_n[c2_j] <= lf_q;
                if ({1'b0, c2_j} == words_per_grp - 5'd1) begin ld_on <= 1'b0; pwn_full <= 1'b1; end
            end
            // VGA: request the first line of the next frame (it is needed one HDMI row before the picture).
            // BLI-55 S25: VGA (genlocked) prefetches when falcon_videl_timing reloads the base (base_ld, 2 native lines
            // before the picture, i.e. after the VBL handler has run), so it fetches from the NEW base; the RGB
            // HDMI-row path (not locked to the native beam) keeps the HDMI vsync trigger.
            if ((use_fb ? vbl_rise : base_ld) && !fbm32 && st == S_IDLE && !lf_busy && lb_ok) begin
                lf_a <= pf0_st[23:4]; lf_n <= ({8'd0, pf0_st[3:0]} + {1'b0, nb_use} + 13'd15) >> 4;
                lf_bank <= ~dec_bank; lf_tgl <= ~lf_tgl;
                pf_v <= 1'b1; pf_key <= {pf0_st, nb_use}; pf_bank <= ~dec_bank;
            end
            // BLI-55 S23: hold a go that arrives while a line is still being decoded (flagged, decoded late, not lost)
            if (fetch_go && st != S_IDLE) begin
                go_pend <= 1'b1; pend_line <= go_line; pend_odd <= go_odd; pend_base <= vc_base; pend_vcd <= vc_dirty;
                underrun <= 1'b1;
                if (und_cnt != 8'hFF) und_cnt <= und_cnt + 8'd1;
            end
            case (st)
                S_IDLE: if (sel_go) begin
                    go_pend  <= 1'b0;
                    base_l   <= fb_base;
                    planes_l <= planes;
                    // Falcon palette for 8 planes, and for 1/4 planes when the last shifter write was SPSHIFT
                    // (Hatari bUseSTShifter; tos4x VsetRGB writes the SP palette for those modes).
                    fpal_l   <= (planes == 4'd8) || ((planes != 4'd0) && !st_shifter);
                    hdbl_l   <= hdbl;
                    vdbl_l   <= vdbl;
                    lb_l     <= lb_now;
                    lineoff_l <= lineoff_b;   // BLI-55 S7
                    hsb_l    <= hsb_now;      // BLI-77
                    nline_l  <= sel_line;
                    odd_l    <= sel_odd;
                    ok_l     <= lb_ok;
                    wrbuf    <= sel_odd;
                    fbm_l    <= fbm32;
                    dcol     <= 10'd0;
                    busy_line <= 1'b1;
                    // GEOM_PLACE: placement for this line (frame value from VBL)
                    plc_l    <= plc_f;
                    left_l   <= plc_left;
                    skip_l   <= plc_skip;
                    end_l    <= {1'b0, plc_left} + plc_act;
                    // sub-group remainder; BLI-77: + the fine scroll (not for a centre-cropped wide picture, whose remainder
                    // plus the scroll could pass the first fetched group: there the stride is still right, only the 0..15 px
                    // fine shift is not applied)
                    src_off  <= plc_skip - (hdbl ? {plc_gskip[4:0], 5'd0} : {plc_gskip, 4'd0})
                                + (plc_wide ? 10'd0 : (hdbl ? {5'd0, hs_now, 1'b0} : {6'd0, hs_now}));
                    gs_l     <= plc_gskip;
                    fit_l    <= plc_fit;
                    ngrp_l   <= plc_ngrp;
                    ocol     <= 10'd0;
                    facc     <= {1'b0, plc_act[10:1]};   // start half way: kept columns centred in each step
                    if (!lb_ok) st <= S_FILL;
                    else begin
                        key_l  <= {st_now, nb_use};
                        line_a <= st_now[23:1];
                        st     <= S_LFW;
                    end
                end
                // wait until the line is in a raw bank (prefetched, or fetched now)
                S_LFW: begin
                    if (pf_v && pf_key == key_l) begin
                        if (!lf_busy) begin
                            dec_bank <= pf_bank;
                            // prefetch the next native line into the other bank
                            lf_a    <= nxt_st[23:4];
                            lf_n    <= ({9'd0, nxt_st[3:0]} + {1'b0, key_l[11:0]} + 13'd15) >> 4;
                            lf_bank <= ~pf_bank; lf_tgl <= ~lf_tgl;
                            pf_key  <= {nxt_st, key_l[11:0]};
                            pf_bank <= ~pf_bank;
                            rix      <= {7'd0, key_l[15:13]};   // GEOM_PLACE crop: S22 the fetch window starts at the first shown group
                            // BLI-55 S14: a crop with a sub-group start (src_off != 0) covers 640 output columns with one
                            // more group (first group only 32-src_off / 16-src_off columns). Without it the line ran out of
                            // groups at column ~610 and S_GW waited for ever: the reset-state geometry (all Videl registers 0)
                            // is a 'wide' placed picture with src_off 2, so the FSM hung on the first line after reset = black.
                            g_left   <= (fit_l ? ngrp_l : (hdbl_l ? 6'd20 : 6'd40)) + {5'd0, (src_off != 10'd0)};   // BLI-77: fit + scroll = one more group
                            pwn_full <= 1'b0; ld_on <= 1'b0;
                            st       <= (left_l != 10'd0) ? S_BL : S_GW;   // GEOM_PLACE: left side border first
                        end
                    end else if (!lf_busy) begin
                        lf_a <= key_l[35:16];
                        lf_n <= ({9'd0, key_l[15:12]} + {1'b0, key_l[11:0]} + 13'd15) >> 4;
                        lf_bank <= ~dec_bank; lf_tgl <= ~lf_tgl;
                        pf_v <= 1'b1; pf_key <= key_l; pf_bank <= ~dec_bank;
                    end
                end
                // next group: start its load if nothing is loaded or loading, take it when complete
                S_GW: begin
                    if (nline_l == 10'd100 && dcol == 10'd320) dbg_probe_a <= line_a;
                    if (pwn_full) begin
                        for (wi = 0; wi < 16; wi = wi + 1) pw[wi] <= pw_n[wi];
                        pwn_full <= 1'b0;
                        line_a   <= line_a + {18'd0, words_per_grp};
                        if (g_left != 6'd0) begin
                            ld_on <= 1'b1; ld_j <= 5'd0; rix_c <= rix; rix <= rix + {5'd0, words_per_grp};
                            g_left <= g_left - 6'd1;
                        end
                        st <= S_PRIME;
                    end else if (!ld_on && g_left != 6'd0) begin
                        ld_on <= 1'b1; ld_j <= 5'd0; rix_c <= rix; rix <= rix + {5'd0, words_per_grp};
                        g_left <= g_left - 6'd1;
                    end else if (!ld_on && g_left == 6'd0) begin
                        st <= S_FILL;   // BLI-55 S14 safety: out of groups before column 639 - finish the line, never hang
                    end
                end
                // stage A for dcol: latch ST/TC colour, issue Falcon palette read
                S_PRIME: begin
                    rgb_np  <= (planes_l == 4'd0) ? c565 : cpal;
                    fpal_ra <= idx8;
                    dcol_w  <= dcol;
                    dcol    <= dcol + 10'd1;
                    st      <= S_PIX;
                end
                // stage B: write dcol_w; if the group continues, also stage A for dcol
                S_PIX: begin
                    if (nline_l == 10'd100 && dcol_w == 10'd320) dbg_probe <= {fpal_l, 3'b000, fpal_ra[3:0], rgb_final};
                    rgb_we <= !fit_l || fit_keep;
                    rgb_wa <= {wrbuf, fit_l ? ocol : dcol_w};
                    rgb_wd <= rgb_final;
                    if (fit_l) begin
                        ocol <= ocol_n;
                        facc <= fit_keep ? (facc_n[10:0] - end_l) : facc_n[10:0];
                    end
                    if ({1'b0, dcol_w} == end_l - 11'd1) begin   // GEOM_PLACE: end_l = 640 unless placed
                        if (fit_l) begin
                            // S48: fitted line done (640 columns written; any shortfall is filled with the border colour)
                            if (ocol_n >= 10'd640) begin
                                busy_line <= 1'b0;
                                st        <= S_IDLE;
                            end else begin
                                dcol <= ocol_n;
                                st   <= S_BR;
                            end
                        end else if (end_l == 11'd640) begin
                            busy_line <= 1'b0;
                            st        <= S_IDLE;
                        end else begin
                            dcol <= end_l[9:0];
                            st   <= S_BR;                       // right side border
                        end
                    end else if (last_in_grp) begin
                        // dcol already points at the first column of the next group
                        st <= S_GW;
                    end else begin
                        rgb_np  <= (planes_l == 4'd0) ? c565 : cpal;
                        fpal_ra <= idx8;
                        dcol_w  <= dcol;
                        dcol    <= dcol + 10'd1;
                    end
                end
                S_FILL: begin
                    rgb_we <= 1'b1;
                    rgb_wa <= {wrbuf, dcol};
                    rgb_wd <= 24'd0;
                    if (dcol == 10'd639) begin
                        busy_line <= 1'b0;
                        dcol      <= 10'd0;
                        st        <= S_IDLE;
                    end else dcol <= dcol + 10'd1;
                end
                // GEOM_PLACE: side borders in the border colour (palette 0)
                S_BL: begin
                    rgb_we <= 1'b1;
                    rgb_wa <= {wrbuf, dcol};
                    rgb_wd <= bord_rgb;
                    if (dcol == left_l - 10'd1) begin
                        dcol <= left_l;
                        st   <= S_GW;
                    end else dcol <= dcol + 10'd1;
                end
                S_BR: begin
                    rgb_we <= 1'b1;
                    rgb_wa <= {wrbuf, dcol};
                    rgb_wd <= bord_rgb;
                    if (dcol == 10'd639) begin
                        busy_line <= 1'b0;
                        dcol      <= 10'd0;
                        st        <= S_IDLE;
                    end else dcol <= dcol + 10'd1;
                end
                default: st <= S_IDLE;
            endcase
        end
    end

    // video address counter (approx: base + native line * linebytes)
    // TOS reads $FF8205/7/9; a line-granularity value is enough for v1.
    always @(posedge clk_32) begin
        vcount <= base_l + {14'd0, nline_l} * {12'd0, lb_l};
    end

    // VBL/HBL in clk_32, synced from pixel timing
    reg [2:0] vs_s, hs_s, tb_s;
    always @(posedge clk_32) begin
        vs_s <= {vs_s[1:0], vs_l};
        hs_s <= {hs_s[1:0], hs_l};
        tb_s <= {tb_s[1:0], de_fetch_l};
        tb_de <= tb_s[2];
        vbl  <= vs_s[2];
        hbl  <= hs_s[2] && !vs_s[2];
    end

    // --------------- pixel read (2-cycle like Hybrid, +2 ahead) ---------------
    // falcon_sdp_ram already registers rdata (1 cycle); q2 is the second.
    wire [9:0] hfetch = (cx >= H_TOT-10'd2) ? (cx - (H_TOT-10'd2)) : (cx + 10'd2);
    wire [9:0] yfetch = (cx >= H_TOT-10'd2) ? ((cy == V_TOT-10'd1) ? 10'd0 : cy + 10'd1) : cy;
    // BLI-55 S22: + vskip (GEOM_VCROP) so the read bank follows the decode bank (fetch_odd = native line parity):
    // with vdbl and vskip/2 odd (e.g. 320x270 -> 540 rows, first line 15) the bank flipped otherwise.
    wire [9:0] drow_f = (yfetch >= vtop) && (yfetch < vbot) ? (yfetch - vtop + vskip) : 10'd0;
    // [M1d] VGA line-doubled modes (vdbl: 640x240, 320x240, ST low/medium on VGA): both HDMI rows of native line n
    // read bank n&1, the bank the decode wrote. drow_f[0] sent every odd row to the other, unwritten bank (board M1c:
    // alternate rows white / garbage; tb_scanout_fb -DVGAM -DVDB: 1920 errors = the 3 odd rows of 6).
    wire       rsel   = vfit ? ((cx >= H_TOT-10'd2) ? vf_npar : vf_rpar) : vdbl ? drow_f[1] : drow_f[0];
    assign     rgb_ra = {rsel, hfetch};
    // Address is +2 ahead; rdata is registered in the SDP, q2 is the second
    // stage, so q2 at cx is the pixel for this cx (Hybrid / hdmi_640 contract:
    // cx and rgb refer to the same pixel in the same clock). Blank from the
    // current counters, not from the ahead in_f.
    reg [23:0] q2;
    always @(posedge clk_pixel) q2 <= rgb_rd;
    // F1: in fb mode the HDMI pixels come from ddr3_f1 (top mux). Output
    // black here so a stale line-buffer is not shown while F1 is starting.
    reg  [1:0]  fbm_ps;
    always @(posedge clk_pixel) fbm_ps <= {fbm_ps[0], fbm32};
    assign fb_hdmi_o = fbm_ps[1];
    // GEOM_PLACE: top/bottom border of a placed picture in the border colour (clk_32 bord_rgb / plc_f, quasi-static,
    // sampled by clk_pixel like height/vdbl -> vtop). fb mode: outside vtop..vbot the DDR3 buffer passes this through.
    wire        v_in_pic = (cy >= vtop) && (cy < vbot);
    wire [23:0] pix = (cx >= H_ACT) ? 24'd0 :
                      !v_in_pic     ? ((plc_f && (GEOM_PLACE != 0)) ? bord_rgb : 24'd0) :
                      !fbm_ps[1]    ? q2 : 24'd0;
    assign vr = pix[23:16];
    assign vg = pix[15:8];
    assign vb = pix[7:0];
endmodule
