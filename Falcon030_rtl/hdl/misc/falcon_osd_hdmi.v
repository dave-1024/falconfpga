// falcon_osd_hdmi.v - BLI-24 PROPOSAL (not built): the FPGA-Companion OSD on the Falcon core's HDMI output.
// Same SPI protocol as osd_u8g2.v / st_helper_osd.v (OSD target: cmd 1 = show/hide, cmd 2 = tile data, 1 KB
// 128x64 1-bpp buffer, u8g2 tile layout). Written in clk32 by mcu_spi, read in clk_pixel (25.2 MHz) from the
// 640x480 hdmi_640 beam (cx, cy). 4x scale -> 512x256 box centred: x 64..575, y 112..367; 2 px border, shadow.
// Dual-clock buffer (inferred SDP BSRAM); the enable bit crosses with a 2-flop sync (quasi-static).
module falcon_osd_hdmi (
    input            clk,            // clk32 (mcu_spi)
    input            reset,
    input            data_in_strobe,
    input            data_in_start,
    input      [7:0] data_in,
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

    reg [1:0] en_s = 2'b00;
    always @(posedge clk_pixel) en_s <= { en_s[0], enabled };

    localparam [9:0] X0 = 10'd64, Y0 = 10'd112, W = 10'd512, H = 10'd256, B = 10'd8, S = 10'd16;
    wire [9:0] cxn = cx + 10'd1;                 // terms for the NEXT pixel, registered -> aligned with cx
    wire [9:0] xo = cxn - X0, yo = cy - Y0;
    wire act  = (cxn >= X0 - B) && (cxn < X0 + W + B) && (cy >= Y0 - B) && (cy < Y0 + H + B);
    wire tact = (cxn >= X0) && (cxn < X0 + W) && (cy >= Y0) && (cy < Y0 + H);
    wire sact = (cxn >= X0 - B + S) && (cxn < X0 + W + B + S) && (cy >= Y0 - B + S) && (cy < Y0 + H + B + S);

    // one-clock buffer read for the next pixel; the picture rgb is mixed live (no added latency)
    reg [7:0] byte_q; reg [2:0] bit_q; reg act_q, tact_q, sact_q;
    wire [7:0] r_q = r_in, g_q = g_in, b_q = b_in;
    always @(posedge clk_pixel) begin
        byte_q <= buffer[{ yo[7:5], xo[8:2] }];      // row = yo/4 (0..63): tile row yo[7:5], bit yo[4:2]
        bit_q  <= yo[4:2];
        act_q <= act; tact_q <= tact; sact_q <= sact;
    end
    wire pix = tact_q && byte_q[bit_q];
    always @* begin
        if (!en_s[1] || !(act_q || sact_q)) begin r_out = r_q; g_out = g_q; b_out = b_q; end
        else if (pix) begin r_out = 8'hFF; g_out = 8'hFF; b_out = 8'hFF; end
        else if (act_q) begin r_out = { 2'b00, r_q[7:2] }; g_out = { 2'b01, g_q[7:2] }; b_out = { 2'b00, b_q[7:2] }; end
        else begin r_out = { 1'b0, r_q[7:1] }; g_out = { 1'b0, g_q[7:1] }; b_out = { 1'b0, b_q[7:1] }; end
    end
endmodule
