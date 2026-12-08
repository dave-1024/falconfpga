// floppy_click.v - BLI-70: floppy head-step click for the HDMI sound (requested by Lukasz).
//
// FalconFPGA, Falcon030_rtl. Copyright (C) 2026 FalconFPGA project (dave-1024).
// SPDX-License-Identifier: GPL-3.0-or-later
//
// Runs in the clk_hdmi domain (25.2 MHz) and advances only on sample_tick, the 48 kHz HDMI audio
// point (hdmi_aclk_cnt == 262), so the click changes together with the Falcon audio sample.
//   step    : fdc1772 floppy_step (clk_32, 1 ms high per head step), 3-flop synchronised; a rising
//             edge is latched and starts (or restarts) a burst at the next sample_tick.
//   enable  : sysctrl option "E" (falcon.xml "Floppy sound"), 2-flop synchronised.
//   Burst   : 250 Hz square wave (+/-4096, about -18 dBFS) for 480 samples = 10 ms: polarity flips
//             every 96 samples. No motor hum.
//   click   : the value to add to both HDMI audio channels; 0 whenever the option is off, so with
//             the option off the mixed output is bit-identical to the unmixed one.
module floppy_click (
    input  wire               clk_hdmi,
    input  wire               sample_tick,
    input  wire               step,
    input  wire               enable,
    output reg  signed [15:0] click
);
    localparam signed [15:0] AMP = 16'sd4096;

    reg [2:0] step_sync = 3'b000;
    reg [1:0] en_sync   = 2'b00;
    reg       step_pend = 1'b0;
    reg [8:0] burst     = 9'd0;     // samples left in the burst (480 at the start)
    reg [6:0] half      = 7'd0;     // samples since the last polarity flip (0..95)
    reg       neg       = 1'b0;     // 1 = negative half of the square wave

    wire step_rise = step_sync[1] & ~step_sync[2];
    wire en        = en_sync[1];

    always @(posedge clk_hdmi) begin
        step_sync <= { step_sync[1:0], step };
        en_sync   <= { en_sync[0], enable };

        if (sample_tick) begin
            step_pend <= step_rise;                 // a rise seen on this tick is used now
            if (!en) begin
                burst <= 9'd0;
                click <= 16'sd0;
            end else if (step_pend | step_rise) begin
                burst <= 9'd480;
                half  <= 7'd0;
                neg   <= 1'b0;
                click <= AMP;
            end else if (burst != 9'd0) begin
                burst <= burst - 9'd1;
                if (burst == 9'd1) begin
                    click <= 16'sd0;                // the 480th sample is over after this tick
                end else if (half == 7'd95) begin
                    half  <= 7'd0;
                    neg   <= ~neg;
                    click <= neg ? AMP : -AMP;
                end else begin
                    half  <= half + 7'd1;
                end
            end
        end else if (step_rise) begin
            step_pend <= 1'b1;
        end
    end

    initial click = 16'sd0;
endmodule

// Saturating add of the click to one 16-bit signed HDMI audio channel.
module floppy_click_mix (
    input  wire signed [15:0] audio,
    input  wire signed [15:0] click,
    output wire signed [15:0] mixed
);
    wire signed [16:0] sum = { audio[15], audio } + { click[15], click };
    assign mixed = (sum[16] != sum[15]) ? (sum[16] ? 16'sh8000 : 16'sh7fff) : sum[15:0];
endmodule
