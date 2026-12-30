// tb_scanout_place.v - BLI-55 (screenmodes1): HDMI 640x480 placement check for falcon_scanout GEOM_PLACE.
// VGA-monitor path (use_fb 0): the whole HDMI active area 640x480 of frame 3 is compared with a model:
//   place  = GEOM_PLACE && !geom_st_path && geom_width != 0 && !(geom_width in {320,640} && geom_height in {200,240,400,480})
//   dw     = geom_width * (hdbl ? 2 : 1)                 (HDMI columns)
//   dh     = height * (vdbl ? 2 : 1)                     (HDMI rows; vertical centring is the old vtop from height)
//   dw <= 640: left = (640-dw)/2 (even if hdbl), act = dw, skip = 0;  dw > 640: left = 0, act = 640, skip = (dw-640)/2 (even if hdbl)
//   !place: left = skip = 0, act = 640
//   vtop   = dh >= 480 ? 0 : (480-dh)/2,  dh_vis = min(dh, 480)
//   pixel (cx, cy): outside the vertical picture -> border colour if placed else black;
//                   inside: cx in [left, left+act) -> REF(native line, source column cx-left+skip); else border colour.
// Defines: -DPL planes (0 = TC), -DHD hdbl, -DVDL vdbl, -DHGT native height, -DGW geom_width, -DGH geom_height,
//          -DGST geom_st_path, -DGP GEOM_PLACE (default 1), -DDUMP=<file> write frame 3 as text (cx cy rrggbb per line).
// Run (Falcon030_rtl): iverilog -g2012 -DPL=4 -DGW=416 -DGH=276 -DHGT=276 -o /tmp/tsp.vvp \
//     sim/video/tb_scanout_place.v hdl/video/falcon_scanout.v hdl/video/falcon_sdp_ram.v && vvp -n /tmp/tsp.vvp
`timescale 1ns/1ps
module tb_scanout_place;
`ifdef PL
    parameter integer PLANES = `PL;
`else
    parameter integer PLANES = 4;
`endif
`ifdef HD
    parameter integer HDBL = `HD;
`else
    parameter integer HDBL = 0;
`endif
`ifdef VDL
    parameter integer VDBL = `VDL;
`else
    parameter integer VDBL = 0;
`endif
`ifdef HGT
    parameter integer HGT = `HGT;
`else
    parameter integer HGT = 480;
`endif
`ifdef GW
    parameter integer GW = `GW;
`else
    parameter integer GW = 640;
`endif
`ifdef GH
    parameter integer GH = `GH;
`else
    parameter integer GH = 480;
`endif
`ifdef GST
    parameter integer GST = `GST;
`else
    parameter integer GST = 0;
`endif
`ifdef GP
    parameter integer GP = `GP;
`else
    parameter integer GP = 1;
`endif
    localparam integer WPG = (PLANES == 0) ? 16 : PLANES;
    // line bytes: the stock 640-column line, or the whole picture line if geom_width needs more (a wide virtual screen)
    localparam integer LB0 = HDBL ? WPG * 40 : WPG * 80;
    localparam integer LBP = ((PLANES == 0) ? GW * 2 : (GW * PLANES) / 8);
`ifdef LBOVR
    localparam integer LB  = `LBOVR;    // BLI-55 S7: force linebytes (e.g. Llamazap VWRAP $C0 -> 384 B)
`else
    localparam integer LB  = (LBP > LB0) ? ((LBP + 1) & ~1) : LB0;
`endif
`ifdef LOFF
    localparam integer LOFF = `LOFF;    // BLI-55 S7: $FF820E line offset in bytes
`else
    localparam integer LOFF = 0;
`endif
`ifdef HSC
    localparam integer HS = `HSC;       // BLI-77: $FF8265 fine scroll (bitplanes: +1 group of stride, start HS px in)
`else
    localparam integer HS = 0;
`endif
    localparam integer HSE = (PLANES != 0 && HS != 0) ? 2 * WPG : 0;
    localparam integer STRIDE = LB + LOFF + HSE;
    localparam integer STK = ((GW == 320) || (GW == 640)) && ((GH == 200) || (GH == 240) || (GH == 400) || (GH == 480));
    // BLI-55 S27: -DXSH / -DYSH = falcon_videl_geom xsh/ysh (picture offset from the TOS position, HDMI columns/rows)
`ifdef XSH
    localparam integer XSH = `XSH;
`else
    localparam integer XSH = 0;
`endif
`ifdef YSH
    localparam integer YSH = `YSH;
`else
    localparam integer YSH = 0;
`endif
    localparam integer POSOK = (GST == 0) && (GW != 0);
    localparam integer XS = POSOK ? XSH : 0;
    localparam integer YS = POSOK ? YSH : 0;
    localparam integer PLACE = (GP != 0) && (GST == 0) && (GW != 0) && (!STK || XS != 0);
    localparam integer DW  = HDBL ? GW * 2 : GW;
    localparam integer WIDE = (DW > 640);
    localparam integer X1   = ((DW <= 640) ? (640 - DW) / 2 : -((DW - 640) / 2)) + XS;   // wanted left column
    localparam integer XL   = (X1 < 0) ? 0 : (X1 > 640 - DW) ? 640 - DW : X1;
    localparam integer XK   = (X1 > 0) ? 0 : (X1 < 640 - DW) ? DW - 640 : -X1;
    localparam integer LEFT = (!PLACE || WIDE) ? 0 : (HDBL ? (XL & ~1) : XL);
    localparam integer SKIP = (!PLACE || !WIDE) ? 0 : (HDBL ? (XK & ~1) : XK);
    localparam integer ACT  = (!PLACE || WIDE) ? 640 : DW;
    localparam integer DH   = VDBL ? HGT * 2 : HGT;
    localparam integer Y1   = ((DH <= 480) ? (480 - DH) / 2 : -((DH - 480) / 2)) + YS;   // wanted top row
    localparam integer VTOP = (DH >= 480) ? 0 : (Y1 < 0) ? 0 : (Y1 > 480 - DH) ? 480 - DH : Y1;
    localparam integer VK   = (DH <= 480) ? 0 : (Y1 > 0) ? 0 : (Y1 < 480 - DH) ? DH - 480 : -Y1;
    localparam integer DHV  = (DH >= 480) ? 480 : DH;
`ifndef VCROP
`define VCROP 1
`endif
    // BLI-55 S48 GEOM_FIT (-DFIT=0 for the old crop): wide -> 640 columns kept of DW (Bresenham, start DW/2),
    // tall -> HDMI row y shows native line floor(y * HGT / 480)
`ifdef FIT
    localparam integer FIT = `FIT;
`else
    localparam integer FIT = 1;
`endif
    localparam integer NBNEED = (HDBL ? 40 : 80) * WPG;
    localparam integer NBF  = (LB > NBNEED) ? LB : NBNEED;
    localparam integer HFIT = (FIT != 0) && PLACE && WIDE && (DW <= 1008) && (NBF <= 1536);
    localparam integer VFIT = (FIT != 0) && PLACE && (DH > 480) && (HGT <= 480);
    localparam integer VSKIP0 = (`VCROP != 0 && DH > 480) ? (VK / 2) * 2 : 0;   // S21 vertical centre crop, S27 moved by YSH
    localparam integer VSKIP  = VFIT ? 0 : VSKIP0;
    function integer FCOL; input integer k; begin FCOL = ((DW * (k + 1) - DW / 2) + 639) / 640 - 1; end endfunction

    // Line-fetch bandwidth seen by the scanout. tb_scanout_fb.v uses 35 MB/s (the M0 minimum target), but a 640-pixel
    // true-colour line is 1280 B and one 25.175 MHz HDMI line is 31.8 us, so it needs >= 40.3 MB/s; at 35 MB/s the
    // odd RGB bank is never refreshed in time and every other row repeats an old line (TC 640 fails at any commit).
    // falcon_sdram_fast runs at clk_sd 80 MHz, 16 B per 12 clk_sd = ~107 MB/s peak, ~74 MB/s alone. True colour
    // therefore uses 74 MB/s here; the planar cases keep 35 MB/s.
    parameter real RATE = (PLANES == 0) ? 74.0 : 35.0;
    reg clk_32 = 0, clk_pixel = 0, reset = 1;
    always #15.625 clk_32 = ~clk_32;
    always #19.841 clk_pixel = ~clk_pixel;
    reg [15:0] mem [0:65535];
    integer i;
    initial for (i = 0; i < 65536; i = i + 1) mem[i] = $random;

    // line-fetch model (as tb_scanout_fb.v, 35 MB/s)
    wire lf_tgl, lf_bank; wire [23:4] lf_a; wire [6:0] lf_n; wire [10:0] lf_ra;
    reg lf_done_tgl = 0; reg [15:0] lf_q = 0; reg [15:0] raw [0:2047];
    integer lfreq = 0, lfk;
    always @(posedge clk_32) lf_q <= raw[lf_ra];
    always @(lf_tgl) if ($time > 0) begin
        lfreq = lfreq + 1;
        #300;
        for (lfk = 0; lfk < lf_n * 8; lfk = lfk + 1) begin
            #(2000.0 / RATE);
            raw[{lf_bank, lfk[9:0]}] = mem[(lf_a * 8 + lfk) & 65535];
        end
        #50 lf_done_tgl = ~lf_done_tgl;
    end

    reg stpal_we = 0; reg [3:0] stpal_wa = 0; reg [11:0] stpal_wd = 0;
    reg [11:0] pal [0:15];
    reg [17:0] fp [0:255];
    reg fpal_we = 0; reg [7:0] fpal_wa = 0; reg [17:0] fpal_wd = 0;
    wire [9:0] cx, cy; wire underrun; wire [7:0] vr, vg, vb;

    // BLI-55 S25: falcon_videl_timing (VGA, genlocked) reloads the base 2 native lines before the picture (native line
    // vtop-2 = HDMI row vtop-3, cx 0) and pulses base_ld, which starts the first-line prefetch. Modelled here.
    wire [9:0] vtop_w;
    reg bl_tgl = 0; reg [2:0] bl_s = 0;
    wire [9:0] bl_row = (vtop_w >= 10'd3) ? vtop_w - 10'd3 : vtop_w + 10'd522;
    always @(posedge clk_pixel) if (cx == 10'd0 && cy == bl_row) bl_tgl <= ~bl_tgl;
    always @(posedge clk_32) bl_s <= {bl_s[1:0], bl_tgl};
    wire base_ld = bl_s[2] != bl_s[1];
    falcon_scanout #(.GEOM_PLACE(GP), .GEOM_VCROP(`VCROP), .GEOM_FIT(FIT)) dut (
        .clk_32(clk_32), .clk_pixel(clk_pixel), .reset(reset),
        .fb_base(24'd0), .planes(PLANES[3:0]), .st_shifter(1'b1), .hdbl(HDBL[0]), .vdbl(VDBL[0]),
        .height(HGT[9:0]), .linebytes(LB[11:0]), .lineoff_b(LOFF[11:0]), .hscroll(HS[3:0]), .vquad(1'b0),
        .geom_width(GW[11:0]), .geom_height(GH[10:0]), .geom_st_path(GST[0]), .geom_xsh(XSH), .geom_ysh(YSH),
        .use_fb(1'b0), .nat_go(1'b0), .base_ld(base_ld), .nat_line(10'd0), .vc_base(24'd0), .vc_dirty(1'b0),
        .stpal_we(stpal_we), .stpal_wa(stpal_wa), .stpal_wd(stpal_wd),
        .fpal_we(fpal_we), .fpal_wa(fpal_wa), .fpal_wd(fpal_wd),
        .ram_req(), .ram_rd2(), .ram_a(), .ram_ack(1'b0), .ram_q(16'h0), .ram_q2(16'h0),
        .lf_tgl(lf_tgl), .lf_a(lf_a), .lf_n(lf_n), .lf_bank(lf_bank), .lf_done_tgl(lf_done_tgl), .lf_ra(lf_ra), .lf_q(lf_q),
        .cx(cx), .cy(cy), .hsync(), .vsync(), .de(),
        .vr(vr), .vg(vg), .vb(vb), .vbl(), .hbl(), .tb_de(), .vcount(), .underrun(underrun),
        .vtop_o(vtop_w), .vbot_o(), .fs_tgl(),
        .fb_we_o(), .fb_x_o(), .fb_d_o(), .fb_line_o(), .fb_on_o(), .fb_hdmi_o(),
        .dbg_pal(), .dbg_probe(), .dbg_probe_a()
    );

    function [3:0] strot4; input [3:0] n; strot4 = {n[2:0], n[3]}; endfunction
    // source display column x of native line
    function [23:0] REF; input integer line, x; integer nx, g, pk, p, idx, w0; reg [11:0] c; reg [15:0] t; begin
        nx = (HDBL ? x / 2 : x) + ((PLANES != 0) ? HS : 0); g = nx / 16; pk = nx % 16; idx = 0;
        w0 = (line * STRIDE) / 2;   // BLI-55 S7: stride = linebytes + line offset
        if (PLANES == 0) begin
            t = mem[(w0 + nx) & 65535];
            REF = {t[15:11], t[15:13], t[10:5], t[10:9], t[4:0], t[4:2]};
        end else begin
            for (p = 0; p < PLANES; p = p + 1) idx = idx | (mem[(w0 + g * PLANES + p) & 65535][15 - pk] << p);
            c = pal[idx[3:0]];
            if (PLANES == 8) REF = {fp[idx][17:12], fp[idx][17:16], fp[idx][11:6], fp[idx][11:10], fp[idx][5:0], fp[idx][5:4]};
            else REF = {strot4(c[11:8]), strot4(c[11:8]), strot4(c[7:4]), strot4(c[7:4]), strot4(c[3:0]), strot4(c[3:0])};
        end
    end endfunction
    // border colour: palette 0 of the displayed palette (bench: st_shifter 1 -> ST palette unless 8 planes)
    wire [11:0] b12 = {strot4(pal[0][11:8]), strot4(pal[0][7:4]), strot4(pal[0][3:0])};
    wire [23:0] BORD = (PLANES == 8) ? {fp[0][17:12], fp[0][17:16], fp[0][11:6], fp[0][11:10], fp[0][5:0], fp[0][5:4]}
                                     : {b12[11:8], b12[11:8], b12[7:4], b12[7:4], b12[3:0], b12[3:0]};
    function [23:0] EXP; input integer x, y; integer nl; begin
        if (y < VTOP || y >= VTOP + DHV) EXP = PLACE ? BORD : 24'd0;
        else begin
            nl = VFIT ? (y * HGT) / 480 : VDBL ? (y - VTOP + VSKIP) / 2 : (y - VTOP + VSKIP);
            if (HFIT) EXP = REF(nl, FCOL(x));
            else if (x >= LEFT && x < LEFT + ACT) EXP = REF(nl, x - LEFT + SKIP);
            else EXP = BORD;
        end
    end endfunction

    integer frame = 0;
    // BLI-55 S23: underrun is sticky from reset (frame 0 has no prefetch, its line 2 go is held once). Steady state is
    // judged on held gos (dut.und_cnt) from the vertical blank before frame 3 to the end of frame 3.
    reg [7:0] und_s = 8'd0; integer und_f3 = 0; reg und_got = 1'b0;
    always @(posedge clk_pixel) if (frame == 2 && cy == 10'd500 && !und_got) begin und_got <= 1'b1; und_s <= dut.und_cnt; end
    reg at0_d = 1'b0;
    always @(posedge clk_pixel) begin at0_d <= (cx == 0 && cy == 0); if (!reset && cx == 0 && cy == 0 && !at0_d) frame = frame + 1; end
    integer perr = 0, pchk = 0, bchk = 0;
`ifdef ROWERR
    reg [23:0] r1 [0:639]; integer rl, rx, rm;
    integer rowe [0:479]; integer ri; initial for (ri = 0; ri < 480; ri = ri + 1) rowe[ri] = 0;
`endif
    integer fd = 0;
    reg [23:0] px;
    initial begin
`ifdef DUMP
        fd = $fopen(`DUMP, "w");
`endif
    end
    always @(posedge clk_pixel) if (frame == 3 && cy < 480 && cx < 640 && !reset) begin
        px = {vr, vg, vb};
        pchk = pchk + 1;
`ifdef ROWERR
        if (cy == 1) r1[cx] = px;
`endif
        if (fd) $fwrite(fd, "%0d %0d %06h\n", cx, cy, px);
        if (px !== EXP(cx, cy)) begin
            if (perr < 12) $display("  row %0d x %0d: got %06h exp %06h", cy, cx, px, EXP(cx, cy));
            perr = perr + 1;
`ifdef ROWERR
            rowe[cy] = rowe[cy] + 1;
`endif
        end
    end

    integer k, errors;
    initial begin
        #200 reset = 0;
        for (k = 0; k < 16; k = k + 1) begin
            pal[k] = $random | 16'h0111;   // keep palette 0 non-black so a black border is distinguishable
            @(posedge clk_32); stpal_we <= 1; stpal_wa <= k[3:0]; stpal_wd <= pal[k];
            @(posedge clk_32); stpal_we <= 0;
        end
        for (k = 0; k < 256; k = k + 1) begin
            fp[k] = $random | 18'h04104;
            @(posedge clk_32); fpal_we <= 1; fpal_wa <= k[7:0]; fpal_wd <= fp[k];
            @(posedge clk_32); fpal_we <= 0;
        end
        wait (frame == 4);
`ifdef ROWERR
        for (ri = 0; ri < 8; ri = ri + 1) $display("  rowerr %0d: %0d", ri, rowe[ri]);
        for (rl = 0; rl < HGT; rl = rl + 1) begin rm = 0; for (rx = LEFT; rx < LEFT + ACT; rx = rx + 1) if (r1[rx] === REF(rl, rx - LEFT + SKIP)) rm = rm + 1;
            if (rm > ACT / 2) $display("  row1 matches native line %0d (%0d px)", rl, rm); end
`endif
        und_f3 = dut.und_cnt - und_s;
        errors = perr + und_f3 + (pchk != 640 * 480);
        $display("FIT h%0d v%0d", HFIT, VFIT);
        $display("PLACE GP%0d P%0d HD%0d VD%0d h%0d geom %0dx%0d st%0d xsh%0d ysh%0d vskip%0d: place=%0d left=%0d skip=%0d act=%0d vtop=%0d rows=%0d | %0d px checked, errors=%0d, underrun=%0d held=%0d held_f3=%0d, border=%06h",
                 GP, PLANES, HDBL, VDBL, HGT, GW, GH, GST, XSH, YSH, VSKIP, PLACE, LEFT, SKIP, ACT, VTOP, DHV, pchk, perr, underrun, dut.und_cnt, und_f3, BORD);
        if (errors == 0) $display("PASS"); else $display("FAIL");
        $finish;
    end
endmodule
