`timescale 1ns/1ps
// fpu68882_rom.v - BSRAM ROMs: microcode (1024 x 36) and constants (256 x 83)
//
// FalconFPGA fpu68882 (MC68882 model). SPDX-License-Identifier: GPL-3.0-or-later
//
// Both are synchronous-read ROMs initialised with $readmemh so Gowin infers pROM / BSRAM.
// Contents are generated: tools/ucasm.py -> fpu68882_ucode.hex,
//                         tools/gen_const.py -> fpu68882_const.hex
// Constant word = {inexact, sign, biased exponent[14:0], 67-bit significand}.  0x00-0x3F: FMOVECR
// ({significand[63:0], G, R, S} so FMOVECR rounds correctly in every mode); 0x40-0xFF:
// transcendental constants rounded to nearest at 67 bits (tools/konst.py).
`default_nettype none
module fpu68882_urom (
    input  wire       clk,
    input  wire [9:0] addr,
    output reg [35:0] q
);
    (* syn_romstyle = "block_rom" *) reg [35:0] mem [0:1023];
    initial $readmemh("fpu68882_ucode.hex", mem);
    always @(posedge clk) q <= mem[addr];
endmodule

module fpu68882_crom (
    input  wire       clk,
    input  wire [7:0] addr,
    output reg [83:0] q
);
    (* syn_romstyle = "block_rom" *) reg [83:0] mem [0:255];
    initial $readmemh("fpu68882_const.hex", mem);
    always @(posedge clk) q <= mem[addr];
endmodule
`default_nettype wire
