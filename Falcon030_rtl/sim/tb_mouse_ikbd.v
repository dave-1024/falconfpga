// tb_mouse_ikbd.v - USB mouse movement through the helper's hid.v (CMD 2) into the real IKBD
// (ikbd.sv, HD63701 + ikbd.hex ROM), wired as falcon_soc.v wires them. The helper's mouse
// reports come from moves.hex (one "dxdy" byte pair per 10 ms USB poll, e.g. recorded with
// a USB analyzer from a real mouse). The IKBD's relative mouse packets ($F8-$FB dx dy) are
// decoded from its TX line, and per 50 ms window the direction the IKBD reports is compared
// with the direction of the USB movement. A window counts as reversed when an axis moved
// by 8 or more the same way on USB in this window and the one before, and the IKBD
// reported that axis the other way (the IKBD drains with a delay).
// Prints "MOUSE usb dx dy, ikbd dx dy, reversed windows N of M"; pass: N = 0.
// Run with run_mouse_ikbd.sh [moves.hex].
`timescale 1ns/1ps
module tb_mouse_ikbd;
    reg clk32 = 1'b0;
    always #15.625 clk32 = ~clk32;
    reg reset = 1'b1;

    reg        strobe = 1'b0, start = 1'b0;
    reg  [7:0] din = 8'h00;
    wire [5:0] mouse;
    wire [7:0] keyboard [14:0];
    wire [7:0] joystick [4];
    hid u_hid (
        .clk(clk32), .reset(reset),
        .data_in_strobe(strobe), .data_in_start(start), .data_in(din), .data_out(),
        .db9_port(6'd0), .irq(), .iack(1'b0),
        .mouse(mouse), .keyboard(keyboard), .joystick(joystick)
    );

    wire tx;
    reg  rx = 1'b1;
    ikbd #(.DIV(4)) u_ikbd (
        .clk(clk32), .res(reset),
        .tx(tx), .rx(rx),
        .matrix_out(), .matrix_in(8'hFF), .caps_lock(),
        .joystick0({mouse[5:4], mouse[0], mouse[1], mouse[2], mouse[3]}),
        .joystick1(5'd0)
    );
    initial u_ikbd.clk_cnt = 0;      // ikbd.sv leaves its clock divider uninitialised (X in simulation)
    initial begin                    // hid.v does not reset these (0 after FPGA configuration)
        u_hid.mouse_x = 0; u_hid.mouse_y = 0; u_hid.mouse_btns = 0;
        u_hid.mouse_x_cnt = 0; u_hid.mouse_y_cnt = 0;
    end

    // ---- helper side: CMD 2 = buttons, dx, dy
    task hid_byte(input st, input [7:0] b);
        begin
            @(posedge clk32); start <= st; din <= b; strobe <= 1'b1;
            @(posedge clk32); strobe <= 1'b0; start <= 1'b0;
            repeat (40) @(posedge clk32);      // SPI byte spacing (shortened)
        end
    endtask

    // ---- IKBD TX decode, 7812.5 baud 8N1
    localparam real BIT = 128000.0;
    task uart_send(input [7:0] b);
        integer j;
        begin
            rx = 1'b0; #(BIT);
            for (j = 0; j < 8; j = j + 1) begin rx = b[j]; #(BIT); end
            rx = 1'b1; #(BIT * 2);
        end
    endtask
    integer ib = 0, phase = 0, pkt_dx = 0, pkt_dy = 0;
    integer ikbd_dx = 0, ikbd_dy = 0, win_ikbd_dx = 0, win_ikbd_dy = 0, nbytes = 0;
    reg [7:0] rxb;
    integer k;
    always begin
        @(negedge tx);
        #(BIT * 1.5);
        for (k = 0; k < 8; k = k + 1) begin rxb[k] = tx; #(BIT); end
        nbytes = nbytes + 1;
        if (phase == 0) begin
            if (rxb[7:2] == 6'b111110) phase = 1;          // $F8..$FB relative mouse header
        end else if (phase == 1) begin
            pkt_dx = rxb[7] ? rxb - 256 : rxb; phase = 2;
        end else begin
            pkt_dy = rxb[7] ? rxb - 256 : rxb; phase = 0;
            ikbd_dx = ikbd_dx + pkt_dx; ikbd_dy = ikbd_dy + pkt_dy;
            win_ikbd_dx = win_ikbd_dx + pkt_dx; win_ikbd_dy = win_ikbd_dy + pkt_dy;
        end
    end

    reg [15:0] mv [0:1023];
    integer n, i, w, usb_dx = 0, usb_dy = 0, win_usb_dx = 0, win_usb_dy = 0, rev = 0, wins = 0;
    reg [7:0] dx8, dy8;
    integer prev_usb_dx = 0, prev_usb_dy = 0;
    task window_check;
        begin
            // the IKBD drains with a delay, so a window only counts as reversed when the
            // USB moved the same way (by 8 or more) in this window and in the one before
            // and the IKBD reported that axis the other way
            if ((win_usb_dx >= 8 && prev_usb_dx >= 8 && win_ikbd_dx < 0) ||
                (win_usb_dx <= -8 && prev_usb_dx <= -8 && win_ikbd_dx > 0) ||
                (win_usb_dy >= 8 && prev_usb_dy >= 8 && win_ikbd_dy < 0) ||
                (win_usb_dy <= -8 && prev_usb_dy <= -8 && win_ikbd_dy > 0)) begin
                rev = rev + 1;
                $display("  window %0d: usb %0d %0d, ikbd %0d %0d  REVERSED", wins, win_usb_dx, win_usb_dy, win_ikbd_dx, win_ikbd_dy);
            end
            if (win_usb_dx != 0 || win_usb_dy != 0) wins = wins + 1;
            prev_usb_dx = win_usb_dx; prev_usb_dy = win_usb_dy;
            win_usb_dx = 0; win_usb_dy = 0; win_ikbd_dx = 0; win_ikbd_dy = 0;
        end
    endtask

    initial begin
        for (i = 0; i < 1024; i = i + 1) mv[i] = 16'hxxxx;
        $readmemh("moves.hex", mv);
        n = 0; while (n < 1024 && mv[n] !== 16'hxxxx) n = n + 1;
        repeat (100) @(posedge clk32); reset = 1'b0;
        #(50_000_000);                                     // IKBD start-up
        uart_send(8'h80); uart_send(8'h01);                // reset: relative mouse mode
        #(100_000_000);
        $display("IKBD bytes after reset: %0d (last %02x); %0d mouse reports follow", nbytes, rxb, n);
        for (i = 0; i < n; i = i + 1) begin
            dx8 = mv[i][15:8]; dy8 = mv[i][7:0];
            if (dx8 != 0 || dy8 != 0) begin
                hid_byte(1, 8'd2); hid_byte(0, 8'd0); hid_byte(0, dx8); hid_byte(0, dy8);
                usb_dx = usb_dx + $signed(dx8); usb_dy = usb_dy + $signed(dy8);
                win_usb_dx = win_usb_dx + $signed(dx8); win_usb_dy = win_usb_dy + $signed(dy8);
            end
            #(10_000_000 - 4 * 42 * 31.25);
            if (i % 5 == 4) window_check;
        end
        #(400_000_000);                                    // let the IKBD catch up
        $display("MOUSE usb %0d %0d, ikbd %0d %0d, reversed windows %0d of %0d",
                 usb_dx, usb_dy, ikbd_dx, ikbd_dy, rev, wins);
        $finish;
    end
endmodule
