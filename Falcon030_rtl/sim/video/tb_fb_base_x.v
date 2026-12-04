// tb_fb_base_x.v - iverilog TB for the proposed VQ2-style fb_base crossing.
// clk_cpu 16 MHz and clk_32 32 MHz, phase-locked (same as pll_160m).
`timescale 1ns/1ps
module tb_fb_base_x;
    reg clk32 = 0, clk_cpu = 0;
    always #15.625 clk32  = ~clk32;    // 32 MHz
    always #31.250 clk_cpu = ~clk_cpu;  // 16 MHz, rising with every other clk32

    reg reset_cpu = 1;
    reg [23:0] fb_c = 24'h0;
    reg [11:0] lb_c = 12'h140;         // 320 bytes, ST-low
    wire [23:0] fb_32;
    wire [11:0] lb_32;
    reg  [11:0] lo_c = 12'h000;         // BLI-55 S7
    wire [11:0] lo_32;

    falcon_fb_base_x u (
        .clk_cpu(clk_cpu), .clk_32(clk32), .reset_cpu(reset_cpu),
        .fb_base_c(fb_c), .linebytes_c(lb_c), .lineoff_c(lo_c),
        .fb_base_32(fb_32), .linebytes_32(lb_32), .lineoff_32(lo_32)
    );

    integer err, i;
    task wait_settle; integer k; begin
        // BSRAM write (clk_cpu) + registered read (clk_32) + a couple of edges
        repeat (8) @(posedge clk32);
    end endtask

    task set_and_check;
        input [23:0] fb;
        input [11:0] lb;
        begin
            @(posedge clk_cpu);
            fb_c <= fb; lb_c <= lb;
            wait_settle;
            if (fb_32 !== fb || lb_32 !== lb) begin
                err = err + 1;
                $display("MISMATCH t=%0t exp fb=%h lb=%h got fb=%h lb=%h",
                    $time, fb, lb, fb_32, lb_32);
            end
        end
    endtask

    initial begin
        err = 0;
        repeat (4) @(posedge clk_cpu);
        reset_cpu = 0;
        wait_settle;
        // After reset seed write of 0 / 0x140 was presented with reset still high:
        // drive the same values again so we and check the seed path, then walk bases.
        set_and_check(24'h000000, 12'h140);
        set_and_check(24'h000200, 12'h140);
        set_and_check(24'hF00000, 12'h280);     // 640-byte line
        set_and_check(24'h040000, 12'h500);     // true-colour 1280 B (future)
        // byte-lane / mid-word: change only high, only mid, only low (bit 7 of base_l)
        set_and_check(24'h010000, 12'h140);
        set_and_check(24'h010200, 12'h140);
        set_and_check(24'h010280, 12'h140);
        // back-to-back writes (second must win, no torn mix of the two)
        @(posedge clk_cpu); fb_c <= 24'hAA5500; lb_c <= 12'h100;
        @(posedge clk_cpu); fb_c <= 24'h55AA80; lb_c <= 12'h200;
        wait_settle;
        if (fb_32 !== 24'h55AA80 || lb_32 !== 12'h200) begin
            err = err + 1;
            $display("BACK2BACK torn or stale fb=%h lb=%h", fb_32, lb_32);
        end
        // hold: value is stable for many cycles (a VBL is ~16 ms; 200 clk32 is enough)
        repeat (200) begin
            @(posedge clk32);
            if (fb_32 !== 24'h55AA80 || lb_32 !== 12'h200) begin
                err = err + 1;
                $display("HOLD broke t=%0t fb=%h lb=%h", $time, fb_32, lb_32);
            end
        end
        if (err == 0) $display("PASS");
        else $display("FAIL %0d errors", err);
        $finish;
    end
endmodule
