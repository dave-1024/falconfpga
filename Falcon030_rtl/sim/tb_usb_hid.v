// tb_usb_hid.v - a low-speed USB HID device model against usb_hid_host.v, clocked as in
// st_helper_usb.v (clk32 with a 3-of-8 enable). The device goes through the microcode's
// enumeration, then answers the interrupt IN polls with 48 boot reports (keyboard, or
// mouse with +mouse). Every 8th report is sent with one data bit flipped and must be
// dropped. The device answers after a random turnaround, at a bit rate that may be off.
// Run with run_usb_hid.sh. Plusargs:
//   +err=<ppm>          device bit-rate error in ppm (USB low speed allows +-15000)
//   +tamin= +tamax=     turnaround after the host releases the bus, in tenths of a bit
//                       (hundredths with +fine); default 0..45
//   +rmin= +rmax=       a separate turnaround range for the report polls only
//   +mouse  +seed=<n>  +trace (print host packets)  +ms=<n> (time limit, default 3000)
// Prints "RESULT ... N reports, W wrong, corrupted D dropped of C"; W = 0 and D = C pass.
// The pre-2026-12-03 receiver (bits counted from the microcode's `start`) gives, with
// +fine +tamin=300 +tamax=400 +rmin=150 +rmax=250, reports shifted by one bit such as
// "want 2a, got 15" (Backspace read as R), as seen on the board, and uses every
// corrupted report.
`timescale 1ns/1ps
module tb;
    reg clk32 = 0;
    always #15.625 clk32 = ~clk32;
    reg [2:0] acc = 0; reg ce = 0;
    always @(posedge clk32) { ce, acc } <= { 1'b0, acc } + 4'd3;
    reg rst_n = 0;
    initial begin #1000 rst_n = 1; end

    wire usb_dp, usb_dm;
    reg dev_oe = 0, dev_dp = 0, dev_dm = 1;
    assign usb_dp = dev_oe ? dev_dp : 1'bz;
    assign usb_dm = dev_oe ? dev_dm : 1'bz;
    pulldown(usb_dp);
    pullup(usb_dm);          // low-speed device: 1.5k on D-

    wire [1:0] typ; wire report, conerr;
    wire [7:0] km, k1, k2, k3, k4, mb; wire signed [7:0] mdx, mdy;
    usb_hid_host dut(.usbclk(clk32), .usbce(ce), .usbrst_n(rst_n), .usb_dm(usb_dm), .usb_dp(usb_dp),
        .typ(typ), .report(report), .conerr(conerr),
        .key_modifiers(km), .key1(k1), .key2(k2), .key3(k3), .key4(k4),
        .mouse_btn(mb), .mouse_dx(mdx), .mouse_dy(mdy),
        .game_snes(), .game_l(), .game_r(), .game_u(), .game_d(), .game_a(), .game_b(), .game_x(),
        .game_y(), .game_sel(), .game_sta(), .game_lb(), .game_rb(), .dbg_hid_report());

    real T0 = 666.6667, Td;  // host / device bit time, ns
    integer trace = 0; integer fine = 0; integer rmin = -1, rmax = -1; integer tlimit = 3000; integer err_ppm = 0, tamax = 45, tamin = 0, seed = 1, mouse = 0;

    // ---------------- report pulse capture
    integer nrep = 0;
    reg [7:0] r_km, r_k1, r_k2, r_k3, r_k4, r_mb; reg signed [7:0] r_dx, r_dy;
    reg rprev = 0;
    always @(posedge clk32) rprev <= report;
    always @(posedge clk32) if (report && !rprev) begin
        nrep = nrep + 1;
        r_km = km; r_k1 = k1; r_k2 = k2; r_k3 = k3; r_k4 = k4; r_mb = mb; r_dx = mdx; r_dy = mdy;
    end

    // ---------------- device transmit
    reg [7:0] txb [0:15];
    function [15:0] crc16(input integer n);   // over txb[0..n-1], returned as the 2 bytes on the wire
        integer i, j; reg [15:0] c; reg fb;
        begin
            c = 16'hFFFF;
            for (i = 0; i < n; i = i + 1)
                for (j = 0; j < 8; j = j + 1) begin
                    fb = txb[i][j] ^ c[15];
                    c = { c[14:0], 1'b0 } ^ (fb ? 16'h8005 : 16'h0);
                end
            c = ~c;
            for (j = 0; j < 16; j = j + 1) crc16[j] = c[15 - j];
        end
    endfunction
    reg lvl;                     // 1 = K, 0 = J
    task drive(input integer st); // 0 J, 1 K, 2 SE0
        begin
            dev_oe = 1;
            case (st) 0: begin dev_dp = 0; dev_dm = 1; end
                      1: begin dev_dp = 1; dev_dm = 0; end
                default: begin dev_dp = 0; dev_dm = 0; end endcase
            #(Td);
        end
    endtask
    integer ones;
    task txbit(input b);
        begin
            if (!b) lvl = ~lvl;
            drive(lvl);
            if (b) begin
                ones = ones + 1;
                if (ones == 6) begin lvl = ~lvl; drive(lvl); ones = 0; end
            end else ones = 0;
        end
    endtask
    // pid, n data bytes in txb[], with CRC if withcrc; flip = bit index to corrupt (-1 none)
    task send(input [7:0] pid, input integer n, input integer withcrc, input integer flip);
        integer i, j, nb; reg [15:0] c; reg [7:0] b;
        begin
            nb = n;
            if (withcrc) begin c = crc16(n); txb[n] = c[7:0]; txb[n+1] = c[15:8]; nb = n + 2; end
            if (flip >= 0) txb[flip / 8][flip % 8] = ~txb[flip / 8][flip % 8];
            lvl = 0; ones = 0;
            for (j = 0; j < 8; j = j + 1) txbit(j == 7);          // SYNC
            for (j = 0; j < 8; j = j + 1) txbit(pid[j]);
            for (i = 0; i < nb; i = i + 1) begin
                b = txb[i];
                for (j = 0; j < 8; j = j + 1) txbit(b[j]);
            end
            drive(2); drive(2); drive(0);
            dev_oe = 0;
        end
    endtask

    // ---------------- device receive (host packets)
    reg [7:0] rxb [0:15];
    integer rxn;
    reg [7:0] rxpid;
    task rx;   // returns rxpid = 0 for keep-alive / reset (no SYNC)
        integer i, nbits, st, prev, o; real t0; reg [7:0] cur; reg b;
        begin
            rxpid = 0; rxn = 0;
            wait (!dev_oe && dut.ukp.ug && (usb_dp || !usb_dm));   // host drives K or SE0
            if (!usb_dp && !usb_dm) begin
                wait (usb_dm || !dut.ukp.ug);                  // keep-alive or reset: wait it out
            end else begin
                t0 = $realtime; prev = 0; o = 0; nbits = 0; cur = 0;
                for (i = 0; i < 200; i = i + 1) begin
                    #(t0 + (i + 0.5) * T0 - $realtime);
                    if (!usb_dp && !usb_dm) i = 1000;
                    else begin
                        st = usb_dp;
                        b = (st == prev); prev = st;
                        if (o == 6) o = 0;                     // stuffed bit
                        else begin
                            o = b ? o + 1 : 0;
                            if (nbits >= 8) begin
                                cur = { b, cur[7:1] };
                                if (nbits % 8 == 7) begin
                                    if (nbits == 15) rxpid = cur; else begin rxb[rxn] = cur; rxn = rxn + 1; end
                                end
                            end
                            nbits = nbits + 1;
                        end
                    end
                end
            end
            wait (usb_dm && !usb_dp);                          // back to J
        end
    endtask

    // ---------------- device behaviour
    reg [7:0] cfg [0:23];
    integer ptr = 0, req = 0, toggle = 0;
    integer kidx = 0, nk, checked = 0, bad = 0, dropped_ok = 0, corrupt_seen = 0;
    reg [7:0] rep [0:63][0:7]; integer flipat [0:63];
    integer nrep_before, ta, k, i;
    reg expect_new; reg [7:0] e [0:7];

    task turnaround;
        begin
            wait (!dut.ukp.ug);
            if (rmin >= 0 && rxpid == 8'h69 && rxb[0][7]) ta = rmin + $urandom(seed) % (rmax - rmin + 1);
            else ta = tamin + $urandom(seed) % (tamax - tamin + 1);
            #(ta * Td / (fine ? 100.0 : 10.0));
        end
    endtask

    initial begin
        if ($value$plusargs("err=%d", err_ppm)) ;
        if ($value$plusargs("tamax=%d", tamax)) ;
        if ($value$plusargs("tamin=%d", tamin)) ;
        if ($value$plusargs("seed=%d", seed)) ;
        if ($test$plusargs("mouse")) mouse = 1;
        if ($test$plusargs("trace")) trace = 1;
        if ($test$plusargs("fine")) fine = 1;
        if ($value$plusargs("rmin=%d", rmin)) ;
        if ($value$plusargs("rmax=%d", rmax)) ;
        if ($value$plusargs("ms=%d", tlimit)) ;
        Td = T0 * (1.0 + err_ppm * 1.0e-6);
        // config descriptor (9) + interface (9) + 6 bytes of the HID descriptor
        { cfg[0], cfg[1], cfg[2], cfg[3], cfg[4], cfg[5], cfg[6], cfg[7], cfg[8] } =
            { 8'h09, 8'h02, 8'h22, 8'h00, 8'h01, 8'h01, 8'h00, 8'hA0, 8'h32 };
        { cfg[9], cfg[10], cfg[11], cfg[12], cfg[13], cfg[14], cfg[15], cfg[16], cfg[17] } =
            { 8'h09, 8'h04, 8'h00, 8'h00, 8'h01, 8'h03, 8'h01, mouse ? 8'h02 : 8'h01, 8'h00 };
        { cfg[18], cfg[19], cfg[20], cfg[21], cfg[22], cfg[23] } = { 8'h09, 8'h21, 8'h11, 8'h01, 8'h00, 8'h01 };
        // reports: press/release Backspace etc.; a few heavy-stuffing ones; some corrupted
        nk = 48;
        for (k = 0; k < nk; k = k + 1) begin
            for (i = 0; i < 8; i = i + 1) rep[k][i] = 0;
            flipat[k] = -1;
            case (k % 8)
                0: rep[k][2] = 8'h2A;
                1: rep[k][2] = 8'h00;
                2: begin rep[k][0] = 8'h02; rep[k][2] = 8'h04; end
                3: begin rep[k][2] = 8'h04; rep[k][3] = 8'h05; rep[k][4] = 8'h06; end
                4: begin rep[k][0] = 8'hFF; rep[k][2] = 8'h7F; rep[k][3] = 8'h3F; rep[k][4] = 8'hFF; end
                5: begin rep[k][2] = 8'h15; flipat[k] = 8 * 3 + (k % 5); end   // corrupted: must be dropped
                6: rep[k][2] = 8'h2A;
                7: rep[k][2] = 8'h00;
            endcase
            if (mouse) begin rep[k][0] = k % 4; rep[k][1] = k * 3 - 20; rep[k][2] = 9 - k; rep[k][3] = 0; end
        end
        forever begin
            rx;
            if (trace && rxpid != 0) $display("%0t ns host pid %h n=%0d b0=%h b1=%h req=%0d ptr=%0d pc=%0d", $realtime, rxpid, rxn, rxb[0], rxb[1], req, ptr, dut.ukp.pc);
            case (rxpid)
            8'h2D: ;                                        // SETUP token
            8'hC3: begin                                    // DATA0 (setup data)
                req = rxb[1]; ptr = 0; toggle = 1;
                turnaround; send(8'hD2, 0, 0, -1);          // ACK
            end
            8'h69: begin                                    // IN
                turnaround;
                if (rxb[0][7] == 0) begin                   // endpoint 0
                    if (req == 6) begin
                        for (i = 0; i < 8; i = i + 1) txb[i] = (ptr + i < 24) ? cfg[ptr + i] : 8'h00;
                        ptr = ptr + 8;
                        send(toggle ? 8'h4B : 8'hC3, 8, 1, -1); toggle = !toggle;
                    end else send(8'h4B, 0, 1, -1);          // zero-length DATA1
                end else if (kidx < nk) begin                // endpoint 1: report
                    for (i = 0; i < 8; i = i + 1) begin txb[i] = rep[kidx][i]; e[i] = rep[kidx][i]; end
                    nrep_before = nrep;
                    send(toggle ? 8'h4B : 8'hC3, mouse ? 4 : 8, 1, flipat[kidx]); toggle = !toggle;
                    rx;                                      // host ACK
                    #2000;
                    checked = checked + 1;
                    if (flipat[kidx] >= 0) begin
                        corrupt_seen = corrupt_seen + 1;
                        if (nrep == nrep_before) dropped_ok = dropped_ok + 1;
                        else begin bad = bad + 1;
                            $display("report %0d (corrupted) was USED: k1=%h", kidx, r_k1); end
                    end else if (nrep != nrep_before + 1) begin
                        bad = bad + 1; $display("report %0d: no report pulse (ta=%0d/10 bit)", kidx, ta);
                    end else if (!mouse && { r_km, r_k1, r_k2, r_k3, r_k4 } != { e[0], e[2], e[3], e[4], e[5] }) begin
                        bad = bad + 1;
                        $display("report %0d: got mod %h keys %h %h %h %h, want %h %h %h %h %h (ta=%0d/10 bit)",
                            kidx, r_km, r_k1, r_k2, r_k3, r_k4, e[0], e[2], e[3], e[4], e[5], ta);
                    end else if (mouse && { r_mb, r_dx, r_dy } != { e[0], e[1], e[2] }) begin
                        bad = bad + 1;
                        $display("report %0d: got mouse %h %h %h, want %h %h %h", kidx, r_mb, r_dx, r_dy, e[0], e[1], e[2]);
                    end
                    kidx = kidx + 1;
                    if (kidx == nk) begin
                        $display("RESULT err=%0dppm tamax=%0d/10 seed=%0d %s: %0d reports, %0d wrong, corrupted %0d dropped of %0d",
                            err_ppm, tamax, seed, mouse ? "mouse" : "keyboard", checked, bad, dropped_ok, corrupt_seen);
                        $finish;
                    end
                end else send(8'h5A, 0, 0, -1);              // NAK
            end
            default: ;
            endcase
        end
    end
    initial begin #(tlimit * 1000000.0); $display("TIMEOUT typ=%0d reports=%0d kidx=%0d", typ, nrep, kidx); $finish; end
endmodule
