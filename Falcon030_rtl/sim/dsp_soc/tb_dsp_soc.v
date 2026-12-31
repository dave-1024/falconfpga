// tb_dsp_soc.v - BLI-58 pass 19 (DSP56001): DSP56001 inside falconfpga, SoC-level bench.
// iverilog -g2012 -DDSP_ENABLE [-DDSP_HI_SYNC = pass-18 host path, for the before/after byte-cycle numbers].
// RTL under test: falcon_bus + falcon_io + falcon_dsp (dsp56_*) + falcon_dmasnd; the falcon_core/falcon_soc DSP glue
// (io_ext/io_rdata mux, HREQ 2-FF sync -> level 6, p_iack6, dsp_wd32, YM PA4 -> ym_rst) is copied 1:1 below because
// the WF68K30L (VHDL) cannot run in iverilog. The 030 is a bus-functional model with MC68030 UM ch. 7 asynchronous
// timing: S0 address (rise), S1 AS (+DS read) (fall), DSACK sampled at the S2 end (fall), DS write at S3, data latched
// at the S4 end (fall), AS/DS negated there, next S0 at the next rise. Dynamic bus sizing for the 8-bit port (DSACK0).
// 030 program (TOS 4.04 Dsp_ExecBoot at $E05E74, disassembled from tos404.img): PSG reg 14 bit 4 set (DSP reset), wait,
// bit 4 clear, 512 words byte by byte to $FFA205/6/7 with no polling (dsp_boot.hex + zero fill).
`timescale 1ns/1ps
module tb_dsp_soc;
    reg clk_32 = 1'b0; always #15.625 clk_32 = ~clk_32;
    reg clk = 1'b0; always @(posedge clk_32) clk <= ~clk;      // clk_cpu 16 MHz, rising edges on clk_32 rising edges
    reg reset = 1'b1;
    reg  [31:0] cpu_a = 32'h0, cpu_dout = 32'h0; reg cpu_as_n = 1'b1, cpu_ds_n = 1'b1, cpu_rw = 1'b1;
    reg  [1:0]  cpu_siz = 2'b01; reg [2:0] cpu_fc = 3'b101;
    wire [31:0] cpu_din; wire [1:0] cpu_dsack_n; wire cpu_berr_n, cpu_avec_n;
    wire io_cyc, io_uds, io_lds, io_rw, io_wr; wire [15:1] io_a; wire [15:0] io_wdata, io_rdata_int;
    wire iack_mfp; reg mfp_irq = 1'b0; wire mfp_dtack = iack_mfp && mfp_irq; wire [7:0] mfp_vector = 8'h4C;
    wire dsp_hen; wire [7:0] dsp_rdata, dsp_ivr; wire [1:0] dsp_hfl; wire dsp_done, dsp_irq; wire sel_dsp;
    // ---- falcon_core glue (copied) ----
    reg [1:0] dsp_irq_s = 2'b00; always @(posedge clk) dsp_irq_s <= {dsp_irq_s[0], dsp_irq};
    wire lvl6 = mfp_irq || dsp_irq_s[1];
    reg [2:0] ipl_r = 3'b111; always @(posedge clk) ipl_r <= lvl6 ? 3'b001 : 3'b111;
    wire p_iack6 = (cpu_fc == 3'b111) && !cpu_as_n && cpu_a[19:16] == 4'hF && cpu_a[3:1] == 3'd6;
    wire io_ext = sel_dsp;
`ifdef DSP_HI_SYNC
    wire p_sel_dsp = sel_dsp;
`else
    wire p_sel_dsp = dsp_hen;
`endif
    falcon_bus #(.IO_WAIT(2)) u_bus (
        .clk(clk), .reset(reset), .ttram_en(1'b0), .cpu_a(cpu_a), .cpu_dout(cpu_dout), .cpu_din(cpu_din),
        .cpu_as_n(cpu_as_n), .cpu_ds_n(cpu_ds_n), .cpu_rw(cpu_rw), .cpu_siz(cpu_siz), .cpu_fc(cpu_fc),
        .cpu_dsack_n(cpu_dsack_n), .cpu_berr_n(cpu_berr_n), .cpu_avec_n(cpu_avec_n), .cpu_sterm_n(), .cpu_cback_n(),
        .cpu_cbreq_n(1'b1), .cpu_ciin_n(), .mem_req(), .mem_a(), .mem_we(), .mem_be(), .mem_wdata(), .mem_ack(1'b0),
        .mem_rdata(16'h0), .mem_rd2(), .mem_rdata2(16'h0), .mem_w2(), .mem_wdata2(), .mem_be2(), .mem_rd4(),
        .mem_bq1(32'h0), .mem_bq2(32'h0), .mem_bq3(32'h0), .mem_eack(1'b0), .ext_wr_tog(1'b0),
        .io_cyc(io_cyc), .io_a(io_a), .io_uds(io_uds), .io_lds(io_lds), .io_rw(io_rw), .io_wr(io_wr), .io_wdata(io_wdata),
        .io_rdata(sel_dsp ? {dsp_rdata, dsp_rdata} : io_rdata_int), .io_ext(io_ext), .io_done(dsp_done),
        .iack_mfp(iack_mfp), .mfp_vector(mfp_vector), .mfp_dtack(mfp_dtack),
        .mfp_irq_i(mfp_irq), .dsp_irq(dsp_irq_s[1]), .dsp_ivr(dsp_ivr), .dsp_hen(dsp_hen), .dsp_hrd(dsp_rdata), .dsp_hfl(dsp_hfl),
        .br_want(1'b0), .bus_grant(), .cyc_tog());
    falcon_io #(.MONITOR(2'b10), .MEMCODE(3'd5)) u_io (
        .clk(clk), .reset(reset), .mon_rgb(1'b0), .cyc(io_cyc), .a(io_a), .uds(io_uds), .lds(io_lds), .wr(io_wr),
        .din(io_wdata), .dout(io_rdata_int), .sel_videl(), .sel_nvram_a(), .sel_nvram_d(), .sel_ym(), .sel_mfp(),
        .sel_acia(), .sel_dma(), .videl_d(16'h0), .nvram_d(8'h0), .ym_d(8'h0), .mfp_d(8'h0), .acia_d(8'h0),
        .dma_d(16'h0), .fdc_hd(), .jpad_a(21'd0), .jpad_b(21'd0), .jp_sel(), .jp_wcnt(), .sel_dsp(sel_dsp));
    // ---- YM2149 port A (register 14) snoop: falcon_ym latch; reset value $FF? TOS writes it before Dsp_ExecBoot ----
    reg [3:0] ym_sel = 4'd0; reg [7:0] ym_pa = 8'h00;
    always @(posedge clk) if (io_cyc && io_wr) begin
        if (io_a == 15'h4400) ym_sel <= io_wdata[11:8];
        else if (io_a == 15'h4401 && ym_sel == 4'd14) ym_pa <= io_wdata[15:8];
    end
    // ---- falcon_soc glue (copied) ----
    reg [7:0] dsp_wd32 = 8'hFF; always @(posedge clk_32) dsp_wd32 <= io_wdata[15:8];
    wire ssi_stb, ssi_txfr, ssi_rxfr, ssi_rxen, ssi_drv, ssi_hsreq, ssi_pc5; wire [15:0] ssi_rxd, ssi_txd;
    falcon_dsp dsp (.clk_32(clk_32), .reset(reset), .ym_rst(ym_pa[4]),
        .sel(p_sel_dsp), .a({io_a[5:1], !io_uds}), .rw(io_rw), .wdata(dsp_wd32), .rdata(dsp_rdata), .done(dsp_done),
        .iack6(p_iack6), .mfp_int(mfp_irq), .ext_int_n(1'b1), .irq(dsp_irq), .ivr(dsp_ivr), .hflags(dsp_hfl),
        .ssi_slot_stb(ssi_stb), .ssi_tx_frame(ssi_txfr), .ssi_rx_frame(ssi_rxfr), .ssi_rx_en(ssi_rxen),
        .ssi_rx_data(ssi_rxd), .ssi_tx_data(ssi_txd), .ssi_tx_drv(ssi_drv),
        .ssi_hs_play_req(ssi_hsreq), .ssi_tx_valid(ssi_pc5));
    // ---- DMA memory model for the crossbar fetch (4-phase: req held until ack, ack held until req low): all zero words,
    // except (+BADW=n) the n-th fetched word of the run is $0100 (a nonzero word the DMA2DSP program must count as an error)
    wire m_req; wire [23:1] m_a; reg m_ack = 1'b0; reg [2:0] m_dly = 3'd0; integer m_cnt = 0, badw = -1;
    wire [15:0] m_q = (m_cnt == badw) ? 16'h0100 : 16'h0000;
    always @(posedge clk_32) begin
        if (m_req) begin if (m_dly != 3'd5) m_dly <= m_dly + 3'd1; else if (!m_ack) begin m_ack <= 1'b1; m_cnt <= m_cnt + 1; end end
        else begin m_dly <= 3'd0; m_ack <= 1'b0; end
    end
    // ---- crossbar (falcon_dmasnd), registers written on its clk_32 port ----
    reg s_sel = 1'b0, s_rw = 1'b1; reg [6:1] s_a = 6'd0; reg [15:0] s_wd = 16'h0; wire [15:0] s_rd; wire s_done;
    wire [15:0] out_l, out_r; wire out_tog;
    falcon_dmasnd snd (.clk(clk_32), .reset(reset), .sel(s_sel), .a(s_a), .rw(s_rw), .uds(1'b1), .lds(1'b1), .wdata(s_wd),
        .rdata(s_rd), .done(s_done), .m_req(m_req), .m_we(), .m_a(m_a), .m_d(), .m_ack(m_ack), .m_q(m_q), .sndint(), .soundint(),
        .ym_sample(16'h0), .ym_tog(1'b0), .aud_swap(1'b0), .out_l(out_l), .out_r(out_r), .out_tog(out_tog),
        .ssi_slot_stb(ssi_stb), .ssi_tx_frame(ssi_txfr), .ssi_rx_frame(ssi_rxfr), .ssi_rx_en(ssi_rxen),
        .ssi_rx_data(ssi_rxd), .ssi_tx_data(ssi_txd), .ssi_tx_drv(ssi_drv),
        .ssi_hs_req(ssi_hsreq), .ssi_pc5(ssi_pc5));
    task snd_wr(input [7:0] a8, input [15:0] d);
        begin @(posedge clk_32); s_a <= a8[6:1]; s_rw <= 1'b0; s_wd <= d; s_sel <= 1'b1;
              @(posedge clk_32); while (!s_done) @(posedge clk_32); s_sel <= 1'b0; s_rw <= 1'b1; @(posedge clk_32); end
    endtask
    // ---- 68030 bus-functional model ----
    integer fails = 0; integer ncyc_dsp = 0, cmin = 99, cmax = 0, csum = 0, last_clk = 0;
    reg [7:0] rb; reg [1:0] last_ack;
    task bus(input [31:0] adr, input rw, input [1:0] siz, input [2:0] fc, input [7:0] wb);
        real t0; integer n;
        begin
            @(posedge clk); t0 = $realtime;                                         // S0
            cpu_a <= adr; cpu_rw <= rw; cpu_siz <= siz; cpu_fc <= fc; cpu_dout <= {4{wb}};
            @(negedge clk); cpu_as_n <= 1'b0; if (rw) cpu_ds_n <= 1'b0;             // S1
            @(posedge clk);                                                         // S2
            @(negedge clk); n = 0;                                                  // S2 end: sample DSACK
            while (cpu_dsack_n == 2'b11 && cpu_berr_n && cpu_avec_n && n < 200) begin @(posedge clk); @(negedge clk); n = n + 1; end
            last_ack = cpu_dsack_n; if (!rw) cpu_ds_n <= 1'b0;                       // S3
            if (n >= 200 || !cpu_berr_n) begin $display("FAIL bus error/timeout at %h", adr); fails = fails + 1; end
            @(posedge clk);                                                         // S4
            @(negedge clk); rb = cpu_din[31:24]; cpu_as_n <= 1'b1; cpu_ds_n <= 1'b1; // S4 end: latch, S5
            @(posedge clk); last_clk = $rtoi(($realtime - t0) / 62.5 + 0.5);        // next S0 (task returns at it)
            if (adr[23:6] == 18'h3FE88 && fc != 3'b111) begin
                ncyc_dsp = ncyc_dsp + 1; csum = csum + last_clk; if (last_clk < cmin) cmin = last_clk; if (last_clk > cmax) cmax = last_clk;
            end
            #1;   // the BFM's next S0 is this same rising edge (back-to-back cycles); return just after it
        end
    endtask
    // the BFM returns 1 ns after the next S0 edge: shift back so back-to-back cycles start on that edge
    task wr8(input [23:0] a, input [7:0] d); begin bus({8'hFF, a}, 1'b0, 2'b01, 3'b101, d); end endtask
    task rd8(input [23:0] a, output [7:0] d); begin bus({8'hFF, a}, 1'b1, 2'b01, 3'b101, 8'h00); d = rb; end endtask
    task gap(input integer n); begin repeat (n) @(posedge clk); end endtask
    // long write with dynamic sizing (MC68030 UM 7.2.1): SIZ=00 at A, then 3/2/1 bytes left at A+1.. with DSACK0
    task wr32(input [23:0] a, input [31:0] d);
        integer k; begin
            bus({8'hFF, a}, 1'b0, 2'b00, 3'b101, d[31:24]);
            if (last_ack != 2'b10) begin $display("FAIL wr32 port width %b", last_ack); fails = fails + 1; end
            for (k = 1; k < 4; k = k + 1) bus({8'hFF, a + k[23:0]}, 1'b0, (4 - k) & 2'b11, 3'b101, d[31 - 8*k -: 8]);
        end
    endtask
    task rd32(input [23:0] a, output [31:0] d);
        integer k; begin
            bus({8'hFF, a}, 1'b1, 2'b00, 3'b101, 8'h0); d[31:24] = rb;
            for (k = 1; k < 4; k = k + 1) begin bus({8'hFF, a + k[23:0]}, 1'b1, (4 - k) & 2'b11, 3'b101, 8'h0); d[31 - 8*k -: 8] = rb; end
        end
    endtask
    task iack(output [7:0] v);
        begin bus(32'hFFFFFFFD, 1'b1, 2'b01, 3'b111, 8'h0); v = rb; end
    endtask
    task chk(input [8*64-1:0] what, input [31:0] got, input [31:0] exp);
        begin if (got !== exp) begin $display("FAIL %0s got %h exp %h", what, got, exp); fails = fails + 1; end
              else $display("ok   %0s = %h", what, got); end
    endtask
    // ---- the 030 program ----
    reg [23:0] boot [0:511]; integer i, gapc, t_a, t_b, ssi_n = 0; reg [7:0] v; reg [31:0] l;
    reg [15:0] ssi_seen [0:15];
    always @(posedge clk_32) if (ssi_stb && ssi_drv && ssi_n < 16 && ssi_txd != 16'h0 && (ssi_n == 0 || ssi_seen[ssi_n-1] != ssi_txd)) begin
        ssi_seen[ssi_n] <= ssi_txd; ssi_n <= ssi_n + 1; end
    reg [15:0] dac_l_last = 16'h0; integer dac_n = 0;
    always @(posedge clk_32) if (out_tog !== 1'bx && out_l != dac_l_last) begin dac_l_last <= out_l; dac_n <= dac_n + 1; end
    initial if (!$test$plusargs("DMA2DSP") && !$test$plusargs("RXWAIT")) begin
        if (!$value$plusargs("GAP=%d", gapc)) gapc = 6;   // clocks between boot byte writes: MOVE.B (A0)+,abs.w source read etc.
        for (i = 0; i < 512; i = i + 1) boot[i] = 24'h0;
        $readmemh("dsp_boot.hex", boot);
        repeat (8) @(posedge clk); reset <= 1'b0; repeat (4) @(posedge clk);
        // PSG port A: TOS init leaves bit 4 low; Dsp_ExecBoot: bit 4 = 1 (reset), 2 x 200 Hz ticks (shortened), bit 4 = 0
        wr8(24'hFF8800, 8'h0E); wr8(24'hFF8802, 8'h10); gap(200);
        rd8(24'hFFA202, v); chk("ISR in DSP reset (HW reset values)", v, 8'h06);
        rd8(24'hFFA201, v); chk("CVR after reset", v, 8'h12);
        rd8(24'hFFA203, v); chk("IVR after reset", v, 8'h0F);
        rd8(24'hFFA200, v); chk("ICR after reset", v, 8'h00);
        wr8(24'hFF8800, 8'h0E); wr8(24'hFF8802, 8'h00);
        t_a = $time;
        for (i = 0; i < 512; i = i + 1) begin
            wr8(24'hFFA205, boot[i][23:16]); gap(gapc); wr8(24'hFFA206, boot[i][15:8]); gap(gapc);
            wr8(24'hFFA207, boot[i][7:0]); gap(gapc);
        end
        t_b = $time;
        $display("BOOT 512 words in %0d ns (%0d clk_cpu/word, GAP=%0d)", t_b - t_a, (t_b - t_a) / 62500 * 1000 / 512, gapc);
        $display("BYTECYC boot writes: n=%0d min=%0d max=%0d avg=%0d.%02d clk_cpu", ncyc_dsp, cmin, cmax, csum / ncyc_dsp, (csum * 100 / ncyc_dsp) % 100);
        ncyc_dsp = 0; cmin = 99; cmax = 0; csum = 0;
        // host side checks (UM 10.2.3): register mirror every 8 bytes (U44 A5-A3 not decoded), reg 4 reads 0
        // TRDY = TXDE & !HRDF: the DSP boot loop still has to read the last word out of HRX (poll as a host would)
        i = 0; rd8(24'hFFA20A, v); while ((v & 8'h07) != 8'h06 && i < 100) begin rd8(24'hFFA20A, v); i = i + 1; end
        $display("TRDY after the last boot byte: %0d extra ISR reads", i);
        chk("ISR mirror $FFA20A (TXDE|TRDY after boot)", v & 8'h07, 8'h06);
        rd8(24'hFFA204, v); chk("reg 4 reads 0", v, 8'h00);
        wr8(24'hFFA203, 8'hA0); rd8(24'hFFA23B, v); chk("IVR write/read (mirror $FFA23B)", v, 8'hA0);
        // host command HV=$12 (vector P:$24): DSP sets HF2 -> ISR bit 3
        wr8(24'hFFA201, 8'h92); rd8(24'hFFA201, v); i = 0;
        while ((v & 8'h80) && i < 100) begin rd8(24'hFFA201, v); i = i + 1; end
        chk("CVR HC cleared by the DSP acknowledge", v, 8'h12);
        // HC clears when the DSP takes the vector; the fast IRQ's BSET HF2 lands a few DSP clocks later (poll as a host would)
        i = 0; rd8(24'hFFA202, v); while (!(v & 8'h08) && i < 20) begin rd8(24'hFFA202, v); i = i + 1; end
        $display("HF2 after HC cleared: %0d extra ISR reads", i);
        chk("ISR HF2 from host command ISR", v & 8'h08, 8'h08);
        // word to the DSP: ICR RREQ, then long write to $FFA204 (dynamic sizing: reg 4 + TXH/M/L)
        wr8(24'hFFA200, 8'h01);
        rd8(24'hFFA202, v); i = 0; while (!(v & 8'h02) && i < 100) begin rd8(24'hFFA202, v); i = i + 1; end
        wr32(24'hFFA204, 32'h00ABCDEE);
        $display("BYTECYC wr32: min=%0d max=%0d clk_cpu", cmin, cmax);
        // wait for HREQ -> level 6, then IACK
        i = 0; while (ipl_r != 3'b001 && i < 2000) begin @(posedge clk); i = i + 1; end
        chk("level 6 requested by HREQ", ipl_r, 3'b001);
        rd8(24'hFFA202, v); chk("ISR RXDF + HREQ", v & 8'h81, 8'h81);
        // MFP requests too: it wins the level-6 IACK (daisy chain, U44 IEO)
        mfp_irq <= 1'b1; gap(2); iack(v); chk("IACK 6 with MFP + DSP: MFP vector", v, 8'h4C);
        mfp_irq <= 1'b0; gap(3); iack(v); chk("IACK 6 with DSP only: IVR", v, 8'hA0);
        chk("IVR IACK cycle port width DSACK0", last_ack, 2'b10);
        ncyc_dsp = 0; cmin = 99; cmax = 0; csum = 0;
        rd32(24'hFFA204, l); chk("RX long read (DSP returned word ^ 1)", l, 32'h00ABCDEF);
        $display("BYTECYC rd32: min=%0d max=%0d clk_cpu", cmin, cmax);
        gap(4); rd8(24'hFFA202, v); chk("ISR after RXL read: RXDF 0, HREQ 0", v & 8'h81, 8'h00);
        gap(4); chk("HREQ released", dsp_irq, 1'b0);
        // crossbar: DAC source = DSP (b14:13 = 01), DSP RX = DSP TX loop (b6:5 = 01); HF0 tells the DSP to start the SSI
        snd_wr(8'h32, 16'h2020);
        wr8(24'hFFA200, 8'h09);
        i = 0; rd8(24'hFFA202, v); while (!(v & 8'h01) && i < 20000) begin gap(20); rd8(24'hFFA202, v); i = i + 1; end
        rd8(24'hFFA205, v); l[23:16] = v; rd8(24'hFFA206, v); l[15:8] = v; rd8(24'hFFA207, v); l[7:0] = v;
        $display("SSI: DSP TX words seen on the link: %0d (%h %h %h %h %h %h), DAC L changes %0d, word back %h",
                 ssi_n, ssi_seen[0], ssi_seen[1], ssi_seen[2], ssi_seen[3], ssi_seen[4], ssi_seen[5], dac_n, l[23:0]);
        chk("SSI words on the crossbar link >= 4", ssi_n >= 4, 1);
        chk("first SSI word", ssi_seen[0], 16'h1111);
        chk("DSP read back an SSI RX word from the crossbar loop", l[7:0] == 8'h00 && l[15:8] == l[23:16] && l[23:20] == l[19:16] && l[23:20] >= 4'd1 && l[23:20] <= 4'd6, 1);   // one of $111100..$666600
        chk("DAC followed the DSP words", dac_n >= 2, 1);
        // pass 23: DSP writes to the external RAM (falcon_dsp.dram: X = {1,a}, Y = {0,a}, P = {a14,a})
        chk("ext X:$0400 W=15", dsp.dram[15'h4400], 24'hA5A501); chk("ext Y:$0500 W=15", dsp.dram[15'h0500], 24'h5A5A02);
        chk("ext P:$1000 W=15 (MOVEM)", dsp.dram[15'h1000], 24'hA5A501);
        chk("ext X:$0401 W=0", dsp.dram[15'h4401], 24'h123403); chk("ext Y:$0501 W=0", dsp.dram[15'h0501], 24'h456704);
        chk("ext P:$1001 W=0 (MOVEM)", dsp.dram[15'h1001], 24'h456704);
        chk("ext read X:$0400 W=0 -> Y:$0502", dsp.dram[15'h0502], 24'hA5A501);
        $display("BYTECYC final reads: min=%0d max=%0d clk_cpu", cmin, cmax);
        $display("RESULT %s fails=%0d", fails ? "FAIL" : "PASS", fails);
        $finish;
    end
    // ---- +DMA2DSP: DMA play -> DSP SSI RX handshake with the real DMA2DSP.LOD (Atari F030TEST) on the DSP ----
    // The program (dma2dsp_boot.hex = lod2hex.py DMA2DSP.LOD, bootstrap from P:0 like Dsp_ExecBoot) sets SSI RX, pulses PC4
    // (PCD 1 -> 0) to request one crossbar word, waits RDF, reads RX and counts nonzero words; after every 4096 words it
    // sends 4 words to the host (Hatari: 0 0 0 $1000 for all-zero DMA data; the 3rd is the error count). +BADW=n makes the
    // n-th DMA word nonzero (the error count must then be > 0), +LATE=1 writes the crossbar after the DSP started (first
    // PC4 pulses before $8932: the free-running state must still feed the DSP), +NBLK=n blocks (default 1).
    integer dmaerr = 0, hs_dl = 0;
    always @(posedge clk_32) if (ssi_stb && ssi_rxen && snd.hs_act) hs_dl <= hs_dl + 1;
    integer pc4_n = 0; always @(posedge clk_32) if (ssi_hsreq) pc4_n <= pc4_n + 1;
    // BLI-67 (Sonolumineszenz): rxw_boot.hex sends 8 words $000100+k, each after a ~1.5 us DSP delay (REP 24 NOP);
    // the host polls RXDF once, then reads all 8 with back-to-back MOVE.W ($FFA206) and no RXDF polling (as Avena's
    // GET/CAL loops). The bus must hold the RXM byte until RXDF (S_DSPW); -DBLI67_NO_HWAIT shows the old stale reads.
    reg [15:0] rxw_w; integer rxw_k, rxw_n;
    initial if ($test$plusargs("RXWAIT")) begin
        for (i = 0; i < 512; i = i + 1) boot[i] = 24'h0;
        $readmemh("rxw_boot.hex", boot);
        repeat (8) @(posedge clk); reset <= 1'b0; repeat (4) @(posedge clk);
        wr8(24'hFF8800, 8'h0E); wr8(24'hFF8802, 8'h10); gap(200);
        wr8(24'hFF8800, 8'h0E); wr8(24'hFF8802, 8'h00);
        for (i = 0; i < 512; i = i + 1) begin
            wr8(24'hFFA205, boot[i][23:16]); gap(6); wr8(24'hFFA206, boot[i][15:8]); gap(6); wr8(24'hFFA207, boot[i][7:0]); gap(6);
        end
        rxw_n = 0; v = 8'h00;
        while (!v[0] && rxw_n < 20000) begin rd8(24'hFFA202, v); rxw_n = rxw_n + 1; end
        if (!v[0]) begin $display("FAIL RXWAIT: no first word"); fails = fails + 1; end
        for (rxw_k = 0; rxw_k < 8; rxw_k = rxw_k + 1) begin
            rd8(24'hFFA206, v); rxw_w[15:8] = v; rd8(24'hFFA207, v); rxw_w[7:0] = v;
            chk("RXWAIT word", {16'h0, rxw_w}, 32'h100 + rxw_k);
            gap(2);
        end
        $display("BYTECYC rx reads: n=%0d min=%0d max=%0d clk_cpu", ncyc_dsp, cmin, cmax);
        $display("RESULT %s fails=%0d (RXWAIT)", fails ? "FAIL" : "PASS", fails);
        $finish;
    end
    initial if ($test$plusargs("DMA2DSP")) begin : dma2dsp
        integer nblk, b, k, n, late, errsum, dmaw0; reg [23:0] w [0:3]; reg [23:0] t24; integer bw;
        if (!$value$plusargs("NBLK=%d", nblk)) nblk = 1;
        late = $test$plusargs("LATE"); if ($value$plusargs("BADW=%d", bw)) badw = bw;
        gapc = 6; for (i = 0; i < 512; i = i + 1) boot[i] = 24'h0;
        $readmemh("dma2dsp_boot.hex", boot);
        repeat (8) @(posedge clk); reset <= 1'b0; repeat (4) @(posedge clk);
        if (!late) begin   // DMA2DSP.PRG order: crossbar + DMA frame registers first, DMA start after the DSP is loaded
            snd_wr(8'h20, 16'h0040); snd_wr(8'h30, 16'h0000); snd_wr(8'h32, 16'h0080); snd_wr(8'h34, 16'h0001);
            snd_wr(8'h02, 16'h0001); snd_wr(8'h04, 16'h0000); snd_wr(8'h06, 16'h0000);       // frame start $010000
            snd_wr(8'h0E, 16'h0001); snd_wr(8'h10, 16'h0040); snd_wr(8'h12, 16'h0000);       // frame end   $014000
        end
        if ($test$plusargs("REPLAY")) begin : replay
            // Hatari's real host-port traffic of TOS 4.04 for DMA2DSP.PRG (replay_ev.hex, genrep.py): boot-time DSP reset +
            // 512-word bootstrap + the TOS DSP-OS install into external P RAM, then Dsp_LoadProg's reset + 512-word
            // bootstrap (jmp $7EA9 into the installed OS) + the OS loader words (each polled for TRDY like TOS does)
            reg [31:0] rev [0:2047]; integer re, rbw, rg, wg, pn;
            if (!$value$plusargs("RGAP=%d", rg)) rg = 6;
            if (!$value$plusargs("WGAP=%d", wg)) wg = 40;
            for (re = 0; re < 2048; re = re + 1) rev[re] = 32'hFF000000;
            $readmemh("replay_ev.hex", rev);
            rbw = 0; re = 0;
            while (rev[re][31:24] != 8'hFF) begin
                if (rev[re][31:24] == 8'd3) begin
                    wr8(24'hFF8800, 8'h0E); wr8(24'hFF8802, rev[re][7:0]); gap(200);
                    if (rev[re][4]) rbw = 0;
                end else begin
                    if (rbw >= 512) begin   // OS loader phase: TOS polls ISR.TRDY before every word
                        pn = 0; rd8(24'hFFA202, v); while (!(v & 8'h02) && pn < 3000) begin gap(20); rd8(24'hFFA202, v); pn = pn + 1; end
                        if (pn >= 3000) begin $display("FAIL replay event %0d (word %0d after reset): host never ready (TRDY) t=%0t pc=%h", re, rbw, $time, dsp.dsp.dbg_pc); fails = fails + 1; rev[re + 1] = 32'hFF000000; end
                    end
                    wr8(24'hFFA205, rev[re][23:16]); gap(rg); wr8(24'hFFA206, rev[re][15:8]); gap(rg); wr8(24'hFFA207, rev[re][7:0]); gap(rbw >= 512 ? wg : rg);
                    rbw = rbw + 1;
                end
                if (re % 100 == 0) $display("replay event %0d t=%0t dsp pc=%h", re, $time, dsp.dsp.dbg_pc);
                re = re + 1;
            end
            $display("REPLAY done: %0d events, dsp pc=%h t=%0t", re, dsp.dsp.dbg_pc, $time);
            if ($test$plusargs("REPSTOP")) begin $display("RESULT %s fails=%0d (REPLAY, +REPSTOP)", fails ? "FAIL" : "PASS", fails); $finish; end
        end else begin
        wr8(24'hFF8800, 8'h0E); wr8(24'hFF8802, 8'h10); gap(200); wr8(24'hFF8800, 8'h0E); wr8(24'hFF8802, 8'h00);
        for (i = 0; i < 512; i = i + 1) begin
            wr8(24'hFFA205, boot[i][23:16]); gap(gapc); wr8(24'hFFA206, boot[i][15:8]); gap(gapc);
            wr8(24'hFFA207, boot[i][7:0]); gap(gapc);
        end
        end
        if (late) begin
            gap(2000);
            snd_wr(8'h20, 16'h0040); snd_wr(8'h30, 16'h0000); snd_wr(8'h32, 16'h0080); snd_wr(8'h34, 16'h0001);
            snd_wr(8'h02, 16'h0001); snd_wr(8'h04, 16'h0000); snd_wr(8'h06, 16'h0000);
            snd_wr(8'h0E, 16'h0001); snd_wr(8'h10, 16'h0040); snd_wr(8'h12, 16'h0000);
        end
        gap(4000); if (late) chk("LATE: DSP PC4 request pulses seen before the DMA start >= 1", pc4_n >= 1, 1);
        snd_wr(8'h00, 16'h0003);                                                             // DMA play on, loop
        dmaerr = 0; errsum = 0;
        for (b = 0; b < nblk; b = b + 1) begin
            for (k = 0; k < 4; k = k + 1) begin
                n = 0; rd8(24'hFFA202, v); while (!(v & 8'h01) && n < 400000) begin gap(40); rd8(24'hFFA202, v); n = n + 1; end
                if (n >= 400000) begin $display("FAIL block %0d word %0d: no host word from the DSP (t=%0t pc4=%0d hs_dl=%0d fetched=%0d)", b, k, $time, pc4_n, hs_dl, m_cnt); fails = fails + 1; k = 4; b = nblk; end
                else begin rd8(24'hFFA205, v); t24[23:16] = v; rd8(24'hFFA206, v); t24[15:8] = v; rd8(24'hFFA207, v); t24[7:0] = v; w[k] = t24; end
            end
            if (b < nblk) begin
                $display("DMA2DSP block %0d: B2/A2/N0.. words %h %h %h %h  t=%0t pc4=%0d delivered=%0d fetched=%0d", b, w[0], w[1], w[2], w[3], $time, pc4_n, hs_dl, m_cnt);
                errsum = errsum + w[2];
                chk("block word 4 (4096 words counted)", w[3], 24'h001000);
            end
        end
        if (badw < 0) chk("error count (3rd word) over all blocks", errsum, 0);
        else begin $display("BADW=%0d: error count %0d", badw, errsum); chk("nonzero DMA word detected as an error", errsum >= 1, 1); end
        chk("DMA fetched data (m_cnt)", m_cnt >= 16, 1);
        // +LATE: the first few words (before the first $8932 write arms the handshake) are free-running, so they are not counted
        // +REPLAY: the DSP enables SSI RX while the crossbar is still free-running (before the first PC4 pulse arms the handshake); the last
        // free-run word (0, 250 ns before pulse #1) sets RDF and is read as the DSP's first word, so the DSP counts it but hs_dl does not (P56)
        chk("handshake delivered >= 4096*nblk words (-64 when LATE, -1 stale free-run word when REPLAY)", hs_dl >= 4096 * nblk - (late ? 64 : 0) - ($test$plusargs("REPLAY") ? 1 : 0), 1);
        chk("PC4 request pulses >= words delivered by handshake", pc4_n >= hs_dl, 1);
        chk("handshake mode active at the end (PC4 armed)", snd.hs_act, 1);
        $display("RESULT %s fails=%0d (DMA2DSP)", fails ? "FAIL" : "PASS", fails);
        $finish;
    end
    // +ITRACE=start_ps: print every instruction start (pc, opcode, r0/r1, LA/LC) from that time on (max 400 lines)
    integer its = -1, itn = 0;
    initial if ($value$plusargs("ITRACE=%d", its)) ;
    // (dbg_istart is combinational inside plan_cycle; sample dbg_retire/dbg_pc/dbg_ir_e 1 ns after the edge at rcnt==0 like tb_dsp.v)
    integer itmax = 400; initial if (!$value$plusargs("ITMAX=%d", itmax)) itmax = 400;
    always @(posedge clk_32) begin #1;
      if (its >= 0 && $time >= its && itn < itmax && dsp.dsp_rst_n && dsp.dsp.u_phase.rcnt == 0 && dsp.dsp.dbg_retire) begin
        itn = itn + 1; $display("IT t=%0t pc=%h op=%h r0=%h r1=%h la=%h lc=%h sp=%h", $time, dsp.dsp.dbg_pc, dsp.dsp.dbg_ir_e,
            dsp.dsp.u_core.r[0], dsp.dsp.u_core.r[1], dsp.dsp.u_core.la, dsp.dsp.u_core.lc, dsp.dsp.u_core.sp);
      end
    end
    initial if ($test$plusargs("DBG")) forever begin #2000 $display("DBG t=%0t rst_n=%b pc=%h ym=%h hen=%b txde=%b hrdf=%b pbc=%h", $time, dsp.dsp_rst_n, dsp.dsp.dbg_pc, ym_pa, dsp_hen, dsp.dsp.u_hi.txde, dsp.dsp.u_core.hrdf_v, dsp.dsp.u_core.pio_pbc); end
    initial begin if ($test$plusargs("DMA2DSP")) #400000000; else #20000000; $display("FAIL global timeout"); $finish; end
endmodule
