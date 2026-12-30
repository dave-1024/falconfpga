// falcon_osd_hdmi.v - the FPGA-Companion OSD + WinUAE-style drive activity lights on the Falcon HDMI output.
// Same SPI protocol as osd_u8g2.v / st_helper_osd.v (OSD target: cmd 1 = show/hide, cmd 2 = tile data, 1 KB
// 128x64 1-bpp buffer, u8g2 tile layout). Written in clk32 by mcu_spi, read in clk_pixel (25.2 MHz) from the
// 640x480 hdmi_640 beam (cx, cy). 4x scale -> 512x256 box centred: x 64..575, y 112..367; 2 px border, shadow.
// Dual-clock buffer (inferred SDP BSRAM); the enable bit crosses with a 2-flop sync (quasi-static).
//
// Drive activity lights: three WinUAE-style bottom-left tiles (F = floppy, I = IDE, S = SCSI) at
// x = 8..87, y = 462..475 (inside the bottom border of 400-line / 50 Hz modes, bottom-left corner of 480-line
// modes). Green on read, red on write, ~167 ms hold timer (10 HDMI frames at 60 Hz). On by default; can be
// switched off via F12 -> Settings -> Drive LEDs (sysctrl option L).
module falcon_osd_hdmi (
    input            clk,            // clk32 (mcu_spi + drive activity strobes)
    input            reset,
    input            data_in_strobe,
    input            data_in_start,
    input      [7:0] data_in,
    input            drv_led_en,     // clk32: sysctrl option L (1 = on, default)
    input            fdd_rd, fdd_wr, // clk32: floppy read/write activity
    input            ide_rd, ide_wr, // clk32: IDE read/write activity
    input            scsi_rd, scsi_wr, // clk32: SCSI read/write activity
    input            clk_pixel,
    input      [9:0] cx, cy,          // hdmi_640 beam (the pixel being sent with rgb_in)
    input      [7:0] r_in, g_in, b_in,
    output reg [7:0] r_out, g_out, b_out
);
    reg       enabled = 1'b0;
    reg [7:0] buffer [0:1023];
    reg [9:0] data_cnt;
    reg [7:0] command;
    reg       data_addr_state;
    always @(posedge clk) begin
        if (reset) enabled <= 1'b0;
        else if (data_in_strobe) begin
            if (data_in_start) begin command <= data_in; data_addr_state <= 1'b1; data_cnt <= 10'd0; end
            else begin
                data_addr_state <= 1'b0;
                if (command == 8'd1 && data_addr_state) enabled <= data_in[0];
                if (command == 8'd2) begin
                    if (data_addr_state) data_cnt <= { data_in[6:0], 3'b000 };
                    else begin buffer[data_cnt] <= data_in; data_cnt <= data_cnt + 10'd1; end
                end
            end
        end
    end

    // Stretch each clk32 activity strobe to >= 3 clk32 cycles (93.75 ns > 2 * T_clk_pixel)
    // so even a 1-cycle clk32 pulse is guaranteed to be captured in clk_pixel (25.2 MHz).
    wire [5:0] act_in = { scsi_wr, scsi_rd, ide_wr, ide_rd, fdd_wr, fdd_rd };
    reg  [5:0] act_d0 = 6'd0, act_d1 = 6'd0, act_str = 6'd0;
    always @(posedge clk) begin
        if (reset) begin
            act_d0 <= 6'd0; act_d1 <= 6'd0; act_str <= 6'd0;
        end else begin
            act_d0  <= act_in;
            act_d1  <= act_d0;
            act_str <= act_in | act_d0 | act_d1;
        end
    end

    // CDC into clk_pixel (25.2 MHz)
    reg [1:0] en_s = 2'b00;
    reg [1:0] drv_en_s = 2'b11;
    reg [5:0] act_s0 = 6'd0, act_s1 = 6'd0;
    always @(posedge clk_pixel) begin
        en_s     <= { en_s[0], enabled };
        drv_en_s <= { drv_en_s[0], drv_led_en };
        act_s0   <= act_str;
        act_s1   <= act_s0;
    end

    // Per-drive hold timers: 10 frames @ 60 Hz = ~167 ms
    localparam [3:0] HOLD_FRAMES = 4'd10;
    wire frame_tick = (cx == 10'd0) && (cy == 10'd480);
    reg [3:0] fdd_cnt = 4'd0, ide_cnt = 4'd0, scsi_cnt = 4'd0;
    reg       fdd_is_wr = 1'b0, ide_is_wr = 1'b0, scsi_is_wr = 1'b0;
    always @(posedge clk_pixel) begin
        if (act_s1[1])      begin fdd_cnt  <= HOLD_FRAMES; fdd_is_wr  <= 1'b1; end
        else if (act_s1[0]) begin fdd_cnt  <= HOLD_FRAMES; fdd_is_wr  <= 1'b0; end
        else if (frame_tick && fdd_cnt != 4'd0) fdd_cnt <= fdd_cnt - 4'd1;

        if (act_s1[3])      begin ide_cnt  <= HOLD_FRAMES; ide_is_wr  <= 1'b1; end
        else if (act_s1[2]) begin ide_cnt  <= HOLD_FRAMES; ide_is_wr  <= 1'b0; end
        else if (frame_tick && ide_cnt != 4'd0) ide_cnt <= ide_cnt - 4'd1;

        if (act_s1[5])      begin scsi_cnt <= HOLD_FRAMES; scsi_is_wr <= 1'b1; end
        else if (act_s1[4]) begin scsi_cnt <= HOLD_FRAMES; scsi_is_wr <= 1'b0; end
        else if (frame_tick && scsi_cnt != 4'd0) scsi_cnt <= scsi_cnt - 4'd1;
    end

    // Helper OSD box geometry (registered for cxn = cx + 1 -> aligned with cx)
    localparam [9:0] X0 = 10'd64, Y0 = 10'd112, W = 10'd512, H = 10'd256, B = 10'd8, S = 10'd16;
    wire [9:0] cxn = cx + 10'd1;                 // terms for the NEXT pixel, registered -> aligned with cx
    wire [9:0] xo = cxn - X0, yo = cy - Y0;
    wire act  = (cxn >= X0 - B) && (cxn < X0 + W + B) && (cy >= Y0 - B) && (cy < Y0 + H + B);
    wire tact = (cxn >= X0) && (cxn < X0 + W) && (cy >= Y0) && (cy < Y0 + H);
    wire sact = (cxn >= X0 - B + S) && (cxn < X0 + W + B + S) && (cy >= Y0 - B + S) && (cy < Y0 + H + B + S);

    // WinUAE-style bottom-left drive activity tiles (24x14 px each, 4 px gap, 4 px from bottom):
    //   F (Floppy): x = 8..31,  y = 462..475
    //   I (IDE):    x = 36..59, y = 462..475
    //   S (SCSI):   x = 64..87, y = 462..475
    localparam [9:0] LED_Y0 = 10'd462, LED_H = 10'd14;
    wire led_y_hit = (cy >= LED_Y0) && (cy < LED_Y0 + LED_H);
    wire [9:0] ly_full = cy - LED_Y0;
    wire [3:0] ly_w = ly_full[3:0];
    wire hit_fdd  = led_y_hit && (cxn >= 10'd8)  && (cxn < 10'd32);
    wire hit_ide  = led_y_hit && (cxn >= 10'd36) && (cxn < 10'd60);
    wire hit_scsi = led_y_hit && (cxn >= 10'd64) && (cxn < 10'd88);
    wire led_any  = drv_en_s[1] && (hit_fdd || hit_ide || hit_scsi);
    wire [9:0] lx_full = hit_fdd ? (cxn - 10'd8) : hit_ide ? (cxn - 10'd36) : (cxn - 10'd64);
    wire [4:0] lx = lx_full[4:0]; // 0..23
    wire led_border = (lx == 5'd0) || (lx == 5'd23) || (ly_w == 4'd0) || (ly_w == 4'd13);

    // 3x5 glyph scaled 2x -> 6x10 px, centred at lx = 9..14, ly = 2..11
    wire in_glyph = (lx >= 5'd9) && (lx < 5'd15) && (ly_w >= 4'd2) && (ly_w < 4'd12);
    wire [4:0] gx_sub = lx - 5'd9;
    wire [3:0] gy_sub = ly_w - 4'd2;
    wire [1:0] gx = gx_sub[2:1]; // 0..2 (left to right)
    wire [2:0] gy = gy_sub[3:1]; // 0..4 (top to bottom)
    reg [2:0] glyph_row;
    always @* begin
        glyph_row = 3'b000;
        if (hit_fdd) begin
            case (gy) // 'F'
                3'd0: glyph_row = 3'b111;
                3'd1: glyph_row = 3'b100;
                3'd2: glyph_row = 3'b110;
                3'd3: glyph_row = 3'b100;
                3'd4: glyph_row = 3'b100;
                default: glyph_row = 3'b000;
            endcase
        end else if (hit_ide) begin
            case (gy) // 'I'
                3'd0: glyph_row = 3'b111;
                3'd1: glyph_row = 3'b010;
                3'd2: glyph_row = 3'b010;
                3'd3: glyph_row = 3'b010;
                3'd4: glyph_row = 3'b111;
                default: glyph_row = 3'b000;
            endcase
        end else begin
            case (gy) // 'S'
                3'd0: glyph_row = 3'b111;
                3'd1: glyph_row = 3'b100;
                3'd2: glyph_row = 3'b111;
                3'd3: glyph_row = 3'b001;
                3'd4: glyph_row = 3'b111;
                default: glyph_row = 3'b000;
            endcase
        end
    end
    wire glyph_on = in_glyph && ((gx == 2'd0) ? glyph_row[2] : (gx == 2'd1) ? glyph_row[1] : glyph_row[0]);
    wire cur_active = hit_fdd ? (fdd_cnt != 4'd0) : hit_ide ? (ide_cnt != 4'd0) : (scsi_cnt != 4'd0);
    wire cur_is_wr  = hit_fdd ? fdd_is_wr         : hit_ide ? ide_is_wr         : scsi_is_wr;

    reg [2:0] led_pix_next;
    always @* begin
        if (!led_any)         led_pix_next = 3'd0; // transparent
        else if (led_border)  led_pix_next = 3'd1; // border
        else if (!cur_active) led_pix_next = glyph_on ? 3'd3 : 3'd2; // idle glyph / fill
        else if (!cur_is_wr)  led_pix_next = glyph_on ? 3'd5 : 3'd4; // read glyph / green fill
        else                  led_pix_next = glyph_on ? 3'd7 : 3'd6; // write glyph / red fill
    end

    // one-clock buffer read & LED classification for the next pixel; picture rgb is mixed live (no added latency)
    reg [7:0] byte_q; reg [2:0] bit_q; reg act_q, tact_q, sact_q;
    reg [2:0] led_pix_q = 3'd0;
    wire [7:0] r_q = r_in, g_q = g_in, b_q = b_in;
    always @(posedge clk_pixel) begin
        byte_q    <= buffer[{ yo[7:5], xo[8:2] }];      // row = yo/4 (0..63): tile row yo[7:5], bit yo[4:2]
        bit_q     <= yo[4:2];
        act_q     <= act; tact_q <= tact; sact_q <= sact;
        led_pix_q <= led_pix_next;
    end
    wire pix = tact_q && byte_q[bit_q];
    always @* begin
        if (en_s[1] && (act_q || sact_q)) begin
            if (pix) begin r_out = 8'hFF; g_out = 8'hFF; b_out = 8'hFF; end
            else if (act_q) begin r_out = { 2'b00, r_q[7:2] }; g_out = { 2'b01, g_q[7:2] }; b_out = { 2'b00, b_q[7:2] }; end
            else begin r_out = { 1'b0, r_q[7:1] }; g_out = { 1'b0, g_q[7:1] }; b_out = { 1'b0, b_q[7:1] }; end
        end else begin
            case (led_pix_q)
                3'd1: begin r_out = 8'h48; g_out = 8'h48; b_out = 8'h48; end // tile border
                3'd2: begin r_out = 8'h18; g_out = 8'h18; b_out = 8'h18; end // idle background
                3'd3: begin r_out = 8'h80; g_out = 8'h80; b_out = 8'h80; end // idle letter
                3'd4: begin r_out = 8'h18; g_out = 8'hE8; b_out = 8'h30; end // read: bright green
                3'd5: begin r_out = 8'h08; g_out = 8'h20; b_out = 8'h08; end // read letter: dark
                3'd6: begin r_out = 8'hF0; g_out = 8'h20; b_out = 8'h20; end // write: bright red
                3'd7: begin r_out = 8'hFF; g_out = 8'hFF; b_out = 8'hFF; end // write letter: white
                default: begin r_out = r_q; g_out = g_q; b_out = b_q; end    // pass-through
            endcase
        end
    end
endmodule
