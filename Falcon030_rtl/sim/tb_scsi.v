// tb_scsi.v - SCSI1: falcon_fdc (dma.v) + falcon_scsi driven the way EmuTOS bios/scsi.c drives a Falcon:
// $FF8606/$FF8604 register access, arbitration, selection with ATN, IDENTIFY, PIO and DMA data phases.
// iverilog -g2012 -o tb_scsi.vvp sim/tb_scsi.v hdl/peri/falcon_scsi.v hdl/peri/falcon_fdc.v hdl/atarist/dma.v \
//   sim/fdc1772_stub.v && vvp tb_scsi.vvp
`timescale 1ns/1ps
module tb_scsi;
    reg clk = 0; always #15.625 clk = ~clk;      // 32 MHz
    reg [1:0] div = 0; always @(posedge clk) div <= div + 2'd1;
    wire clk8_en = (div == 2'd3);
    reg reset = 1;
    // CPU side of falcon_fdc
    reg sel_dma = 0, sel_addr = 0, rw = 1, wr_stb = 0; reg [3:1] a = 0; reg [15:0] din = 0;
    wire [15:0] dout; wire fdc_irq;
    // RAM
    wire ram_req, ram_we; wire [23:1] ram_a; wire [15:0] ram_wdata; reg ram_ack = 0; reg [15:0] ram_rdata = 0;
    reg [15:0] mem [0:65535];
    always @(posedge clk) begin
        if (ram_req && !ram_ack) begin
            repeat (5) @(posedge clk);
            if (ram_we) mem[ram_a[16:1]] <= ram_wdata; else ram_rdata <= mem[ram_a[16:1]];
            ram_ack <= 1;
        end else if (!ram_req) ram_ack <= 0;
    end
    // SCSI wires
    wire s_wr, s_rd, s_drq, s_dack, s_busy, s_irq; wire [2:0] s_a; wire [7:0] s_wd, s_rdat, s_dw, s_dr;
    reg cfg_we = 0, cfg_id_we = 0, cfg_wp = 0; reg [7:0] cfg_addr = 0; reg [7:0] cfg_d = 0; reg [2:0] cfg_unit = 0; reg [2:0] cfg_id = 0;
    reg [6:0] img_mounted = 0; reg [39:0] img_size = 0;
    wire [31:0] sd_lba; wire [6:0] sd_rd, sd_wr;
    reg sd_ack = 0, sd_err = 0, sd_strobe = 0; reg [8:0] sd_addr = 0; reg [7:0] sd_dout = 0; wire [7:0] sd_din;

    falcon_fdc fdc (.clk_32(clk), .clk8_en(clk8_en), .reset(reset),
        .sel_dma(sel_dma), .sel_addr(sel_addr), .a(a), .rw(rw), .wr_stb(wr_stb), .din(din), .dout(dout),
        .irq(fdc_irq), .ym_porta(8'hFF),
        .ram_req(ram_req), .ram_we(ram_we), .ram_a(ram_a), .ram_wdata(ram_wdata), .ram_ack(ram_ack), .ram_rdata(ram_rdata),
        .img_mounted(1'b0), .img_size(32'd0), .img_wp(1'b0), .sd_lba(), .sd_rd(), .sd_wr(), .sd_ack(1'b0), .sd_err(1'b0),
        .sd_buff_addr(9'd0), .sd_dout(8'd0), .sd_din(), .sd_dout_strobe(1'b0),
        .scsi_reg_wr(s_wr), .scsi_reg_rd(s_rd), .scsi_reg_a(s_a), .scsi_reg_wdata(s_wd), .scsi_reg_rdata(s_rdat),
        .scsi_drq(s_drq), .scsi_dack(s_dack), .scsi_dack_wdata(s_dw), .scsi_dack_rdata(s_dr), .scsi_dma_busy(s_busy));
    falcon_scsi scsi (.clk(clk), .reset(reset), .reg_a(s_a), .reg_wr(s_wr), .reg_rd(s_rd), .reg_wdata(s_wd), .reg_rdata(s_rdat),
        .drq(s_drq), .dack(s_dack), .dack_wdata(s_dw), .dack_rdata(s_dr), .dma_busy(s_busy), .irq(s_irq),
        .cfg_we(cfg_we), .cfg_addr(cfg_addr), .cfg_d(cfg_d), .cfg_id_we(cfg_id_we), .cfg_unit(cfg_unit), .cfg_id(cfg_id), .cfg_wp(cfg_wp),
        .img_mounted(img_mounted), .img_size(img_size), .sd_lba(sd_lba), .sd_rd(sd_rd), .sd_wr(sd_wr), .sd_ack(sd_ack), .sd_err(sd_err),
        .sd_buff_addr(sd_addr), .sd_dout(sd_dout), .sd_din(sd_din), .sd_dout_strobe(sd_strobe), .dbg());
    wire gpip5_n = !(fdc_irq || s_irq);

    // two images: unit 0 (4096 sectors), unit 1 (512 sectors); unit 6 (ID 6) shares img1
    reg [7:0] img0 [0:4096*512-1];
    reg [7:0] img1 [0:512*512-1];
    integer m, lastu;
    always @(posedge clk) begin
        if ((|sd_rd || |sd_wr) && !sd_ack) begin
            lastu = (sd_rd[1] | sd_wr[1] | sd_rd[6] | sd_wr[6]) ? 1 : 0;
            repeat (60) @(posedge clk);
            sd_ack <= 1; @(posedge clk);
            if (|sd_rd) begin
                for (m = 0; m < 512; m = m + 1) begin
                    sd_addr <= m; sd_dout <= lastu ? img1[sd_lba*512 + m] : img0[sd_lba*512 + m]; sd_strobe <= 1; @(posedge clk);
                    sd_strobe <= 0; @(posedge clk);
                end
            end else begin
                for (m = 0; m < 512; m = m + 1) begin
                    sd_addr <= m; @(posedge clk); @(posedge clk);
                    if (lastu) img1[sd_lba*512 + m] = sd_din; else img0[sd_lba*512 + m] = sd_din;
                end
            end
            repeat (4) @(posedge clk);
            sd_ack <= 0;
        end
    end

    // ---- CPU bus (one word cycle at $FF8604 / $FF8606 / DMA address bytes) ----
    reg [15:0] q;
    task cyc(input r, input [3:1] ad, input isaddr, input [15:0] d);
        begin
            @(posedge clk); a <= ad; rw <= r; din <= d; sel_dma <= !isaddr; sel_addr <= isaddr; wr_stb <= !r;
            @(posedge clk); wr_stb <= 0;
            repeat (14) @(posedge clk); q = dout;
            sel_dma <= 0; sel_addr <= 0; rw <= 1;
            repeat (10) @(posedge clk);
        end
    endtask
    task ctl(input [15:0] v); cyc(0, 3'd3, 0, v); endtask           // $FF8606
    task dat(input [15:0] v); cyc(0, 3'd2, 0, v); endtask           // $FF8604
    task fput(input [15:0] r, input [7:0] v); begin ctl(r); dat({8'h00, v}); end endtask
    task fget(input [15:0] r, output [7:0] v); begin ctl(r); cyc(1, 3'd2, 0, 16'h0); v = q[7:0]; end endtask
    reg [7:0] t;
    task f_or(input [15:0] r, input [7:0] v); begin fget(r, t); fput(r, t | v); end endtask
    task f_and(input [15:0] r, input [7:0] v); begin fget(r, t); fput(r, t & v); end endtask
    task set_dma_addr(input [23:0] ad);
        begin cyc(0, 3'd6, 1, {8'h0, ad[7:0]}); cyc(0, 3'd5, 1, {8'h0, ad[15:8]}); cyc(0, 3'd4, 1, {8'h0, ad[23:16]}); end
    endtask

    integer errors = 0;
    task check(input [255:0] what, input [31:0] got, input [31:0] exp);
        begin if (got !== exp) begin errors = errors + 1; $display("FAIL %0s: got %h exp %h", what, got, exp); end
              else $display("ok   %0s = %h", what, got); end
    endtask

    // ---- EmuTOS-style SCSI command ----
    reg [7:0] cdb [0:9]; integer clen;
    reg [7:0] pbuf [0:1023]; integer plen;       // PIO buffer
    integer ret, status, msgin, to;
    reg [7:0] v, ph;
    task wait_req(output integer r);                 // 0 = REQ, 1 = phase change, 2 = timeout
        begin
            r = 2; to = 0;
            while (r == 2) begin
                fget(16'h8d, v);
                if (!v[3]) r = 1;
                else begin fget(16'h8c, v); if (v[5]) begin fget(16'h8d, v); r = v[3] ? 0 : 1; end end
                to = to + 1; if (to > 2000) begin r = 3; end
            end
        end
    endtask
    task handshake; begin f_or(16'h89, 8'h11); v = 8'h20; while (v[5]) fget(16'h8c, v); f_and(16'h89, 8'hef); end endtask
    task wait_phase_change; begin v = 8'h08; to = 0; while (v[3] && to < 2000) begin fget(16'h8d, v); to = to + 1; end
        if (to >= 2000) begin errors = errors + 1; $display("FAIL wait_phase_change timeout"); end end endtask
    task set_out(input [2:0] p); begin fput(16'h8b, p); f_or(16'h89, 8'h01); fget(16'h8f, v); end endtask
    task set_in(input [2:0] p);  begin fput(16'h8b, p); f_and(16'h89, 8'hfe); fget(16'h8f, v); end endtask
    task dma_go(input wr, input [23:0] ad, input integer nsec);
        begin
            f_or(16'h8a, 8'h02);
            set_dma_addr(ad);
            if (wr) begin ctl(16'h0090); ctl(16'h0190); end else begin ctl(16'h0190); ctl(16'h0090); end
            dat(nsec);
            if (wr) begin fput(16'h018d, 8'h00); ctl(16'h0100); end
            else    begin fput(16'h008f, 8'h00); ctl(16'h0000); end
            to = 0; while (gpip5_n && to < 2000000) begin @(posedge clk); to = to + 1; end
            if (gpip5_n) begin errors = errors + 1; $display("FAIL DMA: no interrupt"); end
            fget(16'h8f, v); f_and(16'h8a, 8'hfd); fput(16'h89, 8'h00);
        end
    endtask
    integer i, r, done_cmd;
    task scsi_cmd(input [2:0] dev, input integer dma, input wr, input [23:0] ad, input integer nsec);
        begin
            ret = 0; plen = 0; status = -1; msgin = -1;
            // arbitration
            v = 8'h40; while (v[6]) fget(16'h8c, v);
            fput(16'h8b, 0); fput(16'h8c, 0); fput(16'h8a, 0);
            fput(16'h89, 0); fput(16'h88, 8'h80); fput(16'h89, 8'h01); f_or(16'h8a, 8'h01);
            fget(16'h89, v); if (!v[6]) begin errors = errors + 1; $display("FAIL AIP"); end
            fget(16'h88, v); check("arbitration bus", v, 8'h80);
            fput(16'h89, 8'h0c); f_and(16'h8a, 8'hfe);
            // selection with ATN
            f_or(16'h89, 8'h02); fput(16'h88, 8'h80 | (8'd1 << dev)); f_or(16'h89, 8'h01); f_and(16'h89, 8'hf7);
            to = 0; v = 0; while (!v[6] && to < 200) begin fget(16'h8c, v); to = to + 1; end
            if (!v[6]) begin ret = -1; fput(16'h89, 8'h00); end
            else begin
                f_and(16'h89, 8'h02);
                set_in(3'd0); wait_phase_change;
                done_cmd = 0;
                while (!done_cmd && ret == 0) begin
                    fget(16'h8c, v); ph = (v >> 2) & 7;
                    case (ph)
                        6: begin set_out(6); wait_req(r); fput(16'h88, 8'h80); f_and(16'h89, 8'hfd); handshake; wait_req(r);
                                 if (r != 1) begin ret = -3; $display("FAIL msg out"); end end
                        2: begin set_out(2); i = 0; r = 0;
                                 while (r == 0) begin wait_req(r); if (r == 0) begin fput(16'h88, cdb[i]); handshake; i = i + 1; end end
                                 check("cdb bytes sent", i, clen); end
                        1: begin set_in(1);
                                 if (dma) dma_go(0, ad, nsec);
                                 else begin r = 0; while (r == 0) begin wait_req(r); if (r == 0) begin fget(16'h88, v); pbuf[plen] = v; plen = plen + 1; handshake; end end end
                           end
                        0: begin set_out(0);
                                 if (dma) dma_go(1, ad, nsec);
                                 else begin r = 0; i = 0; while (r == 0) begin wait_req(r); if (r == 0) begin fput(16'h88, pbuf[i]); i = i + 1; handshake; end end end
                           end
                        3: begin set_in(3); wait_req(r); fget(16'h88, v); status = v; handshake; wait_phase_change; end
                        7: begin set_in(7); wait_req(r); fget(16'h88, v); msgin = v; handshake; wait_phase_change; done_cmd = 1; end
                        default: begin ret = -3; $display("FAIL phase %0d", ph); end
                    endcase
                end
            end
            fget(16'h8f, v); ctl(16'h0080); fput(16'h8a, 0); fput(16'h89, 0);
        end
    endtask

    reg [8*28-1:0] str6, str;
    integer okc, n;
    initial begin
        for (i = 0; i < 4096*512; i = i + 1) img0[i] = (i * 13 + (i >> 9)) & 8'hFF;
        for (i = 0; i < 512*512; i = i + 1) img1[i] = (i * 3 + 7 + (i >> 9)) & 8'hFF;
        for (i = 0; i < 65536; i = i + 1) mem[i] = 16'hDEAD;
        repeat (5) @(posedge clk);
        // helper: unit 0 strings + ID 0; unit 1 default strings, ID 3
        str = {"QUANTUM ", "FIREBALL1080S   ", "1Q09"};
        for (i = 0; i < 28; i = i + 1) begin @(posedge clk); cfg_we <= 1; cfg_addr <= i; cfg_d <= str[8*(27-i) +: 8]; end
        @(posedge clk); cfg_we <= 0; cfg_id_we <= 1; cfg_unit <= 0; cfg_id <= 0;
        @(posedge clk); cfg_id_we <= 0;
        @(posedge clk); cfg_id_we <= 1; cfg_unit <= 1; cfg_id <= 3; @(posedge clk); cfg_id_we <= 0;
        @(posedge clk); img_size <= 40'd4096*512; img_mounted <= 7'b0000001; @(posedge clk); img_mounted <= 0;
        @(posedge clk); img_size <= 40'd512*512;  img_mounted <= 7'b0000010; @(posedge clk); img_mounted <= 0;
        // SCSI1b: unit 6 = SCSI ID 6 with its own strings
        str6 = {"SEAGATE ", "ST3600N UNIT6   ", "U6RV"};
        for (i = 0; i < 28; i = i + 1) begin @(posedge clk); cfg_we <= 1; cfg_addr <= {3'd6, 5'd0} + i; cfg_d <= str6[8*(27-i) +: 8]; end
        @(posedge clk); cfg_we <= 0; cfg_id_we <= 1; cfg_unit <= 6; cfg_id <= 6; @(posedge clk); cfg_id_we <= 0;
        @(posedge clk); img_size <= 40'd512*512;  img_mounted <= 7'b1000000; @(posedge clk); img_mounted <= 0;
        repeat (3) @(posedge clk); reset <= 0;
        repeat (50) @(posedge clk);

        // 1. INQUIRY ID 0 (PIO)
        cdb[0]=8'h12; cdb[1]=0; cdb[2]=0; cdb[3]=0; cdb[4]=36; cdb[5]=0; clen = 6;
        scsi_cmd(0, 0, 0, 0, 0);
        check("inquiry ret", ret, 0); check("inquiry status", status, 0); check("inquiry msg", msgin, 0); check("inquiry len", plen, 36);
        check("inquiry b0", pbuf[0], 8'h00); check("inquiry b2", pbuf[2], 8'h02);
        okc = 1; for (i = 0; i < 28; i = i + 1) if (pbuf[8+i] != str[8*(27-i) +: 8]) okc = 0;
        check("inquiry strings", okc, 1);
        // 2. selection of an empty ID
        cdb[0]=8'h00; cdb[4]=0;
        scsi_cmd(5, 0, 0, 0, 0); check("empty ID 5 selection fails", ret, -1);
        // 3. TEST UNIT READY ID 0
        scsi_cmd(0, 0, 0, 0, 0); check("TUR status", status, 0); check("TUR ret", ret, 0);
        // 4. READ CAPACITY ID 0
        cdb[0]=8'h25; for (i = 1; i < 10; i = i + 1) cdb[i] = 0; clen = 10;
        scsi_cmd(0, 0, 0, 0, 0); check("cap len", plen, 8);
        check("cap last lba", {pbuf[0], pbuf[1], pbuf[2], pbuf[3]}, 4095); check("cap blk", {pbuf[4], pbuf[5], pbuf[6], pbuf[7]}, 512);
        // 5. READ(10) LBA 5, 2 sectors, DMA to $1000
        cdb[0]=8'h28; cdb[2]=0; cdb[3]=0; cdb[4]=0; cdb[5]=5; cdb[7]=0; cdb[8]=2;
        scsi_cmd(0, 1, 0, 24'h001000, 2); check("read10 status", status, 0); check("read10 msg", msgin, 0);
        okc = 1; for (i = 0; i < 512; i = i + 1) if (mem[(24'h1000 >> 1) + i] != {img0[5*512 + 2*i], img0[5*512 + 2*i + 1]}) begin if (okc) $display("  first diff word %0d: %h vs %h", i, mem[(24'h1000>>1)+i], {img0[5*512+2*i], img0[5*512+2*i+1]}); okc = 0; end
        check("read10 data", okc, 1);
        // 6. WRITE(10) LBA 100, 2 sectors from $4000
        for (i = 0; i < 512; i = i + 1) mem[(24'h4000 >> 1) + i] = i * 16'h0101 ^ 16'h5AA5;
        cdb[0]=8'h2A; cdb[5]=100; cdb[8]=2;
        scsi_cmd(0, 1, 1, 24'h004000, 2); check("write10 status", status, 0);
        okc = 1; for (i = 0; i < 512; i = i + 1) if ({img0[100*512 + 2*i], img0[100*512 + 2*i + 1]} != 16'(i * 16'h0101 ^ 16'h5AA5)) begin if (okc) $display("  first diff word %0d", i); okc = 0; end
        check("write10 data", okc, 1);
        if (!okc) for (i = 250; i < 262; i = i + 1) $display("  w%0d img %h%h exp %h", i, img0[100*512+2*i], img0[100*512+2*i+1], i * 16'h0101 ^ 16'h5AA5);
        // 7. READ(6) on ID 3 (unit 1), LBA 7, 1 sector to $8000
        cdb[0]=8'h08; cdb[1]=0; cdb[2]=0; cdb[3]=7; cdb[4]=1; cdb[5]=0; clen = 6;
        scsi_cmd(3, 1, 0, 24'h008000, 1); check("read6 ID3 status", status, 0);
        okc = 1; for (i = 0; i < 256; i = i + 1) if (mem[(24'h8000 >> 1) + i] != {img1[7*512 + 2*i], img1[7*512 + 2*i + 1]}) okc = 0;
        check("read6 ID3 data", okc, 1);
        // 8. MODE SENSE(6) all pages
        cdb[0]=8'h1A; cdb[1]=0; cdb[2]=8'h3F; cdb[3]=0; cdb[4]=255; cdb[5]=0;
        scsi_cmd(0, 0, 0, 0, 0); check("mode sense len", plen, 72); check("mode sense b0", pbuf[0], 71); check("ms bd blocks", {pbuf[5], pbuf[6], pbuf[7]}, 4096);
        check("ms page1", pbuf[12], 8'h01); check("ms page3", pbuf[24], 8'h03); check("ms page4", pbuf[48], 8'h04); check("ms heads", pbuf[53], 64);
        // 9. bad LBA -> CHECK CONDITION, then REQUEST SENSE
        cdb[0]=8'h28; cdb[1]=0; cdb[2]=0; cdb[3]=0; cdb[4]=8'h10; cdb[5]=0; cdb[6]=0; cdb[7]=0; cdb[8]=1; cdb[9]=0; clen = 10;
        scsi_cmd(0, 1, 0, 24'h001000, 1); check("bad lba status", status, 2);
        cdb[0]=8'h03; cdb[1]=0; cdb[2]=0; cdb[3]=0; cdb[4]=18; cdb[5]=0; clen = 6;
        scsi_cmd(0, 0, 0, 0, 0); check("sense len", plen, 18); check("sense key", pbuf[2], 5); check("sense asc", pbuf[12], 8'h21);
        // 10. INQUIRY on ID 3 gives the default strings
        cdb[0]=8'h12; cdb[4]=36;
        scsi_cmd(3, 0, 0, 0, 0); check("inq ID3 vendor[0]", pbuf[8], "F"); check("inq ID3 product[5]", pbuf[21], "S");
        // 11. READ(10) 3 sectors from LBA 4093 (last) on ID 0 again, after a write, DMA
        cdb[0]=8'h28; cdb[1]=0; cdb[2]=0; cdb[3]=0; cdb[4]=8'h0F; cdb[5]=8'hFD; cdb[7]=0; cdb[8]=3; clen = 10;
        scsi_cmd(0, 1, 0, 24'h00A000, 3); check("read10 tail status", status, 0);
        okc = 1; for (i = 0; i < 768; i = i + 1) if (mem[(24'hA000 >> 1) + i] != {img0[4093*512 + 2*i], img0[4093*512 + 2*i + 1]}) okc = 0;
        check("read10 tail data", okc, 1);
        // 12. SCSI1b: ID 6 (unit 6): INQUIRY strings and READ(6) LBA 9 by DMA
        cdb[0]=8'h12; cdb[1]=0; cdb[2]=0; cdb[3]=0; cdb[4]=36; cdb[5]=0; clen = 6;
        scsi_cmd(6, 0, 0, 0, 0); check("inq ID6 status", status, 0);
        okc = 1; for (i = 0; i < 28; i = i + 1) if (pbuf[8+i] != str6[8*(27-i) +: 8]) okc = 0;
        check("inq ID6 strings", okc, 1);
        cdb[0]=8'h08; cdb[1]=0; cdb[2]=0; cdb[3]=9; cdb[4]=1; cdb[5]=0; clen = 6;
        scsi_cmd(6, 1, 0, 24'h00C000, 1); check("read6 ID6 status", status, 0);
        okc = 1; for (i = 0; i < 256; i = i + 1) if (mem[(24'hC000 >> 1) + i] != {img1[9*512 + 2*i], img1[9*512 + 2*i + 1]}) okc = 0;
        check("read6 ID6 data", okc, 1);
        cdb[0]=8'h00; cdb[4]=0;
        scsi_cmd(4, 0, 0, 0, 0); check("empty ID 4 selection fails", ret, -1);
        $display("tb_scsi: %0d error(s)", errors);
        if (errors == 0) $display("PASS"); else $display("FAILED");
        $finish;
    end
    initial begin #400000000; $display("TIMEOUT"); $finish; end
endmodule
