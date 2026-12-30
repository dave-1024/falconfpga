`timescale 1ns/1ps
module tb_osd_drv_led;
    reg clk32 = 1'b0;
    reg clk_pix = 1'b0;
    always #15.625 clk32 = ~clk32;     // 32.0 MHz
    always #19.841 clk_pix = ~clk_pix; // 25.2 MHz

    reg reset = 1'b1;
    reg data_in_strobe = 1'b0, data_in_start = 1'b0;
    reg [7:0] data_in = 8'h00;
    reg drv_led_en = 1'b1;
    reg fdd_rd = 1'b0, fdd_wr = 1'b0;
    reg ide_rd = 1'b0, ide_wr = 1'b0;
    reg scsi_rd = 1'b0, scsi_wr = 1'b0;
    reg [9:0] cx = 10'd0, cy = 10'd0;
    wire [7:0] r_in = 8'h20, g_in = 8'h40, b_in = 8'h60;
    wire [7:0] r_out, g_out, b_out;

    falcon_osd_hdmi dut (
        .clk(clk32), .reset(reset),
        .data_in_strobe(data_in_strobe), .data_in_start(data_in_start), .data_in(data_in),
        .drv_led_en(drv_led_en),
        .fdd_rd(fdd_rd), .fdd_wr(fdd_wr),
        .ide_rd(ide_rd), .ide_wr(ide_wr),
        .scsi_rd(scsi_rd), .scsi_wr(scsi_wr),
        .clk_pixel(clk_pix), .cx(cx), .cy(cy),
        .r_in(r_in), .g_in(g_in), .b_in(b_in),
        .r_out(r_out), .g_out(g_out), .b_out(b_out)
    );

    integer errors = 0;

    // Sample pixel at (px, py) by driving cx = px - 1 then px on clk_pix
    task sample_px(input [9:0] px, input [9:0] py, output [23:0] rgb);
        begin
            @(negedge clk_pix);
            cy = py;
            cx = px - 10'd1;
            @(posedge clk_pix);
            @(negedge clk_pix);
            cx = px;
            #1;
            rgb = {r_out, g_out, b_out};
        end
    endtask

    task do_frame_tick;
        begin
            @(negedge clk_pix);
            cx = 10'd0; cy = 10'd480;
            @(posedge clk_pix);
            @(negedge clk_pix);
            cx = 10'd1; cy = 10'd480;
            @(posedge clk_pix);
        end
    endtask

    task wait_cdc;
        integer i;
        begin
            for (i = 0; i < 8; i = i + 1) @(posedge clk_pix);
        end
    endtask

    task check_rgb(input [23:0] got, input [23:0] exp, input [255:0] label);
        begin
            if (got !== exp) begin
                $display("FAIL %0s: got %06x exp %06x", label, got, exp);
                errors = errors + 1;
            end
        end
    endtask

    reg [23:0] p;
    integer f, x, y, fd;

    initial begin
        #100;
        @(negedge clk32); reset = 1'b0;
        wait_cdc();

        // 1. Idle state check: border, fill, glyph, and pass-through outside
        sample_px(10'd5,  10'd465, p); check_rgb(p, 24'h204060, "outside_left");
        sample_px(10'd8,  10'd462, p); check_rgb(p, 24'h484848, "fdd_border_tl");
        sample_px(10'd10, 10'd465, p); check_rgb(p, 24'h181818, "fdd_idle_fill");
        sample_px(10'd17, 10'd464, p); check_rgb(p, 24'h808080, "fdd_idle_glyph_F");
        sample_px(10'd33, 10'd465, p); check_rgb(p, 24'h204060, "gap_fdd_ide");
        sample_px(10'd40, 10'd465, p); check_rgb(p, 24'h181818, "ide_idle_fill");
        sample_px(10'd68, 10'd465, p); check_rgb(p, 24'h181818, "scsi_idle_fill");

        // 2. 1-cycle clk32 strobe on fdd_rd -> F turns green, holds 10 frames, then idle
        @(negedge clk32); fdd_rd = 1'b1;
        @(negedge clk32); fdd_rd = 1'b0;
        wait_cdc();
        sample_px(10'd10, 10'd465, p); check_rgb(p, 24'h18E830, "fdd_read_green");
        sample_px(10'd17, 10'd464, p); check_rgb(p, 24'h082008, "fdd_read_glyph");
        sample_px(10'd40, 10'd465, p); check_rgb(p, 24'h181818, "ide_still_idle");
        for (f = 0; f < 9; f = f + 1) do_frame_tick();
        sample_px(10'd10, 10'd465, p); check_rgb(p, 24'h18E830, "fdd_read_frame9_still_on");
        do_frame_tick(); // 10th tick -> count reaches 0
        sample_px(10'd10, 10'd465, p); check_rgb(p, 24'h181818, "fdd_read_frame10_idle");

        // 3. 1-cycle clk32 strobe on ide_wr -> I turns red
        @(negedge clk32); ide_wr = 1'b1;
        @(negedge clk32); ide_wr = 1'b0;
        wait_cdc();
        sample_px(10'd40, 10'd465, p); check_rgb(p, 24'hF02020, "ide_write_red");
        sample_px(10'd47, 10'd464, p); check_rgb(p, 24'hFFFFFF, "ide_write_glyph");

        // 4. SCSI read then write override
        @(negedge clk32); scsi_rd = 1'b1;
        @(negedge clk32); scsi_rd = 1'b0;
        wait_cdc();
        sample_px(10'd68, 10'd465, p); check_rgb(p, 24'h18E830, "scsi_read_green");
        @(negedge clk32); scsi_wr = 1'b1;
        @(negedge clk32); scsi_wr = 1'b0;
        wait_cdc();
        sample_px(10'd68, 10'd465, p); check_rgb(p, 24'hF02020, "scsi_write_red");

        // 5. Render a 100x26 PPM preview with F=green (read), I=red (write), S=idle
        for (f = 0; f < 10; f = f + 1) do_frame_tick();
        @(negedge clk32); fdd_rd = 1'b1; ide_wr = 1'b1;
        @(negedge clk32); fdd_rd = 1'b0; ide_wr = 1'b0;
        wait_cdc();
        fd = $fopen("/workspace/drv_led_sim/preview.ppm", "w");
        $fwrite(fd, "P3\n100 26\n255\n");
        for (y = 454; y < 480; y = y + 1) begin
            for (x = 0; x < 100; x = x + 1) begin
                sample_px(x[9:0], y[9:0], p);
                $fwrite(fd, "%0d %0d %0d\n", p[23:16], p[15:8], p[7:0]);
            end
        end
        $fclose(fd);

        // 6. Disable via drv_led_en = 0 -> complete pass-through
        @(negedge clk32); drv_led_en = 1'b0;
        wait_cdc();
        sample_px(10'd10, 10'd465, p); check_rgb(p, 24'h204060, "disabled_fdd_passthrough");
        sample_px(10'd40, 10'd465, p); check_rgb(p, 24'h204060, "disabled_ide_passthrough");
        sample_px(10'd68, 10'd465, p); check_rgb(p, 24'h204060, "disabled_scsi_passthrough");

        if (errors == 0) $display("PASS: all drive activity light checks passed (0 errors)");
        else             $display("FAIL: %0d errors", errors);
        $finish;
    end
endmodule
