// tb_blt_ide.v - BLI-46: blitter bus-master access to the Falcon IDE window $F00000-$F0003F.
// falcon_bus + falcon_blitter (+ stBlitter) + falcon_blt_port + falcon_ide, wired as in falcon_soc.v (the CPU/blitter
// IDE register-port mux is copied from there). The 68030 is a bus-functional model (as sim/blit/tb_busfill.v): AS on the
// falling clk_cpu edge, DSACK sampled on the rising edge. SDRAM: req/ack memory model on the arbiter CPU port.
`timescale 1ns/1ps
module tb_blt_ide;
    reg clk32 = 0, clk = 0;
    always #15.625 clk32 = ~clk32;
    always @(posedge clk32) clk <= ~clk;           // clk_cpu = clk32/2, rising edges coincide
    reg reset = 1;

    // ---------------- CPU bus model ----------------
    reg        cpu_as_n = 1, cpu_ds_n = 1, cpu_rw = 1;
    reg [31:0] cpu_a = 0, cpu_dout = 0;
    reg [1:0]  cpu_siz = 2'b10;
    reg [2:0]  cpu_fc = 3'b101;
    wire [31:0] cpu_din; wire [1:0] cpu_dsack_n; wire cpu_berr_n, cpu_avec_n;
    wire mem_req, mem_we; wire [24:1] mem_a; wire [1:0] mem_be; wire [15:0] mem_wdata;
    wire io_cyc, io_uds, io_lds, io_rw, io_wr; wire [15:1] io_a; wire [15:0] io_wdata;
    wire br_want, bus_grant, cyc_tog;
    wire sel_blt = io_cyc && (io_a[15:6] == 10'h228);
    wire sel_ide = io_cyc && (io_a[15:6] == 10'h000);          // falcon_core
    wire io_ext  = sel_blt || sel_ide;
    wire [15:0] blt_rdata, ide_rdata; wire blt_done, ide_done;
    wire [15:0] io_rdata = sel_blt ? blt_rdata : sel_ide ? ide_rdata : 16'hFFFF;
    wire io_done = sel_blt ? blt_done : sel_ide ? ide_done : 1'b0;
    falcon_bus #(.IO_WAIT(2)) u_bus (
        .clk(clk), .reset(reset), .ttram_en(1'b0),
        .cpu_a(cpu_a), .cpu_dout(cpu_dout), .cpu_din(cpu_din), .cpu_as_n(cpu_as_n), .cpu_ds_n(cpu_ds_n),
        .cpu_rw(cpu_rw), .cpu_siz(cpu_siz), .cpu_fc(cpu_fc),
        .cpu_dsack_n(cpu_dsack_n), .cpu_berr_n(cpu_berr_n), .cpu_avec_n(cpu_avec_n),
        .mem_req(mem_req), .mem_a(mem_a), .mem_we(mem_we), .mem_be(mem_be), .mem_wdata(mem_wdata),
        .mem_ack(c_ack), .mem_rdata(c_rdata),
        .io_cyc(io_cyc), .io_a(io_a), .io_uds(io_uds), .io_lds(io_lds), .io_rw(io_rw), .io_wr(io_wr),
        .io_wdata(io_wdata), .io_rdata(io_rdata), .io_ext(io_ext), .io_done(io_done),
        .iack_mfp(), .mfp_vector(8'h00), .mfp_dtack(1'b0),
        .br_want(br_want), .bus_grant(bus_grant), .cyc_tog(cyc_tog));

    // ---------------- blitter (falcon_soc glue copied) ----------------
    wire g32, irq_n, b_mtgl, b_mwe; wire [23:1] b_ma; wire [15:0] b_mwd;
    wire b_acc, b_gbusy, b_eack, b_mack, b_cph; wire [15:0] b_mrdata;
    wire bi_sel, bi_rw, bi_uds, bi_lds; wire [5:1] bi_a; wire [15:0] bi_wd;
    reg [15:0] blt_wd32 = 0; always @(posedge clk32) blt_wd32 <= io_wdata;
    falcon_blitter blitter (
        .clk_32(clk32), .reset(reset), .pwr_up(reset),
        .sel(sel_blt), .a(io_a[5:1]), .rw(io_rw), .uds(io_uds), .lds(io_lds), .wdata(blt_wd32),
        .rdata(blt_rdata), .done(blt_done),
        .br_want(br_want), .bus_grant(bus_grant), .cpu_cyc_tog(cyc_tog),
        .grant_32(g32), .m_tgl(b_mtgl), .m_a(b_ma), .m_we(b_mwe), .m_wdata(b_mwd),
        .acc_tgl(b_acc), .g_busy(b_gbusy), .m_eack(b_eack), .m_ack(b_mack), .m_rdata(b_mrdata), .cpu_ph(b_cph),
        .irq_n(irq_n), .dbg(), .dbg_snap(),
        .ide_sel(bi_sel), .ide_a(bi_a), .ide_rw(bi_rw), .ide_uds(bi_uds), .ide_lds(bi_lds),
        .ide_wdata(bi_wd), .ide_rdata(ide_rdata), .ide_done(ide_done));

    // ---------------- SDRAM arbiter CPU port: blitter / CPU mux (falcon_blt_port) + memory model ----------------
    wire cpu_req = mem_req;
    wire blt_g_c, a_req, a_we; wire [24:1] a_a; wire [1:0] a_be; wire [15:0] a_d;
    reg c_ack = 0, c_eack = 0; reg [15:0] c_rdata = 0;
    falcon_blt_port blt_port (
        .clk_cpu(clk), .blt_g32(g32), .m_tgl(b_mtgl), .m_a(b_ma), .m_we(b_mwe), .m_wdata(b_mwd),
        .acc_tgl(b_acc), .g_busy(b_gbusy), .m_eack(b_eack), .m_ack(b_mack), .m_rdata(b_mrdata), .cpu_ph(b_cph),
        .mem_ack(c_ack), .mem_eack(c_eack), .mem_rdata(c_rdata),
        .cpu_req(cpu_req), .cpu_a(mem_a), .cpu_we(mem_we), .cpu_be(mem_be), .cpu_d(mem_wdata),
        .blt_g_c(blt_g_c), .a_cpu_req(a_req), .a_cpu_a(a_a), .a_cpu_we(a_we), .a_cpu_be(a_be), .a_cpu_d(a_d));
    reg [15:0] mem [0:8388607];                   // 16 MB, word addressed by A23:1 (ST-RAM + ROM copy)
    integer lat = 0, sdram_ide_hits = 0, blt_sdram_cycles = 0;
    always @(posedge clk) begin
        if (a_req && !c_ack) begin
            lat = lat + 1;
            // early ack one clk_cpu before the data/ack, as falcon_sdram_fast (a fixed lat==2 was early for longer reads)
            if (lat == 2 + (a_a[3:1] % 3) && !a_we) c_eack <= 1;
            if (lat >= 3 + (a_a[3:1] % 3)) begin
                lat = 0; c_ack <= 1; c_eack <= 0;
                if (blt_g_c) begin
                    blt_sdram_cycles = blt_sdram_cycles + 1;
                    if (a_a[23:6] == 18'h3C000) begin
                        sdram_ide_hits = sdram_ide_hits + 1;
                        $display("ERROR: blitter cycle to IDE window $%06h reached SDRAM (%s)", {a_a, 1'b0}, a_we ? "write" : "read");
                    end
                end
                if (a_we) begin
                    if (!(a_a[23:21] == 3'b111)) begin
                        if (a_be[1]) mem[a_a[23:1]][15:8] <= a_d[15:8];
                        if (a_be[0]) mem[a_a[23:1]][7:0]  <= a_d[7:0];
                    end
                end else c_rdata <= mem[a_a[23:1]];
            end
        end else if (!a_req) begin c_ack <= 0; c_eack <= 0; lat = 0; end
    end

    // ---------------- IDE (falcon_soc glue copied, BLI-46 mux) ----------------
    reg [15:0] ide_wd32 = 0; always @(posedge clk32) ide_wd32 <= io_wdata;
    wire ide_h_sel = sel_ide | bi_sel;
    wire [5:1] ide_h_a = bi_sel ? bi_a : io_a[5:1];
    wire ide_h_rw = bi_sel ? bi_rw : io_rw;
    wire ide_h_uds = bi_sel ? bi_uds : io_uds;
    wire ide_h_lds = bi_sel ? bi_lds : io_lds;
    wire [15:0] ide_h_wd = bi_sel ? bi_wd : ide_wd32;
    reg id_we = 0; reg [7:0] id_addr = 0, id_d = 0;
    reg [1:0] img_mounted = 0; reg [39:0] img_size = 0;
    wire [31:0] sd_lba; wire [1:0] sd_rd, sd_wr; wire ide_irq; wire [7:0] sd_din;
    reg sd_ack = 0, sd_strobe = 0; reg [8:0] sd_addr = 0; reg [7:0] sd_dout = 0;
    falcon_ide #(.LAT(64)) ide (
        .clk(clk32), .reset(reset),
        .sel(ide_h_sel), .a(ide_h_a), .rw(ide_h_rw), .uds(ide_h_uds), .lds(ide_h_lds), .wdata(ide_h_wd),
        .rdata(ide_rdata), .done(ide_done), .irq(ide_irq),
        .id_we(id_we), .id_addr(id_addr), .id_d(id_d), .id_set(2'b00), .cfg_swap(2'b00),
        .img_mounted(img_mounted), .img_size(img_size),
        .sd_lba(sd_lba), .sd_rd(sd_rd), .sd_wr(sd_wr), .sd_ack(sd_ack), .sd_err(1'b0),
        .sd_buff_addr(sd_addr), .sd_dout(sd_dout), .sd_din(sd_din), .sd_dout_strobe(sd_strobe), .dbg());
    reg [7:0] img [0:4095*512];
    integer m;
    always @(posedge clk32) begin
        if ((|sd_rd || |sd_wr) && !sd_ack) begin
            repeat (40) @(posedge clk32);
            sd_ack <= 1;
            @(posedge clk32);
            if (|sd_rd) begin
                for (m = 0; m < 512; m = m + 1) begin
                    sd_addr <= m; sd_dout <= img[sd_lba*512 + m]; sd_strobe <= 1; @(posedge clk32);
                    sd_strobe <= 0; @(posedge clk32);
                end
            end else begin
                for (m = 0; m < 512; m = m + 1) begin
                    sd_addr <= m; @(posedge clk32); @(posedge clk32); img[sd_lba*512 + m] = sd_din;
                end
            end
            repeat (4) @(posedge clk32);
            sd_ack <= 0;
        end
    end

    // ---------------- monitors ----------------
    integer errors = 0, checks = 0;
    integer ide_sel_rises = 0, bi_sel_rises = 0, cpu_sel_rises = 0, overlap = 0;
    integer wr_log_n = 0; reg [15:0] wr_log [0:4095];
    reg sel_q = 0, bi_q = 0, cpu_q = 0, cw_q = 0;
    always @(posedge clk32) begin
        sel_q <= ide_h_sel; bi_q <= bi_sel; cpu_q <= sel_ide; cw_q <= ide.cw_e;
        if (ide_h_sel && !sel_q) ide_sel_rises = ide_sel_rises + 1;
        if (bi_sel && !bi_q) begin
            bi_sel_rises = bi_sel_rises + 1;
            if (!g32) begin errors = errors + 1; $display("ERROR: blitter IDE cycle while the blitter does not own the bus"); end
        end
        if (sel_ide && !cpu_q) cpu_sel_rises = cpu_sel_rises + 1;
        if (bi_sel && sel_ide) begin overlap = overlap + 1; errors = errors + 1; $display("ERROR: CPU and blitter IDE select together"); end
        if (ide.cw_e && !cw_q) begin wr_log[wr_log_n] = {ide.cd_e, ide.cd_o}; wr_log_n = wr_log_n + 1; end
    end

    task check(input [8*60-1:0] what, input [31:0] got, input [31:0] exp);
        begin checks = checks + 1;
              if (got !== exp) begin errors = errors + 1; $display("FAIL %0s: got %h exp %h", what, got, exp); end
              else $display("ok   %0s = %h", what, got); end
    endtask

    // ---------------- 68030 async bus cycle ----------------
    reg [15:0] rdv; integer berrs = 0;
    task cyc(input [31:0] adr, input rw, input [1:0] siz, input [15:0] d);
        integer g;
        begin
            @(negedge clk);
            cpu_a = adr; cpu_rw = rw; cpu_siz = siz; cpu_fc = adr[23:20] == 4'hE ? 3'b110 : 3'b101;
            cpu_dout = (siz == 2'b01) ? {4{d[7:0]}} : {d, d};
            cpu_as_n = 0; cpu_ds_n = !rw;
            @(negedge clk); cpu_ds_n = 0;
            g = 0;
            while (cpu_dsack_n == 2'b11 && cpu_berr_n) begin
                @(posedge clk); g = g + 1;
                if (g > 20000) begin $display("BUS TIMEOUT at %h", adr); errors = errors + 1; disable cyc; end
            end
            if (!cpu_berr_n) berrs = berrs + 1;
            rdv = adr[0] && siz == 2'b01 ? {8'h00, cpu_din[23:16]} : cpu_din[31:16];
            @(negedge clk); cpu_as_n = 1; cpu_ds_n = 1;
        end
    endtask
    task ww(input [31:0] adr, input [15:0] d); begin cyc(adr, 0, 2'b10, d); end endtask
    task wb(input [31:0] adr, input [7:0] d);  begin cyc(adr, 0, 2'b01, {8'h00, d}); end endtask
    task rw_(input [31:0] adr); begin cyc(adr, 1, 2'b10, 0); end endtask
    task rb_(input [31:0] adr); begin cyc(adr, 1, 2'b01, 0); end endtask
    reg [7:0] v;
    task ide_rb(input [7:0] off); begin rb_(32'hFFF00000 + off); v = off[0] ? rdv[7:0] : rdv[15:8]; end endtask
    task ide_wb(input [7:0] off, input [7:0] d); begin wb(32'hFFF00000 + off, d); end endtask
    // after a WRITE SECTOR / FORMAT TRACK block the drive goes BSY while it flushes; wait for BSY to clear
    task wait_nbsy;
        integer t;
        begin v = 8'h80; t = 0;
            while (v[7] && t < 100000) begin ide_rb(8'h39); t = t + 1; end
            if (t >= 100000) begin $display("IDE BSY TIMEOUT status %h", v); errors = errors + 1; end
        end
    endtask
    task wait_drq;
        integer t;
        begin v = 0; t = 0;
            while ((!v[3] || v[7]) && t < 100000) begin ide_rb(8'h39); t = t + 1; end
            if (t >= 100000 || v[0]) begin $display("IDE DRQ TIMEOUT/ERR status %h", v); errors = errors + 1; end
        end
    endtask

    // ---------------- blitter programming ----------------
    integer polls;
    task blit_wait;
        begin
            polls = 0;
            forever begin
                rb_(32'hFF8A3C);
                if (!rdv[15]) disable blit_wait;
                polls = polls + 1;
                if (polls > 100000) begin $display("BLITTER TIMEOUT"); errors = errors + 1; disable blit_wait; end
            end
        end
    endtask
    // copy blit, HOP source, LOP source, no skew, all masks open, y = 1
    task blit_copy(input [31:0] src, input [15:0] sx, input [31:0] dst, input [15:0] dx, input [15:0] xc, input hog);
        begin
            ww(32'hFF8A20, sx);  ww(32'hFF8A22, 16'd2);
            ww(32'hFF8A24, src[31:16]); ww(32'hFF8A26, src[15:0]);
            ww(32'hFF8A28, 16'hFFFF); ww(32'hFF8A2A, 16'hFFFF); ww(32'hFF8A2C, 16'hFFFF);
            ww(32'hFF8A2E, dx);  ww(32'hFF8A30, 16'd2);
            ww(32'hFF8A32, dst[31:16]); ww(32'hFF8A34, dst[15:0]);
            ww(32'hFF8A36, xc);  ww(32'hFF8A38, 16'd1);
            ww(32'hFF8A3A, 16'h0203);                 // HOP = source, OP = source
            ww(32'hFF8A3C, hog ? 16'hC000 : 16'h8000);
            blit_wait;
        end
    endtask

    integer i, n, e0, s0, b0;
    reg [15:0] idb [0:255], expw;
    localparam DST = 24'h010000, SRC = 24'h020000, DST2 = 24'h030000;
    initial begin
        for (i = 0; i < 4096*512; i = i + 1) img[i] = (i * 7 + (i >> 9)) & 8'hFF;
        for (i = 0; i < 8388608; i = i + 1) mem[i] = 16'hDEAD;
        for (i = 0; i < 1024; i = i + 1) mem[(24'hE10000 >> 1) + i] = 16'h3000 + i;       // ROM copy content
        repeat (10) @(posedge clk); reset <= 0; repeat (10) @(posedge clk);
        @(posedge clk32); img_mounted <= 2'b01; img_size <= 40'd2097152; @(posedge clk32); img_mounted <= 2'b00;
        repeat (20) @(posedge clk);
        ide_wb(8'h39, 8'h00);
        ide_rb(8'h1D); check("IDE status after reset", v, 8'h50);

        // ===== 1. CPU IDENTIFY drain (reference) =====
        ide_wb(8'h19, 8'hA0); ide_wb(8'h1D, 8'hEC); wait_drq;
        for (i = 0; i < 256; i = i + 1) begin rw_(32'hFFF00000); idb[i] = rdv; end
        ide_rb(8'h1D); check("CPU identify: w0", idb[0], 16'h0040); check("CPU identify: DRQ after drain", v & 8'h08, 0);

        // ===== 2. Blitter 256-word IDENTIFY read from $FFF00000 =====
        ide_wb(8'h1D, 8'hEC); wait_drq;
        for (i = 0; i < 260; i = i + 1) mem[(DST >> 1) + i] = 16'hDEAD;
        b0 = bi_sel_rises; s0 = blt_sdram_cycles;
        blit_copy(32'hFFF00000, 16'd0, DST, 16'd2, 16'd256, 1);
        n = 0; for (i = 0; i < 256; i = i + 1) if (mem[(DST >> 1) + i] !== idb[i]) begin n = n + 1; if (n < 8) $display("   word %0d got %h exp %h", i, mem[(DST >> 1) + i], idb[i]); end
        check("blitter IDENTIFY drain: words wrong", n, 0);
        check("blitter IDENTIFY drain: IDE sel pulses", bi_sel_rises - b0, 256);
        $display("     blitter SDRAM cycles during IDENTIFY drain (expect 256 dst writes): %0d", blt_sdram_cycles - s0);
        check("blitter IDENTIFY drain: word after block untouched", mem[(DST >> 1) + 256], 16'hDEAD);
        ide_rb(8'h1D); check("blitter IDENTIFY drain: status (DRQ clear)", v, 8'h50);

        // ===== 3. Blitter sector read, 2 sectors, non-HOG (shared mode), source $00F00000 =====
        ide_wb(8'h09, 2); ide_wb(8'h0D, 5); ide_wb(8'h11, 0); ide_wb(8'h15, 0); ide_wb(8'h19, 8'hE0); ide_wb(8'h1D, 8'h20);
        for (n = 0; n < 2; n = n + 1) begin
            wait_drq;
            b0 = bi_sel_rises;
            blit_copy(32'h00F00000, 16'd0, DST + n*512, 16'd2, 16'd256, 0);
            e0 = 0; for (i = 0; i < 256; i = i + 1) begin
                expw = {img[(5+n)*512 + 2*i], img[(5+n)*512 + 2*i + 1]};
                if (mem[((DST + n*512) >> 1) + i] !== expw) begin e0 = e0 + 1; if (e0 < 5) $display("   s%0d word %0d got %h exp %h", n, i, mem[((DST + n*512) >> 1) + i], expw); end
            end
            check("blitter sector read: words wrong", e0, 0);
            check("blitter sector read: IDE sel pulses", bi_sel_rises - b0, 256);
        end
        ide_rb(8'h1D); check("blitter sector read: status (DRQ clear)", v, 8'h50);

        // ===== 4. Blitter 256-word WRITE SECTOR to $FFF00000 =====
        for (i = 0; i < 256; i = i + 1) mem[(SRC >> 1) + i] = 16'h5A00 ^ (i * 16'h0101) ^ 16'h00A5;
        ide_wb(8'h09, 1); ide_wb(8'h0D, 9); ide_wb(8'h19, 8'hE0); ide_wb(8'h1D, 8'h30); wait_drq;
        b0 = bi_sel_rises; wr_log_n = 0;
        blit_copy(SRC, 16'd2, 32'hFFF00000, 16'd0, 16'd256, 1);
        check("blitter sector write: IDE sel pulses", bi_sel_rises - b0, 256);
        check("blitter sector write: words received by IDE", wr_log_n, 256);
        n = 0; for (i = 0; i < 256 && i < wr_log_n; i = i + 1) if (wr_log[i] !== mem[(SRC >> 1) + i]) begin n = n + 1; if (n < 8) $display("   word %0d got %h exp %h", i, wr_log[i], mem[(SRC >> 1) + i]); end
        check("blitter sector write: words wrong/out of order", n, 0);
        wait_nbsy;
        ide_rb(8'h1D); check("blitter sector write: status (DRQ clear)", v, 8'h50);
        n = 0; for (i = 0; i < 256; i = i + 1) if ({img[9*512 + 2*i], img[9*512 + 2*i + 1]} !== mem[(SRC >> 1) + i]) n = n + 1;
        check("blitter sector write: image words wrong", n, 0);

        // ===== 5. Blitter FORMAT TRACK ($50) descriptor write =====
        for (i = 0; i < 256; i = i + 1) mem[(SRC >> 1) + i] = 16'hF000 + i;
        ide_wb(8'h09, 1); ide_wb(8'h19, 8'hA0); ide_wb(8'h1D, 8'h50); wait_drq;
        b0 = bi_sel_rises; wr_log_n = 0;
        blit_copy(SRC, 16'd2, 32'hFFF00000, 16'd0, 16'd256, 1);
        check("blitter FORMAT TRACK: IDE sel pulses", bi_sel_rises - b0, 256);
        check("blitter FORMAT TRACK: words received by IDE", wr_log_n, 256);
        n = 0; for (i = 0; i < 256 && i < wr_log_n; i = i + 1) if (wr_log[i] !== 16'hF000 + i) n = n + 1;
        check("blitter FORMAT TRACK: words wrong/out of order", n, 0);
        wait_nbsy;
        ide_rb(8'h1D); check("blitter FORMAT TRACK: status (DRQ clear)", v, 8'h50);

        // ===== 6. CPU read back of the blitter-written sector 9, CPU write through the $00F00000 alias =====
        ide_wb(8'h09, 1); ide_wb(8'h0D, 9); ide_wb(8'h19, 8'hE0); ide_wb(8'h1D, 8'h20); wait_drq;   // LBA mode (FORMAT TRACK left head = A0, CHS)
        n = 0; for (i = 0; i < 256; i = i + 1) begin rw_(32'h00F00000); if (rdv !== (16'h5A00 ^ (i * 16'h0101) ^ 16'h00A5)) n = n + 1; end
        check("CPU read back sector 9 via $00F00000: words wrong", n, 0);
        ide_wb(8'h09, 1); ide_wb(8'h0D, 10); ide_wb(8'h1D, 8'h30); wait_drq;
        for (i = 0; i < 256; i = i + 1) ww(32'h00F00000, 16'hC300 + i);
        wait_nbsy;
        ide_rb(8'h1D); check("CPU write sector 10 via $00F00000: status", v, 8'h50);
        ide_wb(8'h09, 1); ide_wb(8'h0D, 10); ide_wb(8'h1D, 8'h20); wait_drq;
        n = 0; for (i = 0; i < 256; i = i + 1) begin rw_(32'hFFF00000); if (rdv !== 16'hC300 + i) n = n + 1; end
        check("CPU read back sector 10: words wrong", n, 0);

        // ===== 7. Blitter read of an IDE task-file register (status +$1D) =====
        b0 = bi_sel_rises;
        blit_copy(32'hFFF0001C, 16'd0, DST2, 16'd2, 16'd1, 1);
        check("blitter status-register read: IDE sel pulses", bi_sel_rises - b0, 1);
        // a blitter cycle is always a word cycle (UDS+LDS); falcon_ide decodes task-file registers only on the odd-byte
        // cycle (LDS, !UDS, as the CPU's move.b), so a blitter word read there returns the $FFFF default, as on the Falcon
        $display("     blitter word read of $F0001C -> %h", mem[DST2 >> 1]);
        check("blitter status-register word read: $FFFF default", mem[DST2 >> 1], 16'hFFFF);
        ide_rb(8'h1D); check("CPU status after blitter register read", v, 8'h50);

        // ===== 8. Regression: ST-RAM -> ST-RAM and ROM -> ST-RAM blits =====
        for (i = 0; i < 300; i = i + 1) mem[(SRC >> 1) + i] = 16'h1234 + i * 3;
        b0 = bi_sel_rises;
        blit_copy(SRC, 16'd2, DST2, 16'd2, 16'd300, 1);
        n = 0; for (i = 0; i < 300; i = i + 1) if (mem[(DST2 >> 1) + i] !== 16'h1234 + i * 3) n = n + 1;
        check("ST-RAM -> ST-RAM 300-word copy: words wrong", n, 0);
        blit_copy(32'h00E10000, 16'd2, DST2, 16'd2, 16'd64, 0);
        n = 0; for (i = 0; i < 64; i = i + 1) if (mem[(DST2 >> 1) + i] !== 16'h3000 + i) n = n + 1;
        check("ROM -> ST-RAM 64-word copy: words wrong", n, 0);
        check("regression blits: IDE sel pulses", bi_sel_rises - b0, 0);
        mem[24'hE10000 >> 1] = 16'h3000;
        blit_copy(SRC, 16'd2, 32'h00E10000, 16'd2, 16'd4, 1);
        check("blitter write to ROM copy still dropped", mem[24'hE10000 >> 1], 16'h3000);
        blit_copy(SRC, 16'd2, 32'h00F00040, 16'd2, 16'd4, 1);   // just past the IDE window: dropped as before
        check("blitter writes past the IDE window: no IDE sel", bi_sel_rises - b0, 0);

        check("blitter cycles to the IDE window seen by SDRAM", sdram_ide_hits, 0);
        check("CPU/blitter IDE select overlap clocks", overlap, 0);
        $display("tb_blt_ide: %0d checks, %0d errors -> %s", checks, errors, errors ? "FAIL" : "PASS");
        $finish;
    end
    initial begin #400000000; $display("TIMEOUT"); $finish; end
endmodule

