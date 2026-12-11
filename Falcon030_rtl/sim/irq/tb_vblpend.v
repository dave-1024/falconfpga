// tb_vblpend.v - P147: VBL taken while a level-5 handler masks IPL across the VBL line; old (vbl level) vs new (latch)
`timescale 1ns/1ps
module tb_vblpend;
    parameter NEW = 1;
    reg clk = 0; always #31.25 clk = ~clk;        // clk_cpu 16 MHz
    reg clk32 = 0; always #15.625 clk32 = ~clk32; // clk_32
    reg reset = 1;
    // native timing (scaled 16x): lines of 128 clk_32 / 64 clk_cpu, 313 lines; vbl high on lines 0-1 (as falcon_videl_timing, vs0 = 0)
    integer hc = 0, vl = 0; reg vbl = 0;
    always @(posedge clk32) begin
        if (hc == 127) begin hc <= 0; vl <= (vl == 312) ? 0 : vl + 1; end else hc <= hc + 1;
        vbl <= (vl == 0) || (vl == 1);
    end
    // CPU model
    reg [2:0] fc = 3'b110; reg as_n = 1; reg [19:1] a = 0;
    wire pend; falcon_irq_latch dut (.clk(clk), .reset(reset), .vbl(vbl), .fc(fc), .as_n(as_n), .a(a), .pend(pend));
    reg [2:0] s = 0; always @(posedge clk) s <= {s[1:0], vbl};
    wire req4 = NEW ? pend : s[1];               // old: the 2-line level, resynchronised
    integer vh = 0, mask = 3, ta_left = 0, frclock = 0, iack_t = 0, last_inc = 0, maxgap = 0, t = 0, ta_ph = 0;
    integer W, P;   // Timer A handler length and period (clk_cpu)
    initial begin W = 30*64; P = 313*64 - 32; end   // 30 lines at SR $2500; period half a line shorter than a frame
    always @(posedge clk) begin
        t <= t + 1;
        // Timer A (level 6) fires every P clocks; its handler runs W clocks with the mask at 5
        ta_ph <= (ta_ph >= P - 1) ? 0 : ta_ph + 1;
        if (ta_ph == 0 && t > 100) begin ta_left <= W; mask <= 5; end
        else if (ta_left > 1) ta_left <= ta_left - 1;
        else if (ta_left == 1) begin ta_left <= 0; mask <= 3; end
        // level-4 IACK when unmasked
        if (iack_t > 0) begin
            iack_t <= iack_t - 1;
            if (iack_t == 1) begin as_n <= 1; fc <= 3'b110; frclock <= frclock + 1; vh <= 3*64;
                if (t - last_inc > maxgap && last_inc > 0) maxgap <= t - last_inc; last_inc <= t; end
        end else if (vh > 0) vh <= vh - 1;
        else if (req4 && mask < 4 && ta_left == 0) begin
            iack_t <= 6; fc <= 3'b111; as_n <= 0; a <= {4'hF, 12'h000, 3'd4};
        end
    end
    integer frames = 0;
    always @(posedge clk32) if (hc == 0 && vl == 0) frames = frames + 1;
    initial begin
        #1000 reset = 0;
        wait (frames == 400);
        $display("%s: frames %0d frclock incs %0d lost %0d longest gap %.1f frames", NEW ? "NEW latch" : "OLD level",
                 frames, frclock, frames - 1 - frclock, maxgap / (313.0*64));
        $finish;
    end
endmodule
