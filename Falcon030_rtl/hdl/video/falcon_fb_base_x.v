// falcon_fb_base_x.v - clk_cpu -> clk_32 crossing for $FF8201/03/0D
//
// FalconFPGA, Falcon030_rtl. Copyright (C) 2026 FalconFPGA project (dave-1024).
// SPDX-License-Identifier: GPL-3.0-or-later
//
// falcon_videl_timing (clk_32) used to load line_base / fb_base_l from the live
// clk_cpu videl_regs fb_base at VBL, a long unsynchronised related-clock hop.
// That failed timing_pairs on D3P9 and D3P10 (vt_vt_RAMREG -> line_base,
// -0.522 / -2.342 ns). A clk_32 landing register alone is not enough: VQ2
// (660bf70) saw the placer put that register next to the consumer, so the
// long route stayed on the tight pair (vq2_x -> vq2_c -0.417 ns). Constraint
// changes are not allowed.
//
// This follows VQ2: a tiny dual-clock BSRAM (falcon_sdp_ram). The write is
// clk_cpu -> clk_cpu, the read clk_32 -> clk_32; STA has no path through the
// array. linebytes crosses with fb_base so the VBL reload and the per-line
// increment stay coherent. Other videl geometry (vft/vdb/height/vdbl) still
// crosses as today and can use the same pattern later if a pair fails.
//
// Hookup: falcon_soc feeds vtim.fb_base and vtim.linebytes from the *_32
// outputs. vtim's VBL latch stays as it is. Latency: a few clk_32 after a
// CPU write, << one VBL. D3P11 (diag, 2f55017) closed the pair: tp rc=0,
// line_base slack 2.637 ns, clk_cpu030 16.922 MHz. DW=36 uses two 18-bit
// BSRAM primitives.
module falcon_fb_base_x (
    input  wire        clk_cpu,
    input  wire        clk_32,
    input  wire        reset_cpu,       // clk_cpu domain
    input  wire [23:0] fb_base_c,
    input  wire [11:0] linebytes_c,
    output wire [23:0] fb_base_32,
    output wire [11:0] linebytes_32
);
    localparam [35:0] PACK = 36'd0; // width only; packing is {fb_base, linebytes}

    reg  [35:0] last;
    reg         we;
    wire [35:0] wr = {fb_base_c, linebytes_c};
    wire [35:0] rd;

    always @(posedge clk_cpu) begin
        if (reset_cpu) begin
            last <= 36'd0;
            we   <= 1'b1;                 // seed word 0 so the reader is defined
        end else begin
            we   <= (wr != last);
            last <= wr;
        end
    end

    falcon_sdp_ram #(.DEPTH(16), .AW(4), .DW(36)) u_bx (
        .wclk(clk_cpu), .we(we), .waddr(4'd0), .wdata(wr),
        .rclk(clk_32), .raddr(4'd0), .rdata(rd)
    );

    assign fb_base_32   = rd[35:12];
    assign linebytes_32 = rd[11:0];
endmodule
