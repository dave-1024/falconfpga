// tb_ddr3_fb.v - iverilog TB for falcon_ddr3_fb: decoder pixels -> PAD lane4 -> lane5 FIFO
// -> HDMI, line-doubled, 12-bit unpacked. Silicon lane4 drops first 2 beats.
`timescale 1ns/1ps


module tb_ddr3_fb;
    localparam [31:0] FB = 32'h0400_0000;
    localparam integer NL = 8;          // native lines
    localparam [9:0] VTOP = 10'd40;
    localparam [9:0] VBOT = 10'd56;     // 8 native * 2 (vdbl) = 16 HDMI rows
    localparam integer NMEM = 256 * 20; // plenty (8*320=2560 words? 8*320=2560)
    // 8 lines * 320 words = 2560
    localparam integer MWORDS = 8 * 320 + 16;

    reg rw = 0, pix = 0, c32 = 0;
    always #10  rw  = ~rw;      // 50 MHz
    always #20  pix = ~pix;     // 25 MHz
    always #15.625 c32 = ~c32;  // 32 MHz

    reg [9:0] cx = 10'd0, cy = 10'd0;
    always @(posedge pix) begin
        if (cx == 10'd799) begin
            cx <= 10'd0;
            cy <= (cy == 10'd524) ? 10'd0 : (cy + 10'd1);
        end else cx <= cx + 10'd1;
    end

    reg [31:0] mem [0:MWORDS-1];
    integer mi;
    initial for (mi = 0; mi < MWORDS; mi = mi + 1) mem[mi] = 32'hDEAD_BEEF;
    function integer WIX; input [31:0] a; WIX = (a - FB) >> 2; endfunction
    function [31:0] rd; input [31:0] a; begin
        if (WIX(a) >= 0 && WIX(a) < MWORDS) rd = mem[WIX(a)];
        else rd = 32'hEEEE_EEEE;
    end endfunction

    wire [31:0] a5; wire go5, en5; wire [7:0] bc5;
    reg rdy5 = 0, val5 = 0; reg [31:0] d5, ra5;
    integer left5 = 0, lat5 = 0;
    always @(posedge rw) begin
        val5 <= 0;
        if (go5) begin ra5 <= a5; left5 <= bc5; lat5 <= 6; rdy5 <= 0; end
        else if (lat5 > 0) begin lat5 <= lat5 - 1; if (lat5 == 1) rdy5 <= 1; end
        else if (en5 && left5 > 0) begin
            val5 <= 1; d5 <= rd(ra5); ra5 <= ra5 + 4; left5 <= left5 - 1; rdy5 <= 0;
        end
    end

    wire [31:0] a4, d4; wire [3:0] m4; wire en4, go4; wire [7:0] bc4;
    reg wait4 = 0, done4 = 0;
    reg [31:0] wa4; integer dcnt = 0, bj = 0;
    task wr; input [31:0] a; input [31:0] dd; integer idx, kk; begin
        idx = WIX(a);
        if (idx >= 0 && idx < MWORDS) begin
            for (kk = 0; kk < 4; kk = kk + 1)
                if (!m4[kk]) mem[idx][kk*8 +: 8] = dd[kk*8 +: 8];
        end
    end endtask
    always @(posedge rw) begin
        done4 <= 0;
        wait4 <= ($random % 4) == 0;
        if (go4 && !(en4 && !wait4)) begin wa4 <= a4; bj = 0; end
        if (en4 && !wait4) begin
            if (go4) bj = 0;
            if (bj >= 2) wr(wa4, d4);
            if (bj >= 2) wa4 <= wa4 + 4;
            if (go4) wa4 <= a4;
            if (go4 && bj >= 2) wa4 <= a4 + 4;
            bj = bj + 1;
            dcnt <= 10;
        end else if (dcnt > 0) begin
            dcnt <= dcnt - 1;
            if (dcnt == 1) done4 <= 1;
        end
    end

    // Gold: unique 12-bit colour per (x,y): {y[3:0], x[7:4], x[3:0]}
    function [11:0] GP; input [9:0] x, y; GP = {y[3:0], x[7:4], x[3:0]}; endfunction

    reg start = 0, fb_on = 1, vdbl = 1, pix_we = 0;
    reg [9:0] pix_x = 0, pix_line = 0;
    reg [11:0] pix_d = 0;
    wire [7:0] ro, go, bo;

    falcon_ddr3_fb #(.FB(FB), .DLYB(4)) u (
        .clk(rw), .start_a(start),
        .addr_lane5(a5), .rd_go_lane5(go5), .rd_en_lane5(en5), .burstcount_lane5(bc5),
        .rd_rdy_lane5(rdy5), .rd_valid_lane5(val5), .rd_data_lane5(d5),
        .addr_lane4(a4), .wr_mask_lane4(m4), .wr_data_lane4(d4), .wr_en_lane4(en4),
        .wr_go_lane4(go4), .burstcount_lane4(bc4), .wr_wait_lane4(wait4), .wr_done_lane4(done4),
        .clk_32(c32), .pix_we(pix_we), .pix_x(pix_x), .pix_d(pix_d), .pix_line(pix_line),
        .fb_on(fb_on), .vtop(VTOP), .vbot(VBOT), .vdbl(vdbl),
        .clk_pixel(pix), .cx(cx), .cy(cy),
        .r_in(8'h12), .g_in(8'h34), .b_in(8'h56),
        .r_out(ro), .g_out(go), .b_out(bo)
    );

    // Drive one native line (640 pixels) on clk_32
    task write_line; input [9:0] ly; integer x; begin
        for (x = 0; x < 640; x = x + 1) begin
            @(posedge c32);
            pix_we   <= 1'b1;
            pix_x    <= x[9:0];
            pix_line <= ly;
            pix_d    <= GP(x[9:0], ly);
        end
        @(posedge c32);
        pix_we <= 1'b0;
    end endtask

    integer errors, seen, exp_uf, frames, x, y, ny;
    reg [11:0] g;
    initial begin
        errors = 0; seen = 0;
        #200;
        start = 1;
        // write 8 native lines (window is vtop..vbot-1, vdbl => 8 native)
        for (y = 0; y < 8; y = y + 1) write_line(y[9:0]);
        // wait until magic D312 and vid_ready appear in HUD w0, or timeout
        begin : wait_rdy
            integer t;
            for (t = 0; t < 800000; t = t + 1) begin
                @(posedge pix);
                if (u.vid_ready) disable wait_rdy;
            end
            $display("FAIL: timeout waiting for vid_ready");
            errors = errors + 1;
        end
        $display("ready uf=%0d l5=%0d l4=%0d", u.uf_cnt, u.l5_tmo, u.l4_tmo);
        $display("mem0=%h mem1=%h mem2=%h mem3=%h mem4=%h mem5=%h mem8=%h mem16=%h",
                 mem[0], mem[1], mem[2], mem[3], mem[4], mem[5], mem[8], mem[16]);

        // Sample a few frames of the picture window
        for (frames = 0; frames < 2; frames = frames + 1) begin
            @(posedge pix);
            while (!(cx == 10'd0 && cy == VTOP)) @(posedge pix);
            for (y = VTOP; y < VBOT; y = y + 1) begin
                ny = (y - VTOP) >> 1; // vdbl
                for (x = 0; x < 640; x = x + 1) begin
                    begin : waitpix
                        @(posedge pix); #1;
                        while (cx !== x[9:0] || cy !== y[9:0]) begin @(posedge pix); #1; end
                    end
                    g = GP(x[9:0], ny[9:0]);
                    if (frames == 0 && y == VTOP && x < 16)
                        $display("pix x=%0d cy=%0d cx=%0d rgb=%02h%02h%02h exp=%03h",
                                 x, cy, cx, ro, go, bo, g);
                    if (ro !== {g[11:8], g[11:8]} ||
                        go !== {g[7:4],  g[7:4]}  ||
                        bo !== {g[3:0],  g[3:0]}) begin
                        if (errors < 16)
                            $display("MIS x=%0d y=%0d ny=%0d got %02h%02h%02h exp %02h%02h%02h",
                                     x, y, ny, ro, go, bo,
                                     {g[11:8],g[11:8]}, {g[7:4],g[7:4]}, {g[3:0],g[3:0]});
                        errors = errors + 1;
                    end else seen = seen + 1;
                end
            end
            // outside the window: passthrough
            @(posedge pix);
            while (!(cx == 10'd10 && cy == 10'd10)) @(posedge pix);
            @(negedge pix);
            if (ro !== 8'h12 || go !== 8'h34 || bo !== 8'h56) begin
                $display("FAIL passthrough at y=10: %02h%02h%02h", ro, go, bo);
                errors = errors + 1;
            end
        end

        exp_uf = u.uf_cnt;
        $display("checked %0d pixels, errors=%0d, uf=%0d, l5_tmo=%0d l4_tmo=%0d",
                 seen, errors, exp_uf, u.l5_tmo, u.l4_tmo);
        if (errors == 0 && seen > 1000 && exp_uf == 0)
            $display("PASS");
        else
            $display("FAIL");
        $finish;
    end

    // safety timeout
    initial begin
        #80_000_000;
        $display("FAIL timeout");
        $finish;
    end
endmodule
