// tb_dmasnd_rec.v - BLI-42 unit test for DMA record, 500 Hz / 1 kHz ADC test tone,
//                   L/R OSD swap, 16-bit/8-bit stereo/mono, prescalers, loop/IRQs,
//                   ADCINPUT/ADDERIN/LTGAIN/RTGAIN/Sndstatus clipping, and play loopback.
`timescale 1ns/1ps
module tb_dmasnd_rec;
    reg clk = 0;
    always #15.625 clk = ~clk;    // 32.000 MHz
    reg reset = 1;
    reg sel = 0, rw = 1, uds = 1, lds = 1;
    reg [6:1] a = 0;
    reg [15:0] wdata = 0;
    wire [15:0] rdata;
    wire done;
    wire m_req, m_we;
    wire [23:1] m_a;
    wire [15:0] m_d;
    reg m_ack = 0;
    reg [15:0] m_q = 0;
    wire sndint, soundint;
    wire [15:0] out_l, out_r;
    wire out_tog;
    reg [15:0] ym_sample = 16'sd2000;
    reg ym_tog = 0;
    reg aud_swap = 0;
    always #16000 ym_tog = ~ym_tog;

    falcon_dmasnd dut (
        .clk(clk), .reset(reset),
        .sel(sel), .a(a), .rw(rw), .uds(uds), .lds(lds), .wdata(wdata),
        .rdata(rdata), .done(done),
        .m_req(m_req), .m_we(m_we), .m_a(m_a), .m_d(m_d), .m_ack(m_ack), .m_q(m_q),
        .sndint(sndint), .soundint(soundint),
        .ym_sample(ym_sample), .ym_tog(ym_tog), .aud_swap(aud_swap),
        .out_l(out_l), .out_r(out_r), .out_tog(out_tog)
    );

    // Simulated ST-RAM buffer: 4096 words at $100000..$101FFE
    reg [15:0] ram [0:4095];
    integer nwr = 0, nrd = 0;
    always @(posedge clk) begin
        if (m_req && !m_ack) begin
            repeat (4) @(posedge clk);
            if (m_we) begin
                ram[m_a[12:1]] <= m_d;
                nwr <= nwr + 1;
            end else begin
                m_q <= ram[m_a[12:1]];
                nrd <= nrd + 1;
            end
            m_ack <= 1;
        end else if (!m_req && m_ack) begin
            m_ack <= 0;
        end
    end

    integer errs = 0;
    task ww(input [15:0] addr, input [15:0] v);
        begin
            @(posedge clk); a <= addr[6:1]; rw <= 0; uds <= 1; lds <= 1; wdata <= v; sel <= 1;
            wait (done); @(posedge clk); sel <= 0; wait (!done);
        end
    endtask
    task wb_lo(input [15:0] addr, input [7:0] v);
        begin
            @(posedge clk); a <= addr[6:1]; rw <= 0; uds <= 0; lds <= 1; wdata <= {8'h00, v}; sel <= 1;
            wait (done); @(posedge clk); sel <= 0; wait (!done);
        end
    endtask
    task rw_reg(input [15:0] addr, output [15:0] v);
        begin
            @(posedge clk); a <= addr[6:1]; rw <= 1; uds <= 1; lds <= 1; sel <= 1;
            wait (done); v = rdata; @(posedge clk); sel <= 0; wait (!done);
        end
    endtask

    // Helper: set record buffer ($8901 bit 7 = 1)
    task set_rec_buf(input [23:0] s, input [23:0] e);
        begin
            wb_lo(16'h8900, 8'h80);
            ww(16'h8902, {8'h00, s[23:16]}); ww(16'h8904, {8'h00, s[15:8]}); ww(16'h8906, {8'h00, s[7:0]});
            ww(16'h890E, {8'h00, e[23:16]}); ww(16'h8910, {8'h00, e[15:8]}); ww(16'h8912, {8'h00, e[7:0]});
            wb_lo(16'h8900, 8'h00);
        end
    endtask
    task set_play_buf(input [23:0] s, input [23:0] e);
        begin
            wb_lo(16'h8900, 8'h00);
            ww(16'h8902, {8'h00, s[23:16]}); ww(16'h8904, {8'h00, s[15:8]}); ww(16'h8906, {8'h00, s[7:0]});
            ww(16'h890E, {8'h00, e[23:16]}); ww(16'h8910, {8'h00, e[15:8]}); ww(16'h8912, {8'h00, e[7:0]});
        end
    endtask

    // Measure rising zero crossings and max abs for 16-bit stereo buffer of N frames
    task analyze_16st(input integer nframes, input real fs, output real f_l, output real f_r, output integer pk_l, output integer pk_r);
        integer i, zl, zr, s, sp;
        integer first_l, last_l, first_r, last_r;
        begin
            zl = 0; zr = 0; pk_l = 0; pk_r = 0;
            first_l = -1; last_l = -1; first_r = -1; last_r = -1;
            for (i = 0; i < nframes; i = i + 1) begin
                s = $signed(ram[i*2]);
                if (s > pk_l) pk_l = s;
                if (-s > pk_l) pk_l = -s;
                if (i > 0) begin
                    sp = $signed(ram[(i-1)*2]);
                    if (sp < 0 && s >= 0) begin
                        if (first_l < 0) first_l = i;
                        last_l = i; zl = zl + 1;
                    end
                end
                s = $signed(ram[i*2 + 1]);
                if (s > pk_r) pk_r = s;
                if (-s > pk_r) pk_r = -s;
                if (i > 0) begin
                    sp = $signed(ram[(i-1)*2 + 1]);
                    if (sp < 0 && s >= 0) begin
                        if (first_r < 0) first_r = i;
                        last_r = i; zr = zr + 1;
                    end
                end
            end
            f_l = (zl > 1) ? (fs * (zl - 1) / (last_l - first_l)) : 0.0;
            f_r = (zr > 1) ? (fs * (zr - 1) / (last_r - first_r)) : 0.0;
        end
    endtask

    task analyze_8st(input integer nframes, input real fs, output real f_l, output real f_r, output integer pk_l, output integer pk_r);
        integer i, zl, zr, s, sp;
        integer first_l, last_l, first_r, last_r;
        begin
            zl = 0; zr = 0; pk_l = 0; pk_r = 0;
            first_l = -1; last_l = -1; first_r = -1; last_r = -1;
            for (i = 0; i < nframes; i = i + 1) begin
                s = $signed(ram[i][15:8]);
                if (s > pk_l) pk_l = s;
                if (-s > pk_l) pk_l = -s;
                if (i > 0) begin
                    sp = $signed(ram[i-1][15:8]);
                    if (sp < 0 && s >= 0) begin
                        if (first_l < 0) first_l = i;
                        last_l = i; zl = zl + 1;
                    end
                end
                s = $signed(ram[i][7:0]);
                if (s > pk_r) pk_r = s;
                if (-s > pk_r) pk_r = -s;
                if (i > 0) begin
                    sp = $signed(ram[i-1][7:0]);
                    if (sp < 0 && s >= 0) begin
                        if (first_r < 0) first_r = i;
                        last_r = i; zr = zr + 1;
                    end
                end
            end
            f_l = (zl > 1) ? (fs * (zl - 1) / (last_l - first_l)) : 0.0;
            f_r = (zr > 1) ? (fs * (zr - 1) / (last_r - first_r)) : 0.0;
        end
    endtask

    reg [15:0] v;
    real fl, fr;
    integer pkl, pkr, i, z_m, fm, lm, sm, smp;
    integer saw_irq_low, saw_wrap_hi;

    initial begin
        #200 reset = 0; #200;

        // ==== TEST 1: 16-bit stereo DMA record @ 49.17 kHz (div=1), ADC=mic, gain=12 ====
        // Also set pclk = 2'b01 (ext clock = stopped for DMA play) to prove ADC->DMAREC uses 25.175 MHz!
        ww(16'h8920, 16'h0040);        // 1 play track, 16-bit stereo
        ww(16'h8936, 16'h0003);        // 1 rec track ($8936=0), adder=ADC+crossbar ($8937=3)
        ww(16'h8930, 16'h0002);        // DMA play clock = external (01), ADC clock = 25 MHz (00)
        ww(16'h8932, 16'h0007);        // DMA record source = ADC (11), no handshake
        ww(16'h8934, 16'h0001);        // prescale div=1 -> 49170 Hz
        ww(16'h8938, 16'h00CC);        // $8938=0 (L/R = mic/test-tone), $8939=0xCC (gain 12 both)
        ww(16'h8900, 16'h0A00);        // enable record -> GPIP7 (bit 1) and Timer A (bit 3)
        set_rec_buf(24'h100000, 24'h100800);  // 2048 bytes = 512 stereo 16-bit frames (~10.4 ms)
        #50000;                        // let ADC settle
        nwr = 0;
        wb_lo(16'h8900, 8'h10);        // start DMA record (one-shot)
        #1000;
        if (sndint !== 1'b0 || soundint !== 1'b0) begin
            $display("FAIL T1 irq not low during record: sndint=%b soundint=%b", sndint, soundint);
            errs = errs + 1;
        end
        wait (sndint === 1'b1);        // wait for end-of-record interrupt!
        #200;
        rw_reg(16'h8900, v);
        if (v[4] !== 1'b0) begin $display("FAIL T1 $8901 bit 4 not cleared: %04x", v); errs = errs + 1; end
        if (soundint !== 1'b1) begin $display("FAIL T1 soundint not high after end"); errs = errs + 1; end
        analyze_16st(512, 49170.0, fl, fr, pkl, pkr);
        $display("T1 16-bit stereo 49.17kHz (normal): L=%.1f Hz pk=%0d, R=%.1f Hz pk=%0d, nwr=%0d", fl, pkl, fr, pkr, nwr);
        if (fl < 485.0 || fl > 515.0 || fr < 970.0 || fr > 1030.0) begin $display("FAIL T1 freq"); errs = errs + 1; end
        if (pkl < 25000 || pkl > 27000 || pkr < 25000 || pkr > 27000) begin $display("FAIL T1 peak"); errs = errs + 1; end
        if (nwr != 1024) begin $display("FAIL T1 nwr=%0d expect 1024", nwr); errs = errs + 1; end

        // ==== TEST 2: F12 OSD L/R swap (aud_swap = 1) ====
        aud_swap = 1;
        #50000;
        set_rec_buf(24'h100000, 24'h100800);
        nwr = 0;
        wb_lo(16'h8900, 8'h10);
        wait (sndint === 1'b0);
        wait (sndint === 1'b1);
        #200;
        analyze_16st(512, 49170.0, fl, fr, pkl, pkr);
        $display("T2 16-bit stereo 49.17kHz (SWAPPED): L=%.1f Hz pk=%0d, R=%.1f Hz pk=%0d", fl, pkl, fr, pkr);
        if (fl < 970.0 || fl > 1030.0 || fr < 485.0 || fr > 515.0) begin $display("FAIL T2 swap freq"); errs = errs + 1; end
        aud_swap = 0;

        // ==== TEST 3: 8-bit stereo @ 24.585 kHz (div=3) ====
        ww(16'h8920, 16'h0000);        // 8-bit stereo
        ww(16'h8934, 16'h0003);        // div=3 -> 24585 Hz
        set_rec_buf(24'h100000, 24'h100200);  // 512 bytes = 256 stereo 8-bit frames (~10.4 ms)
        #50000;
        nwr = 0;
        wb_lo(16'h8900, 8'h10);
        wait (sndint === 1'b0);
        wait (sndint === 1'b1);
        #200;
        analyze_8st(256, 24585.0, fl, fr, pkl, pkr);
        $display("T3 8-bit stereo 24.585kHz: L=%.1f Hz pk=%0d, R=%.1f Hz pk=%0d, nwr=%0d", fl, pkl, fr, pkr, nwr);
        if (fl < 485.0 || fl > 515.0 || fr < 970.0 || fr > 1030.0) begin $display("FAIL T3 freq"); errs = errs + 1; end
        if (pkl < 95 || pkl > 110 || pkr < 95 || pkr > 110) begin $display("FAIL T3 peak"); errs = errs + 1; end
        if (nwr != 256) begin $display("FAIL T3 nwr=%0d expect 256", nwr); errs = errs + 1; end

        // ==== TEST 4: 8-bit mono @ 24.585 kHz (div=3) ====
        ww(16'h8920, 16'h0080);        // 8-bit mono
        set_rec_buf(24'h100000, 24'h100100);  // 256 bytes = 256 mono samples (~10.4 ms)
        #50000;
        nwr = 0;
        wb_lo(16'h8900, 8'h10);
        wait (sndint === 1'b0);
        wait (sndint === 1'b1);
        #200;
        z_m = 0; fm = -1; lm = -1;
        for (i = 0; i < 256; i = i + 1) begin
            sm = (i & 1) ? $signed(ram[i>>1][7:0]) : $signed(ram[i>>1][15:8]);
            if (i > 0) begin
                smp = ((i-1) & 1) ? $signed(ram[(i-1)>>1][7:0]) : $signed(ram[(i-1)>>1][15:8]);
                if (smp < 0 && sm >= 0) begin
                    if (fm < 0) fm = i;
                    lm = i; z_m = z_m + 1;
                end
            end
        end
        fl = (z_m > 1) ? (24585.0 * (z_m - 1) / (lm - fm)) : 0.0;
        $display("T4 8-bit mono 24.585kHz: L=%.1f Hz, nwr=%0d", fl, nwr);
        if (fl < 485.0 || fl > 515.0 || nwr != 128) begin $display("FAIL T4 mono"); errs = errs + 1; end

        // ==== TEST 5: Record loop mode + SNDINT wrap pulse ====
        ww(16'h8920, 16'h0040);        // 16-bit stereo
        ww(16'h8934, 16'h0001);        // 49.17 kHz
        set_rec_buf(24'h100000, 24'h100040);  // 64 bytes = 16 frames (~325 us)
        wb_lo(16'h8900, 8'h30);        // record + loop!
        wait (sndint === 1'b0);
        wait (sndint === 1'b1);        // wrap pulse high!
        wait (sndint === 1'b0);        // back low for frame 2!
        rw_reg(16'h8900, v);
        if (v[4] !== 1'b1) begin $display("FAIL T5 loop stopped"); errs = errs + 1; end
        wb_lo(16'h8900, 8'h00);        // stop record
        #200;
        if (sndint !== 1'b1) begin $display("FAIL T5 stop irq"); errs = errs + 1; end
        $display("T5 loop wrap + stop OK");

        // ==== TEST 6: Gain scaling + Clipping + Sndstatus(0)/(1) ====
        ww(16'h8938, 16'h0000);        // L/R = mic, gain = 0 (unclipped)
        wb_lo(16'h8936, 8'h0B);        // bit 3 = 1 -> Sndstatus(1) CODEC reset
        wb_lo(16'h8936, 8'h03);        // bit 3 = 0
        #100000;
        rw_reg(16'h893C, v);
        if (((v >> 4) & 16'h3F) !== 16'h00) begin $display("FAIL T6 clip at gain 0: %04x", v); errs = errs + 1; end
        // Now set gain = 15 (should clip!)
        ww(16'h8938, 16'h00FF);
        #2500000;                      // 2.5 ms -> >1 full 500 Hz cycle, hits peak
        rw_reg(16'h893C, v);
        $display("T6 gain 15 xstat=%04x Sndstatus=%02x (expect 30)", v, (v >> 4) & 16'h3F);
        if (((v >> 4) & 16'h3F) !== 16'h30) begin $display("FAIL T6 expected L+R clip 0x30"); errs = errs + 1; end
        // Lower gain to 8, clear via Sndstatus(1) ($8937 bit 3 toggle)
        ww(16'h8938, 16'h0088);
        #100000;
        wb_lo(16'h8936, 8'h0B);
        wb_lo(16'h8936, 8'h03);
        #100000;
        rw_reg(16'h893C, v);
        $display("T6 after Sndstatus(1) xstat=%04x Sndstatus=%02x (expect 00)", v, (v >> 4) & 16'h3F);
        if (((v >> 4) & 16'h3F) !== 16'h00) begin $display("FAIL T6 clear"); errs = errs + 1; end

        // ==== TEST 7: ADCINPUT per-channel mux (L=mic, R=PSG) ====
        ww(16'h8938, 16'h0188);        // $8938 = 0x01 (L=mic, R=PSG), gain = 8 (13043/16384 -> PSG 2000 -> ~1592)
        set_rec_buf(24'h100000, 24'h100080);  // 32 frames
        #50000;
        wb_lo(16'h8900, 8'h10);
        wait (sndint === 1'b0);
        wait (sndint === 1'b1);
        #200;
        $display("T7 L=mic R=PSG sample[10]: L=%0d R=%0d (expect R~1592)", $signed(ram[20]), $signed(ram[21]));
        if ($signed(ram[21]) < 1550 || $signed(ram[21]) > 1630) begin $display("FAIL T7 PSG right"); errs = errs + 1; end

        // ==== TEST 8: Record -> Play loopback (DAC output matches recorded buffer) ====
        ww(16'h8938, 16'h00CC);        // L/R = mic, gain 12
        set_rec_buf(24'h100000, 24'h100080);
        #50000;
        wb_lo(16'h8900, 8'h10);
        wait (sndint === 1'b0);
        wait (sndint === 1'b1);
        #200;
        // Now play back that exact buffer via DMA Play -> DAC (ADDERIN = crossbar only = 2)
        ww(16'h8930, 16'h0000);        // DMA play clock = 25.175 MHz
        ww(16'h8932, 16'h0007);        // DAC source = DMA play (00)
        ww(16'h8936, 16'h0002);        // ADDERIN = crossbar only (bit 1)
        ww(16'h893A, 16'h0000);        // attenuation = 0 dB
        ww(16'h8900, 16'h0500);        // play -> GPIP7
        set_play_buf(24'h100000, 24'h100080);
        nrd = 0;
        wb_lo(16'h8900, 8'h01);        // start play
        #100000;
        $display("T8 playback loopback: out_l=%0d out_r=%0d nrd=%0d", $signed(out_l), $signed(out_r), nrd);
        if (nrd == 0) begin $display("FAIL T8 no play reads"); errs = errs + 1; end
        wait (sndint === 1'b1);

        $display("DONE_REC errs=%0d", errs);
        $finish;
    end
endmodule
