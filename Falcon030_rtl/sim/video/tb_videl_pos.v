// tb_videl_pos.v - BLI-55 S27 (item b): falcon_videl_geom xsh/ysh (picture position from the Videl border
// registers) against tools/videl_pos.py. Vectors: sim/video/videl_pos.mem (`python3 tools/videl_pos.py --emit FILE`):
//   mode hht hbb hbe hdb hde vft vbb vbe vdb vde vmode hdbl vdbl exp_xsh exp_ysh (12-bit two's complement)
// ST-path rows (2bpp / STE timing) are not checked: the scanout never places them.
// Run (repo root): iverilog -g2012 -o /tmp/tvp.vvp Falcon030_rtl/hdl/video/falcon_videl_geom.v Falcon030_rtl/sim/video/tb_videl_pos.v
//                  vvp -n /tmp/tvp.vvp +mem=Falcon030_rtl/sim/video/videl_pos.mem
`timescale 1ns/1ps
module tb_videl_pos;
    reg clk = 1'b0;
    always #15.625 clk = ~clk;
    reg [15:0] mode = 0, hht = 0, hbb = 0, hbe = 0, hdb = 0, hde = 0, vft = 0, vbb = 0, vbe = 0, vdb = 0, vde = 0, vmode = 0;
    reg hdbl = 0, vdbl = 0;
    wire [11:0] width; wire [10:0] height; wire signed [12:0] hoff; wire st_path;
    wire signed [11:0] xsh, ysh;
    falcon_videl_geom dut (.clk_32(clk), .mode(mode), .hht(hht), .hbe(hbe), .hdb(hdb), .hde(hde), .vdb(vdb), .vde(vde),
        .vmode(vmode), .hbb(hbb), .vbb(vbb), .vbe(vbe), .vft(vft), .hdbl(hdbl), .vdbl(vdbl), .xsh(xsh), .ysh(ysh),
        .width(width), .height(height), .hoff(hoff), .st_path(st_path));
    reg [15:0] v [0:16*400-1];
    integer n, i, ok, bad, nst, k;
    reg [1023:0] fn;
    initial begin
        for (i = 0; i < 16*400; i = i + 1) v[i] = 16'hxxxx;
        if (!$value$plusargs("mem=%s", fn)) fn = "videl_pos.mem";
        $readmemh(fn, v);
        n = 0; while (n < 400 && v[n*16] !== 16'hxxxx) n = n + 1;
        ok = 0; bad = 0; nst = 0;
        for (i = 0; i < n; i = i + 1) begin
            k = i * 16;
            @(posedge clk);
            mode <= v[k]; hht <= v[k+1]; hbb <= v[k+2]; hbe <= v[k+3]; hdb <= v[k+4]; hde <= v[k+5];
            vft <= v[k+6]; vbb <= v[k+7]; vbe <= v[k+8]; vdb <= v[k+9]; vde <= v[k+10]; vmode <= v[k+11];
            hdbl <= v[k+12][0]; vdbl <= v[k+13][0];
            repeat (8) @(posedge clk);
            if (st_path) nst = nst + 1;
            else if (xsh == $signed(v[k+14][11:0]) && ysh == $signed(v[k+15][11:0])) ok = ok + 1;
            else begin bad = bad + 1;
                $display("  MISMATCH row %0d mode %04h: xsh %0d exp %0d, ysh %0d exp %0d", i, v[k], xsh, $signed(v[k+14][11:0]), ysh, $signed(v[k+15][11:0])); end
        end
        $display("videl_pos: %0d vectors, %0d OK, %0d mismatches, %0d st-path skipped", n, ok, bad, nst);
        if (bad == 0 && ok > 0) $display("TB PASS"); else $display("TB FAIL");
        $finish;
    end
endmodule
