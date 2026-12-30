// falcon_videl_timing.v - FAL_01 VID-SPLIT step 1: native Falcon/Videl beam timing on clk_32
//
// FalconFPGA, Falcon030_rtl. Copyright (C) 2026 FalconFPGA project (dave-1024).
// SPDX-License-Identifier: GPL-3.0-or-later
//
// The ST core's model (gstmcu): the machine's own beam timing drives DE -> MFP TBI,
// HBL (IPL2), VBL (IPL4) and the video address counter; the HDMI side is only a
// reader. Here the HDMI reader stays falcon_scanout at a fixed 640x480@60 (David
// 25 Nov: HDMI 60 Hz only, Hybrid030 way).
//
// Monitor (mon_rgb, = $FF8006 b7:6 01 RGB / 10 VGA, helper option "V"):
//   VGA: 1016 clk32 x 525 lines = 59.95 Hz, 31.5 kHz. Same frame as HDMI VIC 1, so
//        it is GENLOCKED: every HDMI frame start re-seats the native counters
//        (vl=1, hc=LOCK_HC), native line n == HDMI row n-1. The picture window starts
//        at vstart = HDMI vtop, so each native line's DE (and the Timer B ISR's palette
//        write) lands in the HDMI row before that line is decoded (d8e6a1f contract,
//        FrontBench split at native 168) without any HDMI signal reaching the CPU side.
//   RGB: free-running, FORCED 50 Hz: 313 lines x 2048 clk32 (49.92 Hz, 15.625 kHz)
//        whatever VFT says (step 3; the 263 x 2032 60 Hz branch is kept but unused).
//        Picture starts at VDB/2. Not locked to HDMI: falcon_scanout decodes each
//        native line at native time (line_go) into an on-chip frame buffer that the
//        HDMI side reads (VID-SPLIT step 3), so raster splits do not roll.
// DE: one active period per native picture line (only the first monitor line of a
// doubled pair, vdbl = VMODE bit 0), so Timer B counts native lines (200 in ST low).
module falcon_videl_timing (
    input  wire        clk_32,
    input  wire        reset,
    input  wire        mon_rgb,         // 0 = VGA (genlocked), 1 = RGB 50/60
    input  wire [15:0] vft,             // Videl $82A2 (half-lines)
    input  wire [15:0] vdb,             // Videl $82A8 (half-lines)
    input  wire        vdbl,            // Videl VMODE bit 0 (line doubling)
    input  wire [9:0]  height,          // native picture lines (videl_regs)
    input  wire [23:0] fb_base,
    input  wire [11:0] linebytes,
    input  wire [11:0] lineoff_b,       // BLI-55 S7: $FF820E line offset in bytes
    input  wire [9:0]  hdmi_vtop,       // falcon_scanout picture top row (quasi-static)
    input  wire        hdmi_fs_tgl,     // falcon_scanout frame-start toggle (clk_pixel)
    output reg         de,              // native display enable (MFP TBI = falling edge)
    output reg         hbl,             // level, IPL2
    output reg         vbl,             // level, IPL4
    output reg         frame_start,     // 1-clk pulse at native line 0
    output reg  [23:0] vcount,          // live $FF8205/07/09
    output reg  [23:0] fb_base_l,       // screen base latched at the picture start (VDB), not at VBL (BLI-55 S25)
    output reg         base_ld,         // BLI-55 S25: 1-clk pulse 2 clk_32 after the fb_base_l reload (VGA scanout prefetch)
    output reg         line_go,         // VID-SPLIT 3: 1-clk pulse at hc 0 of each native picture line (first of a doubled pair)
    output reg  [9:0]  pline_o,         // VID-SPLIT 3: native picture line index for line_go
    output reg  [9:0]  vl_o,            // native monitor line (debug/sim)
    output reg  [11:0] hc_o,
    // Mid-frame $FF8205/$8207/$8209 video address counter writes from videl_regs (clk_cpu)
    input  wire        vc_tog,
    input  wire [1:0]  vc_sel,
    input  wire [7:0]  vc_wd,
    output wire [23:0] line_base_o,     // live start-of-line video counter (clk_32) for falcon_scanout
    output reg         vc_dirty         // 1 = $FF8205/07/09 written since VDB reload (cleared at next VDB)
);
    // IDE1 timing: the Videl registers are written on clk_cpu030 (videl_regs vt[] LUT RAM). One clk_32
    // register stage here makes the RAM read the whole crossing path (it failed setup by 0.77 ns into
    // off/line_base through the de_n compare chain). Quasi-static values; one clk_32 of latency is invisible.
    // TT1: syn_preserve so these stay real flops (TT1 placement showed vt[] -> line_base CE at -2.65 ns).
    (* syn_preserve = 1 *) reg [15:0] vft_q;
    (* syn_preserve = 1 *) reg [15:0] vdb_q;
    (* syn_preserve = 1 *) reg        vdbl_q;
    (* syn_preserve = 1 *) reg [9:0]  height_q;
    reg [23:0] fb_base_q;
    reg [11:0] linebytes_q;
    // BLI-55 S7: memory stride between line starts = linebytes + $FF820E offset (Hatari videl.c:
    // line n = base + n*(VWRAP + ($820E & 0x1FF))*2). linebytes_q stays the within-line byte count.
    reg [11:0] lineoff_q;
    reg [12:0] stride_q;
    always @(posedge clk_32) begin
        vft_q <= vft; vdb_q <= vdb; vdbl_q <= vdbl; height_q <= height; fb_base_q <= fb_base; linebytes_q <= linebytes;
        lineoff_q <= lineoff_b;
        stride_q  <= {1'b0, linebytes_q} + {1'b0, lineoff_q};
    end

    // ---- per-monitor constants ----
    // RGB is FORCED to 50 Hz (David 25 Nov 16:20 UK): 313 x 2048 whatever VFT TOS writes.
    // TOS 4 picks PAL/NTSC Videl values from the NVRAM mode word (VsetMode bit 5), not from
    // the monitor sense, so it may still program NTSC VFT/VDB; the Videl registers read back
    // exactly what TOS wrote, only the beam is PAL. With NTSC values (VFT < 576 half-lines)
    // the picture start is moved down by PAL_VOFS lines (ST: 60 Hz first line 34, 50 Hz 63).
    // BLI-66: 100 Hz VGA (short VFT: 256..767 half-lines = 129..384 monitor lines at 31.5 kHz, e.g. $275/$277 ~100 Hz).
    // Runs free-running at the programmed VFT rate (no 60 Hz HDMI genlock), VBL at line 0, picture at VDB/2, feeding
    // the triple-buffered DDR3 frame buffer just like RGB 50 Hz.
    wire        vga_100  = !mon_rgb && ((vft_q[10:8] == 3'd1) || (vft_q[10:8] == 3'd2));
    wire        fb_free  = mon_rgb || vga_100;
    wire        vft_ntsc = (vft_q != 16'd0) && (vft_q < 16'd576);
    wire        rgb50    = 1'b1;
    localparam [9:0] PAL_VOFS = 10'd29;
    wire [11:0] htot    = !mon_rgb ? 12'd1016 : (rgb50 ? 12'd2048 : 12'd2032);
    wire [9:0]  vtot_c  = vga_100 ? (vft_q[10:1] + 10'd1) : (!mon_rgb ? 10'd525 : (rgb50 ? 10'd313 : 10'd263));
    wire [11:0] hde_end = !mon_rgb ? 12'd812  : 12'd1280;  // active length (640 px @25.2 / 320 px @8 MHz)
    wire [11:0] hs0     = !mon_rgb ? 12'd838  : 12'd1650;  // HBL (hsync) start
    wire [11:0] hsw     = !mon_rgb ? 12'd122  : 12'd150;
    localparam [11:0] LOCK_HC = 12'd6;                     // HDMI cx 0 -> clk_32 after the 3-flop sync

    wire [9:0]  nlines  = (height_q == 10'd0) ? 10'd200 : height_q;
    wire [9:0]  vdb_l   = vdb_q[10:1] + ((mon_rgb && vft_ntsc) ? PAL_VOFS : 10'd0);
    wire [10:0] span_c  = vdbl_q ? {nlines, 1'b0} : {1'b0, nlines};
    wire [9:0]  vst_fb  = ({1'b0, vdb_l} + span_c + 11'd4 > {1'b0, vtot_c}) ? 10'd16 : vdb_l;
    wire [9:0]  vstart_c = fb_free ? vst_fb : hdmi_vtop;
    // BLI-111 timing: one more clk_32 stage for the quasi-static picture geometry. The FPU build placement failed
    // clk32_core setup by 0.565 ns height_q -> nlines -> vst_rgb -> vstart -> prow/in_pic -> de_n -> pline_o/line_base
    // (31.6 ns in one clk_32). vstart/span/ld_line/vtot/fb_free only change with the Videl registers.
    (* syn_preserve = 1 *) reg [9:0]  vstart = 10'd0;
    (* syn_preserve = 1 *) reg [10:0] span = 11'd0;
    (* syn_preserve = 1 *) reg [9:0]  ld_line = 10'd0;
    (* syn_preserve = 1 *) reg [9:0]  vtot = 10'd525;
    (* syn_preserve = 1 *) reg        fb_free_r = 1'b0;
    always @(posedge clk_32) begin
        vstart    <= vstart_c;
        span      <= span_c;
        vtot      <= vtot_c;
        fb_free_r <= fb_free;
        ld_line   <= fb_free ? vstart_c : ((vstart_c >= 10'd2) ? vstart_c - 10'd2 : vstart_c + 10'd525 - 10'd2);
    end
    wire [9:0]  vs0     = fb_free_r ? 10'd0 : 10'd491;     // VBL line (VGA 60: = HDMI vsync rows 490/491)

    reg  [11:0] hc;
    reg  [9:0]  vl;
    reg  [2:0]  fs_s;
    always @(posedge clk_32) fs_s <= {fs_s[1:0], hdmi_fs_tgl};
    wire lock = !fb_free_r && (fs_s[2] != fs_s[1]);

    always @(posedge clk_32) begin
        if (reset) begin hc <= 12'd0; vl <= 10'd0; end
        else if (lock) begin hc <= LOCK_HC; vl <= 10'd1; end
        else if (hc >= htot - 12'd1) begin
            hc <= 12'd0;
            vl <= (vl >= vtot - 10'd1) ? 10'd0 : vl + 10'd1;
        end else hc <= hc + 12'd1;
    end

    // picture line index of this monitor line
    wire [10:0] prow    = {1'b0, vl} - {1'b0, vstart};
    wire        in_pic  = (vl >= vstart) && (prow < span);
    wire        first   = !vdbl_q || !prow[0];
    wire [9:0]  pline   = vdbl_q ? prow[10:1] : prow[9:0];
    wire        de_n    = in_pic && first && (hc < hde_end);

    // BLI-55 S25: base reload line (see the latch below)
    wire        ld_now  = (vl == ld_line) && (hc == 12'd0);
    reg         ld_d = 1'b0;
    initial base_ld = 1'b0;
    // clk_cpu -> clk_32 landing stage for $FF8205/$8207/$8209 writes (11-bit FF->FF, same style as stpal/fpal)
    (* syn_preserve = 1 *) reg       vc_tog_r = 1'b0;
    (* syn_preserve = 1 *) reg [1:0] vc_sel_r = 2'd0;
    (* syn_preserve = 1 *) reg [7:0] vc_wd_r  = 8'd0;
    reg vc_tog_d = 1'b0;
    always @(posedge clk_32) begin
        if (reset) begin
            vc_tog_r <= vc_tog; vc_tog_d <= vc_tog;
            vc_sel_r <= 2'd0;   vc_wd_r  <= 8'd0;
        end else begin
            vc_tog_r <= vc_tog; vc_tog_d <= vc_tog_r;
            vc_sel_r <= vc_sel; vc_wd_r  <= vc_wd;
        end
    end
    wire vc_wr = (vc_tog_r != vc_tog_d);

    // video counter: base + pline*linebytes_q + bytes fetched so far in this line
    reg [23:0] line_base;
    assign line_base_o = line_base;
    reg [11:0] acc;
    reg [11:0] off;
    always @(posedge clk_32) begin
        de          <= de_n;
        vbl         <= (vl == vs0) || (vl == vs0 + 10'd1);
        hbl         <= (hc >= hs0) && (hc < hs0 + hsw) && !((vl == vs0) || (vl == vs0 + 10'd1));
        frame_start <= (hc == 12'd0) && (vl == 10'd0);
        vl_o <= vl; hc_o <= hc;
        line_go <= in_pic && first && (hc == 12'd0);
        if (in_pic && first && (hc == 12'd0)) pline_o <= pline;
        // FB-LATCH (BLI-23, 29 Nov 2026): as on the ST/Falcon, $FF8201/03(/0D) only take effect when the video
        // counter is reloaded at VBL; a base written during the frame shows from the next frame. The scanout gets the
        // same latched value, so a double-buffered game (Frontier/FrontBench) no longer shows its new buffer with
        // the old VBL palette for one frame. vcount ($FF8205/07/09) stays the live counter. RGB: vs0 = 0 (as before).
        // BLI-55 S25: the reload point is the picture start (Videl VDB), not the VBL. On a real Falcon the Videl/COMBO
        // reloads the video counter from $FF8201/03/0D at the VDB half-line, after the VBL (VSYNC) interrupt and before
        // the first displayed pixel (DHS coding BBS "Screen addr update on Falcon": Orion/Reps 2021 measured on a real
        // Falcon - a base written in the top border shows the same frame, after the first pixels the next frame; mikro
        // 2023: the reload line is exactly VDB). Before, the latch was at vs0 = the clock the VBL IRQ rises, so a base
        // written by the VBL handler (Llamazap's double-buffer swap, every frame) always showed one frame late and the
        // buffer being drawn was on screen (logo black every other frame). RGB: at vstart (= VDB/2, the native picture
        // start). VGA (genlocked, the HDMI side fetches a native line one HDMI row ahead and the first line is
        // prefetched): 2 lines before vstart, so the prefetch (base_ld) has two lines to land before the first fetch.
        // A base written once the picture has started still waits for the next frame (FB-LATCH, tb_fblatch).
        // (Also loaded during reset, as the old vs0 latch was - vl/hc sit at 0 - so the scanout never sees an unset base.)
        if (ld_now || reset) begin line_base <= fb_base_q; fb_base_l <= fb_base_q; vc_dirty <= 1'b0; end
        else begin
            if (de && !de_n) line_base <= line_base + {11'd0, stride_q};  // end of a native line (BLI-55 S7: + stride)
            if (vc_wr) begin
                case (vc_sel_r)
                    2'd0:    line_base[23:16] <= vc_wd_r;
                    2'd1:    line_base[15:8]  <= vc_wd_r;
                    default: line_base[7:0]   <= {vc_wd_r[7:1], 1'b0};
                endcase
                vc_dirty <= 1'b1;
            end
        end
        ld_d <= ld_now && !reset; base_ld <= ld_d;
        if (hc == 12'd0 || (de && !de_n) || vc_wr) begin acc <= 12'd0; off <= 12'd0; end
        else if (de_n) begin
            // off advances linebytes_q per hde_end clocks (<= 1 byte/clk)
            if (acc + linebytes_q >= hde_end) begin acc <= acc + linebytes_q - hde_end; off <= off + 12'd1; end
            else acc <= acc + linebytes_q;
        end
        vcount <= line_base + {12'd0, off[11:1], 1'b0};
    end
endmodule
