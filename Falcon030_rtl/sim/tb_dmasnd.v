// tb_dmasnd.v - DMA1 unit test for hdl/peri/falcon_dmasnd.v (iverilog -g2012)
// Register read-back, 16-bit stereo play at 50 kHz from a memory model (ramp L / -ramp R), end of frame
// clears $8901 bit 0 and releases SNDINT, loop restart reloads new frame registers, 8-bit stereo, DAC mix.
`timescale 1ns/1ps
module tb_dmasnd;
    reg clk = 0; always #15.625 clk = ~clk;          // 32 MHz
    reg reset = 1;
    reg sel = 0, rw = 1, uds = 0, lds = 0; reg [6:1] a = 0; reg [15:0] wdata = 0;
    wire [15:0] rdata; wire done;
    wire m_req; wire [23:1] m_a; reg m_ack = 0; reg [15:0] m_q = 0;
    wire sndint, soundint; wire [15:0] out_l, out_r; wire out_tog;
    reg [15:0] ym_sample = 16'd1000; reg ym_tog = 0;
    always #16000 ym_tog = ~ym_tog;
    falcon_dmasnd dut (.clk(clk), .reset(reset), .sel(sel), .a(a), .rw(rw), .uds(uds), .lds(lds), .wdata(wdata),
        .rdata(rdata), .done(done), .m_req(m_req), .m_we(), .m_a(m_a), .m_d(), .m_ack(m_ack), .m_q(m_q),
        .sndint(sndint), .soundint(soundint), .ym_sample(ym_sample), .ym_tog(ym_tog), .aud_swap(1'b0),
        .out_l(out_l), .out_r(out_r), .out_tog(out_tog));
    // memory: word at word address w = {w[7:0] even->L ramp}; 16-bit stereo frame: L = w*16, R = -w*16
    integer nreq = 0;
    always @(posedge clk) begin
        if (m_req && !m_ack) begin
            repeat (6) @(posedge clk);
            m_q <= m_a[1] ? -(m_a[16:2] * 16) : (m_a[16:2] * 16);   // L at even words, R at odd
            if (m_a[23:20] == 4'h6) m_q <= {m_a[8:1], ~m_a[8:1]};    // 8-bit region at $600000
            m_ack <= 1; nreq = nreq + 1;
        end else if (!m_req && m_ack) begin
            @(posedge clk); m_ack <= 0;
        end
    end
    task cyc(input w, input [15:0] adr, input u, input l, input [15:0] d, output [15:0] q);
        begin
            @(posedge clk); a <= adr[6:1]; rw <= !w; uds <= u; lds <= l; wdata <= d; sel <= 1;
            wait (done); @(posedge clk); q = rdata; @(posedge clk); sel <= 0; @(posedge clk); @(posedge clk);
        end
    endtask
    reg [15:0] q; integer errs = 0;
    task wb(input [15:0] adr, input [7:0] d); begin cyc(1, {adr[15:1],1'b0}, !adr[0], adr[0], {d, d}, q); end endtask
    task ww(input [15:0] adr, input [15:0] d); begin cyc(1, adr, 1, 1, d, q); end endtask
    task rchk(input [15:0] adr, input [15:0] exp); begin cyc(0, adr, 1, 1, 0, q);
        if (q !== exp) begin $display("FAIL read %h = %h exp %h", adr, q, exp); errs = errs + 1; end
        else $display("ok   read %h = %h", adr, q); end endtask
    integer t0;
    initial begin
        repeat (10) @(posedge clk); reset = 0; repeat (5) @(posedge clk);
        rchk(16'h8900, 16'h0500); rchk(16'h8902, 16'h00FF); rchk(16'h8906, 16'h00FE); rchk(16'h8920, 16'h0003);
        rchk(16'h8936, 16'h0003); rchk(16'h8938, 16'h0300); rchk(16'h893C, 16'h2401);
        // frame $100000-$100040 (16 frames of 16-bit stereo), word write like TOS move.w d0,$FF8902
        ww(16'h8902, 16'h0010); ww(16'h8904, 16'h0000); ww(16'h8906, 16'h0000);
        ww(16'h890E, 16'h0010); ww(16'h8910, 16'h0000); ww(16'h8912, 16'h0040);
        rchk(16'h8902, 16'h0010); rchk(16'h8912, 16'h0040);
        ww(16'h8920, 16'h0040);        // 1 track, 16-bit stereo, STe rate 0 -> use Falcon divider below
        ww(16'h8930, 16'h0000);        // DMA play clock 25.175 MHz
        ww(16'h8932, 16'h0000);        // DAC <- DMA play
        ww(16'h8934, 16'h0001);        // div 1 -> 49170 Hz
        ww(16'h8930, 16'h0001); rchk(16'h8930, 16'h0001);
        ww(16'h8924, 16'h07FF); rchk(16'h8924, 16'hF800); repeat (40) @(posedge clk); rchk(16'h8924, 16'h07FF);
        rchk(16'h8922, 16'h0000);
        ww(16'h8900, 16'h0501);        // play, no loop
        repeat (20) @(posedge clk);
        if (sndint !== 1'b0) begin $display("FAIL sndint not active while playing"); errs = errs + 1; end
        t0 = $time;
        #120000 $display("mid-play out L=%0d R=%0d dl=%0d dr=%0d (ramp, PSG 198 added)", $signed(out_l), $signed(out_r), $signed(dut.dl), $signed(dut.dr));
        if ($signed(dut.dl) <= 0 || $signed(dut.dr) != -$signed(dut.dl) && $signed(dut.dr) != -$signed(dut.dl)+16) begin $display("FAIL ramp"); errs = errs + 1; end
        wait (dut.r8901[0] == 1'b0);
        $display("frame end after %0d ns (16 words fetched 1st, nreq=%0d)", $time - t0, nreq);
        repeat (4) @(posedge clk);
        if (sndint !== 1'b1) begin $display("FAIL sndint not idle at end"); errs = errs + 1; end
        rchk(16'h8900, 16'h0500);
        rchk(16'h890C, 16'h0040);
        // wait until FIFO drained: 16 samples at 49 kHz ~ 330 us
        $display("after frame end (FIFO still playing) out L=%0d R=%0d (dl=%0d dr=%0d)", $signed(out_l), $signed(out_r), $signed(dut.dl), $signed(dut.dr));
        #400000;
        $display("after drain out L=%0d R=%0d (expect 198 = PSG 1000 x ADC gain 0 (0.2) x att 0)", $signed(out_l), $signed(out_r));
        if (out_l !== 16'd198 || out_r !== 16'd198) begin $display("FAIL drain"); errs = errs + 1; end
        // loop mode, change frame regs while running -> taken at next frame start
        nreq = 0;
        ww(16'h8900, 16'h0503);
        repeat (200) @(posedge clk);
        ww(16'h8906, 16'h0020);        // new start $100020
        wait (dut.wrap != 0); $display("loop wrap seen, p_cur=%h (expect %h)", {dut.p_cur,1'b0}, 24'h100020);
        if ({dut.p_cur,1'b0} !== 24'h100020) errs = errs + 1;
        if (dut.r8901[0] !== 1'b1) begin $display("FAIL loop stopped"); errs = errs + 1; end
        ww(16'h8900, 16'h0500);        // stop
        repeat (10) @(posedge clk);
        if (dut.p_run || sndint !== 1) begin $display("FAIL stop"); errs = errs + 1; end
        // 8-bit stereo at $600000
        ww(16'h8902, 16'h0060); ww(16'h8906, 16'h0000); ww(16'h890E, 16'h0060); ww(16'h8912, 16'h0010);
        ww(16'h8920, 16'h0003); ww(16'h8934, 16'h0000);   // STe 50 kHz
        ww(16'h8900, 16'h0501);
        repeat (3) @(posedge out_tog); #40000;
        $display("8-bit: dl=%0d dr=%0d", $signed(dut.dl), $signed(dut.dr));
        wait (dut.r8901[0] == 1'b0); #300000;
        // attenuation 15 on left
        ww(16'h893A, 16'h0F00); #50000;
        $display("att L15: out L=%0d R=%0d", $signed(out_l), $signed(out_r));
        if ($signed(out_l) != 14 || $signed(out_r) != 198) begin $display("FAIL att"); errs = errs + 1; end
        // ADC gain 15 both: 1000 x 43691*4/65536 = 2666
        ww(16'h893A, 16'h0000); ww(16'h8938, 16'h03FF); #50000;
        $display("gain 15: out L=%0d R=%0d (expect ~2666)", $signed(out_l), $signed(out_r));
        if ($signed(out_l) < 2660 || $signed(out_l) > 2668) begin $display("FAIL gain"); errs = errs + 1; end
        // $8938 = 0 (microphone both) -> BLI-42 digital 500 Hz / 1 kHz test tone; then STe 6258 Hz mutes the DAC
        ww(16'h8938, 16'h00CC); #50000;
        $display("mic test-tone: out L=%0d R=%0d", $signed(out_l), $signed(out_r));
        ww(16'h8938, 16'h03FF); ww(16'h8920, 16'h0000); #50000;
        $display("6258 Hz mute: out L=%0d (expect 0)", $signed(out_l));
        if (out_l !== 0) begin $display("FAIL mute"); errs = errs + 1; end
        // STe-compatible rate bits, $8935=0: Falcon 25.175 MHz rates, not the STE 25033/50066 table
        ww(16'h8920, 16'h0002);        // rate 2 = 24585 Hz (unmutes DAC)
        begin : rate25
            integer ntk; ntk = 0;
            repeat (128000) begin @(posedge clk); if (dut.tick) ntk = ntk + 1; end
            $display("STE-compat 25 kHz ticks in 4 ms: %0d (expect 98 or 99; STE table would be 100)", ntk);
            if (ntk < 98 || ntk > 99) begin $display("FAIL rate 25k"); errs = errs + 1; end
        end
        ww(16'h8920, 16'h0003);        // rate 3 = 49170 Hz
        begin : rate50
            integer ntk; ntk = 0;
            repeat (128000) begin @(posedge clk); if (dut.tick) ntk = ntk + 1; end
            $display("STE-compat 50 kHz ticks in 4 ms: %0d (expect 196 or 197; STE table would be 200)", ntk);
            if (ntk < 196 || ntk > 197) begin $display("FAIL rate 50k"); errs = errs + 1; end
        end
        $display("DONE errs=%0d", errs);
        $finish;
    end
    initial begin #40000000; $display("TIMEOUT"); $finish; end
endmodule
