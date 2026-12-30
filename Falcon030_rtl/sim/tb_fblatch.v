// tb_fblatch.v - BLI-23 FB-LATCH: falcon_videl_timing latches the screen base once per frame.
// BLI-55 S25: the reload is at the picture start (Videl VDB; VGA 2 lines before it), not at the VBL: a base written
// by the VBL handler shows in the same frame; a base written mid-picture waits for the next frame's reload;
// vcount stays the live counter of the latched base. -DMON=0 (VGA, vs0 491) / -DMON=1 (RGB, vs0 0).
//   iverilog -g2012 -o /tmp/fbl.vvp hdl/video/falcon_videl_timing.v sim/tb_fblatch.v && vvp /tmp/fbl.vvp
`timescale 1ns/1ps
module tb_fblatch;
`ifndef MON
 `define MON 1'b0
`endif
    reg clk_32 = 0, reset = 1; always #15.625 clk_32 = ~clk_32;
    reg [23:0] base = 24'h0F0000;
    wire de, hbl, vbl, fs; wire [23:0] vcount, fbl; wire [9:0] vl; wire [11:0] hc; wire go; wire [9:0] pl;
    falcon_videl_timing u (.clk_32(clk_32), .reset(reset), .mon_rgb(`MON != 0), .vft(16'h0271), .vdb(16'h003F),
        .vdbl(!`MON), .height(10'd200), .fb_base(base), .linebytes(12'd160), .lineoff_b(12'd0), .hdmi_vtop(10'd40), .hdmi_fs_tgl(1'b0),
        .vc_tog(1'b0), .vc_sel(2'd0), .vc_wd(8'd0),
        .fb_base_l(fbl), .de(de), .hbl(hbl), .vbl(vbl), .frame_start(fs), .vcount(vcount), .line_go(go), .pline_o(pl),
        .vl_o(vl), .hc_o(hc));
    integer err = 0, nv = 0;
    reg vq = 0;
    always @(posedge clk_32) begin
        vq <= vbl;
        if (vbl && !vq) begin
            nv = nv + 1;
            $display("VBL %0d at vl=%0d: fb_base_l=%h base=%h", nv, vl, fbl, base);
        end
    end
    task chk(input [23:0] exp_l, input [8*24-1:0] what);
        if (fbl !== exp_l) begin err = err + 1; $display("FAIL %0s: fb_base_l=%h expect %h", what, fbl, exp_l); end
        else $display("ok   %0s: fb_base_l=%h vcount=%h", what, fbl, vcount);
    endtask
    initial begin
        repeat (10) @(posedge clk_32); reset = 0;
        @(posedge vbl); @(posedge vbl); repeat (5000) @(posedge clk_32);       // settled, base 0F0000 latched
        chk(24'h0F0000, "after VBL");
        wait (u.prow == 11'd100 && u.hc == 12'd200); base = 24'h0F8000;          // mid-picture write
        repeat (40000) @(posedge clk_32);
        chk(24'h0F0000, "mid-frame write held");
        if (vcount[23:15] !== 9'h1E) begin err = err + 1; $display("FAIL vcount %h left old buffer", vcount); end
        @(posedge vbl); repeat (10) @(posedge clk_32);
        chk(24'h0F0000, "VBL: not reloaded yet");
        wait (u.prow == 11'd0 && u.hc == 12'd100);
        chk(24'h0F8000, "new base at pic start");
        wait (u.prow == 11'd20 && u.hc == 12'd100);
        if (vcount[23:15] !== 9'h1F) begin err = err + 1; $display("FAIL vcount %h not new buffer", vcount); end
        else $display("ok   vcount next frame %h", vcount);
        // BLI-55 S25: VBL-handler write (double-buffer swap ~6 us after the VBL IRQ) shows in the SAME frame
        @(posedge vbl); repeat (200) @(posedge clk_32); base = 24'h0E0000;
        wait (u.prow == 11'd0 && u.hc == 12'd100);
        chk(24'h0E0000, "VBL-handler write same frame");
        wait (u.prow == 11'd20 && u.hc == 12'd100);
        if (vcount[23:15] !== 9'h1C) begin err = err + 1; $display("FAIL vcount %h not handler buffer", vcount); end
        else $display("ok   vcount handler frame %h", vcount);
        if (err) $display("FBLATCH FAIL (%0d)", err); else $display("FBLATCH PASS");
        $finish;
    end
    initial begin #200_000_000; $display("TIMEOUT"); $finish; end
endmodule
