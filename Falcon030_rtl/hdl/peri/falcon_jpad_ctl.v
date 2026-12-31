// falcon_jpad_ctl.v - BLI-59: virtual joypad buttons for remote testing, set over the board's
// USB serial port (the same 115200 8N1 line the helper console listens on).
//
// FalconFPGA, Falcon030_rtl. Copyright (C) 2026 FalconFPGA project (dave-1024).
// SPDX-License-Identifier: GPL-3.0-or-later
//
// The PC -> board serial line (BL616 USB-serial TX, pin "bl616_jtagsel") reaches both the AE350
// helper UART and this fabric listener. No helper or BL616 firmware change: the helper just echoes
// the unknown line. Commands (end with CR or LF, case-insensitive, hex without 0x):
//   pad <hex>         set the virtual pad A buttons (falcon_io.v bit map), held until changed
//   pad <hex> <ms>    set them, release (to 0) after <ms> milliseconds (decimal, 1..65535)
//   pad               readback only
// After each command, once the helper's own output has been quiet for 4 ms, this block borrows
// the board -> PC line and sends one line:
//   JP V=<virtual 6 hex> U=<usb pad 6 hex> S=<select latch 2 hex> W=<select write count 2 hex>
// The virtual buttons are OR'd with the USB gamepad in falcon_top.sv.
module falcon_jpad_ctl #(
    parameter integer BAUD_DIV = 278,      // clk / 115200 (32 MHz)
    parameter integer MS_DIV   = 32000,    // clk per millisecond
    parameter integer QUIET    = 128000    // clk of helper TX idle before replying (4 ms)
) (
    input  wire        clk,
    input  wire        reset,
    input  wire        rxd,          // PC -> board serial (idle high)
    input  wire        helper_tx,    // helper's board -> PC TX (idle high), to avoid talking over it
    input  wire [20:0] usb_pad,      // for the readback
    input  wire [7:0]  sel_in,       // falcon_io select latch (other clock, slow, readback only)
    input  wire [7:0]  wcnt_in,
    output reg  [20:0] vpad,
    output reg         own,          // 1 = this block drives the board -> PC line
    output reg         tx
);
    // ---- receiver ----
    reg [2:0] rs = 3'b111;
    always @(posedge clk) rs <= {rs[1:0], rxd};
    wire rx = rs[2];
    reg [8:0] rcnt; reg [3:0] rbit; reg rbusy; reg [7:0] rsh; reg rstb; reg [7:0] rch;
    always @(posedge clk) begin
        rstb <= 1'b0;
        if (reset) begin rbusy <= 1'b0; end
        else if (!rbusy) begin
            if (!rx) begin rbusy <= 1'b1; rcnt <= BAUD_DIV/2; rbit <= 4'd0; end
        end else if (rcnt != 0) rcnt <= rcnt - 9'd1;
        else begin
            rcnt <= BAUD_DIV - 1;
            if (rbit == 4'd0) begin if (rx) rbusy <= 1'b0; end          // false start
            else if (rbit <= 4'd8) rsh <= {rx, rsh[7:1]};
            else begin rbusy <= 1'b0; if (rx) begin rstb <= 1'b1; rch <= rsh; end end
            rbit <= rbit + 4'd1;
        end
    end

    // ---- line parser ----
    localparam P_START=3'd0, P_A=3'd1, P_D=3'd2, P_SP=3'd3, P_HEX=3'd4, P_MS=3'd5, P_SKIP=3'd6;
    reg [2:0] ps; reg [23:0] hv; reg [16:0] msv; reg hgot; reg cmd_go; reg [15:0] cmd_ms; reg [20:0] cmd_v; reg cmd_set;
    wire [7:0] lc = (rch >= "A" && rch <= "Z") ? rch + 8'd32 : rch;
    wire is_eol = (rch == 8'h0D || rch == 8'h0A);
    wire is_dig = (lc >= "0" && lc <= "9");
    wire is_hx  = is_dig || (lc >= "a" && lc <= "f");
    wire [3:0] hd = is_dig ? lc[3:0] : lc[3:0] + 4'd9;
    always @(posedge clk) begin
        cmd_go <= 1'b0;
        if (reset) ps <= P_START;
        else if (rstb) begin
            case (ps)
            P_START: ps <= is_eol ? P_START : (lc == "p") ? P_A : P_SKIP;
            P_A:     ps <= (lc == "a") ? P_D : is_eol ? P_START : P_SKIP;
            P_D:     ps <= (lc == "d") ? P_SP : is_eol ? P_START : P_SKIP;
            P_SP:    if (is_eol) begin cmd_go <= 1'b1; cmd_set <= 1'b0; ps <= P_START; end
                     else if (lc == " ") begin ps <= P_HEX; hv <= 24'd0; hgot <= 1'b0; msv <= 17'd0; end
                     else ps <= P_SKIP;
            P_HEX:   if (is_eol) begin cmd_go <= 1'b1; cmd_set <= hgot; cmd_v <= hv[20:0]; cmd_ms <= 16'd0; ps <= P_START; end
                     else if (is_hx) begin hv <= {hv[19:0], hd}; hgot <= 1'b1; end
                     else if (lc == " " && hgot) ps <= P_MS;
                     else if (lc != " ") ps <= P_SKIP;
            P_MS:    if (is_eol) begin cmd_go <= 1'b1; cmd_set <= 1'b1; cmd_v <= hv[20:0];
                                       cmd_ms <= msv[16] ? 16'hFFFF : msv[15:0]; ps <= P_START; end
                     else if (is_dig) msv <= (msv > 17'd6553) ? 17'h10000 : msv * 17'd10 + lc[3:0];
                     else if (lc != " ") ps <= P_SKIP;
            default: if (is_eol) ps <= P_START;
            endcase
        end
    end

    // ---- virtual buttons + hold timer ----
    reg [15:0] hold; reg [15:0] mdiv; reg rq;
    always @(posedge clk) begin
        if (reset) begin vpad <= 21'd0; hold <= 16'd0; mdiv <= 16'd0; end
        else begin
            if (cmd_go && cmd_set) begin vpad <= cmd_v; hold <= cmd_ms; mdiv <= 16'd0; end
            else if (hold != 0) begin
                if (mdiv == MS_DIV - 1) begin
                    mdiv <= 16'd0; hold <= hold - 16'd1;
                    if (hold == 16'd1) vpad <= 21'd0;
                end else mdiv <= mdiv + 16'd1;
            end
        end
    end

    // ---- reply ----
    reg [7:0] s1, s2, w1, w2;
    always @(posedge clk) begin s1 <= sel_in; s2 <= s1; w1 <= wcnt_in; w2 <= w1; end
    reg [17:0] quiet = 18'd0; reg [1:0] hts = 2'b11;
    always @(posedge clk) begin
        hts <= {hts[0], helper_tx};
        if (reset || !hts[1]) quiet <= 18'd0; else if (quiet != QUIET) quiet <= quiet + 18'd1;
    end
    function [7:0] hexc(input [3:0] n); hexc = (n < 10) ? "0" + n : "A" + n - 10; endfunction
    localparam NCH = 32;
    reg [5:0] ci; reg [8:0] tcnt; reg [3:0] tbit; reg [9:0] tsh; reg [83:0] snap;   // V(24) U(24) S(8) W(8) +
    reg [7:0] ch;
    always @(*) begin
        case (ci)
        0: ch="J"; 1: ch="P"; 2: ch=" "; 3: ch="V"; 4: ch="=";
        5: ch=hexc(snap[83:80]); 6: ch=hexc(snap[79:76]); 7: ch=hexc(snap[75:72]); 8: ch=hexc(snap[71:68]); 9: ch=hexc(snap[67:64]); 10: ch=hexc(snap[63:60]);
        11: ch=" "; 12: ch="U"; 13: ch="=";
        14: ch=hexc(snap[59:56]); 15: ch=hexc(snap[55:52]); 16: ch=hexc(snap[51:48]); 17: ch=hexc(snap[47:44]); 18: ch=hexc(snap[43:40]); 19: ch=hexc(snap[39:36]);
        20: ch=" "; 21: ch="S"; 22: ch="="; 23: ch=hexc(snap[35:32]); 24: ch=hexc(snap[31:28]);
        25: ch=" "; 26: ch="W"; 27: ch="="; 28: ch=hexc(snap[27:24]); 29: ch=hexc(snap[23:20]);
        30: ch=8'h0D; 31: ch=8'h0A; default: ch=" ";
        endcase
    end
    always @(posedge clk) begin
        if (reset) begin rq <= 1'b0; own <= 1'b0; tx <= 1'b1; end
        else begin
            if (cmd_go) rq <= 1'b1;
            if (!own) begin
                tx <= 1'b1;
                if (rq && quiet == QUIET && !rbusy) begin
                    own <= 1'b1; rq <= 1'b0; ci <= 6'd0; tbit <= 4'd0; tcnt <= 9'd0;
                    snap <= {3'b0, vpad, 3'b0, usb_pad, s2, w2, 20'd0};
                end
            end else if (tcnt != 0) tcnt <= tcnt - 9'd1;
            else begin
                tcnt <= BAUD_DIV - 1;
                if (tbit == 4'd0) begin tsh <= {1'b1, ch, 1'b0}; tx <= 1'b0; tbit <= 4'd1; end
                else begin
                    tx <= tsh[tbit]; 
                    if (tbit == 4'd9) begin
                        tbit <= 4'd0;
                        if (ci == NCH - 1) own <= 1'b0; else ci <= ci + 6'd1;
                    end else tbit <= tbit + 4'd1;
                end
            end
        end
    end
endmodule
