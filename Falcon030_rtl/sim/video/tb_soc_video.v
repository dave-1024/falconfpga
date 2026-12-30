// BLI-55 S14: soc video subsystem from reset (videl_regs clk_cpu -> s32 glue / fb_base_x / vtim / geom -> scanout fb mode).
// S16: -DGP=0/1 selects GEOM_PLACE (default 1); wr files soc_video_wr_vtexit.txt (TOS ST-low -> VTEST mode 07 -> VTEST restore) and soc_video_wr_lz.txt (Llamazap 384x240 8bpp).
// Run (from a scratch dir with wr.txt = sim/video/soc_video_wr_a2.txt): iverilog -g2012 -DSM2 tb_soc_video.v videl_regs.v falcon_fb_base_x.v falcon_sdp_ram.v falcon_videl_timing.v falcon_scanout.v falcon_videl_geom.v
// -DSM2 = screenmodes2 glue (lineoff + geom), else TT8b glue. Register writes from wr.txt: "<cpu clk> <word addr hex> <data hex> <uds> <lds>".
`timescale 1ns/1ps
module tb;
    reg clk_cpu = 0, clk_32 = 0, clk_pixel = 0;
    always #31.25 clk_cpu = ~clk_cpu;     // 16 MHz
    always #15.625 clk_32 = ~clk_32;
    always #19.841 clk_pixel = ~clk_pixel;
    reg por = 1; wire mon_rgb = `ifdef MONVGA 1'b0 `else 1'b1 `endif;  // BLI-55 S25: -DMONVGA = VGA monitor (genlocked)
    reg sel = 0, wr = 0, uds = 0, lds = 0; reg [15:1] a = 0; reg [15:0] din = 0;
    wire [23:0] vcount, fb_base; wire [3:0] planes; wire hdbl, vdbl; wire [9:0] height; wire [11:0] linebytes;
    wire [11:0] st_pal_rd; wire [7:0] fpal_wa; wire [17:0] fpal_wd; wire fpal_we, stpal_we; wire [3:0] stpal_wa; wire [11:0] stpal_wd;
    wire st_shifter; wire [15:0] dbg_hht, dbg_vft, dbg_spshift, dbg_vco, nat_vdb; wire [7:0] dbg_shmode; wire nat_vdbl;
`ifdef SM2
    wire [11:0] lineoff_b; wire [15:0] geom_hbe, geom_hdb, geom_hde, geom_vde, geom_vmode, geom_hbb, geom_vbb, geom_vbe;
`endif
    reg rst_cpu = 1;
    videl_regs videl (.clk(clk_cpu), .reset(rst_cpu), .sel(sel), .a(a), .uds(uds), .lds(lds),
        .wr(wr), .din(din), .dout(), .vcount(vcount),
        .fb_base(fb_base), .planes(planes), .hdbl(hdbl), .vdbl(vdbl), .height(height), .linebytes(linebytes),
`ifdef SM2
        .lineoff_b(lineoff_b), .geom_hbe(geom_hbe), .geom_hdb(geom_hdb), .geom_hde(geom_hde), .geom_vde(geom_vde), .geom_vmode(geom_vmode), .geom_hbb(geom_hbb), .geom_vbb(geom_vbb), .geom_vbe(geom_vbe),
`endif
        .st_pal_rd(st_pal_rd), .st_pal_idx(4'd0), .fpal_wa(fpal_wa), .fpal_wd(fpal_wd), .fpal_we(fpal_we),
        .stpal_we(stpal_we), .stpal_wa(stpal_wa), .stpal_wd(stpal_wd), .st_shifter(st_shifter),
        .dbg_hht(dbg_hht), .dbg_vft(dbg_vft), .dbg_spshift(dbg_spshift), .dbg_shmode(dbg_shmode),
        .dbg_vco(dbg_vco), .nat_vdb(nat_vdb), .nat_vdbl(nat_vdbl));

    // ---- soc glue (copied from falcon_soc.v) ----
    wire nat_go, vt_base_ld; wire [9:0] nat_line; wire [23:0] fb_base_v; wire [9:0] scan_vtop, scan_vbot; wire scan_fs_tgl;
    reg [3:0] planes_s32 = 0; reg st_shifter_s32 = 1, hdbl_s32 = 0, vdbl_s32 = 0; reg [9:0] height_s32 = 0; reg [11:0] linebytes_s32 = 0;
`ifdef SM2
    reg [11:0] lineoff_s32 = 0;
`endif
    always @(posedge clk_32) begin
        planes_s32 <= planes; st_shifter_s32 <= st_shifter; hdbl_s32 <= hdbl; vdbl_s32 <= vdbl;
        height_s32 <= height; linebytes_s32 <= linebytes;
`ifdef SM2
        lineoff_s32 <= lineoff_b;
`endif
    end
`ifdef SM2
    reg [15:0] geom_hbb_s32 = 0, geom_vbb_s32 = 0, geom_vbe_s32 = 0, geom_vft_s32 = 0; wire signed [11:0] geom_xsh, geom_ysh;
    reg [15:0] geom_hht_s32 = 0, geom_hbe_s32 = 0, geom_hdb_s32 = 0, geom_hde_s32 = 0, geom_vdb_s32 = 0, geom_vde_s32 = 0, geom_vmode_s32 = 0, geom_mode_s32 = 0;
    reg [15:0] geom_vw; reg [2:0] geom_bppc;
    always @(*) case (planes_s32)
        4'd0: begin geom_bppc = 3'd4; geom_vw = {5'd0, linebytes_s32[11:1]}; end
        4'd1: begin geom_bppc = 3'd0; geom_vw = {1'd0, linebytes_s32, 3'd0}; end
        4'd2: begin geom_bppc = 3'd1; geom_vw = {2'd0, linebytes_s32, 2'd0}; end
        4'd8: begin geom_bppc = 3'd3; geom_vw = {4'd0, linebytes_s32}; end
        default: begin geom_bppc = 3'd2; geom_vw = {3'd0, linebytes_s32, 1'd0}; end
    endcase
    always @(posedge clk_32) begin
        geom_hht_s32 <= dbg_hht; geom_hbe_s32 <= geom_hbe; geom_hdb_s32 <= geom_hdb; geom_hde_s32 <= geom_hde;
        geom_vdb_s32 <= nat_vdb; geom_vde_s32 <= geom_vde; geom_vmode_s32 <= geom_vmode;
        geom_hbb_s32 <= geom_hbb; geom_vbb_s32 <= geom_vbb; geom_vbe_s32 <= geom_vbe; geom_vft_s32 <= dbg_vft;
        geom_mode_s32 <= {8'd0, st_shifter_s32, 2'd0, ~mon_rgb, (geom_vw >= 16'd512), geom_bppc};
    end
    wire [11:0] geom_width; wire [10:0] geom_height; wire signed [12:0] geom_hoff; wire geom_st_path;
    falcon_videl_geom u_videl_geom (.clk_32(clk_32), .mode(geom_mode_s32),
        .hht(geom_hht_s32), .hbe(geom_hbe_s32), .hdb(geom_hdb_s32), .hde(geom_hde_s32),
        .vdb(geom_vdb_s32), .vde(geom_vde_s32), .vmode(geom_vmode_s32),
        .hbb(geom_hbb_s32), .vbb(geom_vbb_s32), .vbe(geom_vbe_s32), .vft(geom_vft_s32), .hdbl(hdbl_s32), .vdbl(vdbl_s32), .xsh(geom_xsh), .ysh(geom_ysh),
        .width(geom_width), .height(geom_height), .hoff(geom_hoff), .st_path(geom_st_path));
`endif
    // line fetch model (tb_scanout_fb)
    reg [15:0] mem [0:262143]; integer i;
    initial for (i = 0; i < 262144; i = i + 1) mem[i] = $random;
    wire lf_tgl, lf_bank; wire [23:4] lf_a; wire [6:0] lf_n; wire [10:0] lf_ra;
    reg lf_done_tgl = 0; reg [15:0] lf_q = 0; reg [15:0] raw [0:2047]; integer lfreq = 0, lfk;
    always @(posedge clk_32) lf_q <= raw[lf_ra];
    always @(lf_tgl) if ($time > 0) begin
        lfreq = lfreq + 1; #300;
        for (lfk = 0; lfk < lf_n * 8; lfk = lfk + 1) begin #57; raw[{lf_bank, lfk[9:0]}] = mem[(lf_a * 8 + lfk) & 262143]; end
        #50 lf_done_tgl = ~lf_done_tgl;
    end
    wire fb_we, fb_on, fb_hdmi, underrun; wire [9:0] fb_x, fb_line, cx, cy; wire [23:0] fb_d; wire [7:0] vr, vg, vb;
    falcon_scanout
`ifdef SM2
      #(.GEOM_PLACE(`ifdef GP `GP `else 1 `endif))
`endif
      scanout (.clk_32(clk_32), .clk_pixel(clk_pixel), .reset(por),
        .fb_base(fb_base_v), .planes(planes_s32), .st_shifter(st_shifter_s32), .hdbl(hdbl_s32), .vdbl(vdbl_s32),
        .height(height_s32), .linebytes(linebytes_s32),
`ifdef SM2
        .lineoff_b(lineoff_s32), .geom_width(geom_hht_s32 == 16'd0 ? 12'd0 : geom_width), .geom_height(geom_height), .geom_st_path(geom_st_path), .geom_xsh(geom_xsh), .geom_ysh(geom_ysh),
`endif
        .dbg_pal(), .use_fb(mon_rgb), .nat_go(nat_go), .base_ld(vt_base_ld), .nat_line(nat_line), .dbg_probe(), .dbg_probe_a(),
        .stpal_we(stpal_we), .stpal_wa(stpal_wa), .stpal_wd(stpal_wd), .fpal_we(fpal_we), .fpal_wa(fpal_wa), .fpal_wd(fpal_wd),
        .ram_req(), .ram_rd2(), .ram_a(), .ram_ack(1'b0), .ram_q(16'h0), .ram_q2(16'h0),
        .lf_tgl(lf_tgl), .lf_a(lf_a), .lf_n(lf_n), .lf_bank(lf_bank), .lf_done_tgl(lf_done_tgl), .lf_ra(lf_ra), .lf_q(lf_q),
        .cx(cx), .cy(cy), .hsync(), .vsync(), .de(), .vr(vr), .vg(vg), .vb(vb), .vbl(), .hbl(), .tb_de(), .vcount(), .underrun(underrun),
        .vc_base(24'd0), .vc_dirty(1'b0),
        .vtop_o(scan_vtop), .vbot_o(scan_vbot), .fs_tgl(scan_fs_tgl),
        .fb_we_o(fb_we), .fb_x_o(fb_x), .fb_d_o(fb_d), .fb_line_o(fb_line), .fb_on_o(fb_on), .fb_hdmi_o(fb_hdmi));
    wire [23:0] fb_base_32; wire [11:0] linebytes_32; reg [1:0] por_c = 2'b11;
    always @(posedge clk_cpu) por_c <= {por_c[0], por};
`ifdef SM2
    wire [11:0] lineoff_32;
    falcon_fb_base_x u_fbx (.clk_cpu(clk_cpu), .clk_32(clk_32), .reset_cpu(por_c[1]),
        .fb_base_c(fb_base), .linebytes_c(linebytes), .lineoff_c(lineoff_b),
        .fb_base_32(fb_base_32), .linebytes_32(linebytes_32), .lineoff_32(lineoff_32));
`else
    falcon_fb_base_x u_fbx (.clk_cpu(clk_cpu), .clk_32(clk_32), .reset_cpu(por_c[1]),
        .fb_base_c(fb_base), .linebytes_c(linebytes), .fb_base_32(fb_base_32), .linebytes_32(linebytes_32));
`endif
    wire tb_de, hbl, vbl;
    falcon_videl_timing vtim (.clk_32(clk_32), .reset(por), .mon_rgb(mon_rgb),
        .vft(dbg_vft), .vdb(nat_vdb), .vdbl(nat_vdbl), .height(height),
        .fb_base(fb_base_32), .linebytes(linebytes_32),
`ifdef SM2
        .lineoff_b(lineoff_32),
`endif
        .hdmi_vtop(scan_vtop), .hdmi_fs_tgl(scan_fs_tgl),
        .vc_tog(1'b0), .vc_sel(2'd0), .vc_wd(8'd0),
        .fb_base_l(fb_base_v), .de(tb_de), .hbl(hbl), .vbl(vbl), .frame_start(), .vcount(vcount),
        .line_go(nat_go), .base_ld(vt_base_ld), .pline_o(nat_line), .vl_o(), .hc_o());

    // ---- monitors ----
    integer nwe = 0, nnz = 0, ngo = 0, frame = 0, nfill = 0; reg [31:0] ck = 0; reg [2:0] stq = 0; reg vbl_d = 0;
    always @(posedge clk_32) begin
        stq <= scanout.st; if (scanout.st == 3'd5 && stq != 3'd5) nfill = nfill + 1;
        if (fb_we) begin ck = {ck[30:0], ck[31]} ^ {fb_line, fb_x, 12'd0} ^ fb_d; nwe = nwe + 1; if (fb_d != 0) nnz = nnz + 1; end
        if (nat_go) ngo = ngo + 1;
        vbl_d <= vbl;
        if (vbl && !vbl_d) begin
            frame = frame + 1;
            $display("F%0d ck=%08h fill=%0d t=%0t go=%0d fb_we=%0d nonzero=%0d lf=%0d | fbm(fb_on)=%0d planes=%0d h=%0d lb=%0d lb32=%0d base=%06h base32=%06h basev=%06h st=%0d hdbl=%0d vdbl=%0d und=%0d"
              , frame, ck, nfill, $time, ngo, nwe, nnz, lfreq, fb_on, planes_s32, height_s32, linebytes_s32, linebytes_32, fb_base, fb_base_32, fb_base_v,
              st_shifter_s32, hdbl_s32, vdbl_s32, underrun
              );
`ifdef SM2
            $display("   xsh=%0d ysh=%0d vtop=%0d gw=%0d gh=%0d gst=%0d lo32=%0d lo=%0d plc=%0d left=%0d act=%0d skip=%0d gskip=%0d mode=%04h", geom_xsh, geom_ysh, scanout.vtop, geom_width, geom_height, geom_st_path, lineoff_32, lineoff_s32, scanout.plc_f, scanout.plc_left, scanout.plc_act, scanout.plc_skip, scanout.plc_gskip, geom_mode_s32);
`endif
            nwe = 0; nnz = 0; ngo = 0; ck = 0; nfill = 0;
        end
    end
`ifdef TRACE
    reg [2:0] st_d = 0; integer ntr = 0;
    always @(posedge clk_32) begin st_d <= scanout.st;
        if ((scanout.st != st_d || nat_go) && ntr < 60) begin ntr = ntr + 1;
            $display("%0t so=%0d sk=%0d gs=%0d psk=%0d pgs=%0d hd=%0d hdl=%0d src_w=%0d st %0d->%0d go=%0d dcol=%0d dcol_w=%0d end_l=%0d left_l=%0d lfbusy=%0d pf_v=%0d g_left=%0d pwn=%0d ld_on=%0d lb_ok=%0d", $time, scanout.src_off, scanout.skip_l, scanout.gs_l, scanout.plc_skip, scanout.plc_gskip, scanout.hdbl, scanout.hdbl_l, scanout.src_w, st_d, scanout.st, nat_go,
              scanout.dcol, scanout.dcol_w, scanout.end_l, scanout.left_l, scanout.lf_busy, scanout.pf_v, scanout.g_left, scanout.pwn_full, scanout.ld_on, scanout.lb_ok); end
    end
`endif
`ifdef SWAP
    // shown base = the base the frame's first line is fetched from: RGB fb mode the base latched for nat_line 0's
    // decode; VGA the first-line prefetch address (pf_key, minus the first_line*stride and crop-window offsets) taken at base_ld. Judged at the next VBL, from frame 4 on.
    reg [23:0] sw_base = 0, sw_w = 0, sw_wprev = 0, sw_shown = 0; integer sw_n = 0, sw_chk = 0, sw_ok = 0, sw_late = 0, sw_bad = 0;
    reg sw_seen = 0, sw_vq = 0; reg [3:0] sw_pfd = 0;
    always @(posedge clk_32) begin
        sw_vq <= vbl; sw_pfd <= {sw_pfd[2:0], vt_base_ld};
        if (mon_rgb && nat_go && nat_line == 10'd0) begin sw_shown <= fb_base_v; sw_seen <= 1'b1; end
        if (!mon_rgb && sw_pfd[3]) begin sw_shown <= scanout.pf_key[35:12] - {13'd0, scanout.gsb_use} - scanout.v0_line * scanout.stride_now; sw_seen <= 1'b1; end  // minus the crop window / VCROP offsets
        if (vbl && !sw_vq) begin
            if (sw_seen && sw_n >= 3) begin
                sw_chk = sw_chk + 1;
                if (sw_shown == sw_w) sw_ok = sw_ok + 1; else if (sw_shown == sw_wprev) sw_late = sw_late + 1; else sw_bad = sw_bad + 1;
                $display("SW n=%0d wrote=%06h prev=%06h shown=%06h %0s", sw_n, sw_w, sw_wprev, sw_shown,
                         sw_shown == sw_w ? "same-frame" : (sw_shown == sw_wprev ? "LATE" : "OTHER"));
            end
            sw_wprev <= sw_w; sw_seen <= 1'b0;
        end
    end
`endif
    // ---- register write script ----
    integer fd, rc, wclk, wad, wdat, wu, wl, ncyc = 0;
    always @(posedge clk_cpu) ncyc <= ncyc + 1;
    initial begin
        #500 por = 0; rst_cpu = 0;
        fd = $fopen("wr.txt", "r");
        while (!$feof(fd)) begin
            rc = $fscanf(fd, "%d %h %h %d %d\n", wclk, wad, wdat, wu, wl);
            if (rc == 5) begin
                while (ncyc < wclk) @(posedge clk_cpu);
                @(negedge clk_cpu); sel = 1; wr = 1; a = wad[15:1]; din = wdat[15:0]; uds = wu; lds = wl;
                @(negedge clk_cpu); sel = 0; wr = 0;
            end
        end
        $display("script done t=%0t", $time);
`ifdef SWAP
        // BLI-55 S25 (-DSWAP): Llamazap-style double buffering. After every VBL the "handler" (ISR latency SWAP_LAT
        // clk_cpu) writes a new base byte by byte ($FF8201, $FF8203, $FF820D), alternating two buffers with a moving low
        // byte (scroll by base). Real Falcon: the Videl reloads at VDB, after the VBL, so the frame that follows must be
        // shown from the base written in its own VBL handler.
        repeat (`SWAP) begin
            @(posedge vbl); repeat (`ifdef SWAP_LAT `SWAP_LAT `else 100 `endif) @(posedge clk_cpu);
            sw_n = sw_n + 1;
            sw_base = (sw_n[0] ? 24'h0D7000 : 24'h0A5000) + {16'd0, sw_n[5:1], 3'd0} * 24'd2;
            @(negedge clk_cpu); sel = 1; wr = 1; a = 15'h4100; din = {8'h00, sw_base[23:16]}; uds = 0; lds = 1;
            @(negedge clk_cpu); sel = 0; wr = 0; repeat (6) @(negedge clk_cpu);
            sel = 1; wr = 1; a = 15'h4101; din = {8'h00, sw_base[15:8]}; uds = 0; lds = 1;
            @(negedge clk_cpu); sel = 0; wr = 0; repeat (6) @(negedge clk_cpu);
            sel = 1; wr = 1; a = 15'h4106; din = {8'h00, sw_base[7:0]}; uds = 0; lds = 1;
            @(negedge clk_cpu); sel = 0; wr = 0;
            sw_w = sw_base;
        end
        $display("SWAP frames=%0d same-frame=%0d late=%0d other=%0d => %0s", sw_chk, sw_ok, sw_late, sw_bad,
                 (sw_chk > 4 && sw_ok == sw_chk) ? "SWAP PASS" : "SWAP FAIL");
        $finish;
`endif
        #(`ifdef TEND `TEND `else 80000000 `endif) $finish;
    end
endmodule
