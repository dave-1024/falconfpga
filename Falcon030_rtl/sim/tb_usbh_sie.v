// tb_usbh_sie.v - hdl/usbh/usbh_sie.v against a device model that answers the way a real
// device did. The transactions come from a script made from a USB Packet Viewer capture
// (tools/usb/upv_script.py, sim/usbh_scripts/*.txt): the testbench asks the engine for each
// one, the device model checks every host packet bit by bit (PID, address, endpoint, CRC5,
// payload, CRC16, PRE, the gaps before the host's own packets) and gives the recorded
// answer, and the engine's result and data are compared with the recording.
// The model also checks every SOF (CRC5, frame number, 1 ms period) or keep-alive.
// With -DBRIDGE the engine is reached the way the helper reaches it on the board: through
// hdl/tang/console138k/st_helper_usbh.v (companion link bytes on a 32 MHz clock, commands
// 0x41..0x43), so the clock crossings and the command set are tested with the same scripts.
// Run with run_usbh_sie.sh. Plusargs:
//   +script=<file>      the transactions
//   +mode=<n>           0 full-speed device on the port (default), 1 low-speed device on the
//                       port, 2 low-speed device behind a full-speed hub (PRE)
//   +ppm=<n>            device bit-rate error (full speed allows +-2500, low speed +-15000)
//   +tamin= +tamax=     device turnaround, tenths of a bit time, default 20..65
//   +idle=<us>          longest random pause between two transactions, default 300
//   +seed=<n> +max=<n>  random seed, stop after n transactions
//   +trace              print every transaction
// Prints "RESULT ... N transactions, W wrong, D device-side errors"; W = 0 and D = 0 pass.
`timescale 1ps/1ps
module tb;
    integer mode = 0, ppm = 0, tamin = 20, tamax = 65, seed = 1, seed0, maxn = 1000000, trace = 0, idle_us = 300;
    reg [2047:0] script;
    localparam real CLK = 20834.0;               // 48 MHz
    localparam real Tf = 4 * CLK, Tl = 32 * CLK; // host bit times
    real Td, Th;                                 // device bit time; host bit time at the device's speed

    reg clk = 0;
    always #(CLK / 2) clk = ~clk;
    reg rst = 1;

    // ---------------- the line
    wire dp, dn;
    reg  pu = 0;                                 // device attached (its pull-up)
    wire bus_fs = (mode != 1);
    assign (pull1, pull0) dp = pu &  bus_fs;
    assign (pull1, pull0) dn = pu & ~bus_fs;
    wire h_dp, h_dn, h_oe;                       // what the host drives
`ifndef BRIDGE
    assign dp = h_oe ? h_dp : 1'bz;              // with the bridge the pins are its own
    assign dn = h_oe ? h_dn : 1'bz;
`endif
    reg  d_oe = 0, d_dp = 0, d_dn = 0;
    assign dp = d_oe ? d_dp : 1'bz;
    assign dn = d_oe ? d_dn : 1'bz;
    wire lj = bus_fs ? dp : dn, lk = bus_fs ? dn : dp;
    wire isJ = (lj === 1'b1 && lk === 1'b0);
    wire isK = (lj === 1'b0 && lk === 1'b1);
    wire isSE0 = (dp === 1'b0 && dn === 1'b0);
    wire clash = h_oe & d_oe;

    integer   bad = 0;                           // wrong results seen by the sequencer
    reg [7:0] e_data [0:127];                    // payload of the transaction in hand (host's or device's)

    // ---------------- the engine
    reg         ctl_reset = 0, ctl_sof = 0, start = 0, x_devls = 0, x_data1 = 0;
    reg  [1:0]  x_type = 0;
    reg  [6:0]  x_addr = 0, x_len = 0;
    reg  [3:0]  x_ep = 0;
    // result of the last transaction, however it was reached
    integer     res_result, res_len, res_d1;
    reg  [7:0]  res_data [0:63];
    reg         res_conn, res_conn_ls;
`ifdef BRIDGE
    reg clk32 = 0;
    always #(15625) clk32 = ~clk32;
    reg        hs = 0, hst = 0;
    reg  [7:0] hd = 0;
    wire       h_active;
    wire [7:0] h_q;
    st_helper_usbh dut (
        .clk32(clk32), .reset(rst), .clk48(clk), .rst48(rst),
        .usb_dp(dp), .usb_dn(dn),
        .data_in_strobe(hs), .data_in_start(hst), .data_in(hd), .active(h_active), .data_out(h_q));
    defparam dut.sie.CONN_DEBOUNCE = 17'd3000;
    defparam dut.sie.DISC_TIME = 13'd600;
    assign h_oe = dut.oe;
    assign h_dp = dut.dp_o;
    assign h_dn = dut.dn_o;
    // one byte on the companion link: what comes back is the byte the core had ready before it
    integer byte_gap = 24;                       // clk32 clocks between two bytes
    task hbyte(input st, input [7:0] d, output [7:0] q);
        begin
            @(posedge clk32); q = h_active ? h_q : 8'hFF;
            hs <= 1; hst <= st; hd <= d;
            @(posedge clk32); hs <= 0; hst <= 0;
            repeat (byte_gap) @(posedge clk32);
        end
    endtask
    reg [7:0] hq, hstat;
    task h_ctrl;                                 // ctl_reset, ctl_sof
        begin
            hbyte(1, 8'h42, hq); hbyte(0, { 6'd0, ctl_sof, ctl_reset }, hq);
        end
    endtask
    task h_status(input integer ndata);          // status, and ndata bytes of the RX buffer
        integer q;
        begin
            hbyte(1, 8'h41, hq);
            hbyte(0, 0, hq);
            if (hq !== 8'h5B) begin bad = bad + 1; $display("%0t ps bridge: no 5B on command 0x41 (%h)", $realtime, hq); end
            hbyte(0, 0, hstat);
            res_conn = hstat[7]; res_conn_ls = hstat[6]; res_result = hstat[2:0];
            if (ndata >= 0) begin
                hbyte(0, 0, hq); res_d1 = hq[7]; res_len = hq[6:0];
                hbyte(0, 0, hq); hbyte(0, 0, hq);
                for (q = 0; q < ndata; q = q + 1) begin hbyte(0, 0, hq); res_data[q] = hq; end
            end
        end
    endtask
    task h_xfer;                                 // x_* and e_data set; returns with res_* filled in
        integer q;
        begin
            hbyte(1, 8'h43, hq);
            hbyte(0, { x_devls, x_data1, 4'd0, x_type }, hq);
            hbyte(0, { 1'b0, x_addr }, hq);
            hbyte(0, { 4'd0, x_ep }, hq);
            hbyte(0, (x_type == 2'd2) ? 8'd0 : { 1'b0, x_len }, hq);
            if (x_type != 2'd2) for (q = 0; q < x_len; q = q + 1) hbyte(0, e_data[q], hq);
            h_status(-1);
            while (hstat[5]) h_status(-1);
            h_status((x_type == 2'd2 && res_result == 0) ? 64 : 0);
        end
    endtask
    task h_conn; begin h_status(-1); end endtask
`else
    reg         txbuf_we = 0;
    reg  [5:0]  txbuf_wa = 0, rxbuf_ra = 0;
    reg  [7:0]  txbuf_wd = 0;
    wire        conn, conn_ls, sof_tick, busy, done, rx_data1;
    wire [10:0] frame;
    wire [2:0]  result;
    wire [6:0]  rx_len;
    wire [7:0]  rxbuf_rd;
    usbh_sie #(.CONN_DEBOUNCE(17'd3000), .DISC_TIME(13'd600)) dut (
        .clk(clk), .rst(rst), .dp_i(dp), .dn_i(dn), .dp_o(h_dp), .dn_o(h_dn), .oe(h_oe),
        .ctl_reset(ctl_reset), .ctl_sof(ctl_sof), .conn(conn), .conn_ls(conn_ls),
        .frame(frame), .sof_tick(sof_tick),
        .start(start), .ttype(x_type), .addr(x_addr), .ep(x_ep), .dev_ls(x_devls), .data1(x_data1), .len(x_len),
        .busy(busy), .done(done), .result(result), .rx_data1(rx_data1), .rx_len(rx_len),
        .buf_clk(clk), .txbuf_we(txbuf_we), .txbuf_wa(txbuf_wa), .txbuf_wd(txbuf_wd),
        .rxbuf_ra(rxbuf_ra), .rxbuf_rd(rxbuf_rd));
    task h_ctrl; begin @(posedge clk); end endtask       // ctl_* are wired
    task h_conn; begin res_conn = conn; res_conn_ls = conn_ls; end endtask
    task h_xfer;
        integer q;
        begin
            if (x_type != 2'd2) begin
                for (q = 0; q < x_len; q = q + 1) begin
                    @(posedge clk); txbuf_we <= 1; txbuf_wa <= q; txbuf_wd <= e_data[q];
                end
                @(posedge clk); txbuf_we <= 0;
            end
            @(posedge clk); start <= 1;
            @(posedge clk); start <= 0;
            @(posedge clk);
            while (!done) @(posedge clk);
            @(posedge clk);
            res_result = result; res_len = rx_len; res_d1 = rx_data1;
            if (x_type == 2'd2 && result == 0)
                for (q = 0; q < 64; q = q + 1) begin
                    rxbuf_ra <= q; @(posedge clk); @(posedge clk); res_data[q] = rxbuf_rd;
                end
        end
    endtask
`endif

    reg [7:0] rb [0:127];                        // bytes the device received (after the PID)
    reg [7:0] db [0:127];                        // bytes the device sends

    // ---------------- CRC
    function [15:0] crc16_res(input integer n);      // residual over rb[0..n-1]
        integer i, j; reg [15:0] c; reg fb;
        begin
            c = 16'hFFFF;
            for (i = 0; i < n; i = i + 1)
                for (j = 0; j < 8; j = j + 1) begin
                    fb = rb[i][j] ^ c[15];
                    c = { c[14:0], 1'b0 } ^ (fb ? 16'h8005 : 16'h0);
                end
            crc16_res = c;
        end
    endfunction
    function [15:0] crc16_tx(input integer n);       // over db[0..n-1], as the two bytes on the wire
        integer i, j; reg [15:0] c; reg fb;
        begin
            c = 16'hFFFF;
            for (i = 0; i < n; i = i + 1)
                for (j = 0; j < 8; j = j + 1) begin
                    fb = db[i][j] ^ c[15];
                    c = { c[14:0], 1'b0 } ^ (fb ? 16'h8005 : 16'h0);
                end
            c = ~c;
            for (j = 0; j < 16; j = j + 1) crc16_tx[j] = c[15 - j];
        end
    endfunction
    function crc5_ok(input [15:0] v);
        reg [4:0] c; integer k;
        begin
            c = 5'h1F;
            for (k = 0; k < 16; k = k + 1)
                c = { c[3:0], 1'b0 } ^ ((v[k] ^ c[4]) ? 5'h05 : 5'h00);
            crc5_ok = (c == 5'h0C);
        end
    endfunction

    // ---------------- device model: receive
    reg  [7:0] rpid;
    integer    rn;
    reg        reop, rerr, had_pre;
    real       t_rx_start, t_rx_end, t_pkt_start;
    integer    derr = 0;                         // device-side errors

    task rxpkt(input lsr);
        real T; integer i, ones, nbits; reg prev, lvl, b, fin; reg [7:0] cur;
        begin
            T = lsr ? Tl : Tf;
            rpid = 0; rn = 0; reop = 0; rerr = 0;
            wait (isJ && !d_oe);
            wait (h_oe && (isK || isSE0));
            t_rx_start = $realtime;
            if (isSE0) begin                     // keep-alive or bus reset
                wait (!isSE0);
                t_rx_end = $realtime;
            end else begin
                prev = 1; ones = 0; nbits = 0; cur = 0; fin = 0; i = 0;
                while (!fin) begin
                    #(t_rx_start + (i + 0.5) * T - $realtime);
                    if (isSE0) begin reop = 1; fin = 1; end
                    else begin
                        lvl = isJ; b = (lvl == prev); prev = lvl;
                        if (i < 8) begin
                            if (b != (i == 7)) rerr = 1;
                            if (i == 7) ones = 1;
                        end else if (ones == 6) begin
                            ones = 0;
                            if (b) rerr = 1;
                        end else begin
                            ones = b ? ones + 1 : 0;
                            cur = { b, cur[7:1] }; nbits = nbits + 1;
                            if (nbits % 8 == 0) begin
                                if (nbits == 8) rpid = cur;
                                else if (rn < 128) begin rb[rn] = cur; rn = rn + 1; end
                                if (nbits == 8 && cur == 8'h3C) fin = 1;      // PRE has no EOP
                            end
                        end
                        if (i > 1200) begin rerr = 1; fin = 1; end
                    end
                    i = i + 1;
                end
                if (reop) wait (!isSE0);
                t_rx_end = $realtime;
            end
        end
    endtask

    // the next host packet as the device sees it; a PRE is taken off
    task rxhost;
        begin
            had_pre = 0;
            rxpkt(mode == 1);
            t_pkt_start = t_rx_start;
            if (mode == 2 && rpid == 8'h3C) begin
                had_pre = 1;
                rxpkt(1);
            end
        end
    endtask

    // ---------------- device model: transmit
    reg dlvl; integer dones;
    real t_dev_end;
    task ddrive(input integer st);               // 0 J, 1 K, 2 SE0
        begin
            d_oe = 1;
            case (st)
                0: begin d_dp =  bus_fs; d_dn = ~bus_fs; end
                1: begin d_dp = ~bus_fs; d_dn =  bus_fs; end
                default: begin d_dp = 0; d_dn = 0; end
            endcase
            #(Td);
        end
    endtask
    task dbit(input b);
        begin
            if (!b) dlvl = ~dlvl;
            ddrive(dlvl);
            if (b) begin
                dones = dones + 1;
                if (dones == 6) begin dlvl = ~dlvl; ddrive(dlvl); dones = 0; end
            end else dones = 0;
        end
    endtask
    task dsend(input [7:0] pid, input integer n, input integer crcmode);   // 0 none, 1 good, 2 bad
        integer i, j, nb; reg [15:0] c; reg [7:0] by;
        begin
            nb = n;
            if (crcmode != 0) begin
                c = crc16_tx(n);
                if (crcmode == 2) c = c ^ 16'h0100;
                db[n] = c[7:0]; db[n + 1] = c[15:8]; nb = n + 2;
            end
            dlvl = 0; dones = 0;
            for (j = 0; j < 8; j = j + 1) dbit(j == 7);
            for (j = 0; j < 8; j = j + 1) dbit(pid[j]);
            for (i = 0; i < nb; i = i + 1) begin
                by = db[i];
                for (j = 0; j < 8; j = j + 1) dbit(by[j]);
            end
            ddrive(2); ddrive(2);
            t_dev_end = $realtime;
            ddrive(0);
            d_oe = 0;
        end
    endtask

    // ---------------- device model: behaviour
    // what the device expects and answers, set by the sequencer before each start
    reg [7:0] e_kind = 0, e_resp = 0;            // "S" "O" "I";  "A" "N" "S" "T" "D" "C" "B"
    integer   e_addr = 0, e_ep = 0, e_d1 = 0, e_n = 0;
    reg       e_armed = 0;                       // a transaction is expected
    integer   nsof = 0, nka = 0, ta, k;
    reg [10:0] last_frame; reg have_frame = 0;
    reg       resync = 0;                        // the next SOF / keep-alive follows a pause: no period check
    real      t_last_sof = 0, t_tok_end, g, gmin_hd = 1000, gmin_ack = 1000, gmax_ack = 0;

    task turnaround;
        begin
            ta = tamin + $urandom(seed) % (tamax - tamin + 1);
            #(t_rx_end + ta * Td / 10.0 - $realtime);
        end
    endtask
    task derror(input [639:0] what);
        begin
            derr = derr + 1;
            if (derr <= 20) $display("%0t ps DEVICE: %0s (pid %h n=%0d kind %c resp %c)", $realtime, what, rpid, rn, e_kind, e_resp);
        end
    endtask

    task dev_token;
        reg [7:0] tok;
        begin
            tok = rpid;
            if (!e_armed) derror("token while no transaction was asked for");
            if (rerr || !reop) derror("token: bad SYNC, bit stuffing or no EOP");
            if (rn != 2 || !crc5_ok({ rb[1], rb[0] })) derror("token: bad length or CRC5");
            else if ({ rb[1][2:0], rb[0] } != { e_ep[3:0], e_addr[6:0] }) derror("token: wrong address or endpoint");
            if (tok != ((e_kind == "S") ? 8'h2D : (e_kind == "O") ? 8'hE1 : 8'h69)) derror("token: wrong PID");
            if (had_pre != (mode == 2)) derror("token: PRE missing or not wanted");
            t_tok_end = t_rx_end;
            e_armed = 0;
            if (tok != 8'h69) begin              // SETUP / OUT: the host's data packet follows
                rxhost;
                g = (t_pkt_start - t_tok_end) / Th;
                if (g < gmin_hd) gmin_hd = g;
                if (g < 2.0) derror("data packet less than 2 bit times after the token");
                if (rpid != (e_d1 ? 8'h4B : 8'hC3)) derror("data: wrong PID");
                if (rerr || !reop) derror("data: bad SYNC, bit stuffing or no EOP");
                if (had_pre != (mode == 2)) derror("data: PRE missing or not wanted");
                if (rn != e_n + 2) derror("data: wrong length");
                else begin
                    if (crc16_res(rn) != 16'h800D) derror("data: bad CRC16");
                    for (k = 0; k < e_n; k = k + 1)
                        if (rb[k] !== e_data[k]) begin derror("data: wrong payload"); k = e_n; end
                end
                turnaround;
                case (e_resp)
                    "A": dsend(8'hD2, 0, 0);
                    "N": dsend(8'h5A, 0, 0);
                    "S": dsend(8'h1E, 0, 0);
                    default: ;
                endcase
            end else begin
                turnaround;
                case (e_resp)
                    "D", "C", "B": begin
                        for (k = 0; k < 70; k = k + 1) db[k] = (k < e_n) ? e_data[k] : 8'hA5 ^ k;
                        dsend(e_d1 ? 8'h4B : 8'hC3, (e_resp == "B") ? 70 : e_n, (e_resp == "C") ? 2 : 1);
                        if (e_resp == "D") begin
                            rxhost;
                            g = (t_pkt_start - t_dev_end) / Th;
                            if (g < gmin_ack) gmin_ack = g;
                            if (g > gmax_ack) gmax_ack = g;
                            if (rpid != 8'hD2 || rn != 0 || rerr || !reop) derror("no ACK after IN data");
                            else if (g < 2.0 || g > 7.5) derror("ACK not 2..7.5 bit times after the data");
                            if (had_pre != (mode == 2)) derror("ACK: PRE missing or not wanted");
                        end
                    end
                    "N": dsend(8'h5A, 0, 0);
                    "S": dsend(8'h1E, 0, 0);
                    default: ;
                endcase
            end
        end
    endtask

    initial begin : device
        forever begin
            rxhost;
            if (rpid == 8'h00) begin
                if (t_rx_end - t_rx_start < 3 * Tl) begin        // keep-alive (low-speed port)
                    nka = nka + 1;
                    if (mode != 1) derror("keep-alive on a full-speed port");
                    if (nka > 1 && !resync && ((t_rx_start - t_last_sof) - 48000 * CLK > 3.0e6 ||
                                    (t_rx_start - t_last_sof) - 48000 * CLK < -3.0e6)) derror("keep-alive period not 1 ms");
                    t_last_sof = t_rx_start; resync = 0;
                end
            end else if (rpid == 8'hA5) begin
                nsof = nsof + 1;
                if (mode == 1) derror("SOF on a low-speed port");
                if (rerr || !reop || rn != 2 || !crc5_ok({ rb[1], rb[0] })) derror("SOF: bad packet");
                else begin
                    if (have_frame && !resync && { rb[1][2:0], rb[0] } != last_frame + 11'd1) derror("SOF: frame number not +1");
                    last_frame = { rb[1][2:0], rb[0] }; have_frame = 1;
                end
                if (nsof > 1 && !resync && ((t_rx_start - t_last_sof) - 48000 * CLK > 3.0e6 ||
                                 (t_rx_start - t_last_sof) - 48000 * CLK < -3.0e6)) derror("SOF period not 1 ms");
                t_last_sof = t_rx_start; resync = 0;
            end else if (rpid == 8'h2D || rpid == 8'hE1 || rpid == 8'h69) dev_token;
            else derror("host packet that belongs to no transaction");
        end
    end
    always @(posedge clash) begin derr = derr + 1; $display("%0t ps DEVICE: host and device drive the line together", $realtime); end

    // ---------------- sequencer
    integer fd, r, n, i, nx = 0, a, e, d1, want, cnt_res [0:5];
    reg [7:0] kind, resp, ch, byt;
    reg [8*200-1:0] junk;
    real t0;
    task xact;                                   // e_* and x_* are set
        begin
            e_armed = 1;
            h_xfer;
            e_armed = 0;
            case (resp)
                "A", "D": want = 0;
                "N": want = 1;
                "S": want = 2;
                "T": want = 3;
                "C": want = 4;
                default: want = 5;
            endcase
            cnt_res[res_result] = cnt_res[res_result] + 1;
            if (res_result != want) begin
                bad = bad + 1;
                $display("%0t ps transaction %0d (%c addr %0d ep %0d, device answers %c): result %0d, want %0d", $realtime, nx, kind, a, e, resp, res_result, want);
            end else if (resp == "D") begin
                if (res_d1 != d1 || res_len != n) begin
                    bad = bad + 1;
                    $display("%0t ps transaction %0d: IN got DATA%0d len %0d, want DATA%0d len %0d", $realtime, nx, res_d1, res_len, d1, n);
                end else for (i = 0; i < n; i = i + 1)
                    if (res_data[i] !== e_data[i]) begin
                        bad = bad + 1;
                        $display("%0t ps transaction %0d: IN byte %0d is %h, want %h", $realtime, nx, i, res_data[i], e_data[i]);
                        i = n;
                    end
            end
            if (trace) $display("%0t ps %0d: %c addr %0d ep %0d n %0d resp %c -> result %0d", $realtime, nx, kind, a, e, n, resp, res_result);
        end
    endtask

    initial begin
        if ($value$plusargs("mode=%d", mode)) ;
        if ($value$plusargs("ppm=%d", ppm)) ;
        if ($value$plusargs("tamin=%d", tamin)) ;
        if ($value$plusargs("tamax=%d", tamax)) ;
        if ($value$plusargs("seed=%d", seed)) ;
        seed0 = seed;
        if ($value$plusargs("max=%d", maxn)) ;
        if ($value$plusargs("idle=%d", idle_us)) ;
        if ($test$plusargs("trace")) trace = 1;
        if (!$value$plusargs("script=%s", script)) begin $display("no +script"); $finish; end
        Th = (mode == 0) ? Tf : Tl;
        Td = Th * (1.0 + ppm * 1.0e-6);
        for (i = 0; i < 6; i = i + 1) cnt_res[i] = 0;
        fd = $fopen(script, "r");
        if (fd == 0) begin $display("cannot open the script"); $finish; end
        #(20 * CLK) rst = 0;
        // contact bounce (pulses of 10..50 ns, as a DualShock 4 showed): not an attach
        #(20.0e6);
        repeat (60) begin
            pu = 1; #(($urandom(seed) % 41 + 10) * 1000.0);
            pu = 0; #(($urandom(seed) % 400 + 20) * 1000.0);
        end
        #(100.0e6);
        h_conn;
        if (res_conn) begin bad = bad + 1; $display("contact bounce taken for an attach"); end
        // attach, reset, SOF on
        #(50.0e6) pu = 1;
        h_conn;
        while (!res_conn) begin #(20.0e6); h_conn; end
        if (res_conn_ls != (mode == 1)) begin bad = bad + 1; $display("speed detected wrong: conn_ls %b in mode %0d", res_conn_ls, mode); end
        ctl_reset = 1; h_ctrl;
        #(300.0e6);
        ctl_reset = 0; h_ctrl;
        #(30.0e6);
        ctl_sof = 1; h_ctrl;
        #(2500.0e6);
        h_conn;
        if (!res_conn) begin bad = bad + 1; $display("device lost after the reset"); end
        t0 = $realtime;
        x_devls = (mode == 2);
        r = $fscanf(fd, " %c", kind);
        while (r == 1 && nx < maxn) begin
            if (kind == "#") r = $fgets(junk, fd);
            else begin
                if (kind == "I") begin
                    r = $fscanf(fd, "%d %d %c %d %d", a, e, resp, d1, n);
                    for (i = 0; i < n; i = i + 1) begin r = $fscanf(fd, "%h", byt); e_data[i] = byt; end
                end else begin
                    r = $fscanf(fd, "%d %d %d %d", a, e, d1, n);
                    for (i = 0; i < n; i = i + 1) begin r = $fscanf(fd, "%h", byt); e_data[i] = byt; end
                    r = $fscanf(fd, " %c", resp);
                end
                e_kind = kind; e_resp = resp; e_addr = a; e_ep = e; e_d1 = d1; e_n = n;
                x_type = (kind == "S") ? 2'd0 : (kind == "O") ? 2'd1 : 2'd2;
                x_addr = a; x_ep = e; x_data1 = d1; x_len = n;
                xact;
                nx = nx + 1;
                if (idle_us > 0) #(($urandom(seed) % (idle_us + 1)) * 1.0e6);
            end
            r = $fscanf(fd, " %c", kind);
        end
        #(3000.0e6);
        // one SOF / keep-alive per millisecond since the script began
        i = (mode == 1) ? nka : nsof;
        if (i < ($realtime - t0) / (48000 * CLK) - 1) begin
            bad = bad + 1; $display("only %0d SOF / keep-alive in %0d ms", i, ($realtime - t0) / 1.0e9);
        end
        // unplug: gone within DISC_TIME (plus an SOF that may restart the count); plug in again
        @(negedge h_oe); #(10.0e6);
        pu = 0; resync = 1;
        #(1300.0e6);
        h_conn;
        if (res_conn) begin bad = bad + 1; $display("unplugged device still shown as attached"); end
        i = nsof + nka;
        #(3000.0e6);
        if (nsof + nka != i) begin bad = bad + 1; $display("SOF / keep-alive sent with no device attached"); end
        pu = 1;
        #(1000.0e6);
        h_conn;
        if (!res_conn || res_conn_ls != (mode == 1)) begin bad = bad + 1; $display("re-attach not seen or wrong speed: conn %b conn_ls %b", res_conn, res_conn_ls); end
        $display("RESULT mode %0d ppm %0d ta %0d..%0d seed %0d: %0d transactions, %0d wrong, %0d device-side errors; OK %0d NAK %0d STALL %0d TIMEOUT %0d ERROR %0d BABBLE %0d; SOF %0d keep-alive %0d; gaps (bit times): host data after token min %0.2f, ACK after data %0.2f..%0.2f",
            mode, ppm, tamin, tamax, seed0, nx, bad, derr, cnt_res[0], cnt_res[1], cnt_res[2], cnt_res[3], cnt_res[4], cnt_res[5],
            nsof, nka, gmin_hd, gmin_ack, gmax_ack);
        $finish;
    end
    initial begin #(40.0e12); $display("TIMEOUT at transaction %0d", nx); $finish; end
endmodule
