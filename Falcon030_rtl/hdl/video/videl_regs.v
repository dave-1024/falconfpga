// videl_regs.v - FAL_01: VIDEL / ST shifter register file for the Falcon030
//
// FalconFPGA, Falcon030_rtl. Copyright (C) 2026 FalconFPGA project (dave-1024).
// SPDX-License-Identifier: GPL-3.0-or-later
//
// Registers (Hatari videl.c, falcon_m28.c falcon_io_valid):
//   $8200-$820D  screen base hi/mid ($8201/$8203), counter ($8205/7/9, read), base lo ($820D)
//   $820E/$8210  line offset / VWRAP (words per line)
//   $8240-$825F  16 x ST palette (12-bit STe), $8260 ST shift mode, $8264/$8265 hscroll,
//   $8266        Falcon SPSHIFT (bit 8 TC, bit 4 8 planes, bit 10 1 plane, ...)
//   $8280-$82C3  VIDEL timing (HHC..VDE, VCO $82C0, VMODE $82C2), stored and read back
//   $9800-$9BFF  256 x Falcon palette, longword RRRRRRxx GGGGGGxx xxxxxxxx BBBBBBxx
// Outputs are the scanout's geometry, the same fields the Hybrid030 mailbox carried into
// falcon_video.v (fb_base, planes, hdbl, vdbl, native height, linebytes, palettes), so the
// port of falcon_video.v reads them straight from here instead of from DDR3.
module videl_regs (
    input  wire        clk,
    input  wire        reset,
    input  wire        sel,           // IO cycle in $8200-$82C7 or $9800-$9BFF
    input  wire [15:1] a,
    input  wire        uds, lds,
    input  wire        wr,
    input  wire [15:0] din,
    output reg  [15:0] dout,
    input  wire [23:0] vcount,        // live video address counter from the scanout
    // to the scanout
    output wire [23:0] fb_base,
    output reg  [3:0]  planes,        // 0 = true colour (RGB565), 1/2/4/8 = bitplanes
    output reg         hdbl, vdbl,
    output reg  [9:0]  height,        // native visible lines
    output wire [11:0] linebytes,
    // BLI-55 S7: line offset $FF820E in bytes (9 bits, Hatari videl.c & 0x01ff). Memory stride between the starts of
    // two lines = linebytes + lineoff_b = (VWRAP + $820E) * 2 bytes. linebytes (VWRAP*2) stays the displayed width.
    output wire [11:0] lineoff_b,
    // BLI-77: fine horizontal scroll $FF8265 bits 3:0 (Hatari videl.c/conv_gen.c: bitplane modes only; when non-zero
    // the line starts that many pixels into its first 16-pixel group and the stride grows by one group)
    output wire [3:0]  hscroll,
    output wire [11:0] st_pal_rd,     // ST palette entry st_pal_idx
    input  wire [3:0]  st_pal_idx,
    output reg  [7:0]  fpal_wa,       // Falcon palette write port (to the scanout's palette RAM)
    output reg  [17:0] fpal_wd,
    output reg         fpal_we,
    output reg         stpal_we,
    output reg  [3:0]  stpal_wa,
    output reg  [11:0] stpal_wd,
    output reg         st_shifter,    // 1 = last shifter write was ST $8260 (ST palette), 0 = SPSHIFT $8266
    // debug shadow (same clk; HHT $8282, VFT $82A2)
    output wire [15:0] dbg_hht,
    output wire [15:0] dbg_vft,
    output wire [15:0] dbg_spshift,
    output wire [7:0]  dbg_shmode,
    output wire [15:0] dbg_vco,
    // VID-SPLIT: native timing inputs (falcon_videl_timing)
    output wire [15:0] nat_vdb,
    output wire        nat_vdbl,      // VMODE bit 0 (native line doubling); vdbl above is the HDMI doubling
    // BLI-55 (screenmodes1): VIDEL timing registers for falcon_videl_geom (no reader that changes the picture)
    output wire [15:0] geom_hbe,      // $FF8286 HBE
    output wire [15:0] geom_hdb,      // $FF8288 HDB (bit 9 = display starts in the previous line)
    output wire [15:0] geom_hde,      // $FF828A HDE
    output wire [15:0] geom_vde,      // $FF82AA VDE
    output wire [15:0] geom_vmode,    // $FF82C2 VMODE (bit 0 line doubling, bit 1 interlace)
    output wire [15:0] geom_hbb,      // BLI-55 S27: $FF8284 HBB
    output wire [15:0] geom_vbb,      // BLI-55 S27: $FF82A4 VBB
    output wire [15:0] geom_vbe,      // BLI-55 S27: $FF82A6 VBE
    // Mid-frame video address counter write ($FF8205/$8207/$8209, clk_cpu -> falcon_videl_timing clk_32)
    output reg         vc_tog,
    output reg  [1:0]  vc_sel,        // 0=$8205 hi, 1=$8207 mid, 2=$8209 lo
    output reg  [7:0]  vc_wd
);
    reg [7:0]  base_h, base_m, base_l;
    reg [15:0] lineoff, vwrap, spshift;
    reg [15:0] hscr;                  // BLI-77: $FF8264 (byte, kept for read-back) / $FF8265 (scroll, bits 3:0)
    reg [7:0]  shmode;
    reg [15:0] st_pal [0:15];
    reg [15:0] vt [0:35];             // $8280-$82C7 word file
    reg [15:0] fpal_hi [0:255];       // R:G word of each Falcon palette long
    reg [7:0]  fpal_lo [0:255];       // blue byte (low byte of the low word)
    reg [15:0] fpal_rd;
    reg [7:0]  fpal_rdl;
    wire [15:0] o = {a, 1'b0};
    assign fb_base   = {base_h, base_m, base_l[7:1], 1'b0};
    assign linebytes = {vwrap[10:0], 1'b0};
    assign lineoff_b = {2'b00, lineoff[8:0], 1'b0};
    assign hscroll   = hscr[3:0];
    assign st_pal_rd = st_pal[st_pal_idx][11:0];
    assign dbg_hht     = vt[(16'h8282 - 16'h8280) >> 1];
    assign dbg_vft     = vt[(16'h82A2 - 16'h8280) >> 1];
    assign dbg_spshift = spshift;
    assign dbg_shmode  = shmode;
    assign dbg_vco     = vt[(16'h82C0 - 16'h8280) >> 1];
    wire [15:0] vmode = vt[(16'h82C2 - 16'h8280) >> 1];
    wire [15:0] vde   = vt[(16'h82AA - 16'h8280) >> 1];
    wire [15:0] vdb   = vt[(16'h82A8 - 16'h8280) >> 1];
    assign nat_vdb  = vdb;
    assign nat_vdbl = vmode[0];
    // BLI-55: HHT = dbg_hht, VDB = nat_vdb (already exported)
    assign geom_hbe   = vt[(16'h8286 - 16'h8280) >> 1];
    assign geom_hdb   = vt[(16'h8288 - 16'h8280) >> 1];
    assign geom_hde   = vt[(16'h828A - 16'h8280) >> 1];
    assign geom_vde   = vde;
    assign geom_vmode = vmode;
    assign geom_hbb   = vt[(16'h8284 - 16'h8280) >> 1];
    assign geom_vbb   = vt[(16'h82A4 - 16'h8280) >> 1];
    assign geom_vbe   = vt[(16'h82A6 - 16'h8280) >> 1];
    integer i;
    // merge byte lanes into a stored word
    function [15:0] mrg; input [15:0] old; input [15:0] nw; input u; input l; begin
        mrg = {u ? nw[15:8] : old[15:8], l ? nw[7:0] : old[7:0]};
    end endfunction
    always @(posedge clk) begin
        fpal_we <= 1'b0;
        stpal_we <= 1'b0;
        if (reset) begin
            base_h <= 8'h00; base_m <= 8'h00; base_l <= 8'h00; shmode <= 8'h00;
            spshift <= 16'h0000; vwrap <= 16'd40; lineoff <= 16'd0; hscr <= 16'd0; st_shifter <= 1'b1;
            vc_tog <= 1'b0; vc_sel <= 2'd0; vc_wd <= 8'd0;
            for (i = 0; i < 36; i = i + 1) vt[i] <= 16'h0000;
        end else if (sel && wr) begin
            if (o >= 16'h9800) begin
                // Falcon palette long (Hatari videl.c, tos4x VsetRGB rgb2sp): RRRRRRxx GGGGGGxx xxxxxxxx BBBBBBxx.
                // High word = R (UDS) : G (LDS); low word = unused (UDS) : B (LDS). Blue is din[7:2].
                if (!o[1]) fpal_hi[o[9:2]] <= mrg(fpal_hi[o[9:2]], din, uds, lds);
                else begin   // low word (blue) completes the entry
                    if (lds) fpal_lo[o[9:2]] <= din[7:0];
                    fpal_wa <= o[9:2];
                    fpal_wd <= {fpal_hi[o[9:2]][15:10], fpal_hi[o[9:2]][7:2], (lds ? din[7:2] : fpal_lo[o[9:2]][7:2])};
                    fpal_we <= 1'b1;
                end
            end else if (o >= 16'h8280) vt[(o - 16'h8280) >> 1] <= mrg(vt[(o - 16'h8280) >> 1], din, uds, lds);
            else if (o >= 16'h8240 && o < 16'h8260) begin
                st_pal[o[4:1]] <= mrg(st_pal[o[4:1]], din, uds, lds);
                stpal_we <= 1'b1;
                stpal_wa <= o[4:1];
                stpal_wd <= mrg(st_pal[o[4:1]], din, uds, lds); // 12-bit port, low 12 of $0RGB
            end
            else case (o)
                16'h8200: if (lds) base_h <= din[7:0];
                16'h8202: if (lds) base_m <= din[7:0];
                16'h8204: if (lds) begin vc_tog <= ~vc_tog; vc_sel <= 2'd0; vc_wd <= din[7:0]; end
                16'h8206: if (lds) begin vc_tog <= ~vc_tog; vc_sel <= 2'd1; vc_wd <= din[7:0]; end
                16'h8208: if (lds) begin vc_tog <= ~vc_tog; vc_sel <= 2'd2; vc_wd <= din[7:0]; end
                16'h820C: if (lds) base_l <= din[7:0];
                16'h820E: lineoff <= mrg(lineoff, din, uds, lds);
                16'h8210: vwrap <= mrg(vwrap, din, uds, lds);
                16'h8264: hscr <= mrg(hscr, din, uds, lds);   // BLI-77
                // Hatari videl.c bUseSTShifter: an ST shift write selects the ST palette, an SPSHIFT write the
                // Falcon palette (tos4x vtg.c: ST-low/med write $8260 after $8266; Falcon 1/4/8bpp only $8266).
                16'h8260: if (uds) begin shmode <= din[15:8]; spshift <= 16'h0000; st_shifter <= 1'b1; end  // ST mode write clears SPSHIFT
                16'h8266: begin spshift <= mrg(spshift, din, uds, lds); st_shifter <= 1'b0; end
                default: ;
            endcase
        end
    end
    always @(posedge clk) begin fpal_rd <= fpal_hi[o[9:2]]; fpal_rdl <= fpal_lo[o[9:2]]; end
    always @(*) begin
        dout = 16'hFFFF;
        if (o >= 16'h9800) dout = o[1] ? {8'h00, fpal_rdl} : fpal_rd;
        else if (o >= 16'h8280) dout = vt[(o - 16'h8280) >> 1];
        else if (o >= 16'h8240 && o < 16'h8260) dout = st_pal[o[4:1]];
        else case (o)
            16'h8200: dout = {8'hFF, base_h};
            16'h8202: dout = {8'hFF, base_m};
            16'h8204: dout = {8'hFF, vcount[23:16]};
            16'h8206: dout = {8'hFF, vcount[15:8]};
            16'h8208: dout = {8'hFF, vcount[7:0]};
            16'h820C: dout = {8'hFF, base_l};
            16'h820E: dout = lineoff;
            16'h8210: dout = vwrap;
            16'h8264: dout = {4'h0, hscr[11:8], 4'h0, hscr[3:0]};   // BLI-77: 4-bit registers
            16'h8260: dout = {shmode, 8'hFF};
            16'h8266: dout = spshift;
            // Unused Falcon VIDEL addresses: zero reads; writes are ignored.
            16'h8268: dout = 16'h0000;
            16'h826A: dout = 16'h0000;
            16'h826C: dout = 16'h0000;
            16'h826E: dout = 16'h0000;
            16'h8270: dout = 16'h0000;
            16'h8272: dout = 16'h0000;
            16'h8274: dout = 16'h0000;
            16'h8276: dout = 16'h0000;
            16'h8278: dout = 16'h0000;
            16'h827A: dout = 16'h0000;
            16'h827C: dout = 16'h0000;
            16'h827E: dout = 16'h0000;
            default: dout = 16'hFFFF;
        endcase
    end
    // geometry for the scanout (TOS boot modes; refine with Hatari videl.c)
    reg [1:0] plsh;   // log2(planes) for 1/2/4/8 planes
    always @(*) begin
        plsh = (planes == 4'd8) ? 2'd3 : (planes == 4'd4) ? 2'd2 : (planes == 4'd2) ? 2'd1 : 2'd0;
    end
    always @(*) begin
        if (spshift[8])       planes = 4'd0;        // true colour
        else if (spshift[4])  planes = 4'd8;
        else if (spshift[10]) planes = 4'd1;
        // M1b: Hatari VIDEL_getScreenBpp - the ST shift mode only counts when $8260 was written last
        // (bUseSTShifter); after an SPSHIFT write with no mode bits it is 4 planes. A 640x200 16c mode set
        // after ST-medium 4c left shmode=1 and was shown as 2 planes.
        else if (!st_shifter) planes = 4'd4;
        else case (shmode[1:0])
            2'd0: planes = 4'd4; 2'd1: planes = 4'd2; default: planes = 4'd1;
        endcase
        // M0: true colour 320 wide (640 B) is doubled; 640 wide (1280 B) is not
        // BLI-55 S16: Falcon-shifter bitplane modes (SPSHIFT written last) double when the picture is a 40-column
        // one, i.e. fewer than 512 pixels per line (linebytes * 8 / planes < 512), the same 40/80-column split as
        // falcon_videl_geom. The old 'linebytes <= 320' cap left 8-plane overscan 384 px (Llamazap, 384 B) undoubled:
        // on the board it was half width. ST-shifter modes keep the old rule ($8260 changes do not touch VWRAP).
        hdbl   = (planes == 4'd0) ? (linebytes < 12'd1024) :
                 !st_shifter      ? (({1'b0, linebytes, 3'd0} >> plsh) < 16'd512) :
                 (linebytes <= 12'd320) ? (linebytes < (planes * 12'd80)) : 1'b0;
        // M1a: Hybrid030 / EmuTOS get_videl_height: VDE-VDB is in half-lines unless VMODE bit 1 (interlace) is set,
        // and VMODE bit 0 (line doubling) halves it again. Interlaced RGB 400-line modes were shown as 200 lines.
        height = (vde > vdb) ? ((vde - vdb) >> (vmode[1] ? 0 : 1)) >> (vmode[0] ? 1 : 0) : 10'd480;
        // HDMI doubling: VMODE bit 0 (VGA double-scan), or a <= 240-line picture (RGB monitor ST/Falcon
        // modes are not double-scanned natively but are shown line-doubled on the 640x480 HDMI output).
        vdbl   = vmode[0] || ((height != 10'd0) && (height <= 10'd240));
    end
endmodule
