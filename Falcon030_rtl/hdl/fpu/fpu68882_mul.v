`timescale 1ns/1ps
`default_nettype none
// fpu68882_mul - slim M1: 68x68 significand multiply, 4 passes of 34x34 on the hard multiplier.
// a is read straight from the core's xm, which holds still from MULI until MULF; b is latched at
// start so the microcode may load Y (next Horner constant) while the passes run. The accumulator is 70 bits wide and slides right 34 bits as low product bits become
// final; those bits fold into a sticky bit. p[135:68] is exact, p[67:1] = 0, p[0] = sticky of
// p[67:0] (all the core uses: the top 67 bits and an OR of the rest).
module fpu68882_mul (
    input  wire         clk,
    input  wire         reset,
    input  wire         start,
    input  wire [67:0]  a,
    input  wire [67:0]  b,
    output reg          busy,
    output wire [135:0] p
);
    reg [2:0]  idx;        // partial product being issued (0..3), 4 = none
    reg [1:0]  idx_d;      // partial product held in pp
    reg        pv;         // pp valid
    reg [67:0] pp;         // DSP output register
    reg [67:0] rb;
    reg [69:0] acc;
    reg        stk;
    // pass order: 0 lo*lo (w0), 1 hi*lo (w34), 2 lo*hi (w34), 3 hi*hi (w68)
    wire [33:0] am = idx[0] ? a[67:34] : a[33:0];
    wire [33:0] bm = idx[1] ? rb[67:34] : rb[33:0];
    wire        slide = (idx_d == 2'd1) || (idx_d == 2'd3);
    wire [69:0] acc_in = (idx_d == 2'd0) ? 70'd0 : slide ? {34'd0, acc[69:34]} : acc;
    assign p = {acc[67:0], 67'd0, stk};
    always @(posedge clk) begin
        if (reset) begin
            busy <= 1'b0; idx <= 3'd4; pv <= 1'b0; acc <= 70'd0; stk <= 1'b0;
            pp <= 68'd0; idx_d <= 2'd0; rb <= 68'd0;
        end else if (start) begin
            busy <= 1'b1; idx <= 3'd0; pv <= 1'b0; acc <= 70'd0; stk <= 1'b0; rb <= b;
        end else begin
            if (idx != 3'd4) begin
                pp    <= am * bm;            // hard multiplier, registered output
                idx_d <= idx[1:0];
                pv    <= 1'b1;
                idx   <= idx + 3'd1;
            end else begin
                pv <= 1'b0;
            end
            if (pv) begin
                acc <= acc_in + {2'd0, pp};
                if (slide) stk <= stk | (|acc[33:0]);
            end
            if (busy && pv && idx_d == 2'd3) busy <= 1'b0;
        end
    end
endmodule
`default_nettype wire
