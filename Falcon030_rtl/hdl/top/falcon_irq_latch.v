// falcon_irq_latch.v - P147: VBL interrupt request latch (level 4 autovector), as the Falcon COMBEL / ST GLUE do it.
//
// FalconFPGA, Falcon030_rtl. Copyright (C) 2026 FalconFPGA project (dave-1024).
// SPDX-License-Identifier: GPL-3.0-or-later
//
// falcon_videl_timing drives `vbl` high for only two native lines. falcon_core used that level directly as IPL4, so a
// VBL that arrived while the CPU ran with SR IPL mask >= 4 (any level-5/6 handler, e.g. an MFP Timer A music player at
// SR $2500) for longer than those two lines was LOST. On the ST/Falcon the VBL request is a pending flip-flop: set at
// the vertical sync edge, held until the CPU acknowledges level 4 (IACK), so it is taken as soon as the mask drops
// (Hatari: M68000_INT_VIDEO_VBL pending until acknowledged). Sonolumineszenz waits for _frclock ($466, incremented by
// its VBL handler) between the letter screen flip and the 8bpp mode write; with its Timer A handler window (~30 lines,
// SR $2500) drifting slowly across the VBL line, every VBL in a run of ~35-90 frames was dropped -> 0.7-1.8 s striped
// holds. Here: rising edge of the (resynchronised) vbl level sets `pend`; an IACK cycle for level 4 clears it; a new
// edge in the same clock wins. HBL (level 2) is unchanged.
module falcon_irq_latch (
    input  wire       clk,      // clk_cpu
    input  wire       reset,
    input  wire       vbl,      // level from falcon_videl_timing (clk_32 domain)
    input  wire [2:0] fc,
    input  wire       as_n,
    input  wire [19:1] a,
    output reg        pend = 1'b0
);
    reg [2:0] s = 3'b000;
    wire iack4 = (fc == 3'b111) && !as_n && a[19:16] == 4'hF && a[3:1] == 3'd4;
    always @(posedge clk) begin
        s <= {s[1:0], vbl};
        if (reset) pend <= 1'b0;
        else if (s[1] && !s[2]) pend <= 1'b1;
        else if (iack4) pend <= 1'b0;
    end
endmodule
