// falcon_dbg_memdump.v - S8i-DBG3: hex+ASCII overlay of 256 bytes captured at
// the first form_alert look-ahead A0 (y=264..399, above the existing HUD).
// raddr is issued one pixel early to match falcon_sdp_ram's registered read.
//
// FalconFPGA, Falcon030_rtl. Copyright (C) 2026 FalconFPGA project (dave-1024).
// SPDX-License-Identifier: GPL-3.0-or-later
//
// Layout, 8x8 cells, 17 rows:
//   Row 0: status bar (green=done, yellow=capturing, grey=idle) + 6 hex A0
//          + 2 hex word count (00..80).
//   Rows 1-16: 16 bytes per line, "oo  hh hh ... hh  aaaaaaaaaaaaaaaa".
module falcon_dbg_memdump (
    input  wire [9:0]  cx,
    input  wire [9:0]  cy,
    input  wire [23:0] base,        // A0, even
    input  wire [7:0]  nwords,      // words written, 0..128
    input  wire        go,
    input  wire        done,
    input  wire [15:0] rdata,       // dump_ram[raddr], big-endian 68k word
    output wire [6:0]  raddr,
    output wire        hit,
    output wire [7:0]  r,
    output wire [7:0]  g,
    output wire [7:0]  b
);
    localparam [9:0] Y0 = 10'd264;
    localparam [9:0] Y1 = 10'd400; // exclusive; existing HUD starts at 400
    wire in_hud = (cy >= Y0) && (cy < Y1);
    wire [9:0] ly  = cy - Y0;
    wire [4:0] row = ly[9:3];      // 0..16
    wire [2:0] py  = ly[2:0];
    wire [6:0] col = cx[9:3];      // 0..79
    wire [2:0] px  = cx[2:0];

    // Data row 1..16 -> line 0..15, byte 0..15. Word address = {line, byte[3:1]}.
    wire        is_data = (row >= 5'd1) && (row <= 5'd16);
    wire [4:0]  dline5  = row - 5'd1;
    wire [3:0]  dline   = dline5[3:0];
    // Compute the byte index for the current column (used to pick the drawn nibble/ASCII).
    reg  [3:0]  byte_i;
    reg         need_mem;
    integer     ii;
    always @* begin
        byte_i  = 4'd0;
        need_mem = 1'b0;
        if (is_data) begin
            // hex groups start at col 3, 3 cells each
            if (col >= 7'd3 && col <= 7'd50) begin
                byte_i  = col[6:0] - 7'd3;
                // byte_i / 3
                byte_i  = 4'd0;
                for (ii = 0; ii < 16; ii = ii + 1)
                    if (col >= (7'd3 + 3*ii) && col <= (7'd4 + 3*ii)) begin
                        byte_i  = ii[3:0];
                        need_mem = 1'b1;
                    end
            end
            if (col >= 7'd52 && col <= 7'd67) begin
                byte_i  = col[3:0] - 4'd4; // 52..67 -> 0..15 : col-52
                byte_i  = col - 7'd52;
                need_mem = 1'b1;
            end
        end
    end
    // raddr is issued one pixel early so a registered BSRAM read (rclk=clk_pixel)
    // is aligned with the current character cell. First mem column is 3, so the
    // start-of-line prefetch gap is harmless.
    wire [9:0] cx_n  = cx + 10'd1;
    wire [6:0] col_n = cx_n[9:3];
    reg  [3:0]  byte_n;
    integer     jj;
    always @* begin
        byte_n = 4'd0;
        if (is_data) begin
            if (col_n >= 7'd3 && col_n <= 7'd50) begin
                for (jj = 0; jj < 16; jj = jj + 1)
                    if (col_n >= (7'd3 + 3*jj) && col_n <= (7'd4 + 3*jj))
                        byte_n = jj[3:0];
            end
            if (col_n >= 7'd52 && col_n <= 7'd67)
                byte_n = col_n - 7'd52;
        end
    end
    assign raddr = {dline, byte_n[3:1]};
    wire [7:0] dbyte = byte_i[0] ? rdata[7:0] : rdata[15:8];

    reg [7:0]  ch;          // ASCII code to draw; 8'h00 = blank
    reg        is_bar;
    reg [23:0] bar_rgb;
    always @* begin
        ch = 8'h00;
        is_bar = 1'b0;
        bar_rgb = 24'h000000;
        if (row == 5'd0) begin
            if (col == 7'd0) begin
                is_bar = 1'b1;
                bar_rgb = done ? 24'h80FF00 : (go ? 24'hF0C000 : 24'h808080);
            end else if (col >= 7'd1 && col <= 7'd6)
                ch = hexnib(base, 6 - (col - 7'd1));
            else if (col >= 7'd8 && col <= 7'd9)
                ch = hexnib({16'd0, nwords}, 2 - (col - 7'd8));
        end else if (is_data) begin
            if (col <= 7'd1)
                ch = hexnib({16'd0, dline, 4'd0}, 2 - col);
            else if (col >= 7'd3 && col <= 7'd50) begin
                for (ii = 0; ii < 16; ii = ii + 1) begin
                    if (col == (7'd3 + 3*ii))
                        ch = hexnib({16'd0, dbyte}, 2);
                    else if (col == (7'd4 + 3*ii))
                        ch = hexnib({16'd0, dbyte}, 1);
                end
            end else if (col >= 7'd52 && col <= 7'd67) begin
                ch = (dbyte >= 8'h20 && dbyte <= 8'h7E) ? dbyte : 8'h2E;
            end
        end
    end

    // nibble `which` counted from the right (1 = least-significant nibble).
    function [7:0] hexnib;
        input [23:0] val;
        input [4:0]  which; // 1..6
        reg   [3:0]  n;
        begin
            case (which)
                5'd1: n = val[3:0];
                5'd2: n = val[7:4];
                5'd3: n = val[11:8];
                5'd4: n = val[15:12];
                5'd5: n = val[19:16];
                default: n = val[23:20];
            endcase
            hexnib = (n < 4'd10) ? (8'h30 + {4'd0, n}) : (8'h41 + {4'd0, n} - 8'd10);
        end
    endfunction

    // 5x7 ASCII 0x20-0x7E (bit4=left). Other bytes render as a centred dot.
    function [4:0] chrow;
        input [7:0] ch;
        input [2:0] row;
        begin
            if (ch < 8'h20 || ch > 8'h7E) chrow = 5'b00100;
            else case ({ch, row})
                11'h100: chrow = 5'b00000; // ' ' r0
                11'h101: chrow = 5'b00000; // ' ' r1
                11'h102: chrow = 5'b00000; // ' ' r2
                11'h103: chrow = 5'b00000; // ' ' r3
                11'h104: chrow = 5'b00000; // ' ' r4
                11'h105: chrow = 5'b00000; // ' ' r5
                11'h106: chrow = 5'b00000; // ' ' r6
                11'h108: chrow = 5'b00100; // '!' r0
                11'h109: chrow = 5'b00100; // '!' r1
                11'h10A: chrow = 5'b00100; // '!' r2
                11'h10B: chrow = 5'b00100; // '!' r3
                11'h10C: chrow = 5'b00100; // '!' r4
                11'h10D: chrow = 5'b00000; // '!' r5
                11'h10E: chrow = 5'b00100; // '!' r6
                11'h110: chrow = 5'b10100; // '"' r0
                11'h111: chrow = 5'b10100; // '"' r1
                11'h112: chrow = 5'b00000; // '"' r2
                11'h113: chrow = 5'b00000; // '"' r3
                11'h114: chrow = 5'b00000; // '"' r4
                11'h115: chrow = 5'b00000; // '"' r5
                11'h116: chrow = 5'b00000; // '"' r6
                11'h118: chrow = 5'b01010; // '#' r0
                11'h119: chrow = 5'b11111; // '#' r1
                11'h11A: chrow = 5'b01010; // '#' r2
                11'h11B: chrow = 5'b01010; // '#' r3
                11'h11C: chrow = 5'b11111; // '#' r4
                11'h11D: chrow = 5'b01010; // '#' r5
                11'h11E: chrow = 5'b00000; // '#' r6
                11'h120: chrow = 5'b00100; // '$' r0
                11'h121: chrow = 5'b01111; // '$' r1
                11'h122: chrow = 5'b10100; // '$' r2
                11'h123: chrow = 5'b01110; // '$' r3
                11'h124: chrow = 5'b00101; // '$' r4
                11'h125: chrow = 5'b11110; // '$' r5
                11'h126: chrow = 5'b00100; // '$' r6
                11'h128: chrow = 5'b11001; // '%' r0
                11'h129: chrow = 5'b11010; // '%' r1
                11'h12A: chrow = 5'b00100; // '%' r2
                11'h12B: chrow = 5'b01000; // '%' r3
                11'h12C: chrow = 5'b01011; // '%' r4
                11'h12D: chrow = 5'b10011; // '%' r5
                11'h12E: chrow = 5'b00000; // '%' r6
                11'h130: chrow = 5'b01000; // '&' r0
                11'h131: chrow = 5'b10100; // '&' r1
                11'h132: chrow = 5'b01000; // '&' r2
                11'h133: chrow = 5'b01101; // '&' r3
                11'h134: chrow = 5'b10010; // '&' r4
                11'h135: chrow = 5'b10010; // '&' r5
                11'h136: chrow = 5'b01101; // '&' r6
                11'h138: chrow = 5'b00100; // "'" r0
                11'h139: chrow = 5'b00100; // "'" r1
                11'h13A: chrow = 5'b00000; // "'" r2
                11'h13B: chrow = 5'b00000; // "'" r3
                11'h13C: chrow = 5'b00000; // "'" r4
                11'h13D: chrow = 5'b00000; // "'" r5
                11'h13E: chrow = 5'b00000; // "'" r6
                11'h140: chrow = 5'b00100; // '(' r0
                11'h141: chrow = 5'b01000; // '(' r1
                11'h142: chrow = 5'b10000; // '(' r2
                11'h143: chrow = 5'b10000; // '(' r3
                11'h144: chrow = 5'b10000; // '(' r4
                11'h145: chrow = 5'b01000; // '(' r5
                11'h146: chrow = 5'b00100; // '(' r6
                11'h148: chrow = 5'b00100; // ')' r0
                11'h149: chrow = 5'b00010; // ')' r1
                11'h14A: chrow = 5'b00001; // ')' r2
                11'h14B: chrow = 5'b00001; // ')' r3
                11'h14C: chrow = 5'b00001; // ')' r4
                11'h14D: chrow = 5'b00010; // ')' r5
                11'h14E: chrow = 5'b00100; // ')' r6
                11'h150: chrow = 5'b00000; // '*' r0
                11'h151: chrow = 5'b00100; // '*' r1
                11'h152: chrow = 5'b10101; // '*' r2
                11'h153: chrow = 5'b01110; // '*' r3
                11'h154: chrow = 5'b10101; // '*' r4
                11'h155: chrow = 5'b00100; // '*' r5
                11'h156: chrow = 5'b00000; // '*' r6
                11'h158: chrow = 5'b00000; // '+' r0
                11'h159: chrow = 5'b00100; // '+' r1
                11'h15A: chrow = 5'b00100; // '+' r2
                11'h15B: chrow = 5'b11111; // '+' r3
                11'h15C: chrow = 5'b00100; // '+' r4
                11'h15D: chrow = 5'b00100; // '+' r5
                11'h15E: chrow = 5'b00000; // '+' r6
                11'h160: chrow = 5'b00000; // ',' r0
                11'h161: chrow = 5'b00000; // ',' r1
                11'h162: chrow = 5'b00000; // ',' r2
                11'h163: chrow = 5'b00000; // ',' r3
                11'h164: chrow = 5'b00100; // ',' r4
                11'h165: chrow = 5'b00100; // ',' r5
                11'h166: chrow = 5'b01000; // ',' r6
                11'h168: chrow = 5'b00000; // '-' r0
                11'h169: chrow = 5'b00000; // '-' r1
                11'h16A: chrow = 5'b00000; // '-' r2
                11'h16B: chrow = 5'b11111; // '-' r3
                11'h16C: chrow = 5'b00000; // '-' r4
                11'h16D: chrow = 5'b00000; // '-' r5
                11'h16E: chrow = 5'b00000; // '-' r6
                11'h170: chrow = 5'b00000; // '.' r0
                11'h171: chrow = 5'b00000; // '.' r1
                11'h172: chrow = 5'b00000; // '.' r2
                11'h173: chrow = 5'b00000; // '.' r3
                11'h174: chrow = 5'b00000; // '.' r4
                11'h175: chrow = 5'b00000; // '.' r5
                11'h176: chrow = 5'b00100; // '.' r6
                11'h178: chrow = 5'b00001; // '/' r0
                11'h179: chrow = 5'b00010; // '/' r1
                11'h17A: chrow = 5'b00100; // '/' r2
                11'h17B: chrow = 5'b01000; // '/' r3
                11'h17C: chrow = 5'b10000; // '/' r4
                11'h17D: chrow = 5'b00000; // '/' r5
                11'h17E: chrow = 5'b00000; // '/' r6
                11'h180: chrow = 5'b01110; // '0' r0
                11'h181: chrow = 5'b10001; // '0' r1
                11'h182: chrow = 5'b10011; // '0' r2
                11'h183: chrow = 5'b10101; // '0' r3
                11'h184: chrow = 5'b11001; // '0' r4
                11'h185: chrow = 5'b10001; // '0' r5
                11'h186: chrow = 5'b01110; // '0' r6
                11'h188: chrow = 5'b00100; // '1' r0
                11'h189: chrow = 5'b01100; // '1' r1
                11'h18A: chrow = 5'b00100; // '1' r2
                11'h18B: chrow = 5'b00100; // '1' r3
                11'h18C: chrow = 5'b00100; // '1' r4
                11'h18D: chrow = 5'b00100; // '1' r5
                11'h18E: chrow = 5'b01110; // '1' r6
                11'h190: chrow = 5'b01110; // '2' r0
                11'h191: chrow = 5'b10001; // '2' r1
                11'h192: chrow = 5'b00001; // '2' r2
                11'h193: chrow = 5'b00110; // '2' r3
                11'h194: chrow = 5'b01000; // '2' r4
                11'h195: chrow = 5'b10000; // '2' r5
                11'h196: chrow = 5'b11111; // '2' r6
                11'h198: chrow = 5'b01110; // '3' r0
                11'h199: chrow = 5'b10001; // '3' r1
                11'h19A: chrow = 5'b00001; // '3' r2
                11'h19B: chrow = 5'b00110; // '3' r3
                11'h19C: chrow = 5'b00001; // '3' r4
                11'h19D: chrow = 5'b10001; // '3' r5
                11'h19E: chrow = 5'b01110; // '3' r6
                11'h1A0: chrow = 5'b00010; // '4' r0
                11'h1A1: chrow = 5'b00110; // '4' r1
                11'h1A2: chrow = 5'b01010; // '4' r2
                11'h1A3: chrow = 5'b10010; // '4' r3
                11'h1A4: chrow = 5'b11111; // '4' r4
                11'h1A5: chrow = 5'b00010; // '4' r5
                11'h1A6: chrow = 5'b00010; // '4' r6
                11'h1A8: chrow = 5'b11111; // '5' r0
                11'h1A9: chrow = 5'b10000; // '5' r1
                11'h1AA: chrow = 5'b11110; // '5' r2
                11'h1AB: chrow = 5'b00001; // '5' r3
                11'h1AC: chrow = 5'b00001; // '5' r4
                11'h1AD: chrow = 5'b10001; // '5' r5
                11'h1AE: chrow = 5'b01110; // '5' r6
                11'h1B0: chrow = 5'b01110; // '6' r0
                11'h1B1: chrow = 5'b10000; // '6' r1
                11'h1B2: chrow = 5'b11110; // '6' r2
                11'h1B3: chrow = 5'b10001; // '6' r3
                11'h1B4: chrow = 5'b10001; // '6' r4
                11'h1B5: chrow = 5'b10001; // '6' r5
                11'h1B6: chrow = 5'b01110; // '6' r6
                11'h1B8: chrow = 5'b11111; // '7' r0
                11'h1B9: chrow = 5'b00001; // '7' r1
                11'h1BA: chrow = 5'b00010; // '7' r2
                11'h1BB: chrow = 5'b00100; // '7' r3
                11'h1BC: chrow = 5'b01000; // '7' r4
                11'h1BD: chrow = 5'b01000; // '7' r5
                11'h1BE: chrow = 5'b01000; // '7' r6
                11'h1C0: chrow = 5'b01110; // '8' r0
                11'h1C1: chrow = 5'b10001; // '8' r1
                11'h1C2: chrow = 5'b10001; // '8' r2
                11'h1C3: chrow = 5'b01110; // '8' r3
                11'h1C4: chrow = 5'b10001; // '8' r4
                11'h1C5: chrow = 5'b10001; // '8' r5
                11'h1C6: chrow = 5'b01110; // '8' r6
                11'h1C8: chrow = 5'b01110; // '9' r0
                11'h1C9: chrow = 5'b10001; // '9' r1
                11'h1CA: chrow = 5'b10001; // '9' r2
                11'h1CB: chrow = 5'b01111; // '9' r3
                11'h1CC: chrow = 5'b00001; // '9' r4
                11'h1CD: chrow = 5'b00001; // '9' r5
                11'h1CE: chrow = 5'b01110; // '9' r6
                11'h1D0: chrow = 5'b00000; // ':' r0
                11'h1D1: chrow = 5'b00000; // ':' r1
                11'h1D2: chrow = 5'b00100; // ':' r2
                11'h1D3: chrow = 5'b00000; // ':' r3
                11'h1D4: chrow = 5'b00100; // ':' r4
                11'h1D5: chrow = 5'b00000; // ':' r5
                11'h1D6: chrow = 5'b00000; // ':' r6
                11'h1D8: chrow = 5'b00000; // ';' r0
                11'h1D9: chrow = 5'b00000; // ';' r1
                11'h1DA: chrow = 5'b00100; // ';' r2
                11'h1DB: chrow = 5'b00000; // ';' r3
                11'h1DC: chrow = 5'b00100; // ';' r4
                11'h1DD: chrow = 5'b00100; // ';' r5
                11'h1DE: chrow = 5'b01000; // ';' r6
                11'h1E0: chrow = 5'b00010; // '<' r0
                11'h1E1: chrow = 5'b00100; // '<' r1
                11'h1E2: chrow = 5'b01000; // '<' r2
                11'h1E3: chrow = 5'b10000; // '<' r3
                11'h1E4: chrow = 5'b01000; // '<' r4
                11'h1E5: chrow = 5'b00100; // '<' r5
                11'h1E6: chrow = 5'b00010; // '<' r6
                11'h1E8: chrow = 5'b00000; // '=' r0
                11'h1E9: chrow = 5'b00000; // '=' r1
                11'h1EA: chrow = 5'b11111; // '=' r2
                11'h1EB: chrow = 5'b00000; // '=' r3
                11'h1EC: chrow = 5'b11111; // '=' r4
                11'h1ED: chrow = 5'b00000; // '=' r5
                11'h1EE: chrow = 5'b00000; // '=' r6
                11'h1F0: chrow = 5'b01000; // '>' r0
                11'h1F1: chrow = 5'b00100; // '>' r1
                11'h1F2: chrow = 5'b00010; // '>' r2
                11'h1F3: chrow = 5'b00001; // '>' r3
                11'h1F4: chrow = 5'b00010; // '>' r4
                11'h1F5: chrow = 5'b00100; // '>' r5
                11'h1F6: chrow = 5'b01000; // '>' r6
                11'h1F8: chrow = 5'b01110; // '?' r0
                11'h1F9: chrow = 5'b10001; // '?' r1
                11'h1FA: chrow = 5'b00001; // '?' r2
                11'h1FB: chrow = 5'b00110; // '?' r3
                11'h1FC: chrow = 5'b00100; // '?' r4
                11'h1FD: chrow = 5'b00000; // '?' r5
                11'h1FE: chrow = 5'b00100; // '?' r6
                11'h200: chrow = 5'b01110; // '@' r0
                11'h201: chrow = 5'b10001; // '@' r1
                11'h202: chrow = 5'b10111; // '@' r2
                11'h203: chrow = 5'b10101; // '@' r3
                11'h204: chrow = 5'b10111; // '@' r4
                11'h205: chrow = 5'b10000; // '@' r5
                11'h206: chrow = 5'b01111; // '@' r6
                11'h208: chrow = 5'b01110; // 'A' r0
                11'h209: chrow = 5'b10001; // 'A' r1
                11'h20A: chrow = 5'b10001; // 'A' r2
                11'h20B: chrow = 5'b11111; // 'A' r3
                11'h20C: chrow = 5'b10001; // 'A' r4
                11'h20D: chrow = 5'b10001; // 'A' r5
                11'h20E: chrow = 5'b10001; // 'A' r6
                11'h210: chrow = 5'b11110; // 'B' r0
                11'h211: chrow = 5'b10001; // 'B' r1
                11'h212: chrow = 5'b10001; // 'B' r2
                11'h213: chrow = 5'b11110; // 'B' r3
                11'h214: chrow = 5'b10001; // 'B' r4
                11'h215: chrow = 5'b10001; // 'B' r5
                11'h216: chrow = 5'b11110; // 'B' r6
                11'h218: chrow = 5'b01110; // 'C' r0
                11'h219: chrow = 5'b10001; // 'C' r1
                11'h21A: chrow = 5'b10000; // 'C' r2
                11'h21B: chrow = 5'b10000; // 'C' r3
                11'h21C: chrow = 5'b10000; // 'C' r4
                11'h21D: chrow = 5'b10001; // 'C' r5
                11'h21E: chrow = 5'b01110; // 'C' r6
                11'h220: chrow = 5'b11110; // 'D' r0
                11'h221: chrow = 5'b10001; // 'D' r1
                11'h222: chrow = 5'b10001; // 'D' r2
                11'h223: chrow = 5'b10001; // 'D' r3
                11'h224: chrow = 5'b10001; // 'D' r4
                11'h225: chrow = 5'b10001; // 'D' r5
                11'h226: chrow = 5'b11110; // 'D' r6
                11'h228: chrow = 5'b11111; // 'E' r0
                11'h229: chrow = 5'b10000; // 'E' r1
                11'h22A: chrow = 5'b10000; // 'E' r2
                11'h22B: chrow = 5'b11110; // 'E' r3
                11'h22C: chrow = 5'b10000; // 'E' r4
                11'h22D: chrow = 5'b10000; // 'E' r5
                11'h22E: chrow = 5'b11111; // 'E' r6
                11'h230: chrow = 5'b11111; // 'F' r0
                11'h231: chrow = 5'b10000; // 'F' r1
                11'h232: chrow = 5'b10000; // 'F' r2
                11'h233: chrow = 5'b11110; // 'F' r3
                11'h234: chrow = 5'b10000; // 'F' r4
                11'h235: chrow = 5'b10000; // 'F' r5
                11'h236: chrow = 5'b10000; // 'F' r6
                11'h238: chrow = 5'b01110; // 'G' r0
                11'h239: chrow = 5'b10001; // 'G' r1
                11'h23A: chrow = 5'b10000; // 'G' r2
                11'h23B: chrow = 5'b10111; // 'G' r3
                11'h23C: chrow = 5'b10001; // 'G' r4
                11'h23D: chrow = 5'b10001; // 'G' r5
                11'h23E: chrow = 5'b01110; // 'G' r6
                11'h240: chrow = 5'b10001; // 'H' r0
                11'h241: chrow = 5'b10001; // 'H' r1
                11'h242: chrow = 5'b10001; // 'H' r2
                11'h243: chrow = 5'b11111; // 'H' r3
                11'h244: chrow = 5'b10001; // 'H' r4
                11'h245: chrow = 5'b10001; // 'H' r5
                11'h246: chrow = 5'b10001; // 'H' r6
                11'h248: chrow = 5'b01110; // 'I' r0
                11'h249: chrow = 5'b00100; // 'I' r1
                11'h24A: chrow = 5'b00100; // 'I' r2
                11'h24B: chrow = 5'b00100; // 'I' r3
                11'h24C: chrow = 5'b00100; // 'I' r4
                11'h24D: chrow = 5'b00100; // 'I' r5
                11'h24E: chrow = 5'b01110; // 'I' r6
                11'h250: chrow = 5'b00111; // 'J' r0
                11'h251: chrow = 5'b00010; // 'J' r1
                11'h252: chrow = 5'b00010; // 'J' r2
                11'h253: chrow = 5'b00010; // 'J' r3
                11'h254: chrow = 5'b00010; // 'J' r4
                11'h255: chrow = 5'b10010; // 'J' r5
                11'h256: chrow = 5'b01100; // 'J' r6
                11'h258: chrow = 5'b10001; // 'K' r0
                11'h259: chrow = 5'b10010; // 'K' r1
                11'h25A: chrow = 5'b10100; // 'K' r2
                11'h25B: chrow = 5'b11000; // 'K' r3
                11'h25C: chrow = 5'b10100; // 'K' r4
                11'h25D: chrow = 5'b10010; // 'K' r5
                11'h25E: chrow = 5'b10001; // 'K' r6
                11'h260: chrow = 5'b10000; // 'L' r0
                11'h261: chrow = 5'b10000; // 'L' r1
                11'h262: chrow = 5'b10000; // 'L' r2
                11'h263: chrow = 5'b10000; // 'L' r3
                11'h264: chrow = 5'b10000; // 'L' r4
                11'h265: chrow = 5'b10000; // 'L' r5
                11'h266: chrow = 5'b11111; // 'L' r6
                11'h268: chrow = 5'b10001; // 'M' r0
                11'h269: chrow = 5'b11011; // 'M' r1
                11'h26A: chrow = 5'b10101; // 'M' r2
                11'h26B: chrow = 5'b10101; // 'M' r3
                11'h26C: chrow = 5'b10001; // 'M' r4
                11'h26D: chrow = 5'b10001; // 'M' r5
                11'h26E: chrow = 5'b10001; // 'M' r6
                11'h270: chrow = 5'b10001; // 'N' r0
                11'h271: chrow = 5'b11001; // 'N' r1
                11'h272: chrow = 5'b11001; // 'N' r2
                11'h273: chrow = 5'b10101; // 'N' r3
                11'h274: chrow = 5'b10011; // 'N' r4
                11'h275: chrow = 5'b10011; // 'N' r5
                11'h276: chrow = 5'b10001; // 'N' r6
                11'h278: chrow = 5'b01110; // 'O' r0
                11'h279: chrow = 5'b10001; // 'O' r1
                11'h27A: chrow = 5'b10001; // 'O' r2
                11'h27B: chrow = 5'b10001; // 'O' r3
                11'h27C: chrow = 5'b10001; // 'O' r4
                11'h27D: chrow = 5'b10001; // 'O' r5
                11'h27E: chrow = 5'b01110; // 'O' r6
                11'h280: chrow = 5'b11110; // 'P' r0
                11'h281: chrow = 5'b10001; // 'P' r1
                11'h282: chrow = 5'b10001; // 'P' r2
                11'h283: chrow = 5'b11110; // 'P' r3
                11'h284: chrow = 5'b10000; // 'P' r4
                11'h285: chrow = 5'b10000; // 'P' r5
                11'h286: chrow = 5'b10000; // 'P' r6
                11'h288: chrow = 5'b01110; // 'Q' r0
                11'h289: chrow = 5'b10001; // 'Q' r1
                11'h28A: chrow = 5'b10001; // 'Q' r2
                11'h28B: chrow = 5'b10001; // 'Q' r3
                11'h28C: chrow = 5'b10101; // 'Q' r4
                11'h28D: chrow = 5'b10010; // 'Q' r5
                11'h28E: chrow = 5'b01101; // 'Q' r6
                11'h290: chrow = 5'b11110; // 'R' r0
                11'h291: chrow = 5'b10001; // 'R' r1
                11'h292: chrow = 5'b10001; // 'R' r2
                11'h293: chrow = 5'b11110; // 'R' r3
                11'h294: chrow = 5'b10100; // 'R' r4
                11'h295: chrow = 5'b10010; // 'R' r5
                11'h296: chrow = 5'b10001; // 'R' r6
                11'h298: chrow = 5'b01110; // 'S' r0
                11'h299: chrow = 5'b10001; // 'S' r1
                11'h29A: chrow = 5'b10000; // 'S' r2
                11'h29B: chrow = 5'b01110; // 'S' r3
                11'h29C: chrow = 5'b00001; // 'S' r4
                11'h29D: chrow = 5'b10001; // 'S' r5
                11'h29E: chrow = 5'b01110; // 'S' r6
                11'h2A0: chrow = 5'b11111; // 'T' r0
                11'h2A1: chrow = 5'b00100; // 'T' r1
                11'h2A2: chrow = 5'b00100; // 'T' r2
                11'h2A3: chrow = 5'b00100; // 'T' r3
                11'h2A4: chrow = 5'b00100; // 'T' r4
                11'h2A5: chrow = 5'b00100; // 'T' r5
                11'h2A6: chrow = 5'b00100; // 'T' r6
                11'h2A8: chrow = 5'b10001; // 'U' r0
                11'h2A9: chrow = 5'b10001; // 'U' r1
                11'h2AA: chrow = 5'b10001; // 'U' r2
                11'h2AB: chrow = 5'b10001; // 'U' r3
                11'h2AC: chrow = 5'b10001; // 'U' r4
                11'h2AD: chrow = 5'b10001; // 'U' r5
                11'h2AE: chrow = 5'b01110; // 'U' r6
                11'h2B0: chrow = 5'b10001; // 'V' r0
                11'h2B1: chrow = 5'b10001; // 'V' r1
                11'h2B2: chrow = 5'b10001; // 'V' r2
                11'h2B3: chrow = 5'b10001; // 'V' r3
                11'h2B4: chrow = 5'b10001; // 'V' r4
                11'h2B5: chrow = 5'b01010; // 'V' r5
                11'h2B6: chrow = 5'b00100; // 'V' r6
                11'h2B8: chrow = 5'b10001; // 'W' r0
                11'h2B9: chrow = 5'b10001; // 'W' r1
                11'h2BA: chrow = 5'b10001; // 'W' r2
                11'h2BB: chrow = 5'b10101; // 'W' r3
                11'h2BC: chrow = 5'b10101; // 'W' r4
                11'h2BD: chrow = 5'b11011; // 'W' r5
                11'h2BE: chrow = 5'b10001; // 'W' r6
                11'h2C0: chrow = 5'b10001; // 'X' r0
                11'h2C1: chrow = 5'b10001; // 'X' r1
                11'h2C2: chrow = 5'b01010; // 'X' r2
                11'h2C3: chrow = 5'b00100; // 'X' r3
                11'h2C4: chrow = 5'b01010; // 'X' r4
                11'h2C5: chrow = 5'b10001; // 'X' r5
                11'h2C6: chrow = 5'b10001; // 'X' r6
                11'h2C8: chrow = 5'b10001; // 'Y' r0
                11'h2C9: chrow = 5'b10001; // 'Y' r1
                11'h2CA: chrow = 5'b01010; // 'Y' r2
                11'h2CB: chrow = 5'b00100; // 'Y' r3
                11'h2CC: chrow = 5'b00100; // 'Y' r4
                11'h2CD: chrow = 5'b00100; // 'Y' r5
                11'h2CE: chrow = 5'b00100; // 'Y' r6
                11'h2D0: chrow = 5'b11111; // 'Z' r0
                11'h2D1: chrow = 5'b00001; // 'Z' r1
                11'h2D2: chrow = 5'b00010; // 'Z' r2
                11'h2D3: chrow = 5'b00100; // 'Z' r3
                11'h2D4: chrow = 5'b01000; // 'Z' r4
                11'h2D5: chrow = 5'b10000; // 'Z' r5
                11'h2D6: chrow = 5'b11111; // 'Z' r6
                11'h2D8: chrow = 5'b01110; // '[' r0
                11'h2D9: chrow = 5'b01000; // '[' r1
                11'h2DA: chrow = 5'b01000; // '[' r2
                11'h2DB: chrow = 5'b01000; // '[' r3
                11'h2DC: chrow = 5'b01000; // '[' r4
                11'h2DD: chrow = 5'b01000; // '[' r5
                11'h2DE: chrow = 5'b01110; // '[' r6
                11'h2E0: chrow = 5'b10000; // '\\' r0
                11'h2E1: chrow = 5'b01000; // '\\' r1
                11'h2E2: chrow = 5'b00100; // '\\' r2
                11'h2E3: chrow = 5'b00010; // '\\' r3
                11'h2E4: chrow = 5'b00001; // '\\' r4
                11'h2E5: chrow = 5'b00000; // '\\' r5
                11'h2E6: chrow = 5'b00000; // '\\' r6
                11'h2E8: chrow = 5'b01110; // ']' r0
                11'h2E9: chrow = 5'b00010; // ']' r1
                11'h2EA: chrow = 5'b00010; // ']' r2
                11'h2EB: chrow = 5'b00010; // ']' r3
                11'h2EC: chrow = 5'b00010; // ']' r4
                11'h2ED: chrow = 5'b00010; // ']' r5
                11'h2EE: chrow = 5'b01110; // ']' r6
                11'h2F0: chrow = 5'b00100; // '^' r0
                11'h2F1: chrow = 5'b01010; // '^' r1
                11'h2F2: chrow = 5'b10001; // '^' r2
                11'h2F3: chrow = 5'b00000; // '^' r3
                11'h2F4: chrow = 5'b00000; // '^' r4
                11'h2F5: chrow = 5'b00000; // '^' r5
                11'h2F6: chrow = 5'b00000; // '^' r6
                11'h2F8: chrow = 5'b00000; // '_' r0
                11'h2F9: chrow = 5'b00000; // '_' r1
                11'h2FA: chrow = 5'b00000; // '_' r2
                11'h2FB: chrow = 5'b00000; // '_' r3
                11'h2FC: chrow = 5'b00000; // '_' r4
                11'h2FD: chrow = 5'b00000; // '_' r5
                11'h2FE: chrow = 5'b11111; // '_' r6
                11'h300: chrow = 5'b01000; // '`' r0
                11'h301: chrow = 5'b00100; // '`' r1
                11'h302: chrow = 5'b00000; // '`' r2
                11'h303: chrow = 5'b00000; // '`' r3
                11'h304: chrow = 5'b00000; // '`' r4
                11'h305: chrow = 5'b00000; // '`' r5
                11'h306: chrow = 5'b00000; // '`' r6
                11'h308: chrow = 5'b00000; // 'a' r0
                11'h309: chrow = 5'b00000; // 'a' r1
                11'h30A: chrow = 5'b01110; // 'a' r2
                11'h30B: chrow = 5'b00001; // 'a' r3
                11'h30C: chrow = 5'b01111; // 'a' r4
                11'h30D: chrow = 5'b10001; // 'a' r5
                11'h30E: chrow = 5'b01111; // 'a' r6
                11'h310: chrow = 5'b10000; // 'b' r0
                11'h311: chrow = 5'b10000; // 'b' r1
                11'h312: chrow = 5'b11110; // 'b' r2
                11'h313: chrow = 5'b10001; // 'b' r3
                11'h314: chrow = 5'b10001; // 'b' r4
                11'h315: chrow = 5'b10001; // 'b' r5
                11'h316: chrow = 5'b11110; // 'b' r6
                11'h318: chrow = 5'b00000; // 'c' r0
                11'h319: chrow = 5'b00000; // 'c' r1
                11'h31A: chrow = 5'b01110; // 'c' r2
                11'h31B: chrow = 5'b10000; // 'c' r3
                11'h31C: chrow = 5'b10000; // 'c' r4
                11'h31D: chrow = 5'b10000; // 'c' r5
                11'h31E: chrow = 5'b01110; // 'c' r6
                11'h320: chrow = 5'b00001; // 'd' r0
                11'h321: chrow = 5'b00001; // 'd' r1
                11'h322: chrow = 5'b01111; // 'd' r2
                11'h323: chrow = 5'b10001; // 'd' r3
                11'h324: chrow = 5'b10001; // 'd' r4
                11'h325: chrow = 5'b10001; // 'd' r5
                11'h326: chrow = 5'b01111; // 'd' r6
                11'h328: chrow = 5'b00000; // 'e' r0
                11'h329: chrow = 5'b00000; // 'e' r1
                11'h32A: chrow = 5'b01110; // 'e' r2
                11'h32B: chrow = 5'b10001; // 'e' r3
                11'h32C: chrow = 5'b11111; // 'e' r4
                11'h32D: chrow = 5'b10000; // 'e' r5
                11'h32E: chrow = 5'b01110; // 'e' r6
                11'h330: chrow = 5'b00110; // 'f' r0
                11'h331: chrow = 5'b01001; // 'f' r1
                11'h332: chrow = 5'b01000; // 'f' r2
                11'h333: chrow = 5'b11100; // 'f' r3
                11'h334: chrow = 5'b01000; // 'f' r4
                11'h335: chrow = 5'b01000; // 'f' r5
                11'h336: chrow = 5'b01000; // 'f' r6
                11'h338: chrow = 5'b00000; // 'g' r0
                11'h339: chrow = 5'b00000; // 'g' r1
                11'h33A: chrow = 5'b01111; // 'g' r2
                11'h33B: chrow = 5'b10001; // 'g' r3
                11'h33C: chrow = 5'b01111; // 'g' r4
                11'h33D: chrow = 5'b00001; // 'g' r5
                11'h33E: chrow = 5'b01110; // 'g' r6
                11'h340: chrow = 5'b10000; // 'h' r0
                11'h341: chrow = 5'b10000; // 'h' r1
                11'h342: chrow = 5'b11110; // 'h' r2
                11'h343: chrow = 5'b10001; // 'h' r3
                11'h344: chrow = 5'b10001; // 'h' r4
                11'h345: chrow = 5'b10001; // 'h' r5
                11'h346: chrow = 5'b10001; // 'h' r6
                11'h348: chrow = 5'b00100; // 'i' r0
                11'h349: chrow = 5'b00000; // 'i' r1
                11'h34A: chrow = 5'b01100; // 'i' r2
                11'h34B: chrow = 5'b00100; // 'i' r3
                11'h34C: chrow = 5'b00100; // 'i' r4
                11'h34D: chrow = 5'b00100; // 'i' r5
                11'h34E: chrow = 5'b01110; // 'i' r6
                11'h350: chrow = 5'b00010; // 'j' r0
                11'h351: chrow = 5'b00000; // 'j' r1
                11'h352: chrow = 5'b00110; // 'j' r2
                11'h353: chrow = 5'b00010; // 'j' r3
                11'h354: chrow = 5'b00010; // 'j' r4
                11'h355: chrow = 5'b10010; // 'j' r5
                11'h356: chrow = 5'b01100; // 'j' r6
                11'h358: chrow = 5'b10000; // 'k' r0
                11'h359: chrow = 5'b10000; // 'k' r1
                11'h35A: chrow = 5'b10010; // 'k' r2
                11'h35B: chrow = 5'b10100; // 'k' r3
                11'h35C: chrow = 5'b11000; // 'k' r4
                11'h35D: chrow = 5'b10100; // 'k' r5
                11'h35E: chrow = 5'b10010; // 'k' r6
                11'h360: chrow = 5'b01100; // 'l' r0
                11'h361: chrow = 5'b00100; // 'l' r1
                11'h362: chrow = 5'b00100; // 'l' r2
                11'h363: chrow = 5'b00100; // 'l' r3
                11'h364: chrow = 5'b00100; // 'l' r4
                11'h365: chrow = 5'b00100; // 'l' r5
                11'h366: chrow = 5'b01110; // 'l' r6
                11'h368: chrow = 5'b00000; // 'm' r0
                11'h369: chrow = 5'b00000; // 'm' r1
                11'h36A: chrow = 5'b11010; // 'm' r2
                11'h36B: chrow = 5'b10101; // 'm' r3
                11'h36C: chrow = 5'b10101; // 'm' r4
                11'h36D: chrow = 5'b10101; // 'm' r5
                11'h36E: chrow = 5'b10101; // 'm' r6
                11'h370: chrow = 5'b00000; // 'n' r0
                11'h371: chrow = 5'b00000; // 'n' r1
                11'h372: chrow = 5'b11110; // 'n' r2
                11'h373: chrow = 5'b10001; // 'n' r3
                11'h374: chrow = 5'b10001; // 'n' r4
                11'h375: chrow = 5'b10001; // 'n' r5
                11'h376: chrow = 5'b10001; // 'n' r6
                11'h378: chrow = 5'b00000; // 'o' r0
                11'h379: chrow = 5'b00000; // 'o' r1
                11'h37A: chrow = 5'b01110; // 'o' r2
                11'h37B: chrow = 5'b10001; // 'o' r3
                11'h37C: chrow = 5'b10001; // 'o' r4
                11'h37D: chrow = 5'b10001; // 'o' r5
                11'h37E: chrow = 5'b01110; // 'o' r6
                11'h380: chrow = 5'b00000; // 'p' r0
                11'h381: chrow = 5'b00000; // 'p' r1
                11'h382: chrow = 5'b11110; // 'p' r2
                11'h383: chrow = 5'b10001; // 'p' r3
                11'h384: chrow = 5'b11110; // 'p' r4
                11'h385: chrow = 5'b10000; // 'p' r5
                11'h386: chrow = 5'b10000; // 'p' r6
                11'h388: chrow = 5'b00000; // 'q' r0
                11'h389: chrow = 5'b00000; // 'q' r1
                11'h38A: chrow = 5'b01111; // 'q' r2
                11'h38B: chrow = 5'b10001; // 'q' r3
                11'h38C: chrow = 5'b01111; // 'q' r4
                11'h38D: chrow = 5'b00001; // 'q' r5
                11'h38E: chrow = 5'b00001; // 'q' r6
                11'h390: chrow = 5'b00000; // 'r' r0
                11'h391: chrow = 5'b00000; // 'r' r1
                11'h392: chrow = 5'b10110; // 'r' r2
                11'h393: chrow = 5'b11001; // 'r' r3
                11'h394: chrow = 5'b10000; // 'r' r4
                11'h395: chrow = 5'b10000; // 'r' r5
                11'h396: chrow = 5'b10000; // 'r' r6
                11'h398: chrow = 5'b00000; // 's' r0
                11'h399: chrow = 5'b00000; // 's' r1
                11'h39A: chrow = 5'b01110; // 's' r2
                11'h39B: chrow = 5'b10000; // 's' r3
                11'h39C: chrow = 5'b01110; // 's' r4
                11'h39D: chrow = 5'b00001; // 's' r5
                11'h39E: chrow = 5'b11110; // 's' r6
                11'h3A0: chrow = 5'b01000; // 't' r0
                11'h3A1: chrow = 5'b01000; // 't' r1
                11'h3A2: chrow = 5'b11100; // 't' r2
                11'h3A3: chrow = 5'b01000; // 't' r3
                11'h3A4: chrow = 5'b01000; // 't' r4
                11'h3A5: chrow = 5'b01001; // 't' r5
                11'h3A6: chrow = 5'b00110; // 't' r6
                11'h3A8: chrow = 5'b00000; // 'u' r0
                11'h3A9: chrow = 5'b00000; // 'u' r1
                11'h3AA: chrow = 5'b10001; // 'u' r2
                11'h3AB: chrow = 5'b10001; // 'u' r3
                11'h3AC: chrow = 5'b10001; // 'u' r4
                11'h3AD: chrow = 5'b10001; // 'u' r5
                11'h3AE: chrow = 5'b01111; // 'u' r6
                11'h3B0: chrow = 5'b00000; // 'v' r0
                11'h3B1: chrow = 5'b00000; // 'v' r1
                11'h3B2: chrow = 5'b10001; // 'v' r2
                11'h3B3: chrow = 5'b10001; // 'v' r3
                11'h3B4: chrow = 5'b10001; // 'v' r4
                11'h3B5: chrow = 5'b01010; // 'v' r5
                11'h3B6: chrow = 5'b00100; // 'v' r6
                11'h3B8: chrow = 5'b00000; // 'w' r0
                11'h3B9: chrow = 5'b00000; // 'w' r1
                11'h3BA: chrow = 5'b10001; // 'w' r2
                11'h3BB: chrow = 5'b10101; // 'w' r3
                11'h3BC: chrow = 5'b10101; // 'w' r4
                11'h3BD: chrow = 5'b10101; // 'w' r5
                11'h3BE: chrow = 5'b01010; // 'w' r6
                11'h3C0: chrow = 5'b00000; // 'x' r0
                11'h3C1: chrow = 5'b00000; // 'x' r1
                11'h3C2: chrow = 5'b10001; // 'x' r2
                11'h3C3: chrow = 5'b01010; // 'x' r3
                11'h3C4: chrow = 5'b00100; // 'x' r4
                11'h3C5: chrow = 5'b01010; // 'x' r5
                11'h3C6: chrow = 5'b10001; // 'x' r6
                11'h3C8: chrow = 5'b00000; // 'y' r0
                11'h3C9: chrow = 5'b00000; // 'y' r1
                11'h3CA: chrow = 5'b10001; // 'y' r2
                11'h3CB: chrow = 5'b10001; // 'y' r3
                11'h3CC: chrow = 5'b01111; // 'y' r4
                11'h3CD: chrow = 5'b00001; // 'y' r5
                11'h3CE: chrow = 5'b01110; // 'y' r6
                11'h3D0: chrow = 5'b00000; // 'z' r0
                11'h3D1: chrow = 5'b00000; // 'z' r1
                11'h3D2: chrow = 5'b11111; // 'z' r2
                11'h3D3: chrow = 5'b00010; // 'z' r3
                11'h3D4: chrow = 5'b00100; // 'z' r4
                11'h3D5: chrow = 5'b01000; // 'z' r5
                11'h3D6: chrow = 5'b11111; // 'z' r6
                11'h3D8: chrow = 5'b00110; // '{' r0
                11'h3D9: chrow = 5'b01000; // '{' r1
                11'h3DA: chrow = 5'b01000; // '{' r2
                11'h3DB: chrow = 5'b11000; // '{' r3
                11'h3DC: chrow = 5'b01000; // '{' r4
                11'h3DD: chrow = 5'b01000; // '{' r5
                11'h3DE: chrow = 5'b00110; // '{' r6
                11'h3E0: chrow = 5'b00100; // '|' r0
                11'h3E1: chrow = 5'b00100; // '|' r1
                11'h3E2: chrow = 5'b00100; // '|' r2
                11'h3E3: chrow = 5'b00100; // '|' r3
                11'h3E4: chrow = 5'b00100; // '|' r4
                11'h3E5: chrow = 5'b00100; // '|' r5
                11'h3E6: chrow = 5'b00100; // '|' r6
                11'h3E8: chrow = 5'b01100; // '}' r0
                11'h3E9: chrow = 5'b00010; // '}' r1
                11'h3EA: chrow = 5'b00010; // '}' r2
                11'h3EB: chrow = 5'b00011; // '}' r3
                11'h3EC: chrow = 5'b00010; // '}' r4
                11'h3ED: chrow = 5'b00010; // '}' r5
                11'h3EE: chrow = 5'b01100; // '}' r6
                11'h3F0: chrow = 5'b00000; // '~' r0
                11'h3F1: chrow = 5'b00000; // '~' r1
                11'h3F2: chrow = 5'b01100; // '~' r2
                11'h3F3: chrow = 5'b10010; // '~' r3
                11'h3F4: chrow = 5'b01100; // '~' r4
                11'h3F5: chrow = 5'b00000; // '~' r5
                11'h3F6: chrow = 5'b00000; // '~' r6
                default: chrow = 5'b00000;
            endcase
        end
    endfunction

    wire [4:0] bits = (ch == 8'h00) ? 5'b00000 : chrow(ch, py);
    wire       in_col = (px >= 3'd1) && (px <= 3'd5) && (py <= 3'd6);
    wire       gp = in_col && bits[5'd5 - {2'b00, px}];

    wire [7:0] bg_r = 8'h08, bg_g = 8'h10, bg_b = 8'h20;
    assign hit = in_hud;
    assign r = !in_hud ? 8'd0 :
               is_bar  ? bar_rgb[23:16] :
               gp      ? 8'hF0 : bg_r;
    assign g = !in_hud ? 8'd0 :
               is_bar  ? bar_rgb[15:8] :
               gp      ? 8'hF0 : bg_g;
    assign b = !in_hud ? 8'd0 :
               is_bar  ? bar_rgb[7:0] :
               gp      ? 8'hF0 : bg_b;
endmodule
