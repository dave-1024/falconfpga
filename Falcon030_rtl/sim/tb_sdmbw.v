// BLI-76: sd_rw.v MULTI_WRITE test with a native SD card model.
// Requester emulates sd_card.v: start held until rdone, sector latched,
// inbyte from a registered 512-byte buffer addressed by outaddr.
`timescale 1ns/1ps
module tb_sdmbw;
    parameter CCS = 1;
    parameter MULTI = 1;
    localparam NBLK = 8192;
    reg clk = 0, rstn = 0;
    always #14.85 clk = ~clk;   // 33.67 MHz (clk32_core)

    wire sdclk;
    tri1 sdcmd;
    tri1 [3:0] sddat;
    wire [3:0] card_stat; wire [55:0] dbg_state; wire [1:0] card_type;
    reg rstart = 0, wstart = 0; reg [31:0] sector = 0;
    wire rbusy, rdone, outen; wire [8:0] outaddr; wire [7:0] outbyte;
    reg [7:0] wbuf [0:511]; reg [7:0] inbyte = 0; reg [7:0] rbuf [0:511];
    always @(posedge clk) inbyte <= wbuf[outaddr];
    always @(posedge clk) if (outen) rbuf[outaddr] <= outbyte;

    sd_rw #(.CLK_DIV(3'd0), .SIMULATE(1), .WRITE_FIX(1), .HARDEN(1), .MULTI_WRITE(MULTI)) dut (
        .rstn(rstn), .clk(clk), .sdclk(sdclk), .sdcmd(sdcmd), .sddat(sddat),
        .card_stat(card_stat), .dbg_state(dbg_state), .card_type(card_type),
        .rstart(rstart), .wstart(wstart), .sector(sector), .rbusy(rbusy), .rdone(rdone),
        .outen(outen), .outaddr(outaddr), .inbyte(inbyte), .outbyte(outbyte));

    sd_card_model #(.CCS(CCS), .NBLK(NBLK)) card (.sdclk(sdclk), .cmd(sdcmd), .dat(sddat));

    // expected card contents
    reg [7:0] exp [0:NBLK*512-1];
    integer errors = 0;
    integer i, j;
    function [7:0] orig(input integer blk, input integer k); orig = (blk * 37 + k * 11 + (blk >> 3)) & 8'hff; endfunction
    function [7:0] pat(input integer blk, input integer k, input integer seed); pat = (blk * 5 + k * 3 + seed * 101 + (k >> 4)) ^ 8'h5a; endfunction

    task fail(input [8*80-1:0] msg); begin errors = errors + 1; $display("FAIL @%0t: %0s", $time, msg); end endtask

    // like sd_card.v: rdone (done_int) clears the start at the same clock edge
    always @(posedge clk) if (rdone) begin wstart <= 0; rstart <= 0; end
    task wait_done; integer t; begin
        t = 0;
        while (wstart || rstart) begin @(posedge clk); t = t + 1; if (t > 4000000) begin fail("request timeout"); wstart <= 0; rstart <= 0; disable wait_done; end end
    end endtask

    // like sd_card.v: request only when sd_rw idle (not busy, not done)
    task wait_idle; integer t; begin
        t = 0;
        while (rbusy || rdone) begin @(posedge clk); t = t + 1; if (t > 40000000) begin fail("idle timeout"); disable wait_idle; end end
    end endtask

    task wr(input integer blk, input integer seed); begin
        for (i = 0; i < 512; i = i + 1) begin wbuf[i] = pat(blk, i, seed); exp[blk*512+i] = pat(blk, i, seed); end
        wait_idle;
        @(posedge clk); sector <= blk; wstart <= 1;
        @(posedge clk);
        wait_done;
    end endtask

    task rd(input integer blk); integer bad; begin
        wait_idle;
        @(posedge clk); sector <= blk; rstart <= 1;
        @(posedge clk);
        wait_done;
        @(posedge clk); @(posedge clk);
        bad = 0;
        for (i = 0; i < 512; i = i + 1) if (rbuf[i] !== exp[blk*512+i]) bad = bad + 1;
        if (bad) begin $display("  read blk %0d: %0d bytes differ (rbuf[0]=%02x exp %02x)", blk, bad, rbuf[0], exp[blk*512]); fail("read data mismatch"); end
    end endtask

    // wait n clocks (host idle)
    task idle(input integer n); begin repeat (n) @(posedge clk); end endtask

    integer lg0, tr0;
    task mark; begin lg0 = card.log_n; tr0 = card.tr_n; end endtask
    task show_trace(input [8*24-1:0] name); integer k; begin
        $write("  [%0s] cmds:", name);
        for (k = tr0; k < card.tr_n; k = k + 1) $write(" %0d(%0d)", card.tr_cmd[k], CCS ? card.tr_arg[k] : card.tr_arg[k] >> 9);
        $write("\n  [%0s] blocks:", name);
        for (k = lg0; k < card.log_n && k < lg0 + 80; k = k + 1) $write(" %0d%c", card.log_blk[k], card.log_kind[k]);
        if (card.log_n - lg0 > 80) $write(" ...(%0d)", card.log_n - lg0);
        $write("\n");
    end endtask
    // check that committed blocks since mark() are exactly first..first+n-1 in order
    task expect_blocks(input integer first, input integer n); integer k; begin
        if (card.log_n - lg0 != n) begin $display("  got %0d blocks, want %0d", card.log_n - lg0, n); fail("block count"); end
        for (k = 0; k < n && lg0 + k < card.log_n; k = k + 1)
            if (card.log_blk[lg0 + k] != first + k) begin $display("  block %0d = %0d want %0d", k, card.log_blk[lg0+k], first+k); fail("block order"); end
    end endtask
    task expect_cmd_count(input [5:0] c, input integer n); integer k, m; begin
        m = 0;
        for (k = tr0; k < card.tr_n; k = k + 1) if (card.tr_cmd[k] == c) m = m + 1;
        if (m != n) begin $display("  CMD%0d count %0d want %0d", c, m, n); fail("command count"); end
    end endtask
    task expect_tran; begin
        if (card.state != 4) begin $display("  card state %0d (4=tran)", card.state); fail("card not in tran"); end
    end endtask

    // BLI-76 B76e: busy/ack protocol monitor. sd_card exports rbusy as sd_ack to
    // falcon_scsi/falcon_ide, which take ack high -> low as "sector done". Once rbusy
    // has risen for a request it must stay high until the request completes (rdone).
    reg req_busy_seen = 0; integer n_ackdrop = 0, n_req = 0;
    always @(posedge clk) begin
        if (!(rstart || wstart)) req_busy_seen <= 0;
        else if (rdone) req_busy_seen <= 0;
        else if (rbusy) req_busy_seen <= 1;
        else if (req_busy_seen) begin
            n_ackdrop = n_ackdrop + 1;
            if (n_ackdrop <= 5) $display("FAIL @%0t: rbusy fell before rdone (card_stat=%0d sector=%0d %s)", $time, card_stat, sector, wstart ? "write" : "read");
            req_busy_seen <= 0;
        end
    end
    task expect_no_ackdrop(input [8*24-1:0] name); begin
        if (n_ackdrop) begin $display("  [%0s] %0d early busy drops", name, n_ackdrop); fail("busy fell before request done"); n_ackdrop = 0; end
    end endtask

    integer n, s, base;
    initial begin
        for (i = 0; i < NBLK; i = i + 1) for (j = 0; j < 512; j = j + 1) begin card.mem[i*512+j] = orig(i, j); exp[i*512+j] = orig(i, j); end
        #200 rstn = 1;
        // init
        n = 0;
        while (card_stat != 4'd8 && n < 3000000) begin @(posedge clk); n = n + 1; end
        if (card_stat != 4'd8) fail("init did not reach READY");
        $display("INIT done @%0t card_type=%0d CCS=%0d MULTI=%0d", $time, card_type, CCS, MULTI);

        // T1 single-sector write, then idle close
        $display("T1 single write blk 100 + idle close");
        mark; wr(100, 1); idle(1200000); show_trace("T1");
        expect_blocks(100, 1); expect_tran;
        if (MULTI) begin expect_cmd_count(25, 1); expect_cmd_count(12, 1); end else expect_cmd_count(24, 1);
        rd(100); rd(99); rd(101);

        // T2 sequential run 200..263
        $display("T2 sequential 64 blocks 200..263");
        mark; for (s = 0; s < 64; s = s + 1) wr(200 + s, 2);
        // T3 non-contiguous write closes it first
        expect_blocks(200, 64);
        if (MULTI) begin expect_cmd_count(25, 1); expect_cmd_count(12, 0); expect_cmd_count(17, 0); end
        if (MULTI && card.state != 6) fail("T2 multi-block write not open");
        wr(500, 3); show_trace("T2+T3");
        if (card.log_n - lg0 != 65 || card.log_blk[card.log_n-1] != 500) fail("T3 non-contiguous landed wrong");
        if (MULTI) begin expect_cmd_count(25, 2); expect_cmd_count(12, 1); end
        // backwards and same-sector writes reopen too
        mark; wr(501, 3); wr(499, 3); wr(499, 4); wr(500, 5); show_trace("T3b");
        if (card.log_n - lg0 != 4 || card.log_blk[lg0] != 501 || card.log_blk[lg0+1] != 499 || card.log_blk[lg0+2] != 499 || card.log_blk[lg0+3] != 500) fail("T3b order");
        // 501 continues 500; 499 reopens; 499 again reopens (not next); 500 continues 499
        if (MULTI) begin expect_cmd_count(25, 2); expect_cmd_count(12, 2); end

        // T4 read after writes (open write must be closed first) + neighbours
        $display("T4 read-back");
        mark; rd(500); show_trace("T4");
        if (MULTI) expect_cmd_count(12, 1);
        expect_cmd_count(17, 1);
        for (s = 198; s <= 265; s = s + 1) rd(s);
        rd(498); rd(499); rd(501); rd(502);

        // T5 idle close keeps the last block
        $display("T5 idle close");
        mark; wr(700, 6); wr(701, 6); wr(702, 6);
        idle(1200000); show_trace("T5");
        expect_blocks(700, 3); expect_tran;
        if (MULTI) begin expect_cmd_count(25, 1); expect_cmd_count(12, 1); end
        rd(702); rd(703);

        // T6 floppy-like reads and helper-like writes interleaved with a sequential run
        $display("T6 interleaved floppy reads / helper writes");
        mark;
        for (s = 0; s < 24; s = s + 1) begin
            wr(800 + s, 7);
            if (s % 3 == 1) rd(50 + s);             // floppy-like read elsewhere
            if (s % 5 == 2) wr(3000 + s, 8);         // helper-like write elsewhere
            if (s % 7 == 3) begin idle(30000); end   // short gap (< idle close)
        end
        show_trace("T6");
        for (s = 0; s < 24; s = s + 1) rd(800 + s);
        for (s = 0; s < 24; s = s + 1) if (s % 5 == 2) rd(3000 + s);
        rd(799); rd(824); rd(3001);

        // T7 rejected block in a multi-block run -> HARDEN recovery (CMD0) and rewrite
        $display("T7 CRC-rejected block mid run");
        mark;
        card.inject_crc_err_at = card.n_blocks + 5;
        for (s = 0; s < 12; s = s + 1) wr(1000 + s, 9);
        idle(1200000); show_trace("T7");
        expect_blocks(1000, 12); expect_tran;
        if (card.rcv_err) fail("card left with rcv_err");
        expect_cmd_count(0, 1);
        for (s = 999; s <= 1012; s = s + 1) rd(s);

        // T8 CMD12 lost once (retry) and four times (recover via CMD0)
        if (MULTI) begin
            $display("T8 CMD12 without response");
            mark; card.drop_cmd12 = 1; wr(1100, 10); wr(1101, 10); rd(1100); show_trace("T8a");
            expect_cmd_count(12, 2); expect_blocks(1100, 2);
            mark; card.drop_cmd12 = 4; wr(1200, 11); wr(1201, 11); rd(1201); show_trace("T8b");
            expect_cmd_count(0, 1); expect_blocks(1200, 2);
            idle(1200000); expect_tran;
        end

        // T9 long sequential run like a desktop copy (3072 blocks) + throughput
        $display("T9 3072-block run");
        mark; base = 4000;
        begin : t9 longint t0, t1; t0 = $time;
            for (s = 0; s < 3072; s = s + 1) wr(base + s, 12);
            t1 = $time;
            $display("  3072 blocks in %0d us -> %0.0f sectors/s (model busy %0d/%0d sd clocks)", (t1-t0)/1000, 3072.0e9/(t1-t0), card.BUSY_MULTI, card.BUSY_SINGLE);
        end
        idle(1200000);
        expect_blocks(base, 3072); expect_tran;
        if (MULTI) begin expect_cmd_count(25, 1); expect_cmd_count(12, 1); end

        // T10 busy must not drop between CMD12 and the pending command (read and
        // non-contiguous write right after an open multi-block write)
        $display("T10 busy held across CMD12 -> pending request");
        expect_no_ackdrop("before T10");
        mark; wr(1500, 13); wr(1501, 13); rd(1500); show_trace("T10a");
        if (MULTI) begin expect_cmd_count(12, 1); expect_cmd_count(17, 1); end
        expect_no_ackdrop("T10a read after open write");
        mark; wr(1600, 14); wr(1601, 14); wr(1700, 15); wr(1701, 15); show_trace("T10b");
        if (card.log_n - lg0 != 4 || card.log_blk[lg0] != 1600 || card.log_blk[lg0+1] != 1601 || card.log_blk[lg0+2] != 1700 || card.log_blk[lg0+3] != 1701) fail("T10b order");
        if (MULTI) begin expect_cmd_count(25, 2); expect_cmd_count(12, 1); end
        expect_no_ackdrop("T10b non-contiguous write after open write");
        mark; wr(1800, 16); idle(1200000); wr(1900, 16); rd(1800); rd(1900); show_trace("T10c");
        expect_no_ackdrop("T10c idle close then requests");
        // after an idle close busy must fall (sd_card accepts new requests)
        idle(1200000); if (rbusy) fail("rbusy stuck after idle close");
        rd(1500); rd(1501); rd(1600); rd(1601); rd(1700); rd(1701);

        // final: whole card compare (no stray writes anywhere)
        $display("FINAL full-card compare");
        n = 0;
        for (i = 0; i < NBLK*512; i = i + 1) if (card.mem[i] !== exp[i]) begin
            if (n < 5) $display("  mem[%0d] blk %0d = %02x exp %02x", i, i/512, card.mem[i], exp[i]);
            n = n + 1;
        end
        if (n) fail("card contents differ from expected");
        $display("model: illegal=%0d crc7err=%0d dcrcerr=%0d stray=%0d busyviol=%0d cmd24=%0d cmd25=%0d cmd12=%0d cmd17=%0d cmd0=%0d blocks=%0d",
            card.n_illegal, card.n_crc7_err, card.n_dcrc_err, card.n_stray, card.n_busy_viol, card.n_cmd24, card.n_cmd25, card.n_cmd12, card.n_cmd17, card.n_cmd0, card.n_blocks);
        if (card.n_illegal || card.n_crc7_err || card.n_dcrc_err || card.n_stray) fail("model protocol errors");
        expect_no_ackdrop("end");
        $display("busy protocol: early drops %0d", n_ackdrop);
        if (errors == 0) $display("PASS tb_sdmbw CCS=%0d MULTI=%0d", CCS, MULTI);
        else $display("FAILED tb_sdmbw CCS=%0d MULTI=%0d errors=%0d", CCS, MULTI, errors);
        $finish;
    end
endmodule
