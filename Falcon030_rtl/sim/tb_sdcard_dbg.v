// tb_sdcard_dbg.v - margin-clean: sd_card with DEBUG_LOG=0 (default build) must behave exactly like DEBUG_LOG=1
// everywhere except the debug readout (SDC commands 9..11). Two sd_card instances, each with its own SD card model,
// get the same MCU (SPI byte) and core (rstart/wstart) stimulus; every clock their sd bus, core-side outputs,
// irq, sd_err, image_size/mounted and MCU data_out are compared. Includes direct and MCU-translated core
// reads/writes, MCU read/write, image insert/direct-base commands, a write that the card rejects (retry path,
// sd_err), and commands 9..11, which with DEBUG_LOG=0 must answer 0x00.
`timescale 1ns/1ps
module tb_sdcard_dbg;
    localparam integer CORE_WAIT = 40000000;   // bench: rejected writes go through HARDEN re-inits (slow SD clock); let them finish
    reg clk = 0, rstn = 0;
    always #14.85 clk = ~clk;

    reg        data_strobe = 0, data_start = 0; reg [7:0] data_in = 0; reg iack = 0;
    reg [15:0] rstart = 0, wstart = 0; reg [31:0] rsector = 0;
    wire [7:0] dout_a, dout_b; wire irq_a, irq_b;
    wire [63:0] isz_a, isz_b; wire [15:0] imt_a, imt_b;
    wire [3:0] rsrc_a, rsrc_b; wire rbusy_a, rbusy_b, rdone_a, rdone_b, sderr_a, sderr_b, outen_a, outen_b;
    wire [8:0] oa_a, oa_b; wire [7:0] ob_a, ob_b;
    wire sdclk_a, sdclk_b; tri1 sdcmd_a, sdcmd_b; tri1 [3:0] sddat_a, sddat_b;
    reg [7:0] inb_a = 0, inb_b = 0; reg [7:0] wbuf [0:511];
    always @(posedge clk) begin inb_a <= wbuf[oa_a]; inb_b <= wbuf[oa_b]; end

    sd_card #(.CLK_DIV(3'd0), .WRITE_FIX(1), .HARDEN(1), .DEBUG_LOG(0)) dut_a (
        .rstn(rstn), .clk(clk), .sdclk(sdclk_a), .sdcmd(sdcmd_a), .sddat(sddat_a),
        .data_strobe(data_strobe), .data_start(data_start), .data_in(data_in), .data_out(dout_a),
        .irq(irq_a), .iack(iack), .image_size(isz_a), .image_mounted(imt_a),
        .rstart(rstart), .wstart(wstart), .rsector(rsector), .idx_dbg(240'd0), .rsrc(rsrc_a), .rbusy(rbusy_a), .rdone(rdone_a),
        .sd_err(sderr_a), .inbyte(inb_a), .outen(outen_a), .outaddr(oa_a), .outbyte(ob_a));
    sd_card #(.CLK_DIV(3'd0), .WRITE_FIX(1), .HARDEN(1), .DEBUG_LOG(1)) dut_b (
        .rstn(rstn), .clk(clk), .sdclk(sdclk_b), .sdcmd(sdcmd_b), .sddat(sddat_b),
        .data_strobe(data_strobe), .data_start(data_start), .data_in(data_in), .data_out(dout_b),
        .irq(irq_b), .iack(iack), .image_size(isz_b), .image_mounted(imt_b),
        .rstart(rstart), .wstart(wstart), .rsector(rsector), .idx_dbg(240'd0), .rsrc(rsrc_b), .rbusy(rbusy_b), .rdone(rdone_b),
        .sd_err(sderr_b), .inbyte(inb_b), .outen(outen_b), .outaddr(oa_b), .outbyte(ob_b));
    sd_card_model #(.CCS(1), .NBLK(4096), .FIXED_LAT(64)) card_a (.sdclk(sdclk_a), .cmd(sdcmd_a), .dat(sddat_a));
    sd_card_model #(.CCS(1), .NBLK(4096), .FIXED_LAT(64)) card_b (.sdclk(sdclk_b), .cmd(sdcmd_b), .dat(sddat_b));

    // ---------------- per-clock comparison ----------------
    // data_out is not compared while the latched SDC command is 9..11 (it stays latched until the next start byte):
    // that readout is the one place DEBUG_LOG=0 and DEBUG_LOG=1 are meant to differ
    integer errs = 0, cyc = 0, cmp_dout = 1;
    integer n_irq = 0, n_err = 0, n_en = 0, n_done = 0;
    always @(negedge clk) begin
        cyc <= cyc + 1;
        if ({sdclk_a, sdcmd_a, sddat_a, rbusy_a, rdone_a, outen_a, oa_a, ob_a, rsrc_a, sderr_a, irq_a, isz_a, imt_a} !==
            {sdclk_b, sdcmd_b, sddat_b, rbusy_b, rdone_b, outen_b, oa_b, ob_b, rsrc_b, sderr_b, irq_b, isz_b, imt_b}) begin
            errs = errs + 1;
            if (errs < 10) $display("MISMATCH @%0t clk=%b/%b cmd=%b/%b dat=%b/%b busy=%b/%b done=%b/%b outen=%b/%b err=%b/%b irq=%b/%b isz=%0d/%0d imt=%h/%h",
                $time, sdclk_a, sdclk_b, sdcmd_a, sdcmd_b, sddat_a, sddat_b, rbusy_a, rbusy_b, rdone_a, rdone_b, outen_a, outen_b, sderr_a, sderr_b, irq_a, irq_b, isz_a, isz_b, imt_a, imt_b);
        end
        if (cmp_dout && !((dut_a.command >= 8'd9 && dut_a.command <= 8'd11) || (dut_b.command >= 8'd9 && dut_b.command <= 8'd11)) && dout_a !== dout_b) begin errs = errs + 1; if (errs < 10) $display("MISMATCH @%0t data_out %02x/%02x cmd=%0d/%0d byte_cnt=%0d/%0d", $time, dout_a, dout_b, dut_a.command, dut_b.command, dut_a.byte_cnt, dut_b.byte_cnt); end
        if (irq_a) n_irq = n_irq + 1; if (sderr_a) n_err = n_err + 1; if (outen_a) n_en = n_en + 1; if (rdone_a) n_done = n_done + 1;
    end
    // card-side state must also match at the end
    task check_cards; integer j, bad; begin
        bad = 0;
        for (j = 0; j < 4096*512; j = j + 1) if (card_a.mem[j] !== card_b.mem[j]) bad = bad + 1;
        if (bad) begin errs = errs + 1; $display("MISMATCH card contents differ in %0d bytes", bad); end
        if (card_a.n_blocks !== card_b.n_blocks || card_a.n_cmd24 !== card_b.n_cmd24 || card_a.n_cmd25 !== card_b.n_cmd25 || card_a.n_cmd17 !== card_b.n_cmd17 || card_a.n_cmd0 !== card_b.n_cmd0 || card_a.tr_n !== card_b.tr_n) begin
            errs = errs + 1; $display("MISMATCH card stats blocks %0d/%0d cmd24 %0d/%0d cmd25 %0d/%0d cmd17 %0d/%0d cmd0 %0d/%0d trace %0d/%0d",
              card_a.n_blocks, card_b.n_blocks, card_a.n_cmd24, card_b.n_cmd24, card_a.n_cmd25, card_b.n_cmd25, card_a.n_cmd17, card_b.n_cmd17, card_a.n_cmd0, card_b.n_cmd0, card_a.tr_n, card_b.tr_n);
        end
        for (j = 0; j < card_a.tr_n && j < card_b.tr_n; j = j + 1)
            if (card_a.tr_cmd[j] !== card_b.tr_cmd[j] || card_a.tr_arg[j] !== card_b.tr_arg[j]) begin errs = errs + 1; $display("MISMATCH card cmd trace #%0d", j); j = 1 << 30; end
    end endtask

    // ---------------- MCU (SPI byte) side ----------------
    task mcu_byte(input start, input [7:0] d); begin
        @(posedge clk); data_strobe <= 1; data_start <= start; data_in <= d;
        @(posedge clk); data_strobe <= 0; data_start <= 0;
        repeat (5) @(posedge clk);
    end endtask
    task mcu_cmd(input [7:0] c); mcu_byte(1, c); endtask
    task mcu_sec(input [31:0] s); begin mcu_byte(0, s[31:24]); mcu_byte(0, s[23:16]); mcu_byte(0, s[15:8]); mcu_byte(0, s[7:0]); end endtask
    task wait_clks(input integer n); begin repeat (n) @(posedge clk); end endtask

    task mcu_insert(input [7:0] tgt, input [31:0] size); begin
        mcu_cmd(4); mcu_byte(0, tgt); mcu_byte(0, size[31:24]); mcu_byte(0, size[23:16]); mcu_byte(0, size[15:8]); mcu_byte(0, size[7:0]);
    end endtask
    task mcu_direct(input [7:0] tgt, input [31:0] base); begin
        mcu_cmd(6); mcu_byte(0, tgt); mcu_byte(0, base[31:24]); mcu_byte(0, base[23:16]); mcu_byte(0, base[15:8]); mcu_byte(0, base[7:0]);
    end endtask
    task mcu_large(input [7:0] tgt, input [63:0] size); integer k; begin
        mcu_cmd(7); mcu_byte(0, tgt); for (k = 7; k >= 0; k = k - 1) mcu_byte(0, size[8*k +: 8]);
    end endtask
    task mcu_status; integer k; begin mcu_cmd(1); for (k = 0; k < 9; k = k + 1) mcu_byte(0, 0); end endtask
    task mcu_core_rw(input [31:0] s); begin mcu_cmd(2); mcu_sec(s); mcu_byte(0, 0); end endtask
    task mcu_read(input [31:0] s); integer k, t; reg [7:0] rd_dummy; begin
        mcu_cmd(3); mcu_sec(s);
        t = 0;
        // poll until ready (data_out == 0), then 512 data bytes
        while (dout_a !== 8'h00 && t < 200000) begin mcu_byte(0, 0); t = t + 1; end
        for (k = 0; k < 514; k = k + 1) mcu_byte(0, 0);
    end endtask
    task mcu_write(input [31:0] s, input [7:0] seed); integer k; begin
        mcu_cmd(5); mcu_sec(s);
        for (k = 0; k < 520; k = k + 1) mcu_byte(0, seed + k);
        mcu_byte(0, 0);
    end endtask
    task mcu_dbgread(input [7:0] c); integer k; reg [7:0] first; begin
        mcu_cmd(c);
        for (k = 0; k < 16; k = k + 1) begin
            mcu_byte(0, 0);
            if (dout_a !== 8'h00) begin errs = errs + 1; $display("MISMATCH DEBUG_LOG=0 cmd %0d byte %0d answered %02x, want 00", c, k, dout_a); end
        end
    end endtask

    // ---------------- core side ----------------
    always @(posedge clk) if (rdone_a) begin rstart <= 0; wstart <= 0; end
    task core_req(input rw, input [3:0] src, input [31:0] sec); integer t; begin
        @(posedge clk); rsector <= sec; if (rw) wstart <= (16'd1 << src); else rstart <= (16'd1 << src);
        t = 0; @(posedge clk);
        while ((rstart != 0 || wstart != 0) && t < CORE_WAIT) begin @(posedge clk); t = t + 1; end
        if (t >= CORE_WAIT) begin errs = errs + 1; $display("FAIL core request timeout (src %0d sec %0d rw %0d)", src, sec, rw); rstart <= 0; wstart <= 0; end
        wait_clks(20);
    end endtask
    // non-direct core request: wait for the irq, ack it, MCU status + translated core_rw
    task core_req_mcu(input rw, input [3:0] src, input [31:0] sec, input [31:0] tr); integer t; begin
        @(posedge clk); rsector <= sec; if (rw) wstart <= (16'd1 << src); else rstart <= (16'd1 << src);
        t = 0; while (!irq_a && t < 100000) begin @(posedge clk); t = t + 1; end
        mcu_status; @(posedge clk); iack <= 1; @(posedge clk); iack <= 0;
        mcu_core_rw(tr);
        t = 0; while ((rstart != 0 || wstart != 0) && t < CORE_WAIT) begin @(posedge clk); t = t + 1; end
        if (t >= CORE_WAIT) begin errs = errs + 1; $display("FAIL mcu-mapped core request timeout"); rstart <= 0; wstart <= 0; end
        wait_clks(20);
    end endtask

    integer i, n;
    initial begin
        for (i = 0; i < 512; i = i + 1) wbuf[i] = (i * 7 + 3) & 8'hff;
        for (i = 0; i < 4096*512; i = i + 1) begin card_a.mem[i] = (i * 13 + (i >> 9)) & 8'hff; card_b.mem[i] = card_a.mem[i]; end
        #200 rstn = 1;
        n = 0; while ((dut_a.card_stat != 4'd8 || dut_b.card_stat != 4'd8) && n < 12000000) begin @(posedge clk); n = n + 1; end
        if (dut_a.card_stat != 4'd8) begin errs = errs + 1; $display("FAIL: card init"); end
        wait_clks(100);
        // images: 0 floppy (direct base 1000), 1 (MCU-mapped), 2 large, direct base 2000
        mcu_insert(0, 32'd737280); mcu_direct(0, 32'd1000);
        mcu_insert(1, 32'd1474560);
        mcu_large(2, 64'h0000_0001_0000_0000); mcu_direct(2, 32'd2000);
        // direct core reads and writes
        core_req(0, 0, 32'd5); core_req(0, 0, 32'd6); core_req(1, 0, 32'd7); core_req(0, 0, 32'd7); core_req(1, 0, 32'd8);
        core_req(0, 2, 32'd40); core_req(1, 2, 32'd41); core_req(1, 2, 32'd42); core_req(1, 2, 32'd43); core_req(0, 2, 32'd42);
        // MCU-mapped core read/write
        core_req_mcu(0, 1, 32'd3, 32'd3000); core_req_mcu(1, 1, 32'd4, 32'd3001);
        // MCU read / write
        mcu_read(32'd3000); mcu_read(32'd1007);
        mcu_write(32'd3500, 8'h11); wait_clks(200000);
        mcu_read(32'd3500);
        // the card rejects the next written block (CRC status error): retry / give-up path and sd_err
        card_a.inject_crc_err_at = card_a.n_blocks; card_b.inject_crc_err_at = card_b.n_blocks;
        core_req(1, 0, 32'd20);
        wait_clks(300000);
        card_a.inject_crc_err_at = -1; card_b.inject_crc_err_at = -1;
        core_req(0, 0, 32'd20); core_req(1, 0, 32'd21);
        // reject the next two blocks as well, as a double failure
        card_a.inject_crc_err_at = card_a.n_blocks; card_b.inject_crc_err_at = card_b.n_blocks;
        core_req(1, 2, 32'd90); wait_clks(300000);
        card_a.inject_crc_err_at = -1; card_b.inject_crc_err_at = -1;
        core_req(1, 2, 32'd91); core_req(0, 2, 32'd91);
        // debug readouts: DEBUG_LOG=1 returns data, DEBUG_LOG=0 returns zeros
        cmp_dout = 0;
        mcu_dbgread(9); mcu_dbgread(10); mcu_dbgread(11);
        cmp_dout = 1;
        mcu_status; mcu_insert(0, 32'd0); mcu_direct(0, 32'd1000); core_req(0, 0, 32'd1);
        wait_clks(100000);
        check_cards;
        $display("tb_sdcard_dbg: %0d clocks, irq clocks %0d, sd_err clocks %0d, rdone %0d, outen %0d, card blocks written %0d (cmd24 %0d cmd25 %0d), CMD0 %0d, errors %0d %s",
                 cyc, n_irq, n_err, n_done, n_en, card_a.n_blocks, card_a.n_cmd24, card_a.n_cmd25, card_a.n_cmd0, errs, errs ? "FAIL" : "PASS");
        $finish;
    end
    initial begin #30_000_000_000; $display("tb_sdcard_dbg: TIMEOUT"); $finish; end
endmodule

// behavioural stand-in for the Gowin DPB (hdl/tang/mega138kpro/gowin_dpb/sector_dpram.v)
module sector_dpram (douta, doutb, clka, ocea, cea, reseta, wrea, clkb, oceb, ceb, resetb, wreb, ada, dina, adb, dinb);
    output reg [7:0] douta, doutb; input clka, ocea, cea, reseta, wrea, clkb, oceb, ceb, resetb, wreb;
    input [8:0] ada, adb; input [7:0] dina, dinb;
    reg [7:0] m [0:511];
    always @(posedge clka) begin if (wrea) m[ada] <= dina; douta <= m[ada]; end
    always @(posedge clkb) begin if (wreb) m[adb] <= dinb; doutb <= m[adb]; end
endmodule
