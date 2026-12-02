// falcon_ym.v - BLI-35: YM2149 (YM3439) for the Falcon030 ($FFFF8800-$FFFF88FF)
//
// FalconFPGA, Falcon030_rtl. Copyright (C) 2026 FalconFPGA project (dave-1024).
// SPDX-License-Identifier: GPL-3.0-or-later
//
// Register side: unchanged from falcon_ym_stub.v (register select at $8800, data at $8802,
// $8804-$88FF shadow $8800-$8803, reads of $8802 return $FF, $8800 returns the selected
// register as written, port A (reg 14) out to the glue: floppy select, DSP reset).
// Sound side: every data write is also sent, one clock later as a one-clock pulse, to
// José Tejada's JT49 (hdl/jt49, GPL-3.0-or-later; the same copy the ST core in
// Atarist_030_wip uses through jt49_bus). The Falcon's YM3439 runs at 2 MHz (CLK2, Hatari
// clocks_timings.c): clk_cpu is 16 MHz, so clk_en is every 8th clock, sel=1 as in the ST core.
// The 10-bit unsigned mix goes through JT49's DC removal filter (jt49_dcrm2, enable every
// 256 clk_cpu = 62.5 kHz, high-pass well under 20 Hz) to a signed 16-bit sample, which is
// held for 256 clocks next to a toggle so another clock domain can pick it up safely.
module falcon_ym (
    input  wire        clk,       // clk_cpu (16 MHz)
    input  wire        reset,
    input  wire        sel,       // byte cycle anywhere in $FF8800-$FF88FF
    input  wire [1:1]  a,         // address bit 1: 0 = select/read, 1 = write data
    input  wire        wr,
    input  wire [7:0]  din,
    output wire [7:0]  dout,
    output wire [7:0]  porta,     // reg 14 (port A) for the glue: floppy select, DSP reset
    output reg  [15:0] sample,    // signed, stable for 256 clocks after each sample_tog change
    output reg         sample_tog
);
    reg [3:0] rs;
    reg [7:0] r [0:15];
    integer i;
    always @(posedge clk) begin
        if (reset) begin
            rs <= 4'd0;
            for (i = 0; i < 16; i = i + 1) r[i] <= 8'h00;
            r[14] <= 8'hFF; r[15] <= 8'hFF;
        end else if (sel && wr) begin
            if (!a[1]) rs <= din[3:0];
            else r[rs] <= din;
        end
    end
    assign dout  = a[1] ? 8'hFF : r[rs];
    assign porta = r[14];

    // one-clock write pulse to JT49 (registered, so the CPU bus path ends at these flops)
    wire       dwr = sel && wr && a[1];
    reg        dwr_d = 1'b0, j_we = 1'b0;
    reg [3:0]  j_a = 4'd0;
    reg [7:0]  j_d = 8'd0;
    always @(posedge clk) begin
        dwr_d <= dwr;
        j_we  <= dwr && !dwr_d && !reset;
        if (dwr && !dwr_d) begin j_a <= rs; j_d <= din; end
    end

    reg [2:0] cdiv = 3'd0;
    reg       cen2 = 1'b0;
    reg [7:0] sdiv = 8'd0;
    reg       scen = 1'b0;
    always @(posedge clk) begin
        cdiv <= cdiv + 3'd1;
        cen2 <= (cdiv == 3'd0);
        sdiv <= sdiv + 8'd1;
        scen <= (sdiv == 8'd0);
    end

    wire [9:0] snd;
    jt49 u_jt49 (
        .rst_n(~reset), .clk(clk), .clk_en(cen2),
        .addr(j_a), .cs_n(~j_we), .wr_n(~j_we), .din(j_d),
        .sel(1'b1), .dout(), .sound(snd), .A(), .B(), .C(), .sample(),
        .IOA_in(8'hFF), .IOA_out(), .IOA_oe(),
        .IOB_in(8'hFF), .IOB_out(), .IOB_oe()
    );

    wire signed [10:0] dc;
    jt49_dcrm2 #(.sw(11)) u_dcrm (.clk(clk), .cen(scen), .rst(reset), .din({1'b0, snd}), .dout(dc));

    always @(posedge clk) begin
        if (reset) begin
            sample <= 16'd0; sample_tog <= 1'b0;
        end else if (scen) begin
            sample     <= {dc, 5'd0};   // +-1023 -> +-32736
            sample_tog <= ~sample_tog;
        end
    end
endmodule
