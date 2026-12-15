`timescale 1ns/1ps
// fpu68882_alu.v - shared combinational datapath pieces for the fpu68882 core
//
// FalconFPGA fpu68882 (first-go MC68882 model). SPDX-License-Identifier: GPL-3.0-or-later
//
// All significands inside the core are 67 bits: [66] = explicit integer bit, [65:3] fraction,
// [2:0] guard / round / sticky.  One right shifter with sticky (alignment, denormalisation,
// integer rounding) and one leading-zero normaliser are shared by every operation.
`default_nettype none

// Right shift by sh (0..127, >= 67 flushes everything into the sticky bit); the bits shifted
// out are ORed into bit 0 (sticky).
module fpu68882_rsh (
    input  wire [66:0] din,
    input  wire [6:0]  sh,
    output wire [66:0] dout,
    output wire        lost      // nonzero bits were shifted out (pass 2: internal inexact tracking)
);
    reg [66:0] t;
    reg        st;
    always @(*) begin
        t  = din;
        st = 1'b0;
        if (sh[6]) begin st = st | (|t[63:0]); t = {64'd0, t[66:64]}; end
        if (sh[5]) begin st = st | (|t[31:0]); t = {32'd0, t[66:32]}; end
        if (sh[4]) begin st = st | (|t[15:0]); t = {16'd0, t[66:16]}; end
        if (sh[3]) begin st = st | (|t[7:0]);  t = {8'd0,  t[66:8]};  end
        if (sh[2]) begin st = st | (|t[3:0]);  t = {4'd0,  t[66:4]};  end
        if (sh[1]) begin st = st | (|t[1:0]);  t = {2'd0,  t[66:2]};  end
        if (sh[0]) begin st = st | t[0];       t = {1'd0,  t[66:1]};  end
    end
    assign dout = {t[66:1], t[0] | st};
    assign lost = st;
endmodule

// Leading-zero count + left normalise (din != 0 assumed by the user; lzc is 0..66).
module fpu68882_lzn (
    input  wire [66:0] din,
    output wire [66:0] dout,
    output wire [6:0]  lzc
);
    reg [66:0] t;
    reg [6:0]  n;
    always @(*) begin
        t = din;
        n = 7'd0;
        if (t[66:3]  == 64'd0) begin t = {t[2:0],  64'd0}; n = n + 7'd64; end
        if (t[66:35] == 32'd0) begin t = {t[34:0], 32'd0}; n = n + 7'd32; end
        if (t[66:51] == 16'd0) begin t = {t[50:0], 16'd0}; n = n + 7'd16; end
        if (t[66:59] == 8'd0)  begin t = {t[58:0], 8'd0};  n = n + 7'd8;  end
        if (t[66:63] == 4'd0)  begin t = {t[62:0], 4'd0};  n = n + 7'd4;  end
        if (t[66:65] == 2'd0)  begin t = {t[64:0], 2'd0};  n = n + 7'd2;  end
        if (t[66]    == 1'b0)  begin t = {t[65:0], 1'd0};  n = n + 7'd1;  end
    end
    assign dout = t;
    assign lzc  = n;
endmodule

// IEEE rounder at three fixed positions (64 = X / integer, 53 = D, 24 = S) and four modes.
// ps: 0 = X, 1 = S, 2 = D, 3 = integer (64-bit position; the caller skips the overflow check)
module fpu68882_rnd (
    input  wire [66:0] m,
    input  wire        s,
    input  wire [1:0]  ps,
    input  wire [1:0]  mode,     // 0 RN, 1 RZ, 2 RM, 3 RP
    output wire [66:0] mo,       // rounded significand (a carry-out renormalises to 1.0)
    output wire        carry,    // rounding carried out: exponent + 1
    output wire        inexact,
    output reg  [66:0] keep      // mask of the significand bits kept at this precision
);
    reg g, st, lsb;
    reg [67:0] incv;
    always @(*) begin
        case (ps)
            2'd1: begin keep = {{24{1'b1}}, 43'd0}; g = m[42]; st = |m[41:0]; lsb = m[43]; incv = 68'd1 << 43; end
            2'd2: begin keep = {{53{1'b1}}, 14'd0}; g = m[13]; st = |m[12:0]; lsb = m[14]; incv = 68'd1 << 14; end
            default: begin keep = {{64{1'b1}}, 3'd0}; g = m[2]; st = |m[1:0]; lsb = m[3]; incv = 68'd8; end
        endcase
    end
    reg inc;
    always @(*) begin
        case (mode)
            2'd0: inc = g & (st | lsb);
            2'd1: inc = 1'b0;
            2'd2: inc = s & (g | st);
            default: inc = ~s & (g | st);
        endcase
    end
    wire [67:0] sum = {1'b0, m & keep} + (inc ? incv : 68'd0);
    assign carry   = sum[67];
    assign mo      = sum[67] ? {1'b1, 66'd0} : sum[66:0];
    assign inexact = g | st;
endmodule
`default_nettype wire

