// tb_hid_jextra.v - companion joystick report: classic byte unchanged, extra buttons captured.
`timescale 1ns/1ps
module tb_hid_jextra;
    reg clk = 0; always #15.625 clk = ~clk;
    reg reset = 1;
    reg stb = 0, start = 0;
    reg [7:0] din = 0;
    wire [7:0] joy [4];
    wire [7:0] extra [4];
    hid dut (.clk(clk), .reset(reset), .data_in_strobe(stb), .data_in_start(start),
             .data_in(din), .data_out(), .db9_port(6'd0), .irq(), .iack(1'b0),
             .mouse(), .keyboard(), .joystick(joy), .joystick_extra(extra));

    integer errs = 0, checks = 0;
    task send(input st, input [7:0] b);
        begin
            @(negedge clk); start = st; din = b; stb = 1;
            @(negedge clk); stb = 0; start = 0;
            repeat (2) @(negedge clk);
        end
    endtask
    task report(input [7:0] idx, input [7:0] j, input [7:0] ax, input [7:0] ay, input [7:0] eb);
        begin
            send(1, 8'd3);
            send(0, idx);
            send(0, j);
            send(0, ax);
            send(0, ay);
            send(0, eb);
        end
    endtask
    task chk(input [7:0] got, input [7:0] exp, input [127:0] name);
        begin
            checks = checks + 1;
            if (got !== exp) begin errs = errs + 1; $display("FAIL %0s got %02x exp %02x", name, got, exp); end
        end
    endtask

    // same mapping as falcon_top.sv jag_map
    function [8:0] jag(input [7:0] j, input [7:0] x);
        jag = { x[3], x[2], j[6] | j[7], j[5], j[4], j[0], j[1], j[2], j[3] };
    endfunction

    initial begin
        repeat (4) @(negedge clk); reset = 0; repeat (2) @(negedge clk);
        chk(joy[0], 8'h00, "reset joy");
        chk(extra[0], 8'h00, "reset extra");

        // mapped pad: Up + A, Start in extra bit 3, Select bit 2
        report(8'd0, 8'b0001_1000, 8'h80, 8'h80, 8'b0000_1100);
        chk(joy[0], 8'b0001_1000, "joy0 up+A");
        chk(extra[0], 8'b0000_1100, "extra0 select+start");
        checks = checks + 1;
        if (jag(joy[0], extra[0]) !== 9'b1_1_0_0_1_0_0_0_1) begin
            errs = errs + 1; $display("FAIL map %b", jag(joy[0], extra[0]));
        end

        // second joystick -> pad B source, X and Y -> C, directions
        report(8'd1, 8'b1100_0111, 8'h80, 8'h80, 8'h00);
        chk(joy[1], 8'b1100_0111, "joy1");
        chk(joy[0], 8'b0001_1000, "joy0 held");
        chk(extra[1], 8'h00, "extra1");
        checks = checks + 1;
        // j = X Y Right Left Down, no up. C = X|Y = 1
        // bits [8:0] Pause Option C B A Right Left Down Up
        if (jag(joy[1], extra[1]) !== 9'b0_0_1_0_0_1_1_1_0) begin
            errs = errs + 1; $display("FAIL map1 %b", jag(joy[1], extra[1]));
        end

        // release
        report(8'd0, 8'h00, 8'h80, 8'h80, 8'h00);
        chk(joy[0], 8'h00, "joy0 release");
        chk(extra[0], 8'h00, "extra0 release");

        // keyboard command must not disturb extra
        send(1, 8'd1); send(0, 8'h04);
        chk(extra[0], 8'h00, "kbd leaves extra");

        $display("TOTAL checks %0d errors %0d -> %0s", checks, errs, errs ? "FAIL" : "PASS");
        $finish;
    end
endmodule
