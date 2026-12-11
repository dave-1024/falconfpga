// falcon_ddr3_fb.v - F1: replace scanout u_fb (RGB-monitor converter) with a DDR3
// frame buffer. VGA path is unchanged (this module passes r_in/g_in/b_in
// through unless fb_on && vid_ready && the HDMI row is in the picture).
//
// FalconFPGA, Falcon030_rtl. Copyright (C) 2026 FalconFPGA project (dave-1024).
// SPDX-License-Identifier: GPL-3.0-or-later
//
// F2 (modes branch): full colour. The decoder (clk_32) writes finished
// 24-bit RGB, one pixel per 32-bit DDR3 word ({8'h00,R,G,B}), so the Falcon
// 18-bit palette and RGB565 true colour reach HDMI unrounded (F1 kept 12
// bits). A line is 640 x 4 = 2560 B at FB + buf*BUFSTRIDE + line*4096.
// A 2-bank ping-pong capture buffer (clk_32 write, DDR3_RW_CLK read) feeds
// the L1d lane4 PAD writer (2 dummy beats, burstcount n+2, wait wr_done,
// 10 x 64 beats per line). lane5 is the L2-proven 64-beat Hybrid handshake
// (10 bursts per line) into a 4-native-line dual-clock FIFO. The FIFO is
// tagged by NATIVE line, so a line-doubled (vdbl) picture reads each native
// line from DDR3 once and shows it on both HDMI rows (36.9 MB/s at 240 lines,
// not 73.7). TRIPLE=1: triple buffering. The writer fills buffer wbuf; a
// finished native frame becomes cbuf; the HDMI reader switches rbuf <= cbuf
// only at HDMI row 480 (its own vblank), so the 50 Hz native / 60 Hz HDMI
// pair never tears (one frame in five is shown twice). TRIPLE=0 is the F1
// single buffer.
// Normal build: no diagnostic HUD. The error counters remain in the RTL but
// have no output, so synthesis prunes them.
module falcon_ddr3_fb #(
    parameter [31:0] FB        = 32'h0400_0000,
    parameter [31:0] BUFSTRIDE = 32'h0040_0000,   // 4 MB per buffer (room for 1024 lines x 4 KB)
    parameter integer TRIPLE   = 1,
    parameter integer DLYB     = 16
) (
    input  wire        clk,             // DDR3_RW_CLK 50 MHz
    input  wire        start_a,
    output reg  [31:0] addr_lane5,
    output reg         rd_go_lane5,
    output reg         rd_en_lane5,
    output reg  [7:0]  burstcount_lane5,
    input  wire        rd_rdy_lane5,
    input  wire        rd_valid_lane5,
    input  wire [31:0] rd_data_lane5,
    output reg  [31:0] addr_lane4,
    output reg  [3:0]  wr_mask_lane4,
    output wire [31:0] wr_data_lane4,
    output reg         wr_en_lane4,
    output reg         wr_go_lane4,
    output reg  [7:0]  burstcount_lane4,
    input  wire        wr_wait_lane4,
    input  wire        wr_done_lane4,
    // decoder pixel stream (clk_32)
    input  wire        clk_32,
    input  wire        pix_we,
    input  wire [9:0]  pix_x,
    input  wire [23:0] pix_d,           // F2: RGB888
    input  wire [9:0]  pix_line,
    input  wire        fb_on,           // clk_32: use_fb && height<=240
    input  wire [9:0]  vtop,
    input  wire [9:0]  vbot,
    input  wire        vdbl,
    input  wire        vquad,           // BLI-77: RGB native line doubling: 4 HDMI rows per native line
    // HDMI
    input  wire        clk_pixel,
    input  wire [9:0]  cx,
    input  wire [9:0]  cy,
    input  wire [7:0]  r_in,
    input  wire [7:0]  g_in,
    input  wire [7:0]  b_in,
    output wire [7:0]  r_out,
    output wire [7:0]  g_out,
    output wire [7:0]  b_out
);
    function [31:0] LINEA;
        input [1:0] bsel;
        input [9:0] line;
        LINEA = FB + (TRIPLE != 0 ? BUFSTRIDE * bsel : 32'd0) + {10'd0, line, 12'd0}; // line * 4096
    endfunction

    wire start;
    reg [2:0] start_s = 3'b000;
    always @(posedge clk) start_s <= {start_s[1:0], start_a};
    assign start = start_s[2];

    // ---------------- clk_32: pack 2 pixels / word into a 2-bank line buffer ----
    reg         cap_we;
    reg  [10:0] cap_wa;
    reg  [31:0] cap_wd;
    reg         cap_done = 1'b0;
    reg  [9:0]  cap_yl = 10'd0;
    always @(posedge clk_32) begin
        cap_we <= 1'b0;
        if (pix_we) begin
            cap_we <= 1'b1;
            cap_wa <= {pix_line[0], pix_x};
            cap_wd <= {8'h00, pix_d};
            if (pix_x == 10'd639) begin
                cap_done <= ~cap_done;
                cap_yl   <= pix_line;
            end
        end
    end

    wire [31:0] cap_rd;
    reg  [10:0] cap_ra;
    // SDP rdata is a same-edge register: a posedge consumer sees mem[raddr]
    // two cycles after cap_ra is assigned. pf_vp pipelines that valid; the
    // 4-deep queue lets lane4 pop a word on every !wr_wait beat.
    reg        pf_run;
    reg [1:0]  pf_vp;
    reg [31:0] pf_q0, pf_q1, pf_q2, pf_q3;
    reg [2:0]  pf_n;
    falcon_sdp_ram #(.DEPTH(2048), .AW(11), .DW(32)) u_cap (
        .wclk(clk_32), .we(cap_we), .waddr(cap_wa), .wdata(cap_wd),
        .rclk(clk),    .raddr(cap_ra), .rdata(cap_rd)
    );

    // ---------------- 50 MHz: new-line strobe + pending copy --------------------
    reg  [2:0] done_s = 3'b000;
    reg  [9:0] cap_yl_s = 10'd0;
    always @(posedge clk) begin
        done_s   <= {done_s[1:0], cap_done};
        cap_yl_s <= cap_yl;
    end
    wire new_line = (done_s[1] != done_s[2]);

    reg        pend = 1'b0, copying = 1'b0;
    reg        pend_bank = 1'b0, copy_bank = 1'b0;
    reg  [9:0] pend_y = 10'd0, copy_y = 10'd0;
    reg  [15:0] lines_wr = 16'd0;
    reg  [15:0] fr = 16'd0;
    reg  [9:0]  last_y = 10'd0;

    // ---------------- HDMI beam handshake (same as L2) -------------------------
    reg        tog = 1'b0;
    reg [9:0]  cy_hold = 10'd0;
    always @(posedge clk_pixel) begin
        if (cx == 10'd1) cy_hold <= cy;
        if (cx == 10'd2) tog <= ~tog;
    end
    reg [2:0] tog_s = 3'b000;
    reg [9:0] dcy = 10'd0;
    reg       tog_d = 1'b0;
    wire      tog_edge = (tog_s[2] != tog_d);
    always @(posedge clk) begin
        tog_s <= {tog_s[1:0], tog};
        tog_d <= tog_s[2];
        if (tog_s[2] != tog_d) dcy <= cy_hold;
    end
    wire in_vbl = (dcy >= 10'd480);

    // geometry / fb_on, loosely timed (mode changes)
    reg [2:0] on_s = 3'b000;
    reg [9:0] vtop_s = 10'd0, vbot_s = 10'd480;
    reg       vdbl_s = 1'b1;
    reg       vquad_s = 1'b0;
    always @(posedge clk) begin
        on_s   <= {on_s[1:0], fb_on};
        vtop_s <= vtop;
        vbot_s <= vbot;
        vdbl_s <= vdbl;
        vquad_s <= vquad;
    end
    wire fb_on_w = on_s[2];

    // FBWIN (9 Dec 2026): each native frame keeps the window it was written with. The live geometry above
    // follows the Videl registers at the moment they are written, at any HDMI row. Applied directly to the buffer
    // on screen, a mode change part-way down an HDMI frame paints the rows whose prefetched line was tagged for the
    // old mapping magenta, and a taller new mapping on a buffer last written by a shorter frame shows that buffer's
    // stale lines from an older frame (Sonolumineszenz 100-line 3D / 200-line letters, causes12 NOTES11). Now:
    //   g_st   the live geometry once two consecutive samples agree (the multi-bit value crosses clock domains);
    //   wgeom  g_st as of the newest line written into wbuf, so a frame closes with the geometry of its LAST line
    //          (a mode change in the VBL handler, after that line, belongs to the next frame);
    //   cgeom/ccnt  geometry and written line count of cbuf, taken when the frame closes;
    //   rgeom/rcnt  those of rbuf, taken with rbuf at HDMI row 480 (or at reader start). The reader and the pixel
    //          side use only these, so the mapping is constant for a whole HDMI frame and always belongs to the
    //          buffer shown; native lines >= rcnt (not written by that frame) are not fetched and not shown (the
    //          soc picture passes through, as outside the window).
    // TRIPLE=0 (one buffer, written while shown): the live geometry is taken at HDMI row 480, no line limit.
    // Geometry word: {vquad, vdbl, vbot[9:0], vtop[9:0]}.
    localparam [21:0] GEOM0 = {1'b0, 1'b1, 10'd480, 10'd0};
    wire [21:0] g_live = {vquad_s, vdbl_s, vbot_s, vtop_s};
    reg  [21:0] g_q = GEOM0, g_st = GEOM0, wgeom = GEOM0, cgeom = GEOM0, rgeom = GEOM0;
    reg  [10:0] ccnt = 11'd1024, rcnt = 11'd1024;
    always @(posedge clk) begin
        g_q <= g_live;
        if (g_q == g_live) g_st <= g_live;
    end
    wire [9:0] r_vtop  = rgeom[9:0];
    wire [9:0] r_vbot  = rgeom[19:10];
    wire       r_vdbl  = rgeom[20];
    wire       r_vquad = rgeom[21];

    function [9:0] NROW;
        input [9:0] y;
        reg [9:0] d;
        begin
            if (y < r_vtop || y >= r_vbot) NROW = 10'd0;
            else begin
                d = y - r_vtop;
                NROW = r_vquad ? {2'b00, d[9:2]} : r_vdbl ? {1'b0, d[9:1]} : d;
            end
        end
    endfunction
    function        INPIC;
        input [9:0] y;
        INPIC = (y >= r_vtop) && (y < r_vbot) && ({1'b0, NROW(y)} < rcnt);
    endfunction
    // pass 127 (timing): the vblank prefetch terms INPIC(r_vtop + k) / NROW(r_vtop + k), k = 1..3, and r_vtop < 480
    // depend only on rgeom and rcnt, so they are registered on the same edges that load rgeom/rcnt (vbp, VBP of the
    // loaded values). Same values on every clock (sim check P127 VBP under __ICARUS__). NROW(r_vtop) is always 0.
    function [33:0] VBP;
        input [21:0] g; input [10:0] c;
        integer k; reg [9:0] y, d, nr; reg inr; reg [2:0] inp; reg [29:0] nrs;
        begin
            inp = 3'd0; nrs = 30'd0;
            for (k = 1; k <= 3; k = k + 1) begin
                y = g[9:0] + k;
                inr = (y >= g[9:0]) && (y < g[19:10]);
                d = y - g[9:0];
                nr = !inr ? 10'd0 : g[21] ? {2'b00, d[9:2]} : g[20] ? {1'b0, d[9:1]} : d;
                inp[k-1] = inr && ({1'b0, nr} < c);
                nrs[(k-1)*10 +: 10] = nr;
            end
            VBP = {(g[9:0] < 10'd480), inp, nrs};
        end
    endfunction
    reg  [33:0] vbp = {1'b1, 3'b111, 10'd1, 10'd1, 10'd0};   // VBP(GEOM0, 1024)
    wire        vb_t480 = vbp[33];
    wire [2:0]  vb_in   = vbp[32:30];
    wire [9:0]  vb_n1 = vbp[9:0], vb_n2 = vbp[19:10], vb_n3 = vbp[29:20];
`ifdef __ICARUS__
    always @(posedge clk) if (vbp !== VBP(rgeom, rcnt)) $display("P127 VBP MISMATCH t=%0t", $time);
`endif

    // ---------------- triple-buffer state (clk) ------------------------------
    reg  [1:0] wbuf = 2'd0;     // buffer the writer fills (native frame in progress)
    reg  [1:0] cbuf = 2'd0;     // newest complete native frame
    reg        cvalid = 1'b0;   // cbuf holds a whole frame
    reg  [1:0] rbuf = 2'd0;     // buffer the HDMI reader shows (switches at HDMI row 480)
    function [1:0] OTHER;       // the buffer that is neither a nor b (0..2)
        input [1:0] a, b;
        begin
            if (a == b) OTHER = (a == 2'd2) ? 2'd0 : a + 2'd1;
            else        OTHER = 2'd3 - a - b;
        end
    endfunction

    // ---------------- 4-native-line FIFO, 1 pixel per word --------------------
    // slot = native line[1:0]; words 0..639 pixels, word 640 = tag {valid, 5'b0, line}.
    reg         lb_we;
    reg  [11:0] lb_wa;
    reg  [31:0] lb_wd;
    wire [11:0] lb_ra;
    wire [31:0] lb_rd;
    wire [9:0]  cx_next = (cx == 10'd799) ? 10'd0 : (cx + 10'd1);
    wire [9:0]  cy_next = (cx == 10'd799) ? ((cy == 10'd524) ? 10'd0 : (cy + 10'd1)) : cy;
    wire [9:0]  next_line = (cy == 10'd524) ? 10'd0 : (cy + 10'd1);
    wire        tag_peek = (cx == 10'd797);
    // FBWIN: the pixel side uses the window of the buffer on screen (rgeom/rcnt, clk). They change only at the
    // reader's buffer switch (HDMI row 480, a few clocks into the row) or at reader start, so they are loaded here
    // at row 486 (no picture row, quasi-static crossing) and followed continuously while the reader is not ready.
    reg  [21:0] pgeom = GEOM0;
    reg  [10:0] pcnt = 11'd1024;
    reg         rdy_p = 1'b0;
    always @(posedge clk_pixel)
        if (!rdy_p || (cx == 10'd0 && cy == 10'd486)) begin pgeom <= rgeom; pcnt <= rcnt; end
    wire [9:0] p_vtop  = pgeom[9:0];
    wire [9:0] p_vbot  = pgeom[19:10];
    wire       p_vdbl  = pgeom[20];
    wire       p_vquad = pgeom[21];
    // HDMI row -> native line (pixel side)
    function [9:0] PROW;
        input [9:0] y;
        reg [9:0] d;
        begin
            d = y - p_vtop;
            PROW = (y < p_vtop || y >= p_vbot) ? 10'd0 : (p_vquad ? {2'b00, d[9:2]} : p_vdbl ? {1'b0, d[9:1]} : d);
        end
    endfunction
    wire [9:0]  nl_cyn  = PROW(cy_next);
    wire [9:0]  nl_next = PROW(next_line);
    wire [9:0]  nl_cy   = PROW(cy);
    assign lb_ra = tag_peek ? {nl_next[1:0], 10'd640} : {nl_cyn[1:0], cx_next};
    falcon_sdp_ram #(.DEPTH(4096), .AW(12), .DW(32)) u_lb (
        .wclk(clk), .we(lb_we), .waddr(lb_wa), .wdata(lb_wd),
        .rclk(clk_pixel), .raddr(lb_ra), .rdata(lb_rd)
    );

    reg        vid_ready = 1'b0;
    reg  [2:0] rdy_s = 3'b000;
    reg [15:0] line_tag_n = 16'd0, line_tag = 16'd0;
    always @(posedge clk_pixel) begin
        rdy_s <= {rdy_s[1:0], vid_ready};
        if (cx == 10'd798) line_tag_n <= lb_rd[15:0];
        if (cx == 10'd0)   line_tag   <= line_tag_n;
    end
    wire        vid_ready_h = rdy_s[2];
    always @(posedge clk_pixel) rdy_p <= rdy_s[2];
    // fb_on (clk_32) into clk_pixel, 2 stages: same latency as the scanout's fbm_ps,
    // which blanks its own VGA picture while fb mode is on, so the two hand over cleanly.
    reg  [1:0]  on_ps = 2'b00;
    always @(posedge clk_pixel) on_ps <= {on_ps[0], fb_on};
    // Picture only; outside the window, in VGA (fb_on=0) and not-ready pass soc through.
    // FBWIN: native lines the buffer's frame did not write (>= pcnt) are not shown.
    wire        show = on_ps[1] && vid_ready_h && (cy < 10'd480) && (cy >= p_vtop) && (cy < p_vbot) &&
                       ({1'b0, nl_cy} < pcnt);
    // line_tag updates at cx==0 (NBA); pixel 0 must use the tag captured at 798.
    wire [15:0] line_tag_now = (cx == 10'd0) ? line_tag_n : line_tag;
    wire        tag_ok = line_tag_now[15] && (line_tag_now[9:0] == nl_cy);
    wire        pix_uf = show && !tag_ok;
    assign r_out = !show ? r_in : pix_uf ? 8'hFF : lb_rd[23:16];
    assign g_out = !show ? g_in : pix_uf ? 8'h00 : lb_rd[15:8];
    assign b_out = !show ? b_in : pix_uf ? 8'hFF : lb_rd[7:0];

    reg  [15:0] uf_cnt = 16'd0;
    reg  [9:0]  uf_last = 10'd0;
    reg  [15:0] tags [0:3];     // clk side: {valid, buf[1:0], 3'b0, native line}
    integer ti;
    initial for (ti = 0; ti < 4; ti = ti + 1) tags[ti] = 16'd0;
    function TAGHIT;
        input [9:0] n;
        TAGHIT = (tags[n[1:0]] == {1'b1, rbuf, 3'b000, n});
    endfunction

    // ---------------- lane5 engine (L2, unchanged handshake) -------------------
    localparam [2:0] R_IDLE = 3'd0, R_WAIT = 3'd1, R_DATA = 3'd2, R_GAP = 3'd3, R_NEXT = 3'd4;
    reg  [2:0]  rs = R_IDLE;
    reg         rreq = 1'b0, wix_clr = 1'b0;
    reg  [31:0] rq_a;
    reg  [9:0]  rq_line;
    reg  [15:0] rtm;
    reg  [7:0]  rbeat, rtot;
    reg  [9:0]  wix;
    reg  [1:0]  rgap;
    reg         rbdone, rline_done, rline_done_d, line_ok;
    reg  [31:0] l5_beats = 32'd0;
    reg  [15:0] l5_tmo = 16'd0;
    always @(posedge clk) begin
        rd_go_lane5 <= 1'b0;
        rbdone <= 1'b0;
        rline_done <= 1'b0;
        rline_done_d <= rline_done;
        lb_we <= 1'b0;
        if (!start) begin rs <= R_IDLE; rd_en_lane5 <= 1'b0; line_ok <= 1'b0; end
        else case (rs)
            R_IDLE: if (rreq) begin
                addr_lane5 <= rq_a; burstcount_lane5 <= 8'd64; rtot <= 8'd64;
                rd_go_lane5 <= 1'b1; rbeat <= 8'd0; rtm <= 16'd0; rs <= R_WAIT;
                if (wix_clr) begin wix <= 10'd0; line_ok <= 1'b0; end
            end
            R_WAIT: begin
                rtm <= rtm + 16'd1;
                if (rd_rdy_lane5) begin rd_en_lane5 <= 1'b1; rs <= R_DATA; rtm <= 16'd0; end
                else if (&rtm) begin l5_tmo <= l5_tmo + 16'd1; rs <= R_GAP; rgap <= 2'd2; end
            end
            R_DATA: begin
                rtm <= rtm + 16'd1;
                if (rd_valid_lane5) begin
                    rtm <= 16'd0;
                    lb_we <= 1'b1; lb_wa <= {rq_line[1:0], wix}; lb_wd <= rd_data_lane5;
                    l5_beats <= l5_beats + 32'd1;
                    if (wix == 10'd639) rline_done <= 1'b1;
                    wix <= wix + 10'd1;
                    if (rbeat == rtot - 8'd1) begin
                        rd_en_lane5 <= 1'b0; rs <= R_GAP; rgap <= 2'd2;
                    end
                    rbeat <= rbeat + 8'd1;
                end else if (&rtm) begin
                    l5_tmo <= l5_tmo + 16'd1; rd_en_lane5 <= 1'b0; rs <= R_GAP; rgap <= 2'd2;
                end
            end
            R_GAP: begin
                if (rline_done_d) begin
                    lb_we <= 1'b1; lb_wa <= {rq_line[1:0], 10'd640};
                    lb_wd <= {16'd0, 1'b1, 5'd0, rq_line};
                    line_ok <= 1'b1;
                end
                if (rgap <= 2'd1) begin rs <= R_NEXT; rbdone <= 1'b1; end else rgap <= rgap - 2'd1;
            end
            default: rs <= R_IDLE;
        endcase
    end

    // ---------------- lane4 engine (PAD, data from cap RAM) ---------------------
    localparam [2:0] W_IDLE = 3'd0, W_PRIME = 3'd5, W_DATA = 3'd1, W_DONE = 3'd2, W_GAP = 3'd3, W_NEXT = 3'd4;
    reg  [2:0]  ws = W_IDLE;
    reg         wreq = 1'b0;
    reg  [31:0] wq_a;
    reg  [7:0]  wq_n;
    reg  [7:0]  wbeat, wtot;
    reg  [16:0] wt;
    reg  [15:0] wgap;
    reg         wbdone;
    reg         inb = 1'b0;
    reg         done_d = 1'b0, done_seen;
    reg  [31:0] wdi = 32'd0;
    reg  [15:0] l4_tmo = 16'd0;
    reg  [31:0] l4_beats = 32'd0;
    wire        d_r = wr_done_lane4 & ~done_d;
    assign wr_data_lane4 = wdi;
    // Consume a queued word when preparing the next real (non-pad) beat.
    wire pf_pop = (ws == W_DATA) && !wr_wait_lane4 && (wbeat != wtot - 8'd1) && (wbeat != 8'd0) && (pf_n != 3'd0);
    // Occupied slots + in-flight reads; never issue if a later capture could overflow the 4-deep queue.
    wire [2:0] pf_occ = pf_n + {2'b00, pf_vp[0]} + {2'b00, pf_vp[1]};
    wire pf_issue = pf_run && (pf_occ < 3'd4) && (cap_ra[9:0] < 10'd640);
    wire pf_push = pf_run && pf_vp[0];
    always @(posedge clk) begin
        done_d <= wr_done_lane4;
        wr_go_lane4 <= 1'b0;
        wbdone <= 1'b0;
        if (!inb) wdi <= 32'hDD00_0000;
        if (d_r) done_seen <= 1'b1;

        // Prefetch fill/pop (single driver for pf_n / pf_q* / cap_ra / pf_vp).
        if (!start || !pf_run) begin
            pf_vp <= 2'b00;
        end else begin
            if (pf_pop && pf_push) begin
                case (pf_n)
                    3'd1: pf_q0 <= cap_rd;
                    3'd2: begin pf_q0 <= pf_q1; pf_q1 <= cap_rd; end
                    3'd3: begin pf_q0 <= pf_q1; pf_q1 <= pf_q2; pf_q2 <= cap_rd; end
                    default: begin pf_q0 <= pf_q1; pf_q1 <= pf_q2; pf_q2 <= pf_q3; pf_q3 <= cap_rd; end
                endcase
            end else if (pf_pop) begin
                pf_q0 <= pf_q1;
                pf_q1 <= pf_q2;
                pf_q2 <= pf_q3;
                pf_n <= pf_n - 3'd1;
            end else if (pf_push && (pf_n < 3'd4)) begin
                case (pf_n)
                    3'd0: pf_q0 <= cap_rd;
                    3'd1: pf_q1 <= cap_rd;
                    3'd2: pf_q2 <= cap_rd;
                    default: pf_q3 <= cap_rd;
                endcase
                pf_n <= pf_n + 3'd1;
            end
            if (pf_issue) begin
                cap_ra <= cap_ra + 11'd1;
                pf_vp  <= {pf_vp[0], 1'b1};
            end else
                pf_vp  <= {pf_vp[0], 1'b0};
        end

        if (!start) begin ws <= W_IDLE; wr_en_lane4 <= 1'b0; inb <= 1'b0; pf_run <= 1'b0; end
        else case (ws)
            W_IDLE: if (wreq) begin
                addr_lane4 <= wq_a;
                burstcount_lane4 <= wq_n + 8'd2; wtot <= wq_n + 8'd2;
                wr_mask_lane4 <= 4'h0; wbeat <= 8'd0; wt <= 17'd0; done_seen <= 1'b0;
                cap_ra <= {copy_bank, wpart, 6'd0};
                pf_run <= 1'b1; pf_vp <= 2'b00; pf_n <= 3'd0;
                ws <= W_PRIME;
            end
            W_PRIME: if (pf_n >= 3'd2) begin
                inb <= 1'b1; wr_go_lane4 <= 1'b1; wr_en_lane4 <= 1'b1; ws <= W_DATA;
                wdi <= 32'hEE00_0000;
            end
            W_DATA: begin
                wt <= wt + 17'd1;
                if (!wr_wait_lane4) begin
                    wt <= 17'd0; l4_beats <= l4_beats + 32'd1;
                    if (wbeat == wtot - 8'd1) begin
                        wr_en_lane4 <= 1'b0; inb <= 1'b0; wdi <= 32'hDD00_0000;
                        ws <= W_DONE; wgap <= 16'd2; pf_run <= 1'b0;
                    end else begin
                        wbeat <= wbeat + 8'd1;
                        if (wbeat == 8'd0) wdi <= 32'hEE00_0000;
                        else wdi <= pf_q0;
                    end
                end else if (&wt) begin
                    wr_en_lane4 <= 1'b0; inb <= 1'b0; l4_tmo <= l4_tmo + 16'd1;
                    ws <= W_GAP; wgap <= 16'd2; pf_run <= 1'b0;
                end
            end
            W_DONE: begin
                wt <= wt + 17'd1;
                if (done_seen || d_r) begin ws <= W_GAP; end
                else if (&wt) begin l4_tmo <= l4_tmo + 16'd1; ws <= W_GAP; end
            end
            W_GAP: if (wgap <= 16'd1) begin ws <= W_NEXT; wbdone <= 1'b1; end else wgap <= wgap - 16'd1;
            default: ws <= W_IDLE;
        endcase
    end

    // ---------------- sequencer: copy completed lines, prefetch native lines --
    localparam [3:0] Q_WAIT = 4'd0, Q_RUN = 4'd1, Q_PREF = 4'd2;
    localparam [3:0] NPART = 4'd9;          // 10 x 64 beats = 640 pixels per line
    reg  [3:0]  q = Q_WAIT;
    reg  [28:0] dly = 29'd0;
    reg  [9:0]  fline;                      // native line being fetched
    reg  [1:0]  fbuf;                       // its buffer
    reg  [3:0]  rpart;
    reg  [2:0]  npref;
    reg  [3:0]  wpart;
    reg  [1:0]  pend_buf = 2'd0, copy_buf = 2'd0;
    reg         saw_act = 1'b0;
    integer     k;
    wire        have_frame = (TRIPLE != 0) ? cvalid : (lines_wr >= 16'd4);
    // HDMI vblank (row 480): the reader takes the newest complete frame. rbuf_n
    // is the reader buffer after this edge, so a native frame that wraps on the
    // same clock never picks the buffer the reader is switching to.
    wire        rsw    = start && (TRIPLE != 0) && cvalid && tog_edge && (cy_hold == 10'd480);
    wire [1:0]  rbuf_n = rsw ? cbuf : rbuf;

    // Next native line the HDMI side needs that is not in the FIFO: look at the
    // next three HDMI rows (in vblank: the first four picture rows). With vdbl
    // three rows span two native lines, so the slot of the line on screen
    // (cur) is never the one refilled.
    // pass 129 (timing): the HDMI-row prefetch terms INPIC/NROW(dcy + k), k = 1..3, and dcy < r_vbot depend only on dcy,
    // rgeom and rcnt. They are registered (dbp) from the next-state values of those three registers, so dbp holds
    // DBP(dcy, rgeom, rcnt) on every clock (sim check P129 DBP under __ICARUS__, plus P127 FWANT against the old expressions).
    function [33:0] DBP;
        input [9:0] y0; input [21:0] g; input [10:0] c;
        integer k; reg [9:0] y, d, nr; reg inr; reg [2:0] inp; reg [29:0] nrs;
        begin
            inp = 3'd0; nrs = 30'd0;
            for (k = 1; k <= 3; k = k + 1) begin
                y = y0 + k;
                inr = (y >= g[9:0]) && (y < g[19:10]);
                d = y - g[9:0];
                nr = !inr ? 10'd0 : g[21] ? {2'b00, d[9:2]} : g[20] ? {1'b0, d[9:1]} : d;
                inp[k-1] = inr && ({1'b0, nr} < c);
                nrs[(k-1)*10 +: 10] = nr;
            end
            DBP = {(y0 < g[19:10]), inp, nrs};
        end
    endfunction
    // pass 131 (timing): the next-state select is LATE. dbp candidates are formed for each source of rgeom/rcnt (held,
    // cgeom/ccnt, g_st/1024) and of dcy (held, cy_hold), all from registers, and the load conditions of the clk block
    // (same conditions, same priority) pick one at the dbp D input. Before (pass 129) the select fed the geometry maths
    // (cvalid -> rsw -> rgeom_nx -> DBP -> dbp, 27 levels). Same value on every clock (sim check P129 DBP).
    // TRIPLE != 0 uses only the held and cgeom candidates, TRIPLE == 0 only held and g_st (the others are constant-pruned).
    wire        ld_q = (q == Q_WAIT) && dly[DLYB] && have_frame;
    wire        ld_c = (TRIPLE != 0) && (rsw || ld_q);
    wire        ld_g = (TRIPLE == 0) && ((tog_edge && (cy_hold == 10'd480)) || ld_q);
    wire [33:0] dbp_hh = DBP(dcy, rgeom, rcnt),     dbp_yh = DBP(cy_hold, rgeom, rcnt);
    wire [33:0] dbp_hc = (TRIPLE != 0) ? DBP(dcy, cgeom, ccnt)  : 34'd0, dbp_yc = (TRIPLE != 0) ? DBP(cy_hold, cgeom, ccnt)  : 34'd0;
    wire [33:0] dbp_hg = (TRIPLE == 0) ? DBP(dcy, g_st, 11'd1024) : 34'd0, dbp_yg = (TRIPLE == 0) ? DBP(cy_hold, g_st, 11'd1024) : 34'd0;
    reg  [33:0] dbp = {1'b1, 3'b111, 10'd1, 10'd1, 10'd0};   // DBP(0, GEOM0, 1024)
    always @(posedge clk) begin   // same if-form as the clk block (X-safe in simulation)
        if (!start) dbp <= tog_edge ? dbp_yh : dbp_hh;
        else if (ld_c) dbp <= tog_edge ? dbp_yc : dbp_hc;
        else if (ld_g) dbp <= tog_edge ? dbp_yg : dbp_hg;
        else dbp <= tog_edge ? dbp_yh : dbp_hh;
    end
    wire        db_lt = dbp[33];
    wire [2:0]  db_in = dbp[32:30];
    wire [9:0]  db_n1 = dbp[9:0], db_n2 = dbp[19:10], db_n3 = dbp[29:20];

    reg  [9:0]  fwant;
    reg         fgo;
    // pass 129: always_comb in simulation (an always @* does not re-evaluate on the registers TAGHIT/NROW/INPIC read inside
    // the functions, so the sim value went stale); always @* for Gowin (same logic).
`ifdef __ICARUS__
    always_comb begin
`else
    always @* begin
`endif
        fgo = 1'b0; fwant = 10'd0;
        if (in_vbl) begin
            if (vb_t480) begin   // pass 127: registered vblank terms (VBP), same values as INPIC/NROW(r_vtop + k)
                if      (!TAGHIT(10'd0))                begin fgo = 1'b1; fwant = 10'd0; end
                else if (vb_in[0] && !TAGHIT(vb_n1))   begin fgo = 1'b1; fwant = vb_n1; end
                else if (vb_in[1] && !TAGHIT(vb_n2))   begin fgo = 1'b1; fwant = vb_n2; end
                else if (vb_in[2] && !TAGHIT(vb_n3))   begin fgo = 1'b1; fwant = vb_n3; end
            end
        end else if (db_lt) begin   // pass 129: registered dcy terms (dbp), same values as INPIC/NROW(dcy + k)
            if      (db_in[0] && !TAGHIT(db_n1)) begin fgo = 1'b1; fwant = db_n1; end
            else if (db_in[1] && !TAGHIT(db_n2)) begin fgo = 1'b1; fwant = db_n2; end
            else if (db_in[2] && !TAGHIT(db_n3)) begin fgo = 1'b1; fwant = db_n3; end
        end
    end

`ifdef __ICARUS__
    // pass 127: the old vblank expressions, sim only; fgo/fwant must match on every clock.
    reg [9:0] fwant_ref; reg fgo_ref; reg p127_chk_n = 1'b0;
    // pass 129: evaluated at the clock edge (an always @* does not see the registers the functions read)
    always @(posedge clk) begin
        fgo_ref = 1'b0; fwant_ref = 10'd0;
        if (in_vbl) begin
            if (r_vtop < 10'd480) begin
                if      (!TAGHIT(NROW(r_vtop)))                                     begin fgo_ref = 1'b1; fwant_ref = NROW(r_vtop); end
                else if (INPIC(r_vtop + 10'd1) && !TAGHIT(NROW(r_vtop + 10'd1)))   begin fgo_ref = 1'b1; fwant_ref = NROW(r_vtop + 10'd1); end
                else if (INPIC(r_vtop + 10'd2) && !TAGHIT(NROW(r_vtop + 10'd2)))   begin fgo_ref = 1'b1; fwant_ref = NROW(r_vtop + 10'd2); end
                else if (INPIC(r_vtop + 10'd3) && !TAGHIT(NROW(r_vtop + 10'd3)))   begin fgo_ref = 1'b1; fwant_ref = NROW(r_vtop + 10'd3); end
            end
        end else if (dcy < r_vbot) begin
            if      (INPIC(dcy + 10'd1) && !TAGHIT(NROW(dcy + 10'd1))) begin fgo_ref = 1'b1; fwant_ref = NROW(dcy + 10'd1); end
            else if (INPIC(dcy + 10'd2) && !TAGHIT(NROW(dcy + 10'd2))) begin fgo_ref = 1'b1; fwant_ref = NROW(dcy + 10'd2); end
            else if (INPIC(dcy + 10'd3) && !TAGHIT(NROW(dcy + 10'd3))) begin fgo_ref = 1'b1; fwant_ref = NROW(dcy + 10'd3); end
        end
        if (fgo !== fgo_ref || (fgo && fwant !== fwant_ref)) $display("P127 FWANT MISMATCH t=%0t", $time);
        if (dbp !== DBP(dcy, rgeom, rcnt)) $display("P129 DBP MISMATCH t=%0t", $time);
        if (!p127_chk_n) begin p127_chk_n <= 1'b1; $display("P127 FB CHECK ON"); end
    end
`endif

    always @(posedge clk) begin
        if (tog_edge) begin
            if (vid_ready && INPIC(dcy)) begin
                if (!TAGHIT(NROW(dcy))) begin
                    if (uf_cnt != 16'hFFFF) uf_cnt <= uf_cnt + 16'd1;
                    uf_last <= dcy;
                end
            end
            if (!in_vbl) saw_act <= vid_ready ? 1'b1 : saw_act;
        end
        if (rs != R_IDLE) wix_clr <= 1'b0;

        // Capture a completed decoder line. If a copy is already in flight,
        // pend just remembers the newest (banks alternate, the native line
        // period is 64 us, a 10-burst PAD copy is about 15-20 us).
        // A native line number lower than the last one starts a new native
        // frame: the frame in wbuf is complete (cbuf), and the new frame goes
        // to the buffer that is neither cbuf nor the one on screen (rbuf).
        if (new_line) begin
            pend      <= 1'b1;
            pend_y    <= cap_yl_s;
            pend_bank <= cap_yl_s[0];
            wgeom     <= g_st;          // FBWIN: geometry of the newest line in wbuf
            if (cap_yl_s < last_y) begin
                fr <= fr + 16'd1;
                if (TRIPLE != 0) begin
                    cbuf     <= wbuf;
                    cgeom    <= wgeom;  // FBWIN: the closed frame keeps the geometry of its last line
                    ccnt     <= {1'b0, last_y} + 11'd1;
                    cvalid   <= 1'b1;
                    wbuf     <= OTHER(wbuf, rbuf_n);
                    pend_buf <= OTHER(wbuf, rbuf_n);
                end
            end else pend_buf <= wbuf;
            last_y    <= cap_yl_s;
        end

        if (!start) begin
            q <= Q_WAIT; dly <= 29'd0; wreq <= 1'b0; rreq <= 1'b0; wix_clr <= 1'b0;
            vid_ready <= 1'b0; fr <= 16'd0; saw_act <= 1'b0; lines_wr <= 16'd0;
            pend <= 1'b0; copying <= 1'b0; last_y <= 10'd0;
            wbuf <= 2'd0; cbuf <= 2'd0; cvalid <= 1'b0; rbuf <= 2'd0;
            for (k = 0; k < 4; k = k + 1) tags[k] <= 16'd0;
        end else begin
            // HDMI vblank: show the newest complete frame. Lines already in the
            // FIFO belong to the old buffer, so their clk-side tags stop matching
            // and the vblank prefetch reloads the top lines from the new one.
            if (rsw) begin rbuf <= cbuf; rgeom <= cgeom; rcnt <= ccnt; vbp <= VBP(cgeom, ccnt); end
            // FBWIN, TRIPLE=0: one buffer; keep the live window steady for each HDMI frame.
            if ((TRIPLE == 0) && tog_edge && (cy_hold == 10'd480)) begin rgeom <= g_st; rcnt <= 11'd1024; vbp <= VBP(g_st, 11'd1024); end

            // lane4 copy engine, independent of prefetch
            if (pend && !copying && !wreq && ws == W_IDLE) begin
                copying <= 1'b1; wpart <= 4'd0; pend <= 1'b0;
                copy_bank <= pend_bank; copy_y <= pend_y; copy_buf <= pend_buf;
                wq_a <= LINEA(pend_buf, pend_y); wq_n <= 8'd64; wreq <= 1'b1;
            end else if (copying && wbdone) begin
                if (wpart != NPART) begin
                    wpart <= wpart + 4'd1;
                    wq_a <= wq_a + 32'd256; wq_n <= 8'd64;
                end else begin
                    wreq <= 1'b0; copying <= 1'b0;
                    if (lines_wr != 16'hFFFF) lines_wr <= lines_wr + 16'd1;
                end
            end

            case (q)
                Q_WAIT: begin
                    dly <= dly + 29'd1;
                    // Wait until a whole native frame is in DDR3 (TRIPLE) or a
                    // few lines (single buffer) so the first prefetch does not
                    // show unwritten memory as magenta underflow.
                    if (dly[DLYB] && have_frame) begin
                        q <= Q_PREF; npref <= 3'd4; rpart <= 4'd0;
                        // FBWIN: the first picture row is native line 0 in any window.
                        fline <= 10'd0; fbuf <= (TRIPLE != 0) ? cbuf : 2'd0;
                        rq_a <= LINEA((TRIPLE != 0) ? cbuf : 2'd0, 10'd0); rq_line <= 10'd0;
                        if (TRIPLE != 0) begin rbuf <= cbuf; rgeom <= cgeom; rcnt <= ccnt; vbp <= VBP(cgeom, ccnt); end
                        else begin rgeom <= g_st; rcnt <= 11'd1024; vbp <= VBP(g_st, 11'd1024); end
                        rreq <= 1'b1; wix_clr <= 1'b1;
                        for (k = 0; k < 4; k = k + 1) tags[k] <= 16'd0;
                    end
                end
                Q_PREF: if (rbdone) begin
                    if (rpart != NPART) begin
                        rpart <= rpart + 4'd1; rq_a <= rq_a + 32'd256;
                    end else if (line_ok) begin
                        tags[fline[1:0]] <= {1'b1, fbuf, 3'b000, fline};
                        if (npref == 3'd1) begin
                            rreq <= 1'b0; vid_ready <= 1'b1; q <= Q_RUN;
                        end else begin
                            npref <= npref - 3'd1;
                            fline <= fline + 10'd1; rpart <= 4'd0;
                            rq_line <= fline + 10'd1;
                            rq_a <= LINEA(fbuf, fline + 10'd1); wix_clr <= 1'b1;
                        end
                    end else begin
                        rpart <= 4'd0; rq_a <= LINEA(fbuf, fline); wix_clr <= 1'b1;
                    end
                end
                Q_RUN: begin
                    if (!rreq && rs == R_IDLE && fgo && have_frame) begin
                        fline <= fwant; fbuf <= rbuf; rpart <= 4'd0;
                        rq_line <= fwant; rq_a <= LINEA(rbuf, fwant);
                        rreq <= 1'b1; wix_clr <= 1'b1;
                    end else if (rreq && rbdone) begin
                        if (rpart != NPART) begin
                            rpart <= rpart + 4'd1; rq_a <= rq_a + 32'd256;
                        end else begin
                            if (line_ok) tags[fline[1:0]] <= {1'b1, fbuf, 3'b000, fline};
                            rreq <= 1'b0;
                        end
                    end
                end
                default: q <= Q_WAIT;
            endcase
        end
    end

endmodule
