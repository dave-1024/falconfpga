// tb_sdram_fast.v - SDR-1: falcon_sdram_fast (80 MHz) + falcon_bus + a timed W9825G6KH model.
// Clocks from one 800 MHz "VCO" tick like pll_160m: clk_sd = /10, clk32 = /25, clk_cpu = /50, all rising together.
// Board model: pad clock leads clk_sd by PAD_LEAD, pad/board delay TPAD on clock and commands, tAC/tOH on reads.
// Traffic: loader fills region L, then scanout (burst-2) reads L, floppy DMA writes/reads region D, the CPU
// (030 bus BFM through falcon_bus) writes/reads region C and long-reads L, all at once. Every read is checked.
// Run: iverilog -g2012 -s tb_sdram_fast -o t tb_sdram_fast.v ../hdl/bus/falcon_sdram_fast.v ../hdl/bus/falcon_bus.v \
//        ../hdl/peri/falcon_fdc.v && vvp t        (add -DFDC_OLD for the pre-S7 FDC RAM master: the FDC stream test FAILS;
//        -DSTART: start-up order test, loader request during init + a por glitch, CPU released right after the last ack)
// S7: FDC stream test = falcon_fdc_ram_master (the real falcon_fdc RAM master) fed like dma.v (registered FIFO word,
// pointer advances on the rdy_i rising edge) writes 512 words back to back, then they are read back 4-phase and checked.
`timescale 1ns/1ps
// TT5b (3 Dec 2026): tb_tt3 + early DSACK (cpu_eack). The TT5 fast slot start was dropped after the Fmax gate failed. The BFM samples the read
// data like the WF68K30L / MC68030: DSACK seen on clock k (registered on k-1), data latched at the falling edge in S4 (the
// falling edge after clock k). -DTTOFF: ttram_en = 0 (TT tests skipped) to compare the ST path with tb_tt3 on TT4 RTL.
// Extra TT5 tests: S_TTD data-valid assertion, back-to-back mixed TT/ST random cycles, posted TT write then read.
// TT6 (3 Dec 2026, EXPERIMENTAL): tb_tt5 + TT-RAM burst line fills (falcon_bus S_TTD STERM + CBACK, S_B1..S_B3; falcon_sdram_fast
// mem_rd4 8-READ critical-long-first slot). The BFM cycbst() drives CBREQ with AS like the WF68K30L (TT6a core) and samples
// like the core: STERM seen low on a rising edge = that long is latched on that edge, then one beat per rising edge while STERM
// stays low (AS negated after the first long, as the TT6a core does). Every beat is checked against the byte shadow in wrap order.
// -DTTOFF: ttram_en = 0, the log must match tb_tt5 -DTTOFF on TT5b RTL (STERM/CBACK never asserted).
// Run: iverilog -g2012 -s tb_tt6 -o t6 tb_tt6.v ../hdl/bus/falcon_sdram_fast.v ../hdl/bus/falcon_bus.v ../hdl/peri/falcon_fdc.v && vvp t6
module tb_tt6;
    parameter real PAD_LEAD = 1.875, TPAD = 3.0, TCO = 3.0, TAC = 6.0, TOH = 3.0, TBRD = 1.0;
    integer n = 0;
    reg vco = 0; always #0.625 begin vco = ~vco; n = n + 1; end
    wire clk_sd  = (n % 20) < 10;
    wire clk32   = (n % 50) < 25;
    wire clk_cpu = (n % 100) < 50;

    reg por = 1'b1;
    // +seed=N: advance the global $random sequence N steps first (different traffic phases)
    integer seedn, seedd; initial if ($value$plusargs("seed=%d", seedn)) repeat (seedn) seedd = $random;
    // ---------------- DUT ----------------
    wire        sd_cs, sd_we, sd_ras, sd_cas, ram_ready;
    wire [31:0] sd_data; wire [12:0] sd_addr; wire [3:0] sd_dqm; wire [1:0] sd_ba;
    reg vid_req = 0; reg [23:1] vid_a = 0; wire vid_ack; wire [15:0] vid_q, vid_q2;
    // M0 line fetch (-DLF replaces the burst-2 scanout traffic with line fetches into the raw line buffer)
    reg lf_tgl = 0, lf_bank = 0; reg [23:4] lf_a = 0; reg [6:0] lf_n = 0; reg [10:0] lf_ra = 0; wire lf_done_tgl; wire [15:0] lf_q;
    reg dma_req = 0, dma_we = 0; reg [23:1] dma_a = 0; reg [15:0] dma_d = 0; wire dma_ack; wire [15:0] dma_q;
    reg ld_req = 0; reg [23:1] ld_a = 0; reg [15:0] ld_d = 0; wire ld_ack;
    wire mem_req, mem_we, mem_ack, mem_rd2, mem_w2, mem_eack, mem_rd4; wire [31:0] mem_bq1, mem_bq2, mem_bq3; wire [24:1] mem_a; wire [15:0] mem_wdata2; wire [1:0] mem_be2; wire [1:0] mem_be; wire [15:0] mem_wdata, mem_rdata, mem_rdata2;
    wire ext_wr_tog;
    // S7 FDC stream test: falcon_fdc_ram_master drives the DMA port while fdc_mode = 1
    reg fdc_mode = 0, fdc_go = 0; reg [15:0] fbuf [0:511]; reg [9:0] frp = 0; reg [15:0] fdat = 0; reg frdy_d = 0;
    reg [23:1] fdc_a = 0; wire f_req, f_rdy; wire [15:0] f_q;
`ifdef FDC_OLD
    localparam FDC_WAIT = 0;
`else
    localparam FDC_WAIT = 1;
`endif
    falcon_fdc_ram_master #(.WAIT_ACK_LOW(FDC_WAIT)) u_frm (.clk(clk32), .reset(por), .br(fdc_go && frp < 10'd512),
        .ram_ack(fdc_mode && dma_ack), .ram_rdata(dma_q), .ram_req(f_req), .ram_q(f_q), .rdy_i(f_rdy));
    always @(posedge clk32) begin
        frdy_d <= f_rdy; fdat <= fbuf[frp[8:0]];                   // dma.v: fifo_data_out <= fifo[rptr]
        if (f_rdy && !frdy_d) frp <= frp + 10'd1;                 // dma.v: rptr++ on ram_access_strobe
        if (f_req && dma_ack && fdc_mode) fdc_a <= fdc_a + 23'd1; // falcon_fdc: dma_a++ on ram_req && ram_ack
    end
    wire        x_dma_req = fdc_mode ? f_req : dma_req;
    wire        x_dma_we  = fdc_mode ? 1'b1  : dma_we;
    wire [23:1] x_dma_a   = fdc_mode ? fdc_a : dma_a;
    wire [15:0] x_dma_d   = fdc_mode ? fdat  : dma_d;
`ifdef OLD
    // baseline: falcon_sdram_arb + sdram.v at 32 MHz (pad clock from clk32)
    wire sd_cs_i, sd_we_i, sd_refresh, sd_ecs, sd_rd2; wire [21:0] sd_waddr; wire [1:0] sd_ds, sd_st_ba; wire [15:0] sd_din, sd_dout, sd_dout2;
    falcon_sdram_arb arb (.clk(clk32), .reset(por), .ram_ready(ram_ready),
        .sd_cs(sd_cs_i), .sd_we(sd_we_i), .sd_refresh(sd_refresh), .sd_ecs(sd_ecs), .sd_addr(sd_waddr), .sd_ds(sd_ds), .sd_din(sd_din),
        .sd_dout(sd_dout), .sd_dout2(sd_dout2), .sd_rd2(sd_rd2), .sd_ba(sd_st_ba),
        .vid_req(vid_req), .vid_a(vid_a), .vid_ack(vid_ack), .vid_q(vid_q), .vid_q2(vid_q2),
        .dma_req(dma_req), .dma_we(dma_we), .dma_a(dma_a), .dma_d(dma_d), .dma_ack(dma_ack), .dma_q(dma_q),
        .ld_req(ld_req), .ld_a(ld_a), .ld_d(ld_d), .ld_ack(ld_ack),
        .cpu_req(mem_req), .cpu_a(mem_a), .cpu_we(mem_we), .cpu_be(mem_be), .cpu_d(mem_wdata), .cpu_ack(mem_ack), .cpu_q(mem_rdata),
        .cpu_rd2(mem_rd2), .cpu_q2(mem_rdata2), .ext_wr_tog(ext_wr_tog));
    sdram sdram (.clk(clk32), .reset_n(~por), .ready(ram_ready), .sd_clk(), .sd_cke(), .sd_data(sd_data), .sd_addr(sd_addr),
        .sd_dqm(sd_dqm), .sd_ba(sd_ba), .sd_cs(sd_cs), .sd_we(sd_we), .sd_ras(sd_ras), .sd_cas(sd_cas),
        .refresh(sd_refresh), .din(sd_din), .dout(sd_dout), .dout2(sd_dout2), .addr(sd_waddr), .ds(sd_ds), .cs(sd_cs_i), .ecs(sd_ecs),
        .we(sd_we_i), .zmask(1'b0), .st_ba(sd_st_ba), .st_rd2(sd_rd2));
    wire ctl_clk = clk32; localparam real TCK = 31.25; wire ctl_oe = sd_cs_i && sd_we_i;
`else
    reg por_glitch = 0;
    realtime t_por = 0, t_rdy = 0;
    always @(negedge por) t_por = $realtime;
    always @(negedge por_glitch) begin t_por = $realtime; t_rdy = 0; end
    always @(posedge clk32) if (t_rdy == 0 && t_por > 0 && !por_glitch && ram_ready === 1'b1) t_rdy = $realtime;
    falcon_sdram_fast #(.INIT_WAIT(200), .REF_INT(300)) dut (
        .clk_sd(clk_sd), .clk_32(clk32), .reset(por | por_glitch),
        .sd_clk(), .sd_cke(), .sd_cs(sd_cs), .sd_we(sd_we), .sd_ras(sd_ras), .sd_cas(sd_cas),
        .sd_data(sd_data), .sd_addr(sd_addr), .sd_dqm(sd_dqm), .sd_ba(sd_ba), .ram_ready(ram_ready),
        .vid_req(vid_req), .vid_a(vid_a), .vid_ack(vid_ack), .vid_q(vid_q), .vid_q2(vid_q2),
        .dma_req(x_dma_req), .dma_we(x_dma_we), .dma_a(x_dma_a), .dma_d(x_dma_d), .dma_ack(dma_ack), .dma_q(dma_q),
        .ld_req(ld_req), .ld_a(ld_a), .ld_d(ld_d), .ld_ack(ld_ack),
        .cpu_req(mem_req), .cpu_a(mem_a), .cpu_we(mem_we), .cpu_be(mem_be), .cpu_d(mem_wdata), .cpu_rd2(mem_rd2), .cpu_eack(mem_eack), .cpu_rd4(mem_rd4), .cpu_bq1(mem_bq1), .cpu_bq2(mem_bq2), .cpu_bq3(mem_bq3), .cpu_w2(mem_w2), .cpu_d2(mem_wdata2), .cpu_be2(mem_be2),
        .cpu_ack(mem_ack), .cpu_q(mem_rdata), .cpu_q2(mem_rdata2), .cpu_ack_32(), .cpu_q_32(), .ext_wr_tog(ext_wr_tog),
        .lf_tgl(lf_tgl), .lf_a(lf_a), .lf_n(lf_n), .lf_bank(lf_bank), .lf_done_tgl(lf_done_tgl), .lf_ra(lf_ra), .lf_q(lf_q));

    wire ctl_clk = clk_sd; localparam real TCK = 12.5; wire ctl_oe = ~dut.dq_oen[0];
`endif
    reg reset_cpu = 1'b1;
    reg cpu_as_n = 1, cpu_ds_n = 1, cpu_rw = 1; reg [31:0] cpu_a = 0, cpu_dout = 0; reg [1:0] cpu_siz = 0;
    wire [31:0] cpu_din; wire [1:0] cpu_dsack_n; wire cpu_berr_n, cpu_avec_n, cpu_ciin_n;
    reg cpu_cbreq_n = 1; wire cpu_sterm_n, cpu_cback_n;
    `ifdef TTOFF
    localparam TTEN = 1'b0;
`else
    localparam TTEN = 1'b1;
`endif
    falcon_bus #(.IO_WAIT(2)) u_bus (.clk(clk_cpu), .reset(reset_cpu), .ttram_en(TTEN),
        .mem_eack(mem_eack), .mem_rd4(mem_rd4), .mem_bq1(mem_bq1), .mem_bq2(mem_bq2), .mem_bq3(mem_bq3),
        .cpu_cbreq_n(cpu_cbreq_n), .cpu_sterm_n(cpu_sterm_n), .cpu_cback_n(cpu_cback_n), .mem_w2(mem_w2), .mem_wdata2(mem_wdata2), .mem_be2(mem_be2),
        .cpu_a(cpu_a), .cpu_dout(cpu_dout), .cpu_din(cpu_din), .cpu_as_n(cpu_as_n), .cpu_ds_n(cpu_ds_n), .cpu_rw(cpu_rw),
        .cpu_siz(cpu_siz), .cpu_fc(3'b101), .cpu_dsack_n(cpu_dsack_n), .cpu_berr_n(cpu_berr_n), .cpu_avec_n(cpu_avec_n),
        .cpu_ciin_n(cpu_ciin_n), .mem_req(mem_req), .mem_a(mem_a), .mem_we(mem_we), .mem_be(mem_be), .mem_wdata(mem_wdata),
        .mem_ack(mem_ack), .mem_rdata(mem_rdata), .mem_rd2(mem_rd2), .mem_rdata2(mem_rdata2), .ext_wr_tog(ext_wr_tog),
        .io_cyc(), .io_a(), .io_uds(), .io_lds(), .io_rw(), .io_wr(), .io_wdata(), .io_rdata(16'h0), .io_ext(1'b0), .io_done(1'b0),
        .iack_mfp(), .mfp_vector(8'h0), .mfp_dtack(1'b0), .br_want(1'b0), .bus_grant(), .cyc_tog());

    // ---------------- board + W9825G6KH model ----------------
    reg pclk = 0; always @(ctl_clk) pclk <= #(TCK - PAD_LEAD + TPAD) ctl_clk;   // chip clock pin (transport delay)
    wire [2:0] c_cmd; wire [12:0] c_a; wire [1:0] c_ba, c_dqm; wire [15:0] c_dq_in; wire c_oe;
    assign #(TCO) c_cmd = {sd_ras, sd_cas, sd_we};
    assign #(TCO) c_a = sd_addr; assign #(TCO) c_ba = sd_ba; assign #(TCO) c_dqm = sd_dqm[1:0];
    assign #(TCO) c_dq_in = sd_data[15:0];
    assign #(TCO) c_oe = ctl_oe;
    reg [15:0] q_drv = 16'h0; reg q_en = 0;
    assign #(TBRD) sd_data[15:0] = q_en ? q_drv : 16'bz;
    localparam ACT=3'b011, RD=3'b101, WR=3'b100, PRE=3'b010, REF=3'b001, MRS=3'b000;
    reg [15:0] mem [0:(1<<24)-1];
    reg act [0:3]; reg [12:0] row [0:3]; realtime t_act [0:3], t_pre [0:3], t_wr [0:3], t_ref, t_lastref;
    reg mrs_done = 0; integer merr = 0, i, nref = 0;
    real tck = TCK;
    initial begin for (i=0;i<4;i=i+1) begin act[i]=0; t_act[i]=-1000; t_pre[i]=-1000; t_wr[i]=-1000; end t_ref=-1000; t_lastref=0; end
    task mE(input [8*48:1] s); begin merr = merr + 1; if (merr < 20) $display("%t MODEL ERR %0s", $time, s); end endtask
    reg rd_prev = 0; reg [23:0] rd_adr; realtime drop_t = 0;
    always @(posedge pclk) begin
        // CL2: data for the READ sampled at edge c0 is valid tAC after c1 until tOH after c2
        if (rd_prev) begin q_drv <= #(TAC) mem[rd_adr]; q_en <= #(TAC) 1'b1; drop_t = $realtime + tck + TOH; end
        rd_prev <= (c_cmd == RD); rd_adr <= {c_ba, row[c_ba], c_a[8:0]};
    end
    always @(posedge pclk) begin #(TOH); if (q_en && $realtime >= drop_t - 0.01) q_en = 0; end
    always @(posedge pclk) begin
        if (c_oe && q_en) mE("bus contention");
        case (c_cmd)
        ACT: begin
            if (!mrs_done) mE("ACT before MRS");
            if (act[c_ba]) mE("ACT on open bank");
            if ($realtime - t_act[c_ba] < 60 - 0.01) mE("tRC");
            if ($realtime - t_pre[c_ba] < 18 - 0.01) mE("tRP");
            if ($realtime - t_ref < 60 - 0.01) mE("tRFC");
            act[c_ba] = 1; row[c_ba] = c_a; t_act[c_ba] = $realtime; end
        RD, WR: begin
            if (!act[c_ba]) mE("RD/WR on idle bank");
            if ($realtime - t_act[c_ba] < 18 - 0.01) mE("tRCD");
`ifndef OLD
            if (c_a[10]) mE("unexpected auto precharge");
`endif
            if (c_cmd == RD) begin
                if (c_dqm != 2'b00) mE("read DQM");
            end else begin
                if (^c_dq_in === 1'bx) mE("write data X");
                if (!c_oe) mE("write without DQ drive");
                if (!c_dqm[1]) mem[{c_ba, row[c_ba], c_a[8:0]}][15:8] = c_dq_in[15:8];
                if (!c_dqm[0]) mem[{c_ba, row[c_ba], c_a[8:0]}][7:0]  = c_dq_in[7:0];
                t_wr[c_ba] = $realtime;
            end end
        PRE: for (i=0;i<4;i=i+1) if (c_a[10] || i == c_ba) begin
            if (act[i] && $realtime - t_act[i] < 42 - 0.01) mE("tRAS");
            if (act[i] && $realtime - t_wr[i] < 2*tck - 0.01) mE("tWR");
            act[i] = 0; t_pre[i] = $realtime; end
`ifdef OLD
        default: ;
        endcase
        if ((c_cmd == RD || c_cmd == WR) && c_a[10]) begin act[c_ba] = 0; t_pre[c_ba] = $realtime + tck; end
        case (c_cmd)
`endif
        REF: begin
            for (i=0;i<4;i=i+1) if (act[i] || $realtime - t_pre[i] < 18 - 0.01) mE("REF with bank busy");
            if ($realtime - t_ref < 60 - 0.01) mE("tRFC REF-REF");
            if (mrs_done && nref > 2 && $realtime - t_lastref > 7800) mE("refresh interval > 7.8us");
            t_ref = $realtime; t_lastref = $realtime; nref = nref + 1; end
        MRS: begin if (c_a != 13'h0220) mE("mode value"); mrs_done = 1; end
        default: ;
        endcase
    end

    // ---------------- traffic ----------------
    function [23:1] wa(input [1:0] reg_, input [11:0] i);   // region word address, spans both banks / many rows
        wa = {i[11], {reg_, i[10:9], 9'b101001101}, i[8:0]};
    endfunction
    function [15:0] pat(input [11:0] i); pat = {i[3:0], ~i[11:0]} ^ 16'h5A3C; endfunction
    integer errors = 0, k, vchk = 0, dchk = 0, cchk = 0;
    reg [15:0] cshadow [0:4095];
    reg traffic = 0, ldone = 0;

    // loader (clk32): fill region 0 with pat()
    initial begin
        @(negedge por);
`ifdef START
        // -DSTART: start-up order test. The loader raises its first request straight after por (during the 200 us
        // init, before ram_ready), and a por glitch (PLL lock drop) re-runs the init while a request is pending.
        @(posedge clk32); ld_a <= wa(2'd0, 0); ld_d <= pat(0); ld_req <= 1;
        repeat (40) @(posedge clk32); por_glitch = 1; repeat (6) @(posedge clk32); por_glitch = 0;
        k = 1; while (!ld_ack) @(posedge clk32);
        for (k = 1; k < 4096; k = k + 1) begin
`else
        @(posedge clk32); while (!ram_ready) @(posedge clk32);
        for (k = 0; k < 4096; k = k + 1) begin
`endif
            @(posedge clk32); while (ld_req || ld_ack) begin if (ld_req && ld_ack) ld_req <= 0; @(posedge clk32); end
            ld_a <= wa(2'd0, k); ld_d <= pat(k); ld_req <= 1;
        end
        @(posedge clk32); while (!ld_ack) @(posedge clk32); ld_req <= 0;
        ldone = 1;
    end
    // scanout (clk32): burst-2 reads of region 0, raised again only when req and ack are both low
    integer vi = 0;
`ifdef LF
    // line fetches of region 0: random 8-aligned start, 1..96 bursts (may cross 512-word rows), random bank; every word
    // read back through lf_ra/lf_q and checked; MB/s = bytes / (toggle -> done seen in clk32)
    integer lfw = 0, lfbytes = 0, lfbad = 0, lfn_i, lfi0, lfk, lfmax; realtime lft0, lftsum = 0;
    // own linear test area: word address 23'h300000.. (byte 0x600000), 8192 words, outside the 4 scattered regions
    function [15:0] lpat(input integer i); lpat = i[15:0] ^ {i[7:0], i[15:8]} ^ 16'hC35A; endfunction
    integer lfz;
    initial for (lfz = 0; lfz < 8192; lfz = lfz + 1) mem[24'h300000 + lfz] = lpat(lfz);
    initial begin
        wait (traffic);
        while (1) begin
            @(posedge clk32);
            if (traffic) begin
                lfi0 = ($random & 8191) & ~7;
                lfmax = (8192 - lfi0) / 8; if (lfmax > 96) lfmax = 96;   // may cross SDRAM rows (each burst ACTs its own)
                lfn_i = 1 + (($random & 255) % lfmax);
                lf_a <= (24'h600000 >> 4) + (lfi0 >> 3); lf_n <= lfn_i[6:0]; lf_bank <= $random;
                @(posedge clk32); lf_tgl <= ~lf_tgl; lft0 = $realtime;
                @(posedge clk32);
                while (lf_done_tgl != lf_tgl) @(posedge clk32);
                lftsum = lftsum + ($realtime - lft0); lfbytes = lfbytes + 16 * lfn_i;
                for (lfk = 0; lfk < 8 * lfn_i; lfk = lfk + 1) begin
                    lf_ra <= {lf_bank, lfk[9:0]}; @(posedge clk32); @(posedge clk32); #1;
                    if (lf_q !== lpat(lfi0 + lfk)) begin lfbad = lfbad + 1; errors = errors + 1;
                        if (lfbad < 8) $display("%t LF ERR i0=%0d k=%0d n=%0d q=%h exp %h", $time, lfi0, lfk, lfn_i, lf_q, lpat(lfi0 + lfk)); end
                end
                lfw = lfw + 1; vchk = vchk + 1;
                if (lfw % 20 == 0) $display("LF %0d fetches, %0d B, %0.1f MB/s while fetching, bad %0d", lfw, lfbytes, lfbytes * 1000.0 / lftsum, lfbad);
                repeat ($random & 63) @(posedge clk32);
            end
        end
    end
    always @(posedge clk32) if (0) begin
`else
    always @(posedge clk32) if (traffic) begin
`endif
        if (vid_req && vid_ack) begin
            vid_req <= 0; vchk = vchk + 1;
            if (vid_q !== pat(vi) || vid_q2 !== pat(vi+1)) begin errors = errors + 1;
                if (errors < 10) $display("%t VID ERR i=%0d q=%h/%h exp %h/%h", $time, vi, vid_q, vid_q2, pat(vi), pat(vi+1)); end
            vi = (vi + 2) % 4094;
        end else if (!vid_req && !vid_ack && ($random & 3) != 0) begin vid_a <= wa(2'd0, vi); vid_req <= 1; end
    end
    // floppy DMA (clk32): write a word of region 1 then read it back
    integer di = 0; reg dph = 0; reg [15:0] dexp;
    always @(posedge clk32) if (traffic) begin
        if (dma_req && dma_ack) begin
            dma_req <= 0;
            if (!dma_we) begin dchk = dchk + 1; if (dma_q !== dexp) begin errors = errors + 1;
                if (errors < 10) $display("%t DMA ERR i=%0d q=%h exp %h", $time, di, dma_q, dexp); end di = (di + 1) % 4096; end
        end else if (!dma_req && !dma_ack && ($random & 7) == 0) begin
            dma_a <= wa(2'd1, di); dma_we <= !dph;
            if (!dph) begin dexp = $random; dma_d <= dexp; end
            dph <= !dph; dma_req <= 1;
        end
    end
    // TT5: in S_TTD the long must already be in (mem_ack high), DSACK went out one clock earlier
    integer ttd_bad = 0, ttd_n = 0;
    always @(posedge clk_cpu) if (u_bus.state == 4'd8) begin ttd_n = ttd_n + 1;
        if (mem_ack !== 1'b1) begin ttd_bad = ttd_bad + 1; errors = errors + 1; $display("%t S_TTD without mem_ack", $time); end end
    // 030 bus BFM
    integer lat, lat_min = 99, lat_max = 0, lat_sum = 0, lat_n = 0;
    task cyc(input rw, input [23:0] a, input [1:0] siz, input [15:0] wd, output [15:0] rd, output integer clocks);
        integer t; begin
            @(posedge clk_cpu); cpu_a <= {8'h00, a}; cpu_siz <= siz; cpu_rw <= rw; cpu_dout <= {wd, wd};
            cpu_as_n <= 0; cpu_ds_n <= 0; t = 0;
            @(posedge clk_cpu); while (cpu_dsack_n === 2'b11 && t < 400) begin @(posedge clk_cpu); t = t + 1; end
            if (t >= 400) begin errors = errors + 1; $display("%t DSACK timeout A=%h", $time, a); end
            clocks = t + 1; @(negedge clk_cpu); rd = cpu_din[31:16];
            @(posedge clk_cpu); cpu_as_n <= 1; cpu_ds_n <= 1;
        end endtask
    // long access as the 030 does it on this 16-bit port (dynamic bus sizing, DSACK1 only): SIZ=long at A with the
    // high word, then SIZ=word at A+2 with the low word (on D31:16), straight after
    task cycl(input rw, input [23:0] a, input [31:0] wd, output [31:0] rd);
        reg [15:0] h, l; integer x; begin
            cyc(rw, a, 2'b00, wd[31:16], h, x);
            cyc(rw, a + 24'd2, 2'b10, wd[15:0], l, x);
            rd = {h, l};
        end endtask
    reg [31:0] l0; integer lbad;
    // TT2: 32-bit TT-RAM cycle at $01000000 + off (full 32-bit data, replicated like the 030 write mux)
    reg [1:0] tt_ds;
    task cyctt(input rw, input [23:0] off, input [1:0] siz, input [31:0] wd, output [31:0] rd, output integer clocks);
        integer t; begin
            @(posedge clk_cpu); cpu_a <= {8'h01, off}; cpu_siz <= siz; cpu_rw <= rw;
            cpu_dout <= siz == 2'b01 ? {4{wd[7:0]}} : siz == 2'b10 ? {2{wd[15:0]}} : wd;
            cpu_as_n <= 0; cpu_ds_n <= 0; t = 0;
            @(posedge clk_cpu); while (cpu_dsack_n === 2'b11 && t < 400) begin @(posedge clk_cpu); t = t + 1; end
            if (t >= 400) begin errors = errors + 1; $display("%t TT DSACK timeout A=%h", $time, off); end
            clocks = t + 1; tt_ds = cpu_dsack_n; @(negedge clk_cpu); rd = cpu_din;
            if (cpu_dsack_n !== 2'b00) begin errors = errors + 1; $display("%t TT not a 32-bit ack %b", $time, cpu_dsack_n); end
            @(posedge clk_cpu); cpu_as_n <= 1; cpu_ds_n <= 1;
        end endtask
    // TT6: STERM / CBACK only inside a burst (cyc_bst), never with TT off; CBACK never without STERM
    integer st_bad = 0, st_n = 0;
    always @(posedge clk_cpu) if (!reset_cpu) begin
        if (cpu_sterm_n === 1'b0) st_n = st_n + 1;
        if ((cpu_sterm_n === 1'b0 && (!TTEN || !u_bus.cyc_bst)) || (cpu_cback_n === 1'b0 && cpu_sterm_n !== 1'b0) || cpu_sterm_n === 1'bx) begin
            st_bad = st_bad + 1; errors = errors + 1; if (st_bad < 8) $display("%t STERM/CBACK outside a TT burst", $time); end
    end
    // TT6 burst BFM: CBREQ with AS. kind 1 = burst (l0..l3 in wrap order), 0 = async DSACK answer (l0 only).
    // c0 = clocks from the AS edge to the edge that latches the first long; ctot = to the edge that latches the last long.
    task cycbst(input [23:0] off, input [1:0] siz, output [31:0] l0, output [31:0] l1, output [31:0] l2, output [31:0] l3,
                output integer c0, output integer ctot, output integer kind);
        integer t, b; begin
            @(posedge clk_cpu); cpu_a <= {8'h01, off}; cpu_siz <= siz; cpu_rw <= 1'b1; cpu_dout <= 32'h0;
            cpu_as_n <= 0; cpu_ds_n <= 0; cpu_cbreq_n <= 0; t = 0;
            @(posedge clk_cpu); while (cpu_dsack_n === 2'b11 && cpu_sterm_n !== 1'b0 && t < 400) begin @(posedge clk_cpu); t = t + 1; end
            if (t >= 400) begin errors = errors + 1; $display("%t TT burst timeout A=%h", $time, off); end
            c0 = t + 1; l1 = 32'hx; l2 = 32'hx; l3 = 32'hx;
            if (cpu_sterm_n === 1'b0) begin
                kind = 1; l0 = cpu_din;
                if (cpu_cback_n !== 1'b0) begin errors = errors + 1; $display("%t STERM without CBACK on a burst request", $time); end
                if (cpu_dsack_n !== 2'b11) begin errors = errors + 1; $display("%t DSACK with STERM", $time); end
                cpu_as_n <= 1; cpu_ds_n <= 1; cpu_cbreq_n <= 1;
                for (b = 1; b <= 3; b = b + 1) begin
                    @(posedge clk_cpu);
                    if (cpu_sterm_n !== 1'b0) begin errors = errors + 1; $display("%t STERM dropped before beat %0d", $time, b); end
                    if (b == 1) l1 = cpu_din; else if (b == 2) l2 = cpu_din; else l3 = cpu_din;
                end
                ctot = c0 + 3;
                @(posedge clk_cpu);
                if (cpu_sterm_n !== 1'b1 || cpu_cback_n !== 1'b1) begin errors = errors + 1; $display("%t STERM/CBACK still low after 4 longs", $time); end
            end else begin
                kind = 0; ctot = c0; @(negedge clk_cpu); l0 = cpu_din;
                if (cpu_dsack_n !== 2'b00) begin errors = errors + 1; $display("%t TT not a 32-bit ack %b", $time, cpu_dsack_n); end
                @(posedge clk_cpu); cpu_as_n <= 1; cpu_ds_n <= 1; cpu_cbreq_n <= 1;
            end
        end endtask
    reg [7:0] tsh [0:8191];   // byte shadow of TT test area off $000000-$001FFF
    function [31:0] tlong(input [12:0] o); tlong = {tsh[{o[12:2],2'd0}], tsh[{o[12:2],2'd1}], tsh[{o[12:2],2'd2}], tsh[{o[12:2],2'd3}]}; endfunction
    integer tk, tbad, tw_min, tw_max, tr_min, tr_max, tc, to_; reg [31:0] tr, twd; reg [12:0] toff;
    reg [15:0] r0, r1; integer c0, c1, ci;
    reg [31:0] bl0, bl1, bl2, bl3; integer bk, nb, bmin, bmax, b0min, b0max, b; reg [1:0] tsz; realtime tt0;
    // check a burst (exp_b = 1: must be a burst) against the shadow: long k of the line in wrap order from A3:2
    task bchk(input [12:0] o, input integer kind, input integer exp_b, input [31:0] x0, input [31:0] x1, input [31:0] x2, input [31:0] x3);
        reg [12:0] lb; begin
            lb = {o[12:4], 4'h0};
            if (kind != exp_b) begin tbad = tbad + 1; if (tbad < 8) $display("%t BURST kind %0d exp %0d off %h", $time, kind, exp_b, o); end
            if (x0 !== tlong(o)) begin tbad = tbad + 1; if (tbad < 8) $display("%t BURST L0 ERR off %h %h exp %h", $time, o, x0, tlong(o)); end
            if (kind == 1 && (x1 !== tlong(lb + {(o[3:2] + 2'd1), 2'b00}) || x2 !== tlong(lb + {(o[3:2] + 2'd2), 2'b00}) || x3 !== tlong(lb + {(o[3:2] + 2'd3), 2'b00}))) begin
                tbad = tbad + 1; if (tbad < 8) $display("%t BURST BEAT ERR off %h %h %h %h exp %h %h %h", $time, o, x1, x2, x3,
                    tlong(lb + {(o[3:2] + 2'd1), 2'b00}), tlong(lb + {(o[3:2] + 2'd2), 2'b00}), tlong(lb + {(o[3:2] + 2'd3), 2'b00})); end
        end endtask
    initial begin
        for (k = 0; k < 4096; k = k + 1) cshadow[k] = 16'hxxxx;
        repeat (20) @(posedge clk32); por <= 0;
`ifdef START
        // CPU released on the clk_cpu edge right after the loader's last ack, and its first cycles read back the last
        // and the first loader words (the last write was acked at its slot start: posted)
        wait (ldone); @(posedge clk_cpu); reset_cpu <= 0;
        cyc(1, {wa(2'd0, 4095), 1'b0}, 2'b10, 0, r0, c0);
        cyc(1, {wa(2'd0, 0), 1'b0}, 2'b10, 0, r1, c1);
        $display("START: ram_ready rose %0.0f ns after the (glitch) reset fell; last loader word %h exp %h, first %h exp %h", t_rdy - t_por, r0, pat(4095), r1, pat(0));
        if (r0 !== pat(4095) || r1 !== pat(0)) begin errors = errors + 1; $display("START ERR"); end
`else
        wait (ldone); repeat (4) @(posedge clk_cpu); reset_cpu <= 0; repeat (4) @(posedge clk_cpu);
`endif
        // idle-SDRAM latency (no other traffic): word read, long read (2 cycles), word write
        for (k = 0; k < 8; k = k + 1) begin
            cyc(1, {wa(2'd0, 2*k), 1'b0}, 2'b10, 0, r0, c0);
            if (r0 !== pat(2*k)) begin errors = errors + 1; $display("CPU rd.w ERR %h exp %h", r0, pat(2*k)); end
            lat_sum = lat_sum + c0; lat_n = lat_n + 1; if (c0 < lat_min) lat_min = c0; if (c0 > lat_max) lat_max = c0;
            repeat (k % 3) @(posedge clk32);
        end
        $display("idle rd.w AS->DSACK clk_cpu: min %0d max %0d avg %0.2f", lat_min, lat_max, 1.0*lat_sum/lat_n);
        cyc(1, {wa(2'd0, 20), 1'b0}, 2'b00, 0, r0, c0); cyc(1, {wa(2'd0, 21), 1'b0}, 2'b10, 0, r1, c1);
        $display("idle rd.l: first %0d, second %0d clk_cpu (data %h %h)", c0, c1, r0, r1);
        if (r0 !== pat(20) || r1 !== pat(21)) begin errors = errors + 1; $display("CPU rd.l ERR"); end
        cyc(0, {wa(2'd2, 5), 1'b0}, 2'b10, 16'h1234, r0, c0); cshadow[5] = 16'h1234;
        $display("idle wr.w: %0d clk_cpu", c0);
        // C5 stale-buffer check: word read at A (rd2 fills buf2 with A+2), floppy DMA writes A+2, CPU reads A+2
        cyc(1, {wa(2'd0, 40), 1'b0}, 2'b10, 0, r0, c0);
        @(posedge clk32); dma_a <= wa(2'd0, 41); dma_we <= 1; dma_d <= 16'hBEEF; dma_req <= 1;
        @(posedge clk32); while (!dma_ack) @(posedge clk32); dma_req <= 0; @(posedge clk32); while (dma_ack) @(posedge clk32);
        cyc(1, {wa(2'd0, 41), 1'b0}, 2'b10, 0, r1, c1);
        $display("stale-buffer check: A+2 after DMA write = %h (%0d clk_cpu)", r1, c1);
        if (r1 !== 16'hBEEF) begin errors = errors + 1; $display("STALE BUFFER ERR"); end
        dma_we <= 0; cyc(0, {wa(2'd0, 41), 1'b0}, 2'b10, pat(41), r1, c1);   // restore region 0
        // S7 FDC stream test: 512 back-to-back words from falcon_fdc_ram_master into region 3, then read back 4-phase
        for (k = 0; k < 512; k = k + 1) fbuf[k] = k[15:0] ^ 16'h5A00;
        @(posedge clk32); fdc_a <= wa(2'd3, 0); frp <= 0; @(posedge clk32); fdc_mode <= 1; @(posedge clk32); fdc_go <= 1;   // frp <= 0: dma.v FIFO reset
        ci = 0; while (frp < 10'd512 && ci < 200000) begin @(posedge clk32); ci = ci + 1; end
        repeat (20) @(posedge clk32); fdc_go <= 0; fdc_mode <= 0; @(posedge clk32);
        c0 = 0;
        for (k = 0; k < 512; k = k + 1) begin
            @(posedge clk32); dma_a <= wa(2'd3, k); dma_we <= 0; dma_req <= 1;
            @(posedge clk32); while (!dma_ack) @(posedge clk32); r0 = dma_q; dma_req <= 0; @(posedge clk32); while (dma_ack) @(posedge clk32);
            if (r0 !== fbuf[k]) begin c0 = c0 + 1; if (c0 < 6) $display("FDC STREAM ERR i=%0d %h exp %h", k, r0, fbuf[k]); end
        end
        $display("FDC stream (falcon_fdc_ram_master WAIT_ACK_LOW=%0d): 512 words, dma_a advanced %0d, bad %0d", FDC_WAIT, fdc_a - wa(2'd3, 0), c0);
        if (c0 != 0 || fdc_a - wa(2'd3, 0) != 512) errors = errors + 1;
        // TOS cold-boot memory clear style: back-to-back long writes, descending (movem.l d0-d3/a0-a3,-(a4)), region 2
        // words 0..1023, then long read-back (with scanout + floppy DMA traffic running)
        traffic = 1; lbad = 0;
        for (k = 510; k >= 0; k = k - 2) cycl(0, {wa(2'd2, k), 1'b0}, {pat(k) ^ 16'h0F0F, pat(k+1) ^ 16'hF0F0}, l0);
        for (k = 0; k < 512; k = k + 2) begin cycl(1, {wa(2'd2, k), 1'b0}, 0, l0);
            if (l0 !== {pat(k) ^ 16'h0F0F, pat(k+1) ^ 16'hF0F0}) begin lbad = lbad + 1;
                if (lbad < 6) $display("%t LONG WR ERR k=%0d %h exp %h", $time, k, l0, {pat(k) ^ 16'h0F0F, pat(k+1) ^ 16'hF0F0}); end
            cshadow[k] = pat(k) ^ 16'h0F0F; cshadow[k+1] = pat(k+1) ^ 16'hF0F0; end
        $display("long-write clear test: 256 longs descending, bad %0d", lbad);
        if (lbad != 0) errors = errors + 1;
        // ---- TT2 32-bit TT-RAM tests ----
        traffic = 0; repeat (50) @(posedge clk32);
`ifndef TTOFF
        tw_min = 99; tw_max = 0; tr_min = 99; tr_max = 0; tbad = 0;
        for (tk = 0; tk < 2048; tk = tk + 1) begin twd = {tk[15:0] ^ 16'h1357, ~tk[15:0]}; cyctt(0, tk*4, 2'b00, twd, tr, tc);
            {tsh[tk*4], tsh[tk*4+1], tsh[tk*4+2], tsh[tk*4+3]} = twd;
            if (tk < 16) begin if (tc < tw_min) tw_min = tc; if (tc > tw_max) tw_max = tc; end end
        for (tk = 0; tk < 16; tk = tk + 1) begin cyctt(1, tk*4, 2'b00, 0, tr, tc);
            if (tr !== tlong(tk*4)) begin tbad = tbad + 1; $display("TT rd.l ERR %h exp %h", tr, tlong(tk*4)); end
            if (tc < tr_min) tr_min = tc; if (tc > tr_max) tr_max = tc; repeat (tk % 3) @(posedge clk32); end
        for (tk = 0; tk < 16; tk = tk + 1) begin cyctt(1, 13'h400 + tk*4, 2'b00, 0, tr, tc);
            if (tr !== tlong(13'h400 + tk*4)) begin tbad = tbad + 1; $display("TT seq ERR %h exp %h", tr, tlong(13'h400+tk*4)); end
            $write("%0d ", tc); end
        $display(" <- TT sequential rd.l AS->DSACK clk_cpu (TT3: every long is one SDRAM slot, no line buffer)");
        $display("TT idle wr.l AS->DSACK clk_cpu min %0d max %0d; rd.l min %0d max %0d (one 32-bit cycle each)", tw_min, tw_max, tr_min, tr_max);
        traffic = 1; tr_min = 99; tr_max = 0;
        for (tk = 0; tk < 4000; tk = tk + 1) begin
            toff = $random; to_ = $random & 7;
            case (to_)
            0,1: begin toff[1:0] = 0; twd = $random; cyctt(0, toff, 2'b00, twd, tr, tc); {tsh[toff], tsh[toff+1], tsh[toff+2], tsh[toff+3]} = twd; end
            2: begin toff[0] = 0; twd = $random; cyctt(0, toff, 2'b10, twd, tr, tc); {tsh[toff], tsh[toff+1]} = twd[15:0]; end
            3: begin twd = $random; cyctt(0, toff, 2'b01, twd, tr, tc); tsh[toff] = twd[7:0]; end
            default: begin cyctt(1, toff, to_[0] ? 2'b01 : 2'b00, 0, tr, tc);
                if (tr !== tlong(toff)) begin tbad = tbad + 1; if (tbad < 8) $display("%t TT ERR off %h siz %b %h exp %h", $time, toff, to_[0] ? 2'b01 : 2'b00, tr, tlong(toff)); end
                if (tc < tr_min) tr_min = tc; if (tc > tr_max) tr_max = tc; end
            endcase
        end
        $display("TT random byte/word/long 4000 cycles with scanout+DMA traffic: bad %0d, busy rd AS->DSACK min %0d max %0d", tbad, tr_min, tr_max);
        if (tbad != 0) errors = errors + 1;
        // TT5: posted TT write then an immediate read of the same long (and of the other half-word), idle and busy
        tbad = 0;
        for (tk = 0; tk < 200; tk = tk + 1) begin
            traffic = tk >= 100; toff = $random; toff[1:0] = 0; twd = $random;
            cyctt(0, toff, 2'b00, twd, tr, tc); {tsh[toff], tsh[toff+1], tsh[toff+2], tsh[toff+3]} = twd;
            cyctt(1, toff, 2'b00, 0, tr, tc);
            if (tr !== twd) begin tbad = tbad + 1; if (tbad < 8) $display("%t TT WR->RD ERR off %h %h exp %h", $time, toff, tr, twd); end
            twd = $random; cyctt(0, toff + 2, 2'b10, twd, tr, tc); {tsh[toff+2], tsh[toff+3]} = twd[15:0];
            cyctt(1, toff, 2'b00, 0, tr, tc);
            if (tr !== tlong(toff)) begin tbad = tbad + 1; if (tbad < 8) $display("%t TT WRw->RD ERR off %h %h exp %h", $time, toff, tr, tlong(toff)); end
        end
        $display("TT posted write -> read same long, 200 pairs (100 idle, 100 with traffic): bad %0d", tbad);
        if (tbad != 0) errors = errors + 1;
        // TT5: back-to-back mixed TT / ST cycles (TT rd/wr byte/word/long, ST word rd/wr, ST long rd pairs), traffic on
        tbad = 0; traffic = 1;
        for (tk = 0; tk < 3000; tk = tk + 1) begin
            ci = $random & 4095; toff = $random;
            case ($random & 7)
            0: begin toff[1:0] = 0; twd = $random; cyctt(0, toff, 2'b00, twd, tr, tc); {tsh[toff], tsh[toff+1], tsh[toff+2], tsh[toff+3]} = twd; end
            1: begin twd = $random; cyctt(0, toff, 2'b01, twd, tr, tc); tsh[toff] = twd[7:0]; end
            2,3: begin cyctt(1, toff, 2'b00, 0, tr, tc);
                 if (tr !== tlong(toff)) begin tbad = tbad + 1; if (tbad < 8) $display("%t MIX TT ERR off %h %h exp %h", $time, toff, tr, tlong(toff)); end end
            4: begin cyc(0, {wa(2'd2, ci), 1'b0}, 2'b10, tk[15:0] ^ 16'h7E57, r0, c0); cshadow[ci] = tk[15:0] ^ 16'h7E57; end
            5: begin cyc(1, {wa(2'd2, ci), 1'b0}, 2'b10, 0, r0, c0);
                 if (cshadow[ci] !== 16'hxxxx && r0 !== cshadow[ci]) begin tbad = tbad + 1; if (tbad < 8) $display("%t MIX ST ERR i=%0d %h exp %h", $time, ci, r0, cshadow[ci]); end end
            default: begin ci = ci & 12'hFFE; cyc(1, {wa(2'd0, ci), 1'b0}, 2'b00, 0, r0, c0); cyc(1, {wa(2'd0, ci+1), 1'b0}, 2'b10, 0, r1, c1);
                 if (r0 !== pat(ci) || r1 !== pat(ci+1)) begin tbad = tbad + 1; if (tbad < 8) $display("%t MIX STL ERR i=%0d", $time, ci); end end
            endcase
        end
        $display("TT/ST back-to-back mixed 3000 cycles with traffic: bad %0d", tbad);
        if (tbad != 0) errors = errors + 1;
        // ---- TT6 burst line fills ----
        traffic = 0; repeat (50) @(posedge clk32);
        bmin = 99; bmax = 0; b0min = 99; b0max = 0; tbad = 0; nb = 0;
        for (tk = 0; tk < 64; tk = tk + 1) begin
            toff = $random; toff[1:0] = 0; toff[3:2] = tk[1:0];
            cycbst(toff, 2'b00, bl0, bl1, bl2, bl3, tc, to_, bk);
            bchk(toff, bk, 1, bl0, bl1, bl2, bl3);
            if (bk) begin nb = nb + 1; if (to_ < bmin) bmin = to_; if (to_ > bmax) bmax = to_; if (tc < b0min) b0min = tc; if (tc > b0max) b0max = tc; end
            if (tk < 4) $display("burst A=%h  %h %h %h %h  first long %0d clk, line %0d clk", toff, bl0, bl1, bl2, bl3, tc, to_);
            repeat (tk % 3) @(posedge clk32);
        end
        $display("TT6 idle burst line fills: %0d/64 bursts, first long %0d..%0d clk_cpu, whole line (4 longs) %0d..%0d clk_cpu, bad %0d", nb, b0min, b0max, bmin, bmax, tbad);
        if (tbad != 0 || nb != 64) errors = errors + 1;
        // the same lines without burst (4 x TT5b async long reads), first AS to last data latch
        b0min = 0;
        for (tk = 0; tk < 16; tk = tk + 1) begin
            toff = $random; toff[3:0] = 0; @(posedge clk_cpu); tt0 = $time;
            for (b = 0; b < 4; b = b + 1) begin cyctt(1, toff + b*4, 2'b00, 0, tr, tc);
                if (tr !== tlong(toff + b*4)) begin tbad = tbad + 1; $display("TT nb ERR"); end end
            b0min = b0min + ($realtime - tt0) / 62.5;
        end
        $display("TT5b-style line read without burst (4 async longs, BFM back to back): %0.1f clk_cpu per line", b0min / 16.0);
        @(posedge clk_cpu); tt0 = $time; cycbst(13'h0A0, 2'b00, bl0, bl1, bl2, bl3, tc, to_, bk); bchk(13'h0A0, bk, 1, bl0, bl1, bl2, bl3);
        $display("TT6 burst line read, same BFM measure: %0d clk_cpu (first AS edge to the edge after the last beat)", ($realtime - tt0) / 62.5);
        // byte / word / 3-byte requests that fit one long also burst; a long at A1:0 != 0 (two portions) must not
        for (tk = 0; tk < 200; tk = tk + 1) begin
            toff = $random; to_ = $random & 3;
            case (to_) 0: tsz = 2'b01; 1: begin tsz = 2'b10; if (toff[1:0] == 2'b11) toff[0] = 0; end
                       2: begin tsz = 2'b11; toff[1] = 0; end default: begin tsz = 2'b00; if (toff[1:0] == 2'b00) toff[0] = 1; end endcase
            cycbst(toff, tsz, bl0, bl1, bl2, bl3, tc, tw_min, bk);
            bchk(toff, bk, to_ != 3, bl0, bl1, bl2, bl3);
        end
        $display("TT6 burst siz/alignment (byte/word/3-byte fit -> burst, misaligned long -> DSACK): bad %0d", tbad);
        if (tbad != 0) errors = errors + 1;
        // posted write then a burst of the same line (each long position), idle and with traffic
        tbad = 0;
        for (tk = 0; tk < 200; tk = tk + 1) begin
            traffic = tk >= 100; toff = $random; toff[1:0] = 0; twd = $random;
            cyctt(0, toff, 2'b00, twd, tr, tc); {tsh[toff], tsh[toff+1], tsh[toff+2], tsh[toff+3]} = twd;
            twd = $random; cyctt(0, toff ^ 13'h4, 2'b10, twd, tr, tc); {tsh[toff ^ 13'h4], tsh[(toff ^ 13'h4) + 1]} = twd[15:0];
            cycbst(toff ^ {tk[1:0], 2'b00}, 2'b00, bl0, bl1, bl2, bl3, tc, to_, bk); bchk(toff ^ {tk[1:0], 2'b00}, bk, 1, bl0, bl1, bl2, bl3);
        end
        $display("TT6 posted write -> burst of the same line, 200 (100 idle, 100 with traffic): bad %0d", tbad);
        if (tbad != 0) errors = errors + 1;
        // random mix with scanout + DMA + refresh traffic: bursts, single TT reads, TT writes, ST word/long
        tbad = 0; traffic = 1; nb = 0; bmin = 99; bmax = 0;
        for (tk = 0; tk < 4000; tk = tk + 1) begin
            ci = $random & 4095; toff = $random;
            case ($random & 7)
            0: begin toff[1:0] = 0; twd = $random; cyctt(0, toff, 2'b00, twd, tr, tc); {tsh[toff], tsh[toff+1], tsh[toff+2], tsh[toff+3]} = twd; end
            1: begin twd = $random; cyctt(0, toff, 2'b01, twd, tr, tc); tsh[toff] = twd[7:0]; end
            2,3: begin toff[1:0] = 0; cycbst(toff, 2'b00, bl0, bl1, bl2, bl3, tc, to_, bk); bchk(toff, bk, 1, bl0, bl1, bl2, bl3);
                 nb = nb + bk; if (to_ < bmin) bmin = to_; if (to_ > bmax) bmax = to_; end
            4: begin cyctt(1, toff, 2'b00, 0, tr, tc);
                 if (tr !== tlong(toff)) begin tbad = tbad + 1; if (tbad < 8) $display("%t MIX6 TT ERR off %h %h exp %h", $time, toff, tr, tlong(toff)); end end
            5: begin cyc(0, {wa(2'd2, ci), 1'b0}, 2'b10, tk[15:0] ^ 16'h6B6B, r0, c0); cshadow[ci] = tk[15:0] ^ 16'h6B6B; end
            6: begin cyc(1, {wa(2'd2, ci), 1'b0}, 2'b10, 0, r0, c0);
                 if (cshadow[ci] !== 16'hxxxx && r0 !== cshadow[ci]) begin tbad = tbad + 1; if (tbad < 8) $display("%t MIX6 ST ERR i=%0d %h exp %h", $time, ci, r0, cshadow[ci]); end end
            default: begin ci = ci & 12'hFFE; cyc(1, {wa(2'd0, ci), 1'b0}, 2'b00, 0, r0, c0); cyc(1, {wa(2'd0, ci+1), 1'b0}, 2'b10, 0, r1, c1);
                 if (r0 !== pat(ci) || r1 !== pat(ci+1)) begin tbad = tbad + 1; if (tbad < 8) $display("%t MIX6 STL ERR i=%0d", $time, ci); end end
            endcase
        end
        $display("TT6 mixed 4000 cycles with traffic: %0d bursts, line %0d..%0d clk_cpu, bad %0d", nb, bmin, bmax, tbad);
        if (tbad != 0) errors = errors + 1;
        $display("STERM clocks %0d, STERM/CBACK outside a burst %0d", st_n, st_bad);
        $display("S_TTD clocks %0d, without data %0d", ttd_n, ttd_bad);
`endif
        // ST-RAM long read on the same build for comparison (two 16-bit cycles)
        traffic = 0; repeat (50) @(posedge clk32);
        cyc(1, {wa(2'd0, 20), 1'b0}, 2'b00, 0, r0, c0); cyc(1, {wa(2'd0, 21), 1'b0}, 2'b10, 0, r1, c1);
        $display("ST idle rd.l: %0d + %0d clk_cpu", c0, c1);
        cyc(0, {wa(2'd2, 7), 1'b0}, 2'b00, 16'h1111, r0, c0); cyc(0, {wa(2'd2, 8), 1'b0}, 2'b10, 16'h2222, r1, c1); cshadow[7] = 16'h1111; cshadow[8] = 16'h2222;
        $display("ST idle wr.l: %0d + %0d clk_cpu", c0, c1);
        // everything at once
        traffic = 1;
        lat_min = 99; lat_max = 0; lat_sum = 0; lat_n = 0;
        for (k = 0; k < 3000; k = k + 1) begin
            ci = $random & 4095;
            case ($random & 3)
            0: begin cyc(0, {wa(2'd2, ci), 1'b0}, 2'b10, k[15:0] ^ 16'hC0DE, r0, c0); cshadow[ci] = k[15:0] ^ 16'hC0DE; end
            1: begin cyc(1, {wa(2'd2, ci), 1'b0}, 2'b10, 0, r0, c0); cchk = cchk + 1;
                     if (cshadow[ci] !== 16'hxxxx && r0 !== cshadow[ci]) begin errors = errors + 1;
                         if (errors < 10) $display("%t CPU ERR C i=%0d %h exp %h", $time, ci, r0, cshadow[ci]); end
                     lat_sum = lat_sum + c0; lat_n = lat_n + 1; if (c0 > lat_max) lat_max = c0; if (c0 < lat_min) lat_min = c0; end
            2: begin ci = ci & 12'hFFE; cyc(1, {wa(2'd0, ci), 1'b0}, 2'b00, 0, r0, c0); cyc(1, {wa(2'd0, ci+1), 1'b0}, 2'b10, 0, r1, c1);
                     cchk = cchk + 1; if (r0 !== pat(ci) || r1 !== pat(ci+1)) begin errors = errors + 1;
                         if (errors < 10) $display("%t CPU ERR L i=%0d %h %h exp %h %h", $time, ci, r0, r1, pat(ci), pat(ci+1)); end end
            3: begin // byte write to region C (upper byte), then the word
                     cyc(0, {wa(2'd2, ci), 1'b0}, 2'b01, {8'hA5, 8'hA5}, r0, c0);
                     if (cshadow[ci] !== 16'hxxxx) cshadow[ci] = {8'hA5, cshadow[ci][7:0]}; end
            endcase
        end
        $display("busy rd.w AS->DSACK clk_cpu: min %0d max %0d avg %0.2f (scanout+DMA+refresh traffic)", lat_min, lat_max, 1.0*lat_sum/lat_n);
        traffic = 0; repeat (50) @(posedge clk32);
        $display("checks: vid %0d dma %0d cpu %0d, refreshes %0d, model errors %0d, data errors %0d", vchk, dchk, cchk, nref, merr, errors);
        if (errors == 0 && merr == 0 && vchk > 20 && dchk > 100) $display("PASS"); else $display("FAIL");
        $finish;
    end
    initial begin #80_000_000; $display("TIMEOUT"); $finish; end
endmodule
