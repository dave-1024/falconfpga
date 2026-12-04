// falcon_videl_geom.v - BLI-55 (screenmodes1): VIDEL picture geometry from the Videl timing registers.
//
// clk_32. The inputs are the soc clk_32 `_s32` copies of the videl_regs outputs (clk_cpu030), the same
// quasi-static landing-flop style as the TT1b stage. Output ports unused for now: no behaviour change.
//
// Same rules as tools/videl_geom.py (reverse of TOS 4 bios/vtg.c dovtg):
//   L    = HHT + 2
//   idx  = mode[4:0] = (VGA << 4) | (80col << 3) | bpp_code ; 2bpp uses the ST-shifter entry (bpp code 1)
//   HDBI = (HDB & $3FF) - (L + 512 if HDB bit 9 else 0) + D1[idx] + 1
//   HDEI = HDE + D2[idx];  if HDEI <= HDBI: HDEI += L
//   ticks = HHT + HDEI - HDBI
//   falcon: width = ticks * ppp, ppp = 2 for VGA 80-col except VGA 80-col true colour
//   st:     width = 640 (80 col) / 320 (40 col)            (current RTL ST-shifter widths)
//   st      = 2bpp, or STE timing HHT $3E / $17 / $1A (S11: mode bit 7 not needed, TOS only uses STE tables for ST-compat)
//   hoff    = HDBI - HBE                                    (left border, counter ticks, signed)
//   height  = (VDE - VDB) >> (VMODE[1] ? 0 : 1) >> (VMODE[0] ? 1 : 0), 0 if VDE <= VDB
//
// mode[15:0] is the Vsetmode word. soc rebuilds it from what the hardware has: VGA = ~mon_rgb, bpp code
// from planes, 80col = (linebytes * 8 / bpp >= 512), ST-compat = st_shifter (approximate, outputs unused).
//
// Pipeline (all clk_32 registers): 1 latch inputs | 2 signed partials | 3 sums | 4 HDEI wrap + products
//                                  5 width select. Latency 5 clk_32.
//
// FalconFPGA, Falcon030_rtl. Copyright (C) 2026 FalconFPGA project (dave-1024).
// SPDX-License-Identifier: GPL-3.0-or-later
module falcon_videl_geom (
    input  wire        clk_32,
    input  wire [15:0] mode,        // Vsetmode word: [2:0] bpp code, [3] 80 col, [4] VGA, [7] ST-compat
    input  wire [15:0] hht,
    input  wire [15:0] hbe,
    input  wire [15:0] hdb,
    input  wire [15:0] hde,
    input  wire [15:0] vdb,
    input  wire [15:0] vde,
    input  wire [15:0] vmode,
    output reg  [11:0] width   = 12'd0,   // visible pixels
    output reg  [10:0] height  = 11'd0,   // visible lines
    output reg  signed [12:0] hoff = 13'sd0, // left border, counter ticks
    output reg         st_path = 1'b0     // 1 = ST shifter path, 0 = Falcon shifter path
);
    // TOS 4 bios/vtg.c D1TAB / D2TAB, index = (VGA << 4) | (80col << 3) | bpp_code
    function [7:0] d1_f(input [4:0] i);
        case (i)
            5'h00: d1_f = 8'd161; 5'h01: d1_f = 8'd25;  5'h02: d1_f = 8'd67;  5'h03: d1_f = 8'd51;  5'h04: d1_f = 8'd33;
            5'h08: d1_f = 8'd177; 5'h09: d1_f = 8'd23;  5'h0A: d1_f = 8'd83;  5'h0B: d1_f = 8'd67;  5'h0C: d1_f = 8'd47;
            5'h10: d1_f = 8'd177; 5'h11: d1_f = 8'd17;  5'h12: d1_f = 8'd84;  5'h13: d1_f = 8'd68;  5'h14: d1_f = 8'd50;
            5'h18: d1_f = 8'd107; 5'h19: d1_f = 8'd22;  5'h1A: d1_f = 8'd59;  5'h1B: d1_f = 8'd51;  5'h1C: d1_f = 8'd46;
            default: d1_f = 8'd0;
        endcase
    endfunction
    function [7:0] d2_f(input [4:0] i);
        case (i)
            5'h00: d2_f = 8'd80;  5'h01: d2_f = 8'd19;  5'h02: d2_f = 8'd37;  5'h03: d2_f = 8'd21;  5'h04: d2_f = 8'd3;
            5'h08: d2_f = 8'd131; 5'h09: d2_f = 8'd9;   5'h0A: d2_f = 8'd37;  5'h0B: d2_f = 8'd21;  5'h0C: d2_f = 8'd1;
            5'h10: d2_f = 8'd128; 5'h11: d2_f = 8'd11;  5'h12: d2_f = 8'd38;  5'h13: d2_f = 8'd22;  5'h14: d2_f = 8'd0;
            5'h18: d2_f = 8'd65;  5'h19: d2_f = 8'd10;  5'h1A: d2_f = 8'd21;  5'h1B: d2_f = 8'd13;  5'h1C: d2_f = 8'd8;
            default: d2_f = 8'd0;
        endcase
    endfunction

    // ---- stage 1: latch inputs ----
    reg [15:0] mode_1 = 16'd0, hht_1 = 16'd0, hbe_1 = 16'd0, hdb_1 = 16'd0, hde_1 = 16'd0;
    reg [15:0] vdb_1 = 16'd0, vde_1 = 16'd0, vmode_1 = 16'd0;
    always @(posedge clk_32) begin
        mode_1 <= mode; hht_1 <= hht; hbe_1 <= hbe; hdb_1 <= hdb; hde_1 <= hde;
        vdb_1 <= vdb; vde_1 <= vde; vmode_1 <= vmode;
    end

    wire        bpp2_1 = (mode_1[2:0] == 3'd1);
    wire [4:0]  idx_1  = bpp2_1 ? {mode_1[4], 1'b1, 3'd1} : mode_1[4:0];
    wire [10:0] L_1    = {1'b0, hht_1[9:0]} + 11'd2;                 // counts per line

    // ---- stage 2: signed partials ----
    reg signed [13:0] a2 = 14'sd0, sub2 = 14'sd0, e2 = 14'sd0;
    reg signed [13:0] hbe2 = 14'sd0, hht2 = 14'sd0, L2 = 14'sd0;
    reg        st2 = 1'b0, ppp2_2 = 1'b0, c80_2 = 1'b0, il2 = 1'b0, ld2 = 1'b0;
    reg [15:0] vdb2 = 16'd0, vde2 = 16'd0;
    always @(posedge clk_32) begin
        a2    <= $signed({4'd0, hdb_1[9:0]}) + $signed({6'd0, d1_f(idx_1)}) + 14'sd1;
        sub2  <= hdb_1[9] ? ($signed({3'd0, L_1}) + 14'sd512) : 14'sd0;
        e2    <= $signed({4'd0, hde_1[9:0]}) + $signed({6'd0, d2_f(idx_1)});
        hbe2  <= $signed({4'd0, hbe_1[9:0]});
        hht2  <= $signed({4'd0, hht_1[9:0]});
        L2    <= $signed({3'd0, L_1});
        // BLI-55 S11: STE timing (HHT $3E RGB / $17 VGA / $1A mono) alone marks the ST-shifter path. TOS 4 vtg.c only
        // loads these fixed STE tables for ST-compatible modes; mode bit 7 (ST-compat) is not a hardware register and
        // soc could only approximate it with st_shifter, which a later SPSHIFT write (VsetSync sync bits) clears.
        st2   <= bpp2_1 || (hht_1[9:0] == 10'h03E) || (hht_1[9:0] == 10'h017) || (hht_1[9:0] == 10'h01A);
        ppp2_2 <= mode_1[4] && mode_1[3] && (mode_1[2:0] != 3'd4);
        c80_2 <= mode_1[3];
        il2   <= vmode_1[1];
        ld2   <= vmode_1[0];
        vdb2  <= vdb_1;
        vde2  <= vde_1;
    end

    // ---- stage 3: HDBI, HDEI before wrap, height ----
    reg signed [13:0] hdbi3 = 14'sd0, hdei3 = 14'sd0, hbe3 = 14'sd0, hht3 = 14'sd0, L3 = 14'sd0;
    reg        st3 = 1'b0, ppp2_3 = 1'b0, c80_3 = 1'b0;
    reg [10:0] hgt3 = 11'd0;
    wire [15:0] vdif2 = vde2 - vdb2;
    wire [15:0] vsh2  = il2 ? vdif2 : (vdif2 >> 1);
    always @(posedge clk_32) begin
        hdbi3 <= a2 - sub2;
        hdei3 <= e2;
        hbe3  <= hbe2;
        hht3  <= hht2;
        L3    <= L2;
        st3   <= st2;
        ppp2_3 <= ppp2_2;
        c80_3 <= c80_2;
        hgt3  <= (vde2 > vdb2) ? (ld2 ? vsh2[11:1] : vsh2[10:0]) : 11'd0;
    end

    // ---- stage 4: HDEI wrap, ticks, hoff, doubled ticks ----
    reg signed [13:0] ticks4 = 14'sd0, t2_4 = 14'sd0, hoff4 = 13'sd0;
    reg        st4 = 1'b0, ppp2_4 = 1'b0, c80_4 = 1'b0;
    reg [10:0] hgt4 = 11'd0;
    wire signed [13:0] hdeiw3 = (hdei3 <= hdbi3) ? (hdei3 + L3) : hdei3;
    always @(posedge clk_32) begin
        ticks4 <= hht3 + (hdeiw3 - hdbi3);
        t2_4   <= (hht3 + (hdeiw3 - hdbi3)) <<< 1;
        hoff4  <= hdbi3 - hbe3;
        st4    <= st3;
        ppp2_4 <= ppp2_3;
        c80_4  <= c80_3;
        hgt4   <= hgt3;
    end

    // ---- stage 5: width ----
    always @(posedge clk_32) begin
        if (st4)        width <= c80_4 ? 12'd640 : 12'd320;
        else if (ppp2_4) width <= t2_4[11:0];
        else            width <= ticks4[11:0];
        height  <= hgt4;
        hoff    <= hoff4[12:0];
        st_path <= st4;
    end
endmodule
