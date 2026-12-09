// tb_ddr3_fb.v - iverilog TB for falcon_ddr3_fb F2 (modes branch):
// 24-bit pixels, 1 pixel per DDR3 word, native-line FIFO tags, triple buffer.
// A native writer produces frames of NL lines every NAT_PERIOD (50 Hz-like)
// while HDMI runs at 60 Hz. Every HDMI frame must show exact 24-bit pixels and,
// with TRIPLE=1, ONE native frame id on every row (no tear); ids never go back.
// Silicon lane4 model drops the first 2 beats of each burst (PAD).
`timescale 1ns/1ps
module tb_ddr3_fb;
    parameter integer TRIPLE = 1;
    parameter integer VDBL   = 1;
    parameter integer VQUAD  = 0;          // BLI-77: 4 HDMI rows per native line (RGB native line doubling)
    parameter integer NHF    = 5;          // HDMI frames to check
    localparam [31:0] FB = 32'h0400_0000;
    localparam integer NL = 8;             // native lines
    localparam [9:0] VTOP = 10'd40;
    localparam [9:0] VBOT = VTOP + (VQUAD ? 4*NL : VDBL ? 2*NL : NL);
    localparam integer RW = 16384;         // words per buffer region in the model
    localparam integer MWORDS = 3 * RW;
    localparam real NAT_PERIOD = 20_000_000.0;   // 20 ms native frame (ns)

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
    function integer WIX; input [31:0] a; reg [31:0] o; begin
        o = a - FB;
        if (o[31:22] > 2 || o[21:0] >= RW*4) WIX = -1;
        else WIX = o[31:22] * RW + (o[21:0] >> 2);
    end endfunction
    function [31:0] rd; input [31:0] a; begin
        if (WIX(a) >= 0) rd = mem[WIX(a)];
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
    reg [31:0] wa4; integer dcnt = 0, bj = 0, badw = 0;
    task wr; input [31:0] a; input [31:0] dd; integer idx, kk; begin
        idx = WIX(a);
        if (idx >= 0) begin
            for (kk = 0; kk < 4; kk = kk + 1)
                if (!m4[kk]) mem[idx][kk*8 +: 8] = dd[kk*8 +: 8];
        end else badw = badw + 1;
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

    // Gold: 24-bit, unique per (fid, y, x), all 8 bits of each channel used
    function [23:0] GP; input [7:0] fid; input [9:0] x, y;
        GP = {fid[3:0], y[3:0], x[9:2], x[1:0], ~x[7:2]};
    endfunction

    reg start = 0, fb_on = 1, pix_we = 0;
    reg [9:0] pix_x = 0, pix_line = 0;
    reg [23:0] pix_d = 0;
    wire [7:0] ro, go, bo;

    falcon_ddr3_fb #(.FB(FB), .TRIPLE(TRIPLE), .DLYB(4)) u (
        .clk(rw), .start_a(start),
        .addr_lane5(a5), .rd_go_lane5(go5), .rd_en_lane5(en5), .burstcount_lane5(bc5),
        .rd_rdy_lane5(rdy5), .rd_valid_lane5(val5), .rd_data_lane5(d5),
        .addr_lane4(a4), .wr_mask_lane4(m4), .wr_data_lane4(d4), .wr_en_lane4(en4),
        .wr_go_lane4(go4), .burstcount_lane4(bc4), .wr_wait_lane4(wait4), .wr_done_lane4(done4),
        .clk_32(c32), .pix_we(pix_we), .pix_x(pix_x), .pix_d(pix_d), .pix_line(pix_line),
        .fb_on(fb_on), .vtop(VTOP), .vbot(VBOT), .vdbl(VDBL[0]), .vquad(VQUAD[0]),
        .clk_pixel(pix), .cx(cx), .cy(cy),
        .r_in(8'h12), .g_in(8'h34), .b_in(8'h56),
        .r_out(ro), .g_out(go), .b_out(bo)
    );

    task write_line; input [7:0] fid; input [9:0] ly; integer x; begin
        for (x = 0; x < 640; x = x + 1) begin
            @(posedge c32);
            pix_we   <= 1'b1;
            pix_x    <= x[9:0];
            pix_line <= ly;
            pix_d    <= GP(fid, x[9:0], ly);
        end
        @(posedge c32);
        pix_we <= 1'b0;
    end endtask

    // Native writer: frame fid (TRIPLE=0: always fid 1, a static picture)
    reg [7:0] nfid = 8'd1;
    integer ln;
    real t0;
    initial begin
        #200;
        start = 1;
        forever begin
            t0 = $realtime;
            for (ln = 0; ln < NL; ln = ln + 1) begin
                write_line(nfid, ln[9:0]);
                #44000;                     // rest of a 64 us native line
            end
            while ($realtime < t0 + NAT_PERIOD) #1000;
            if (TRIPLE != 0) nfid = nfid + 8'd1;
        end
    end

    integer errors, seen, frames, x, y, ny, tears, lastfid, ffid, rowfid, mis;
    reg [23:0] g, got;
    initial begin
        errors = 0; seen = 0; tears = 0; lastfid = 0;
        begin : wait_rdy
            integer t;
            for (t = 0; t < 3000000; t = t + 1) begin
                @(posedge pix);
                if (u.vid_ready) disable wait_rdy;
            end
            $display("FAIL: timeout waiting for vid_ready");
            errors = errors + 1;
        end
        $display("ready t=%0t uf=%0d fr=%0d cbuf=%0d rbuf=%0d wbuf=%0d", $time, u.uf_cnt, u.fr, u.cbuf, u.rbuf, u.wbuf);
        for (frames = 0; frames < NHF; frames = frames + 1) begin
            @(posedge pix);
            while (!(cx == 10'd0 && cy == VTOP)) @(posedge pix);
            ffid = -1; mis = 0;
            for (y = VTOP; y < VBOT; y = y + 1) begin
                ny = VQUAD ? ((y - VTOP) >> 2) : VDBL ? ((y - VTOP) >> 1) : (y - VTOP);
                rowfid = -1;
                for (x = 0; x < 640; x = x + 1) begin
                    begin : waitpix
                        @(posedge pix); #1;
                        while (cx !== x[9:0] || cy !== y[9:0]) begin @(posedge pix); #1; end
                    end
                    got = {ro, go, bo};
                    if (x == 0) begin
                        rowfid = got[23:20];
                        if (ffid < 0) ffid = rowfid;
                        else if (rowfid != ffid) begin
                            tears = tears + 1;
                            if (tears < 8) $display("TEAR frame %0d row %0d fid %0d vs %0d", frames, y, rowfid, ffid);
                        end
                    end
                    g = GP(rowfid[7:0], x[9:0], ny[9:0]);
                    if (got !== g) begin
                        if (errors < 16)
                            $display("MIS f=%0d x=%0d y=%0d ny=%0d got %06h exp %06h", frames, x, y, ny, got, g);
                        errors = errors + 1;
                    end else seen = seen + 1;
                end
            end
            $display("HDMI frame %0d: native fid %0d (t=%0t, writer at fid %0d, fr=%0d, c/r/w=%0d/%0d/%0d)",
                     frames, ffid, $time, nfid, u.fr, u.cbuf, u.rbuf, u.wbuf);
            if (ffid < lastfid) begin $display("FAIL fid went back %0d -> %0d", lastfid, ffid); errors = errors + 1; end
            lastfid = ffid;
            @(posedge pix);
            while (!(cx == 10'd10 && cy == 10'd10)) @(posedge pix);
            @(negedge pix);
            if (ro !== 8'h12 || go !== 8'h34 || bo !== 8'h56) begin
                $display("FAIL passthrough at y=10: %02h%02h%02h", ro, go, bo);
                errors = errors + 1;
            end
        end
        // VGA: fb_on=0 -> soc picture must pass through inside the window too
        fb_on = 1'b0;
        @(posedge pix);
        while (!(cx == 10'd0 && cy == VTOP)) @(posedge pix);
        for (x = 0; x < 640; x = x + 1) begin
            @(negedge pix);
            if (ro !== 8'h12 || go !== 8'h34 || bo !== 8'h56) begin
                if (errors < 16) $display("FAIL VGA passthrough x=%0d y=%0d: %02h%02h%02h", cx, cy, ro, go, bo);
                errors = errors + 1;
            end
        end
        $display("VGA passthrough row checked (errors=%0d)", errors);
        $display("checked %0d pixels, errors=%0d, tears=%0d, uf=%0d, l5_tmo=%0d l4_tmo=%0d badw=%0d l5_beats=%0d l4_beats=%0d",
                 seen, errors, tears, u.uf_cnt, u.l5_tmo, u.l4_tmo, badw, u.l5_beats, u.l4_beats);
        if (errors == 0 && seen > 1000 && u.uf_cnt == 0 && badw == 0 && (TRIPLE == 0 || tears == 0))
            $display("PASS");
        else
            $display("FAIL");
        $finish;
    end

    initial begin
        #400_000_000;
        $display("FAIL timeout");
        $finish;
    end
endmodule
