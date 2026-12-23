// tb_videl_geom.v - BLI-55 (screenmodes1): check falcon_videl_geom against tools/videl_geom.py.
// Vectors: sim/video/videl_geom.mem from `python3 tools/videl_geom.py --emit-mem <file>`
//   (141 EmuTOS 1.4 Videl table rows + blowup416), 12 hex fields per line, // comments allowed:
//   mode hht hbb hbe hdb hde vdb vde vmode exp_width exp_height exp_hoff(12-bit signed)
// Run (from the repo root):
//   iverilog -g2012 -o /tmp/tb_vg.vvp Falcon030_rtl/hdl/video/falcon_videl_geom.v Falcon030_rtl/sim/video/tb_videl_geom.v
//   vvp -n /tmp/tb_vg.vvp +mem=Falcon030_rtl/sim/video/videl_geom.mem
`timescale 1ns/1ps
module tb_videl_geom;
    reg clk = 1'b0;
    always #15.625 clk = ~clk;

    reg  [15:0] mode = 16'd0, hht = 16'd0, hbb = 16'd0, hbe = 16'd0, hdb = 16'd0, hde = 16'd0;
    reg  [15:0] vdb = 16'd0, vde = 16'd0, vmode = 16'd0;
    wire [11:0] width;
    wire [10:0] height;
    wire signed [12:0] hoff;
    wire        st_path;

    falcon_videl_geom dut (
        .clk_32(clk), .mode(mode), .hht(hht), .hbb(hbb), .hbe(hbe), .hdb(hdb), .hde(hde),
        .vdb(vdb), .vde(vde), .vmode(vmode),
        .width(width), .height(height), .hoff(hoff), .st_path(st_path)
    );

    // expected values travel through the same 5-stage latency
    localparam LAT = 5;
    reg [15:0] ew_p [0:LAT-1], eh_p [0:LAT-1], eo_p [0:LAT-1], md_p [0:LAT-1], st_p [0:LAT-1];
    reg        v_p  [0:LAT-1];
    integer k;
    always @(posedge clk) begin
        ew_p[0] <= exp_w; eh_p[0] <= exp_h; eo_p[0] <= exp_o; md_p[0] <= mode; st_p[0] <= {15'd0, exp_st}; v_p[0] <= valid;
        for (k = 1; k < LAT; k = k + 1) begin
            ew_p[k] <= ew_p[k-1]; eh_p[k] <= eh_p[k-1]; eo_p[k] <= eo_p[k-1];
            md_p[k] <= md_p[k-1]; st_p[k] <= st_p[k-1]; v_p[k] <= v_p[k-1];
        end
    end

    reg [15:0] exp_w = 16'd0, exp_h = 16'd0, exp_o = 16'd0, exp_st = 16'd0;
    reg        valid = 1'b0;
    integer n = 0, n_ok = 0, n_bad = 0, n_st = 0, n_fal = 0;

    function exp_st_f(input [15:0] m, input [15:0] h);
        exp_st_f = (m[2:0] == 3'd1) || (m[7] && (h[9:0] == 10'h03E || h[9:0] == 10'h017 || h[9:0] == 10'h01A));
    endfunction

    always @(negedge clk) begin
        if (v_p[LAT-1]) begin
            n = n + 1;
            if (st_p[LAT-1][0]) n_st = n_st + 1; else n_fal = n_fal + 1;
            if (width === ew_p[LAT-1][11:0] && height === eh_p[LAT-1][10:0] &&
                hoff === {{1{eo_p[LAT-1][11]}}, eo_p[LAT-1][11:0]} && st_path === st_p[LAT-1][0])
                n_ok = n_ok + 1;
            else begin
                n_bad = n_bad + 1;
                $display("MISMATCH mode %04h: width %0d/%0d height %0d/%0d hoff %0d/%0d st %0d/%0d (got/expected)",
                         md_p[LAT-1], width, ew_p[LAT-1], height, eh_p[LAT-1], hoff, $signed(eo_p[LAT-1][11:0]),
                         st_path, st_p[LAT-1][0]);
            end
        end
    end

    integer fd, rc;
    reg [15:0] f0, f1, f2, f3, f4, f5, f6, f7, f8, f9, f10, f11;
    reg [8*256-1:0] line, memfile;
    initial begin
        if (!$value$plusargs("mem=%s", memfile)) memfile = "Falcon030_rtl/sim/video/videl_geom.mem";
        fd = $fopen(memfile, "r");
        if (fd == 0) begin $display("cannot open %0s", memfile); $finish; end
        @(negedge clk);
        while (!$feof(fd)) begin
            rc = $fscanf(fd, "%h %h %h %h %h %h %h %h %h %h %h %h", f0, f1, f2, f3, f4, f5, f6, f7, f8, f9, f10, f11);
            if (rc == 12) begin
                mode <= f0; hht <= f1; hbb <= f2; hbe <= f3; hdb <= f4; hde <= f5; vdb <= f6; vde <= f7; vmode <= f8;
                exp_w <= f9; exp_h <= f10; exp_o <= f11; exp_st <= {15'd0, exp_st_f(f0, f1)};
                valid <= 1'b1;
                @(negedge clk);
            end else rc = $fgets(line, fd);   // comment / header line
        end
        valid <= 1'b0;
        repeat (LAT + 2) @(negedge clk);
        $display("videl_geom: %0d vectors, %0d OK, %0d mismatches (st %0d, falcon %0d)", n, n_ok, n_bad, n_st, n_fal);
        if (n == 142 && n_bad == 0) $display("TB PASS"); else $display("TB FAIL");
        $finish;
    end
endmodule
