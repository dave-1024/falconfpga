// tb_usbh_rx_replay.v - a recorded D+/D- line (DSLogic, tools/usb/dsl_usb.py --stim)
// played into hdl/usbh/usbh_rx.v. Every packet the receiver sees is written to a
// file in the format of dsl_usb.py --packets, so the two can be compared with diff.
// Run with run_usbh_rx_replay.sh. Plusargs:
//   +stim=<file>  +out=<file>   stimulus in, packet list out
//   +tick_ps=<n>                stimulus tick (10000 for a 100 MHz recording, 2500 for 400 MHz)
//   +ls                         low-speed bit time
//   +pol_ls                     low-speed levels (device on the root port)
//   +ppm=<n>                    error of the 48 MHz receiver clock, in ppm (may be negative)
//   +phase_ps=<n>               start phase of the receiver clock
`timescale 1ps/1ps
module tb;
    integer ppm = 0, phase_ps = 0, tick_ps = 10000;
    real half;
    reg clk = 0;
    initial begin
        if ($value$plusargs("ppm=%d", ppm)) ;
        if ($value$plusargs("phase_ps=%d", phase_ps)) ;
        half = 10416.6667 * (1.0 + ppm * 1.0e-6);
        #(phase_ps);
        forever #(half) clk = ~clk;
    end

    reg dp = 0, dn = 0, ls = 0, pol_ls = 0;
    wire active, valid, eop, err, crc16_ok;
    wire [7:0] data; wire [6:0] nbytes;
    usbh_rx dut(.clk(clk), .rst(1'b0), .dp_i(dp), .dn_i(dn), .ls(ls), .pol_ls(pol_ls), .enable(1'b1),
        .active(active), .data(data), .valid(valid), .eop(eop), .err(err), .crc16_ok(crc16_ok),
        .nbytes(nbytes), .dp_s(), .dn_s());

    // ---- packet log
    reg [7:0] pb [0:127];
    integer n = 0, fo, i, npk = 0, nerr = 0;
    reg [1023:0] outname, stimname;
    function crc5_ok(input [15:0] v);      // v = two token bytes, low byte first on the wire
        reg [4:0] c; integer k; reg fb;
        begin
            c = 5'h1F;
            for (k = 0; k < 16; k = k + 1) begin
                fb = v[k] ^ c[4];
                c = { c[3:0], 1'b0 } ^ (fb ? 5'h05 : 5'h00);
            end
            crc5_ok = (c == 5'h0C);
        end
    endfunction
    always @(posedge clk) begin
        if (valid) begin if (n < 128) pb[n] = data; n = n + 1; end
        if (eop) begin
            if (n > 0) begin
                npk = npk + 1;
                if (err) nerr = nerr + 1;
                $fwrite(fo, "%02x %0d ", pb[0], n - 1);
                if (pb[0][1:0] == 2'b11) $fwrite(fo, "%0d ", crc16_ok);
                else if (pb[0][1:0] == 2'b01 && pb[0][3:0] != 4'hC)
                    $fwrite(fo, "%0d ", (n == 3) ? crc5_ok({ pb[2], pb[1] }) : 1'b0);
                else $fwrite(fo, "- ");
                if (n == 1) $fwrite(fo, "-");
                for (i = 1; i < n && i < 128; i = i + 1) $fwrite(fo, "%02x", pb[i]);
                $fwrite(fo, "\n");
            end
            n = 0;
        end
    end

    // ---- stimulus
    integer fi, dt, a, b, r, nch = 0;
    initial begin
        if (!$value$plusargs("stim=%s", stimname)) begin $display("no +stim"); $finish; end
        if (!$value$plusargs("out=%s", outname)) begin $display("no +out"); $finish; end
        if ($value$plusargs("tick_ps=%d", tick_ps)) ;
        if ($test$plusargs("ls")) ls = 1;
        if ($test$plusargs("pol_ls")) pol_ls = 1;
        fi = $fopen(stimname, "r");
        fo = $fopen(outname, "w");
        if (fi == 0 || fo == 0) begin $display("cannot open files"); $finish; end
        r = $fscanf(fi, "%d %d %d", dt, a, b);
        while (r == 3) begin
            #(dt * tick_ps);
            dp = a; dn = b;
            nch = nch + 1;
            r = $fscanf(fi, "%d %d %d", dt, a, b);
        end
        #(100000000);
        $fclose(fo);
        $display("RESULT %0d line changes played, %0d packets, %0d ended with err", nch, npk, nerr);
        $finish;
    end
endmodule
