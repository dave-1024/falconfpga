// tb_scanout_fb.v - iverilog check of the scanout decode, M0 line-fetch version.
// PLANES 1/2/4/8 or 0 (true colour RGB565), HDBL 0/1, BASE (byte address, may be off a 16-byte boundary).
// VGA=0: RGB-monitor mode (use_fb, nat_go every 2048 clk_32 = one 64 us native line); every column 0..639 of each
//        native line must reach fb_we_o/fb_x_o/fb_d_o exactly once with the reference colour, within the line.
// VGA=1: VGA mode (use_fb 0, height 480, vdbl 0; -DVDB: height 240, vdbl 1, HDMI rows 2n and 2n+1 = native line n): the HDMI output pixels of rows 0..NROWS-1 of the 2nd frame are
//        compared with the reference (line fetch at VBL for line 0, then one HDMI row per native line).
// The line-fetch port is modelled: after a toggle the words appear in the raw RAM at RATE MB/s, then done toggles.
// Run: iverilog -g2012 -DPL=8 -DHD=0 -o /tmp/tsfb.vvp sim/video/tb_scanout_fb.v hdl/video/falcon_scanout.v hdl/video/falcon_sdp_ram.v && vvp /tmp/tsfb.vvp
`timescale 1ns/1ps
module tb_scanout_fb;
`ifdef PL
    parameter integer PLANES = `PL;
`else
    parameter integer PLANES = 4;
`endif
`ifdef HD
    parameter integer HDBL = `HD;
`else
    parameter integer HDBL = 1;
`endif
`ifdef VGAM
    parameter integer VGA = 1;
`else
    parameter integer VGA = 0;
`endif
`ifdef VDB
    parameter integer VDBLM = 1;    // VGA line-doubled (240-line) modes: height 240, vdbl 1, rows 2n/2n+1 = line n
`else
    parameter integer VDBLM = 0;
`endif
`ifdef BASEB
    parameter integer BASE = `BASEB;
`else
    parameter integer BASE = 0;
`endif
`ifdef RATEM
    parameter real RATE = `RATEM;
`else
    parameter real RATE = 35.0;     // MB/s seen by the scanout (falcon_sdram_fast: ~74 alone, M0 target >= 35)
`endif
    localparam integer WPG = (PLANES == 0) ? 16 : PLANES;
    // BLI-55 S48: -DFITW=<geom_width> (RGB fb mode): a picture wider than 640 HDMI columns is fitted (GEOM_FIT):
    // column x shows source display column FCOL(x) (Bresenham, 640 of DW kept, start DW/2); linebytes = the whole line
`ifdef FITW
    localparam integer GWF = `FITW;
    localparam integer LB = (PLANES == 0) ? GWF * 2 : (GWF * PLANES) / 8;
`else
    localparam integer GWF = 640;
    localparam integer LB = HDBL ? WPG * 40 : WPG * 80;   // bytes per native line
`endif
    localparam integer DWF = HDBL ? GWF * 2 : GWF;
    function integer FCOL; input integer k; begin
        if (DWF > 640) FCOL = ((DWF * (k + 1) - DWF / 2) + 639) / 640 - 1; else FCOL = k; end endfunction
    localparam integer NROWS = 6;
    // BLI-77: -DHSC=<0..15> fine horizontal scroll ($FF8265), -DLOFF=<bytes> line offset ($FF820E x 2)
`ifdef HSC
    localparam integer HS = `HSC;
`else
    localparam integer HS = 0;
`endif
`ifdef LOFF
    localparam integer LO = `LOFF;
`else
    localparam integer LO = 0;
`endif
    localparam integer HSE = (PLANES != 0 && HS != 0) ? 2 * PLANES : 0;   // extra stride bytes (one group)
    localparam integer STRIDE = LB + LO + HSE;
    reg clk_32 = 0, clk_pixel = 0, reset = 1;
    always #15.625 clk_32 = ~clk_32;
    always #19.841 clk_pixel = ~clk_pixel;

    reg [15:0] mem [0:32767];
    integer i;
    initial for (i = 0; i < 32768; i = i + 1) mem[i] = $random;

    // line-fetch model
    wire lf_tgl, lf_bank; wire [23:4] lf_a; wire [6:0] lf_n; wire [10:0] lf_ra;
    reg lf_done_tgl = 0; reg [15:0] lf_q = 0; reg [15:0] raw [0:2047];
    integer lfreq = 0, lfk;
    always @(posedge clk_32) lf_q <= raw[lf_ra];
    always @(lf_tgl) if ($time > 0) begin
        lfreq = lfreq + 1;
        if (lf_done_tgl == lf_tgl) begin $display("%t ERROR: toggle while not idle", $time); end
        #300;   // request sync / ACT latency
        for (lfk = 0; lfk < lf_n * 8; lfk = lfk + 1) begin
            #(2000.0 / RATE);   // ns per 16-bit word
            raw[{lf_bank, lfk[9:0]}] = mem[(lf_a * 8 + lfk) & 32767];
        end
        #50 lf_done_tgl = ~lf_done_tgl;
    end

    reg stpal_we = 0; reg [3:0] stpal_wa = 0; reg [11:0] stpal_wd = 0;
    reg [11:0] pal [0:15];
    reg [17:0] fp [0:255];
    reg fpal_we = 0; reg [7:0] fpal_wa = 0; reg [17:0] fpal_wd = 0;
    reg nat_go = 0; reg [9:0] nat_line = 0;
    wire fb_we; wire [9:0] fb_x, fb_line; wire [23:0] fb_d; wire [9:0] cx, cy; wire underrun;
    wire [7:0] vr, vg, vb;

    falcon_scanout dut (
        .clk_32(clk_32), .clk_pixel(clk_pixel), .reset(reset),
        .fb_base(BASE[23:0]), .planes(PLANES[3:0]), .st_shifter(1'b1), .hdbl(HDBL[0]), .vdbl(VGA ? VDBLM[0] : 1'b1),
        .height(VGA ? (VDBLM ? 10'd240 : 10'd480) : 10'd200), .linebytes(LB[11:0]),
        .lineoff_b(LO[11:0]), .hscroll(HS[3:0]), .vquad(1'b0), .geom_width(`ifdef TGW `TGW `else GWF[11:0] `endif), .geom_height(11'd200), .geom_st_path(`ifdef TGST 1'b1 `else 1'b0 `endif),
        .use_fb(VGA ? 1'b0 : 1'b1), .nat_go(nat_go), .nat_line(nat_line), .vc_base(24'd0), .vc_dirty(1'b0),
        .stpal_we(stpal_we), .stpal_wa(stpal_wa), .stpal_wd(stpal_wd),
        .fpal_we(fpal_we), .fpal_wa(fpal_wa), .fpal_wd(fpal_wd),
        .ram_req(), .ram_rd2(), .ram_a(), .ram_ack(1'b0), .ram_q(16'h0), .ram_q2(16'h0),
        .lf_tgl(lf_tgl), .lf_a(lf_a), .lf_n(lf_n), .lf_bank(lf_bank), .lf_done_tgl(lf_done_tgl), .lf_ra(lf_ra), .lf_q(lf_q),
        .cx(cx), .cy(cy), .hsync(), .vsync(), .de(),
        .vr(vr), .vg(vg), .vb(vb), .vbl(), .hbl(), .tb_de(), .vcount(), .underrun(underrun),
        .vtop_o(), .vbot_o(), .fs_tgl(),
        .fb_we_o(fb_we), .fb_x_o(fb_x), .fb_d_o(fb_d), .fb_line_o(fb_line), .fb_on_o(), .fb_hdmi_o(),
        .dbg_pal(), .dbg_probe(), .dbg_probe_a()
    );

    function [3:0] strot4; input [3:0] n; strot4 = {n[2:0], n[3]}; endfunction
    function [23:0] REF; input integer line, x; integer nx, g, pk, p, idx, w0; reg [11:0] c; reg [15:0] t; begin
        nx = (HDBL ? x / 2 : x) + ((PLANES != 0) ? HS : 0); g = nx / 16; pk = nx % 16; idx = 0;
        w0 = (BASE + line * STRIDE) / 2;
        if (PLANES == 0) begin
            t = mem[(w0 + nx) & 32767];
            REF = {t[15:11], t[15:13], t[10:5], t[10:9], t[4:0], t[4:2]};
        end else begin
            for (p = 0; p < PLANES; p = p + 1) idx = idx | (mem[(w0 + g * PLANES + p) & 32767][15 - pk] << p);
            c = pal[idx[3:0]];
            if (PLANES == 8) REF = {fp[idx][17:12], fp[idx][17:16], fp[idx][11:6], fp[idx][11:10], fp[idx][5:0], fp[idx][5:4]};
            else REF = {strot4(c[11:8]), strot4(c[11:8]), strot4(c[7:4]), strot4(c[7:4]), strot4(c[3:0]), strot4(c[3:0])};
        end
    end endfunction

    integer cnt [0:639];
    reg [23:0] got [0:639];
    realtime tgo, tlast, tmax = 0, t0 = 0;
    always @(posedge clk_32) if (fb_we) begin cnt[fb_x] = cnt[fb_x] + 1; got[fb_x] = fb_d; tlast = $realtime; end

    // VGA: compare output pixels of rows 0..NROWS-1 in frame 2 (vtop = 0)
    integer frame = 0, verr = 0, vchk = 0;
    reg at0_d = 1'b0;   // count frame starts once (cx/cy sit at 0 during reset and for a pixel clock or more)
    always @(posedge clk_pixel) begin at0_d <= (cx == 0 && cy == 0); if (!reset && cx == 0 && cy == 0 && !at0_d) frame = frame + 1; end
    always @(posedge clk_pixel) if (VGA && frame == 2 && cy < NROWS && cx < 640 && !reset) begin
        vchk = vchk + 1;
        if ({vr, vg, vb} !== REF(VDBLM ? cy / 2 : cy, cx)) begin
            if (verr < 12) $display("VGA row %0d x %0d: got %06h exp %06h", cy, cx, {vr, vg, vb}, REF(VDBLM ? cy / 2 : cy, cx));
            verr = verr + 1;
        end
    end

    integer ln, x, errors, k;
    initial begin
        errors = 0;
        #200 reset = 0;
        for (k = 0; k < 16; k = k + 1) begin
            pal[k] = $random;
            @(posedge clk_32); stpal_we <= 1; stpal_wa <= k[3:0]; stpal_wd <= pal[k];
            @(posedge clk_32); stpal_we <= 0;
        end
        for (k = 0; k < 256; k = k + 1) begin
            fp[k] = $random;
            @(posedge clk_32); fpal_we <= 1; fpal_wa <= k[7:0]; fpal_wd <= fp[k];
            @(posedge clk_32); fpal_we <= 0;
        end
        repeat (8) @(posedge clk_32);
        if (VGA) begin
            wait (frame == 3);
            $display("VGA P%0d H%0d V%0d base %0d: %0d pixels of rows 0..%0d checked, errors=%0d, underrun=%0d, fetches %0d",
                     PLANES, HDBL, VDBLM, BASE, vchk, NROWS - 1, verr, underrun, lfreq);
            errors = verr + underrun + (vchk != NROWS * 640);
        end else begin
            for (ln = 0; ln < 6; ln = ln + 1) begin
                for (x = 0; x < 640; x = x + 1) cnt[x] = 0;
                @(posedge clk_32); nat_go <= 1; nat_line <= ln[9:0]; tgo = $realtime;
                @(posedge clk_32); nat_go <= 0;
                repeat (2046) @(posedge clk_32);   // one native RGB line (64 us)
                if (ln == 0) t0 = tlast - tgo; else if (tlast - tgo > tmax) tmax = tlast - tgo;
                for (x = 0; x < 640; x = x + 1) begin
                    if (cnt[x] != 1 || got[x] !== REF(ln, FCOL(x))) begin
                        if (errors < 12) $display("line %0d x %0d: writes %0d got %06h exp %06h", ln, x, cnt[x], got[x], REF(ln, FCOL(x)));
                        errors = errors + 1;
                    end
                end
            end
            $display("RGB P%0d H%0d HS%0d LO%0d base %0d: 6 lines x 640, errors=%0d, underrun=%0d, line 0 (fetched on demand) %0.1f us, lines 1-5 (prefetched) max %0.1f us of 64, fetches %0d",
                     PLANES, HDBL, HS, LO, BASE, errors, underrun, t0 / 1000.0, tmax / 1000.0, lfreq);
            errors = errors + underrun;
        end
        if (errors == 0) $display("PASS"); else $display("FAIL");
        $finish;
    end
endmodule
