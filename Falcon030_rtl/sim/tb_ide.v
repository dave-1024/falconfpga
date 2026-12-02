// tb_ide.v - IDE1: falcon_ide register/command/data tests with an sd_card slot model.
// iverilog -g2012 -o tb_ide.vvp sim/tb_ide.v hdl/peri/falcon_ide.v && vvp tb_ide.vvp
`timescale 1ns/1ps
module tb_ide;
    reg clk = 0; always #15.625 clk = ~clk;     // 32 MHz
    reg reset = 1;
    reg sel = 0, rw = 1, uds = 0, lds = 0;
    reg [5:1] a = 0;
    reg [15:0] wdata = 0;
    wire [15:0] rdata; wire done, irq;
    reg id_we = 0; reg [7:0] id_addr = 0, id_d = 0; reg [1:0] id_set = 0, cfg_swap = 0;
    reg [1:0] img_mounted = 0; reg [39:0] img_size = 0;
    wire [31:0] sd_lba; wire [1:0] sd_rd, sd_wr;
    reg sd_ack = 0, sd_err = 0, sd_strobe = 0; reg [8:0] sd_addr = 0; reg [7:0] sd_dout = 0;
    wire [7:0] sd_din;
    falcon_ide #(.LAT(64)) dut (.clk(clk), .reset(reset), .sel(sel), .a(a), .rw(rw), .uds(uds), .lds(lds),
        .wdata(wdata), .rdata(rdata), .done(done), .irq(irq), .id_we(id_we), .id_addr(id_addr), .id_d(id_d),
        .id_set(id_set), .cfg_swap(cfg_swap), .img_mounted(img_mounted), .img_size(img_size),
        .sd_lba(sd_lba), .sd_rd(sd_rd), .sd_wr(sd_wr), .sd_ack(sd_ack), .sd_err(sd_err),
        .sd_buff_addr(sd_addr), .sd_dout(sd_dout), .sd_din(sd_din), .sd_dout_strobe(sd_strobe), .dbg());

    reg [7:0] img [0:4095*512];                 // unit 0 image, 2 MB
    integer errors = 0, i, n, m;
    // ---- sd_card slot model: rd/wr -> ack after a delay, 512 bytes, ack low ----
    integer lastslot;
    always @(posedge clk) begin
        if ((|sd_rd || |sd_wr) && !sd_ack) begin
            lastslot = sd_rd[1] | sd_wr[1];
            repeat (40) @(posedge clk);
            sd_ack <= 1;
            @(posedge clk);
            if (|sd_rd) begin
                for (m = 0; m < 512; m = m + 1) begin
                    sd_addr <= m; sd_dout <= img[sd_lba*512 + m]; sd_strobe <= 1; @(posedge clk);
                    sd_strobe <= 0; @(posedge clk);
                end
            end else begin
                for (m = 0; m < 512; m = m + 1) begin
                    sd_addr <= m; @(posedge clk); @(posedge clk); img[sd_lba*512 + m] = sd_din;
                end
            end
            repeat (4) @(posedge clk);
            sd_ack <= 0;
        end
    end
    // ---- host bus ----
    task bus(input r, input [5:0] off, input u, input l, input [15:0] d, output [15:0] q);
        begin
            @(posedge clk); a <= off[5:1]; rw <= r; uds <= u; lds <= l; wdata <= d; sel <= 1;
            wait (done); @(posedge clk); q = rdata; sel <= 0; wait (!done); @(posedge clk);
        end
    endtask
    reg [15:0] q;
    task rb(input [5:0] off, output [7:0] v); begin bus(1, off, !off[0], off[0], 16'h0, q); v = off[0] ? q[7:0] : q[15:8]; end endtask
    task wb(input [5:0] off, input [7:0] v); begin bus(0, off, !off[0], off[0], {v, v}, q); end endtask
    task rw16(output [15:0] v); begin bus(1, 6'h00, 1, 1, 16'h0, q); v = q; end endtask
    task ww16(input [15:0] v); begin bus(0, 6'h02, 1, 1, v, q); end endtask
    task check(input [255:0] what, input [31:0] got, input [31:0] exp);
        begin if (got !== exp) begin errors = errors + 1; $display("FAIL %0s: got %h exp %h", what, got, exp); end
              else $display("ok   %0s = %h", what, got); end
    endtask
    reg [7:0] v;
    task wait_ready; begin v = 8'h80; while (v[7]) rb(6'h39, v); end endtask
    task wait_irq; begin wait (irq); end endtask
    reg [15:0] w, idb [0:255];
    reg [8*40-1:0] model;
    initial begin
        for (i = 0; i < 4096*512; i = i + 1) img[i] = (i * 7 + (i >> 9)) & 8'hFF;
        repeat (5) @(posedge clk);
        // helper: strings for unit 0, then mount 2 MB (4096 sectors)
        model = "QUANTUM FIREBALL_TM2110A                ";
        for (i = 0; i < 68; i = i + 1) begin
            @(posedge clk); id_we <= 1; id_addr <= i;
            id_d <= (i < 40) ? model[8*(39-i) +: 8] : (i < 60) ? "S" : "F";
        end
        @(posedge clk); id_we <= 0; id_set <= 2'b01;
        @(posedge clk); img_size <= 40'd4096*512; img_mounted <= 2'b01; @(posedge clk); img_mounted <= 0;
        repeat (3) @(posedge clk); reset <= 0;
        repeat (100) @(posedge clk);
        // 1. signature
        rb(6'h1D, v); check("status after reset", v, 8'h50);
        rb(6'h09, v); check("sig scnt", v, 1); rb(6'h0D, v); check("sig snum", v, 1);
        rb(6'h05, v); check("sig error", v, 1);
        // 2. EmuTOS interface magic, device 1 absent
        wb(6'h19, 8'hA0); wb(6'h0D, 8'hAA); wb(6'h09, 8'h55);
        rb(6'h0D, v); check("magic snum", v, 8'hAA); rb(6'h09, v); check("magic scnt", v, 8'h55);
        wb(6'h19, 8'hB0); rb(6'h0D, v); check("dev1 absent snum", v, 0); rb(6'h1D, v); check("dev1 absent status", v, 0);
        rb(6'h1C, v); check("even byte lane", v, 8'hFF);
        wb(6'h19, 8'hA0);
        // 3. IDENTIFY
        wb(6'h39, 8'h00);                       // nIEN off
        wb(6'h1D, 8'hEC); wait_irq; rb(6'h1D, v); check("identify status", v, 8'h58);
        check("irq cleared by status read", irq, 0);
        for (i = 0; i < 256; i = i + 1) begin rw16(w); idb[i] = w; end
        check("id w0", idb[0], 16'h0040); check("id w1 cyl", idb[1], 4); check("id w3", idb[3], 16);
        check("id w6", idb[6], 63); check("id w27", idb[27], {"Q","U"}); check("id w28", idb[28], {"A","N"});
        check("id w46", idb[46], 16'h2020); check("id w10 serial", idb[10], {"S","S"}); check("id w23 fw", idb[23], {"F","F"});
        check("id w60", idb[60], 4096); check("id w61", idb[61], 0); check("id w49", idb[49], 16'h0200);
        check("id w131", idb[131], 16'h103F);
        rb(6'h1D, v); check("status after identify", v, 8'h50);
        // 4. READ SECTORS LBA 1, count 2
        wb(6'h09, 2); wb(6'h0D, 1); wb(6'h11, 0); wb(6'h15, 0); wb(6'h19, 8'hE0); wb(6'h1D, 8'h20);
        for (n = 0; n < 2; n = n + 1) begin
            wait_irq; rb(6'h1D, v); check("read drq", v, 8'h58);
            for (i = 0; i < 256; i = i + 1) begin
                rw16(w);
                if (w !== {img[(1+n)*512 + 2*i], img[(1+n)*512 + 2*i + 1]}) begin
                    errors = errors + 1; if (errors < 5) $display("FAIL read data s%0d w%0d %h", n, i, w); end
            end
        end
        rb(6'h1D, v); check("status after read", v, 8'h50);
        // 5. WRITE SECTOR LBA 3
        wb(6'h09, 1); wb(6'h0D, 3); wb(6'h1D, 8'h30);
        wait_ready; rb(6'h39, v); check("write drq", v, 8'h58);
        for (i = 0; i < 256; i = i + 1) ww16(16'hA500 + i);
        wait_irq; rb(6'h1D, v); check("write done", v, 8'h50);
        check("img written w0", {img[3*512], img[3*512+1]}, 16'hA500);
        check("img written w255", {img[3*512+510], img[3*512+511]}, 16'hA5FF);
        // 6. swap
        cfg_swap <= 2'b01;
        wb(6'h09, 1); wb(6'h0D, 3); wb(6'h1D, 8'h20); wait_irq; rb(6'h1D, v);
        rw16(w); check("swapped read", w, 16'h00A5);
        for (i = 1; i < 256; i = i + 1) rw16(w);
        cfg_swap <= 2'b00;
        // 7. unknown command
        wb(6'h1D, 8'hFF); wait_irq; rb(6'h1D, v); check("abort status", v, 8'h51); rb(6'h05, v); check("abort error", v, 8'h04);
        // 8. CHS: INITIALIZE 16 heads / 63 spt, then C0 H0 S2 = LBA 1
        wb(6'h09, 63); wb(6'h19, 8'hAF); wb(6'h1D, 8'h91); wait_irq; rb(6'h1D, v); check("init params", v, 8'h50);
        wb(6'h09, 1); wb(6'h0D, 2); wb(6'h11, 0); wb(6'h15, 0); wb(6'h19, 8'hA0); wb(6'h1D, 8'h20);
        wait_irq; rb(6'h1D, v); rw16(w); check("chs read w0", w, {img[512], img[513]});
        for (i = 1; i < 256; i = i + 1) rw16(w);
        // 9. out of range
        wb(6'h09, 1); wb(6'h0D, 0); wb(6'h11, 8'h00); wb(6'h15, 8'h10); wb(6'h19, 8'hE0); wb(6'h1D, 8'h20);
        wait_irq; rb(6'h1D, v); check("idnf status", v, 8'h51); rb(6'h05, v); check("idnf error", v, 8'h10);
        // 10. nIEN masks irq; SRST
        wb(6'h39, 8'h02); wb(6'h1D, 8'hE7); wait_ready; check("nIEN masks irq", irq, 0);
        wb(6'h39, 8'h06); rb(6'h39, v); check("srst bsy", v, 8'h80);
        wb(6'h39, 8'h02); wait_ready; rb(6'h09, v); check("srst sig", v, 1); rb(6'h39, v); check("srst ready", v, 8'h50);
        $display("tb_ide: %0d errors -> %s", errors, errors ? "FAIL" : "PASS");
        $finish;
    end
    initial begin #20000000; $display("TIMEOUT"); $finish; end
endmodule
