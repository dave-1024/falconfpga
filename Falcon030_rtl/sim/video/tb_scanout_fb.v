// tb_scanout_fb.v - iverilog check of the scanout -> DDR3 frame-buffer pixel stream (fb_we_o/fb_x_o/fb_d_o).
// RGB-monitor mode (use_fb, height 200), ST low 4 planes, hdbl. Random plane words. Every column 0..639 of each native
// line must be written exactly once with the reference decode (ST palette strot4 + nibble replicate).
// F2 board run found a stripe every 32 HDMI columns: fb_x_o was combinational from dcol_w, one clock ahead of the
// registered rgb_we/rgb_wd, so each column got its left neighbour and the group's first column was never written.
// Run: iverilog -g2012 -o /tmp/tsfb.vvp sim/video/tb_scanout_fb.v hdl/video/falcon_scanout.v hdl/video/falcon_sdp_ram.v && vvp /tmp/tsfb.vvp
`timescale 1ns/1ps
module tb_scanout_fb;
    parameter integer PLANES = 4;
    parameter integer HDBL   = 1;
    localparam integer LB = HDBL ? PLANES * 40 : PLANES * 80;   // bytes per native line
    reg clk_32 = 0, clk_pixel = 0, reset = 1;
    always #15.625 clk_32 = ~clk_32;
    always #19.841 clk_pixel = ~clk_pixel;

    reg [15:0] mem [0:8191];
    integer i;
    initial for (i = 0; i < 8192; i = i + 1) mem[i] = $random;

    wire ram_req, ram_rd2; wire [23:1] ram_a;
    reg ram_ack = 0; reg [15:0] ram_q = 0, ram_q2 = 0;
    always @(posedge clk_32) begin
        if (ram_req && !ram_ack) begin
            ram_q <= mem[ram_a[13:1]]; ram_q2 <= mem[ram_a[13:1] + 13'd1]; ram_ack <= 1'b1;
        end else if (!ram_req) ram_ack <= 1'b0;
    end

    reg stpal_we = 0; reg [3:0] stpal_wa = 0; reg [11:0] stpal_wd = 0;
    reg [11:0] pal [0:15];
    reg [17:0] fp [0:255];
    reg fpal_we = 0; reg [7:0] fpal_wa = 0; reg [17:0] fpal_wd = 0;
    reg nat_go = 0; reg [9:0] nat_line = 0;
    wire fb_we; wire [9:0] fb_x, fb_line; wire [23:0] fb_d; wire [9:0] cx, cy;

    falcon_scanout dut (
        .clk_32(clk_32), .clk_pixel(clk_pixel), .reset(reset),
        .fb_base(24'h000000), .planes(PLANES[3:0]), .st_shifter(1'b1), .hdbl(HDBL[0]), .vdbl(1'b1),
        .height(10'd200), .linebytes(LB[11:0]),
        .use_fb(1'b1), .nat_go(nat_go), .nat_line(nat_line),
        .stpal_we(stpal_we), .stpal_wa(stpal_wa), .stpal_wd(stpal_wd),
        .fpal_we(fpal_we), .fpal_wa(fpal_wa), .fpal_wd(fpal_wd),
        .ram_req(ram_req), .ram_rd2(ram_rd2), .ram_a(ram_a),
        .ram_ack(ram_ack), .ram_q(ram_q), .ram_q2(ram_q2),
        .cx(cx), .cy(cy), .hsync(), .vsync(), .de(),
        .vr(), .vg(), .vb(), .vbl(), .hbl(), .tb_de(), .vcount(), .underrun(),
        .vtop_o(), .vbot_o(), .fs_tgl(),
        .fb_we_o(fb_we), .fb_x_o(fb_x), .fb_d_o(fb_d), .fb_line_o(fb_line), .fb_on_o(), .fb_hdmi_o(),
        .dbg_pal(), .dbg_probe(), .dbg_probe_a()
    );

    function [3:0] strot4; input [3:0] n; strot4 = {n[2:0], n[3]}; endfunction
    function [23:0] REF; input integer line, x; integer nx, g, pk, p, idx; reg [11:0] c; begin
        nx = HDBL ? x / 2 : x; g = nx / 16; pk = nx % 16; idx = 0;
        for (p = 0; p < PLANES; p = p + 1) idx = idx | (mem[(line * LB / 2) + g * PLANES + p][15 - pk] << p);
        c = pal[idx[3:0]];
        if (PLANES == 8) REF = {fp[idx][17:12], fp[idx][17:16], fp[idx][11:6], fp[idx][11:10], fp[idx][5:0], fp[idx][5:4]};
        else REF = {strot4(c[11:8]), strot4(c[11:8]), strot4(c[7:4]), strot4(c[7:4]), strot4(c[3:0]), strot4(c[3:0])};
    end endfunction

    integer cnt [0:639];
    reg [23:0] got [0:639];
    always @(posedge clk_32) if (fb_we) begin cnt[fb_x] = cnt[fb_x] + 1; got[fb_x] = fb_d; end

    integer ln, x, errors, k;
    initial begin
        errors = 0;
        #200 reset = 0;
        for (k = 0; k < 16; k = k + 1) begin
            pal[k] = $random;
            @(posedge clk_32); stpal_we <= 1; stpal_wa <= k[3:0]; stpal_wd <= pal[k];
            @(posedge clk_32); stpal_we <= 0;
        end
        for (k = 0; k < 256; k = k + 1) begin
            fp[k] = $random;
            @(posedge clk_32); fpal_we <= 1; fpal_wa <= k[7:0]; fpal_wd <= fp[k];
            @(posedge clk_32); fpal_we <= 0;
        end
        repeat (8) @(posedge clk_32);
        for (ln = 0; ln < 4; ln = ln + 1) begin
            for (x = 0; x < 640; x = x + 1) cnt[x] = 0;
            @(posedge clk_32); nat_go <= 1; nat_line <= ln[9:0];
            @(posedge clk_32); nat_go <= 0;
            repeat (PLANES == 8 ? 4000 : 2040) @(posedge clk_32);   // 8 planes: correctness only (too slow for a 64 us line today)
            for (x = 0; x < 640; x = x + 1) begin
                if (cnt[x] != 1 || got[x] !== REF(ln, x)) begin
                    if (errors < 12) $display("line %0d x %0d: writes %0d got %06h exp %06h", ln, x, cnt[x], got[x], REF(ln, x));
                    errors = errors + 1;
                end
            end
        end
        $display("checked 4 lines x 640, errors=%0d", errors);
        if (errors == 0) $display("PASS"); else $display("FAIL");
        $finish;
    end
endmodule
