// falcon_io.v - FAL_01: Falcon030 IO block: register selects, stubs and the read mux
//
// FalconFPGA, Falcon030_rtl. Copyright (C) 2026 FalconFPGA project (dave-1024).
// SPDX-License-Identifier: GPL-3.0-or-later
//
// Sits behind falcon_bus.v (which only passes whitelisted addresses, everything else has
// already bus-errored). Real blocks outside (MFP, ACIAs, FDC/DMA) get a select and return
// their data here; small blocks live inside (NVRAM, YM stub, VIDEL regs are instanced by the
// core). Stub behaviour follows falcon_m28.c (Hybrid030 booted TOS 4.04 with it):
//   $FF8006   monitor type b7:6 + RAM size code (MONITOR, MEMCODE), b7:0 of $FF8007 latch
//   $FF860E   floppy density latch (bits 1:0, 11 = HD) -> fdc_hd
//   ($FF8780 NCR5380 stub removed in SCSI1: bus error as on a real Falcon, see falcon_bus.v)
//   $FF8900-$FF897F, $FF8C80, $FF8000-$FF800F (except $8006): byte latches
//   $FF9200   enhanced joypad port: fire/pause buttons (low byte), DIP byte $FF (high byte)
//   $FF9202   enhanced joypad port: write low byte = column select, read high byte = rows
//   $FFA200   DSP host: ISR ($A202) reads $06 (TXDE|TRDY), others $FF
// BLI-58: DSP_ENABLE comes from build_sel.vh (written by build_falcon.tcl; the default build includes it; FALCON_DSP=0 leaves it out).
`include "build_sel.vh"
module falcon_io #(
    parameter [1:0] MONITOR = 2'b10,   // VGA
    parameter [2:0] MEMCODE = 3'd5     // 14 MB
) (
    input  wire        clk,
    input  wire        reset,
    input  wire        mon_rgb,        // VID-SPLIT: helper option V: 1 = RGB monitor (b7:6 = 01), 0 = MONITOR (VGA)
    input  wire        cyc,            // falcon_bus io_cyc
    input  wire [15:1] a,
    input  wire        uds, lds,
    input  wire        wr,             // one-clock strobe
    input  wire [15:0] din,
    output reg  [15:0] dout,
    // selects to the real blocks (level while cyc)
    output wire        sel_videl, sel_nvram_a, sel_nvram_d, sel_ym, sel_mfp, sel_acia, sel_dma,
    input  wire [15:0] videl_d,
    input  wire [7:0]  nvram_d, ym_d, mfp_d, acia_d,
    input  wire [15:0] dma_d,
    output reg  [1:0]  fdc_hd,
    // Enhanced joypad ports A/B (Jaguar pad matrix). 1 = pressed. clk_32 domain levels
    // (re-registered here). Bits: [0]Up [1]Down [2]Left [3]Right [4]A [5]B [6]C [7]Option [8]Pause
    // [9+n] keypad digit n (0-9) [19] * [20] #
    input  wire [20:0] jpad_a, jpad_b,
    output reg  [7:0]  jp_sel,        // column select latch ($FF9203 write), for the serial readback
    output reg  [7:0]  jp_wcnt        // count of select writes (readback: shows software scanning the pad)
`ifdef DSP_ENABLE
    , output wire      sel_dsp         // DSP host port $FFA200-$FFA23F -> falcon_dsp (io_ext)
`endif
);
    wire [15:0] r = {a, 1'b0};
    assign sel_videl   = cyc && ((r >= 16'h8200 && r <= 16'h82C6) || (r >= 16'h9800 && r <= 16'h9BFE));
    assign sel_nvram_a = cyc && r == 16'h8960 && lds;
    assign sel_nvram_d = cyc && r == 16'h8962 && lds;
    assign sel_ym      = cyc && r[15:8] == 8'h88;
    assign sel_mfp     = cyc && r >= 16'hFA00 && r <= 16'hFA3E;
    assign sel_acia    = cyc && r >= 16'hFC00 && r <= 16'hFC06;
    assign sel_dma     = cyc && r >= 16'h8604 && r <= 16'h860C;
    wire   is_dens     = cyc && r == 16'h860E;
    // byte latch stubs: 128 bytes sound/xbar ($8900-$897F), 16 config ($8000), 8 SCC
    reg [7:0] snd [0:127]; reg [7:0] cfg [0:15]; reg [7:0] scc [0:7];
    wire is_snd = cyc && r[15:7] == 9'h112 && !(r == 16'h8960 || r == 16'h8962);
    // $FF8A00-$FF8A3F: real blitter, falcon_blitter.v (clk_32 io_ext cycle in falcon_core)
    wire is_cfg = cyc && r[15:4] == 12'h800;
    wire is_scc = cyc && r[15:3] == 13'h1190;
    wire is_joy = cyc && r[15:5] == 11'h490;
    // ---- STE/Falcon enhanced joypad port, Jaguar pad protocol ----------------------------
    // Sources: Hatari src/joy.c (Joy_StePad*), MiSTeryNano ste_joypad.v, GSTMCU joysel decode
    // (JOYWL = $FF9202 low-byte write; JOYRH = $FF9202 high-byte read).
    //   write $FF9203 (low byte of $FF9202): select, active low. bits 3:0 = pad A columns 0-3,
    //         bits 7:4 = pad B columns 0-3. Upper-byte writes and writes to $FF9200 are ignored.
    //   read  $FF9202: high byte = rows, active low: bits 11:8 pad A, 15:12 pad B; low byte $FF.
    //         column 0: Up Down Left Right (bit 8..11), column 1: * 7 4 1, column 2: 0 8 5 2,
    //         column 3: # 9 6 3.
    //   read  $FF9200: low byte bit 0 pad A Pause (column 0 only), bit 1 pad A A/B/C/Option
    //         (columns 0/1/2/3), bits 2/3 the same for pad B, bits 7:4 = 1; high byte = DIP ($FF).
    // Several columns driven low at once give the wired-AND of their rows, as on the real port.
    // Reads come from registers recomputed every clk so the IO read mux stays one level deep.
    wire is_j2 = is_joy && r[4:1] == 4'h1;   // $FF9202
    reg  [20:0] jpa_s, jpb_s;
    reg  [15:0] j9200, j9202;
    function [3:0] jrows(input [20:0] p, input [3:0] s);   // rows pressed (1 = pressed) for select s
        jrows = ({4{~s[0]}} & {p[3],  p[2],  p[1],  p[0]})
              | ({4{~s[1]}} & {p[10], p[13], p[16], p[19]})
              | ({4{~s[2]}} & {p[11], p[14], p[17], p[9]})
              | ({4{~s[3]}} & {p[12], p[15], p[18], p[20]});
    endfunction
    function [1:0] jbtn(input [20:0] p, input [3:0] s);    // {fire, pause} pressed
        jbtn = { (~s[0] & p[4]) | (~s[1] & p[5]) | (~s[2] & p[6]) | (~s[3] & p[7]), ~s[0] & p[8] };
    endfunction
    always @(posedge clk) begin
        jpa_s <= jpad_a; jpb_s <= jpad_b;
        j9200 <= { 8'hFF, 4'hF, ~jbtn(jpb_s, jp_sel[7:4]), ~jbtn(jpa_s, jp_sel[3:0]) };
        j9202 <= { ~jrows(jpb_s, jp_sel[7:4]), ~jrows(jpa_s, jp_sel[3:0]), 8'hFF };
        if (reset) begin jp_sel <= 8'hFF; jp_wcnt <= 8'd0; end
        else if (wr && is_j2 && lds) begin jp_sel <= din[7:0]; jp_wcnt <= jp_wcnt + 8'd1; end
    end

`ifdef DSP_ENABLE
    assign sel_dsp = cyc && r[15:6] == 10'h288;
    wire is_dsp = 1'b0;                     // stub off: the real DSP answers
`else
    wire is_dsp = cyc && r[15:3] == 13'h1440;
`endif
    integer i;
    always @(posedge clk) begin
        if (reset) begin
            fdc_hd <= 2'b00;
            for (i = 0; i < 16; i = i + 1) cfg[i] <= 8'h00;
        end else if (wr) begin
            if (is_dens && lds) fdc_hd <= din[1:0];
            if (is_snd) begin if (uds) snd[{r[6:1], 1'b0}] <= din[15:8]; if (lds) snd[{r[6:1], 1'b1}] <= din[7:0]; end
            if (is_cfg) begin if (uds) cfg[{r[3:1], 1'b0}] <= din[15:8]; if (lds) cfg[{r[3:1], 1'b1}] <= din[7:0]; end
            if (is_scc) begin if (uds) scc[{r[2:1], 1'b0}] <= din[15:8]; if (lds) scc[{r[2:1], 1'b1}] <= din[7:0]; end
        end
    end
    always @(*) begin
        dout = 16'hFFFF;
        if (sel_videl) dout = videl_d;
        else if (sel_nvram_a || sel_nvram_d) dout = {8'hFF, nvram_d};
        else if (sel_ym)   dout = {ym_d, ym_d};
        else if (sel_mfp)  dout = {8'hFF, mfp_d};
        else if (sel_acia) dout = {acia_d, acia_d};
        else if (sel_dma)  dout = dma_d;
        else if (is_dens)  dout = {8'hFF, 6'h00, fdc_hd};
        // TOS 4.04 at $E0013A: memcfg = (($FF8006>>1)&1) | (($FF8006>>3)&6).
        // Hybrid030 falcon_m28.c: $A2 = VGA (b7:6=10) + MEMCODE 5 (b5:4=10, b1=1) = 14 MB.
        else if (is_cfg && r == 16'h8006) dout = {(mon_rgb ? 2'b01 : MONITOR), MEMCODE[2:1], 2'b00, MEMCODE[0], 1'b0, cfg[7]};
        else if (is_cfg)   dout = {cfg[{r[3:1], 1'b0}], cfg[{r[3:1], 1'b1}]};
        else if (is_snd)   dout = {snd[{r[6:1], 1'b0}], snd[{r[6:1], 1'b1}]};
        else if (is_scc)   dout = {scc[{r[2:1], 1'b0}], scc[{r[2:1], 1'b1}]};
        else if (is_joy)   dout = (r == 16'h9200) ? j9200 : is_j2 ? j9202 : 16'hFFFF;
        // IDE $F00000-$F0003F: falcon_ide.v (IDE1), an io_ext cycle in falcon_core; never read here
        else if (is_dsp)   dout = (r == 16'hA202) ? 16'h0606 : 16'hFFFF;
    end
endmodule
