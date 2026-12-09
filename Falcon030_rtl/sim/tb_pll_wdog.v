// tb_pll_wdog.v - margin-clean: the narrowed-counter pll_wdog must restart PLLs exactly like the original
// (32-bit counters, always-on status sender). Compares init_rst[2:0] and status[7:0] every clock against
// pll_wdog_orig (a sed-renamed copy of the pre-change file, see run_pll_wdog.sh); with +define+PLL_WDOG_MSG
// the status-line tx must match too, without it tx must idle high.
`timescale 1ns/1ps
module tb_pll_wdog;
    parameter TW = 1000;
    parameter TM = 5000;
    reg clk = 0; always #10 clk = ~clk;
    reg [2:0] lock = 3'b000;
    wire [2:0] ir_o, ir_n; wire tx_o, tx_n; wire [7:0] st_o, st_n;
    pll_wdog_orig #(.N(3), .T_WAIT(TW), .T_MSG(TM)) o (.clk(clk), .lock_a(lock), .init_rst(ir_o), .tx(tx_o), .status(st_o));
    pll_wdog      #(.N(3), .T_WAIT(TW), .T_MSG(TM)) n (.clk(clk), .lock_a(lock), .init_rst(ir_n), .tx(tx_n), .status(st_n));
    integer errs = 0, cyc = 0, pulses = 0, msgs = 0;
    reg tx_o_d = 1;
    always @(posedge clk) begin
        cyc <= cyc + 1;
        if (ir_o !== ir_n || st_o !== st_n) begin errs = errs + 1; if (errs < 10) $display("MISMATCH @%0d init_rst %b/%b status %h/%h", cyc, ir_o, ir_n, st_o, st_n); end
`ifdef PLL_WDOG_MSG
        if (tx_o !== tx_n) begin errs = errs + 1; if (errs < 10) $display("MISMATCH @%0d tx %b/%b", cyc, tx_o, tx_n); end
`else
        if (tx_n !== 1'b1) begin errs = errs + 1; if (errs < 10) $display("MISMATCH @%0d tx not idle high", cyc); end
`endif
        if (|ir_o && !(|ir_n)) ; // (covered by the compare above)
        if (ir_o != 0) pulses = pulses + 1;
        tx_o_d <= tx_o; if (tx_o_d && !tx_o) msgs = msgs + 1;
    end
    integer i, k;
    initial begin
        // 1) PLLs stay unlocked for many T_WAIT periods (retries saturate at 15), 2) random lock/unlock bursts
        repeat (TW * 40 + 100) @(posedge clk);
        lock = 3'b001; repeat (TW * 3) @(posedge clk);
        lock = 3'b111; repeat (TW * 2) @(posedge clk);
        for (i = 0; i < 400; i = i + 1) begin
            k = $urandom_range(1, TW * 3);
            lock = $urandom; repeat (k) @(posedge clk);
        end
        // lock drops exactly around T_WAIT
        for (i = TW - 3; i < TW + 4; i = i + 1) begin lock = 3'b111; repeat (5) @(posedge clk); lock = 3'b000; repeat (i) @(posedge clk); end
        lock = 3'b111; repeat (50) @(posedge clk);
        $display("tb_pll_wdog TW=%0d TM=%0d cycles=%0d init_rst-high cycles=%0d tx start bits=%0d errors=%0d %s", TW, TM, cyc, pulses, msgs, errs, errs ? "FAIL" : "PASS");
        $finish;
    end
endmodule
