// tb_joypad.v - BLI-59 unit bench: falcon_io enhanced joypad registers vs Hatari joy.c
// (Joy_StePadButtons_DIPSwitches_ReadWord / Joy_StePadMulti_ReadWord) for single-column selects,
// wired-AND for multi-column selects, byte lanes, and falcon_jpad_ctl serial commands.
`timescale 1ns/1ps
module tb_joypad;
    reg clk = 0, reset = 1; always #31.25 clk = ~clk;
    reg cyc = 0, uds = 0, lds = 0, wr = 0; reg [15:1] a = 0; reg [15:0] din = 0; wire [15:0] dout;
    reg [20:0] pa = 0, pb = 0; wire [7:0] sel, wcnt;
    falcon_io io (.clk(clk), .reset(reset), .mon_rgb(1'b0), .cyc(cyc), .a(a), .uds(uds), .lds(lds), .wr(wr),
        .din(din), .dout(dout), .sel_videl(), .sel_nvram_a(), .sel_nvram_d(), .sel_ym(), .sel_mfp(), .sel_acia(), .sel_dma(),
        .videl_d(16'h0), .nvram_d(8'h0), .ym_d(8'h0), .mfp_d(8'h0), .acia_d(8'h0), .dma_d(16'h0), .fdc_hd(),
        .jpad_a(pa | vpad), .jpad_b(pb), .jp_sel(sel), .jp_wcnt(wcnt));
    // serial control
    reg rxd = 1; wire [20:0] vpad; wire own, tx;
    falcon_jpad_ctl #(.BAUD_DIV(278), .MS_DIV(320), .QUIET(2000)) ctl (.clk(clk), .reset(reset), .rxd(rxd), .helper_tx(1'b1),
        .usb_pad(21'h000123), .sel_in(sel), .wcnt_in(wcnt), .vpad(vpad), .own(own), .tx(tx));

    integer errs = 0, checks = 0;
    task wrw(input [15:0] ad, input [15:0] d, input u, input l);
        begin @(negedge clk); a = ad[15:1]; din = d; uds = u; lds = l; cyc = 1; wr = 1; @(negedge clk); wr = 0; cyc = 0; end
    endtask
    task rdw(input [15:0] ad, output [15:0] d);
        begin @(negedge clk); a = ad[15:1]; uds = 1; lds = 1; cyc = 0; repeat (3) @(negedge clk); cyc = 1; #1 d = dout; @(negedge clk); cyc = 0; end
    endtask
    // Hatari model: buttons bit0 A,1 B,2 C,3 Option,4 Pause, stick bit0 U,1 D,2 L,3 R.
    // Keypad (ste_joypad.v / Atari docs): col1 rows * 7 4 1, col2 0 8 5 2, col3 # 9 6 3.
    function [15:0] h9200(input [20:0] p, input [20:0] q, input [7:0] s);
        reg [15:0] n; begin
        n = 16'hFF;
        if (s[3:0] != 4'hF) begin
            if (!s[0]) begin if (p[4]) n = n & ~16'd2; if (p[8]) n = n & ~16'd1; end
            else if (!s[1]) begin if (p[5]) n = n & ~16'd2; end
            else if (!s[2]) begin if (p[6]) n = n & ~16'd2; end
            else if (!s[3]) begin if (p[7]) n = n & ~16'd2; end
        end
        if (s[7:4] != 4'hF) begin
            if (!s[4]) begin if (q[4]) n = n & ~16'd8; if (q[8]) n = n & ~16'd4; end
            else if (!s[5]) begin if (q[5]) n = n & ~16'd8; end
            else if (!s[6]) begin if (q[6]) n = n & ~16'd8; end
            else if (!s[7]) begin if (q[7]) n = n & ~16'd8; end
        end
        h9200 = n | 16'hFF00; end
    endfunction
    function [3:0] col(input [20:0] p, input integer c);
        case (c) 0: col = p[3:0]; 1: col = {p[10],p[13],p[16],p[19]}; 2: col = {p[11],p[14],p[17],p[9]};
                 default: col = {p[12],p[15],p[18],p[20]}; endcase
    endfunction
    function [15:0] h9202(input [20:0] p, input [20:0] q, input [7:0] s);
        reg [7:0] n; integer c; begin
        n = 8'hFF;
        if (s[3:0] != 4'hF) begin n[3:0] = 4'hF; for (c = 3; c >= 0; c = c - 1) if (!s[c]) n[3:0] = ~col(p, c); end
        if (s[7:4] != 4'hF) begin n[7:4] = 4'hF; for (c = 3; c >= 0; c = c - 1) if (!s[4+c]) n[7:4] = ~col(q, c); end
        h9202 = {n, 8'hFF}; end
    endfunction
    // wired-AND reference (several columns low)
    function [15:0] w9202(input [20:0] p, input [20:0] q, input [7:0] s);
        reg [3:0] ra, rb; integer c; begin
        ra = 0; rb = 0;
        for (c = 0; c < 4; c = c + 1) begin if (!s[c]) ra = ra | col(p, c); if (!s[4+c]) rb = rb | col(q, c); end
        w9202 = {~rb, ~ra, 8'hFF}; end
    endfunction
    task chk(input [15:0] got, input [15:0] exp, input [8*24-1:0] what);
        begin checks = checks + 1; if (got !== exp) begin errs = errs + 1;
            if (errs < 20) $display("FAIL %0s sel=%02x pa=%06x pb=%06x got %04x exp %04x", what, sel, pa, pb, got, exp); end end
    endtask
    task uart_byte(input [7:0] b); integer k;
        begin rxd = 0; repeat (278) @(posedge clk); for (k = 0; k < 8; k = k + 1) begin rxd = b[k]; repeat (278) @(posedge clk); end
              rxd = 1; repeat (278) @(posedge clk); end
    endtask
    task uart_str(input [8*24-1:0] str); integer k;
        begin for (k = 23; k >= 0; k = k - 1) if (str[k*8 +: 8] != 0) uart_byte(str[k*8 +: 8]); uart_byte(8'h0D); end
    endtask
    // capture the reply line
    reg [8*40-1:0] reply; integer rn = 0; reg [7:0] rb_; integer k2;
    always @(negedge tx) if (own) begin
        #(278*62.5/2); for (k2 = 0; k2 < 8; k2 = k2 + 1) begin #(278*62.5); rb_[k2] = tx; end
        reply = {reply[8*39-1:0], rb_}; rn = rn + 1;
    end

    integer i, s; reg [15:0] d; reg [7:0] sv [0:8];
    initial begin
        sv[0]=8'hFE; sv[1]=8'hFD; sv[2]=8'hFB; sv[3]=8'hF7; sv[4]=8'hEF; sv[5]=8'hDF; sv[6]=8'hBF; sv[7]=8'h7F; sv[8]=8'hEE;
        repeat (4) @(negedge clk); reset = 0;
        // after reset: nothing selected -> $FF everywhere, select latch $FF
        pa = 21'h1FFFFF; pb = 21'h1FFFFF; rdw(16'h9200, d); chk(d, 16'hFFFF, "reset 9200"); rdw(16'h9202, d); chk(d, 16'hFFFF, "reset 9202");
        for (i = 0; i < 400; i = i + 1) begin
            pa = $random; pb = $random;
            for (s = 0; s < 9; s = s + 1) begin
                wrw(16'h9202, {8'h00, sv[s]}, 1'b1, 1'b1);
                rdw(16'h9200, d); chk(d, h9200(pa, pb, sel), "9200 vs Hatari");
                rdw(16'h9202, d); chk(d, h9202(pa, pb, sel), "9202 vs Hatari");
            end
            // multi-column: wired-AND
            wrw(16'h9202, {8'h00, 8'h50 | ($random & 8'h5F)}, 1'b0, 1'b1);
            rdw(16'h9202, d); chk(d, w9202(pa, pb, sel), "9202 wired-AND");
        end
        // byte lanes: upper-byte write ($FF9202, UDS only) must not change the select
        wrw(16'h9202, 16'h00FE, 1'b0, 1'b1); wrw(16'h9202, 16'h7700, 1'b1, 1'b0); chk({8'h0, sel}, 16'h00FE, "uds write ignored");
        wrw(16'h9200, 16'h0000, 1'b1, 1'b1); chk({8'h0, sel}, 16'h00FE, "9200 write ignored");
        rdw(16'h9204, d); chk(d, 16'hFFFF, "9204 FFFF");
        // A pressed alone, column 0: $FF9200 = $FFFD, Up alone: $FF9202 = $FEFF
        pa = 21'h10; pb = 0; repeat (3) @(negedge clk); rdw(16'h9200, d); chk(d, 16'hFFFD, "A col0");
        pa = 21'h01; repeat (3) @(negedge clk); rdw(16'h9202, d); chk(d, 16'hFEFF, "Up col0");
        $display("register checks %0d errors %0d", checks, errs);
        // serial: "pad 110" sets Pause+A on pad A (virtual), then readback, then timed release
        pa = 0; wrw(16'h9202, 16'h00FE, 1'b0, 1'b1);
        $display("serial start %t", $time); uart_str("pad 110"); $display("sent %t vpad=%h rq=%b q=%0d own=%b", $time, vpad, ctl.rq, ctl.quiet, own); repeat (50) @(posedge clk);
        checks = checks + 1; if (vpad !== 21'h110) begin errs = errs + 1; $display("FAIL vpad %06x", vpad); end
        rdw(16'h9200, d); chk(d, 16'hFFFC, "virtual A+Pause");
        wait (rn >= 30); wait (!own); repeat (10) @(posedge clk);
        $display("reply: '%0s'", reply);
        uart_str("PAD 8 3"); repeat (50) @(posedge clk);
        checks = checks + 1; if (vpad !== 21'h8) begin errs = errs + 1; $display("FAIL vpad2 %06x", vpad); end
        repeat (320*3 + 50) @(posedge clk);
        checks = checks + 1; if (vpad !== 21'h0) begin errs = errs + 1; $display("FAIL hold release %06x", vpad); end
        uart_str("pax 1"); uart_str("pad zz"); repeat (50) @(posedge clk);
        checks = checks + 1; if (vpad !== 21'h0) begin errs = errs + 1; $display("FAIL junk changed vpad %06x", vpad); end
        $display("TOTAL checks %0d errors %0d -> %0s", checks, errs, errs ? "FAIL" : "PASS");
        $finish;
    end
endmodule
