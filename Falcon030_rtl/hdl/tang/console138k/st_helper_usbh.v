// st_helper_usbh.v - the USB host engine (hdl/usbh/usbh_sie.v) on one of the
// Console's USB-A ports, driven by the AE350 companion over the existing
// companion link (HID target), next to st_helper_usb.v (command 0x40).
//
// The companion link side runs on clk32, the engine on clk48 (48 MHz, its own
// PLL, asynchronous to clk32). What crosses:
//   clk32 -> clk48  ctl_reset, ctl_sof (levels, two flops); `start` as a
//                   toggle (three flops); the transaction parameters and the TX
//                   buffer are written before the toggle and held while busy
//   clk48 -> clk32  conn, conn_ls (levels, two flops); `done` and the frame
//                   tick as toggles; result, rx_len, rx_data1 and the frame
//                   number are read one clk32 clock after their toggle and do
//                   not change again before the next one; the RX buffer is
//                   read only while no transaction runs
//
// Commands (HID target = first byte 0x01, then):
//   0x41 status: every further byte clocks out
//          0x5B, status, rxinfo, frame low, frame high, RX buffer bytes 0..63
//          status  bit 7 device attached, 6 it is low-speed, 5 transaction
//                  running, 4 ctl_sof, 3 ctl_reset, 2:0 result of the last
//                  transaction (usbh_sie.v: 0 OK, 1 NAK, 2 STALL, 3 TIMEOUT,
//                  4 ERROR, 5 BABBLE)
//          rxinfo  bit 7 the IN data was DATA1, 6:0 its length
//          frame   11 bit frame counter, one count per millisecond
//   0x42 control: one byte, bit 0 ctl_reset (bus reset while 1), bit 1 ctl_sof
//          (SOF / keep-alive every millisecond)
//   0x43 transaction: flags, address, endpoint, length, then `length` payload
//          bytes (SETUP / OUT). flags: bits 1:0 type (0 SETUP, 1 OUT, 2 IN),
//          bit 6 send DATA1, bit 7 the target is a low-speed device (behind a
//          hub: PRE). The transaction starts with the last byte; it is ignored
//          while another one runs. Poll 0x41 until bit 5 is clear.
module st_helper_usbh (
    input            clk32,
    input            reset,          // clk32 domain
    input            clk48,
    input            rst48,          // clk48 domain
    inout            usb_dp,
    inout            usb_dn,
    input            data_in_strobe,
    input            data_in_start,
    input      [7:0] data_in,
    output reg       active,
    output reg [7:0] data_out
);
    // ---------------- clk32: registers the companion writes
    reg        ctl_reset = 1'b0, ctl_sof = 1'b0;
    reg  [1:0] x_type;
    reg        x_devls, x_data1;
    reg  [6:0] x_addr, x_len;
    reg  [3:0] x_ep;
    reg        start_req = 1'b0, start_tgl = 1'b0, busy32 = 1'b0;
    reg        txbuf_we = 1'b0;
    reg  [5:0] txbuf_wa;
    reg  [7:0] txbuf_wd;

    // ---------------- clk48: the engine
    reg  [1:0] rst_s = 2'b00, sof_s = 2'b00;
    reg  [2:0] start_s = 3'b000;
    always @(posedge clk48) begin
        rst_s   <= { rst_s[0], ctl_reset };
        sof_s   <= { sof_s[0], ctl_sof };
        start_s <= { start_s[1:0], start_tgl };
    end
    wire        dp_o, dn_o, oe, conn, conn_ls, sof_tick, busy48, done, rx_data1;
    wire [10:0] frame;
    wire [2:0]  result;
    wire [6:0]  rx_len;
    wire [5:0]  rxbuf_ra;
    wire [7:0]  rxbuf_rd;
    usbh_sie sie (
        .clk(clk48), .rst(rst48),
        .dp_i(usb_dp), .dn_i(usb_dn), .dp_o(dp_o), .dn_o(dn_o), .oe(oe),
        .ctl_reset(rst_s[1]), .ctl_sof(sof_s[1]), .conn(conn), .conn_ls(conn_ls),
        .frame(frame), .sof_tick(sof_tick),
        .start(start_s[2] ^ start_s[1]), .ttype(x_type), .addr(x_addr), .ep(x_ep),
        .dev_ls(x_devls), .data1(x_data1), .len(x_len),
        .busy(busy48), .done(done), .result(result), .rx_data1(rx_data1), .rx_len(rx_len),
        .buf_clk(clk32), .txbuf_we(txbuf_we), .txbuf_wa(txbuf_wa), .txbuf_wd(txbuf_wd),
        .rxbuf_ra(rxbuf_ra), .rxbuf_rd(rxbuf_rd));
    assign usb_dp = oe ? dp_o : 1'bz;
    assign usb_dn = oe ? dn_o : 1'bz;

    reg        done_tgl = 1'b0, frame_tgl = 1'b0;
    reg [10:0] frame_snap;
    always @(posedge clk48) begin
        if (done) done_tgl <= ~done_tgl;
        if (sof_tick) begin frame_snap <= frame; frame_tgl <= ~frame_tgl; end
    end

    // ---------------- clk32: what comes back
    reg  [1:0] conn_s = 2'b00, connls_s = 2'b00;
    reg  [3:0] done_s = 4'b0000, ftgl_s = 4'b0000;
    reg  [2:0] result32 = 3'd0;
    reg  [6:0] rx_len32 = 7'd0;
    reg        rx_data1_32 = 1'b0;
    reg [10:0] frame32 = 11'd0;
    always @(posedge clk32) begin
        conn_s   <= { conn_s[0], conn };
        connls_s <= { connls_s[0], conn_ls };
        done_s   <= { done_s[2:0], done_tgl };
        ftgl_s   <= { ftgl_s[2:0], frame_tgl };
        if (done_s[3] ^ done_s[2]) begin
            result32 <= result; rx_len32 <= rx_len; rx_data1_32 <= rx_data1;
        end
        if (ftgl_s[3] ^ ftgl_s[2]) frame32 <= frame_snap;
    end
    wire done32 = done_s[3] ^ done_s[2];

    // ---------------- clk32: commands
    reg  [1:0] cmd;
    reg  [6:0] cnt;
    wire [6:0] cnt4 = cnt - 7'd4;
    assign rxbuf_ra = cnt4[5:0];
    wire [7:0] status = { conn_s[1], connls_s[1], busy32, ctl_sof, ctl_reset, result32 };
    wire [6:0] len_in = (data_in[6:0] > 7'd64) ? 7'd64 : data_in[6:0];
    always @(posedge clk32) begin
        txbuf_we <= 1'b0;
        if (done32) busy32 <= 1'b0;
        if (start_req) begin                 // one clock after the last parameter
            start_req <= 1'b0;
            if (!busy32) begin start_tgl <= ~start_tgl; busy32 <= 1'b1; end
        end
        if (reset) begin
            active <= 1'b0; ctl_reset <= 1'b0; ctl_sof <= 1'b0; start_req <= 1'b0; busy32 <= 1'b0;
        end else if (data_in_strobe) begin
            if (data_in_start) begin
                active <= (data_in == 8'h41 || data_in == 8'h42 || data_in == 8'h43);
                cmd <= data_in[1:0];
                cnt <= 7'd0;
                data_out <= (data_in == 8'h41) ? 8'h5B : 8'h00;
            end else if (active) begin
                if (cnt != 7'd127) cnt <= cnt + 7'd1;
                case (cmd)
                2'd1: case (cnt)
                    7'd0: data_out <= status;
                    7'd1: data_out <= { rx_data1_32, rx_len32 };
                    7'd2: data_out <= frame32[7:0];
                    7'd3: data_out <= { 5'd0, frame32[10:8] };
                    default: data_out <= (cnt < 7'd68) ? rxbuf_rd : 8'h00;
                endcase
                2'd2: if (cnt == 7'd0) begin ctl_reset <= data_in[0]; ctl_sof <= data_in[1]; end
                2'd3: if (!busy32) case (cnt)
                    7'd0: begin x_type <= data_in[1:0]; x_data1 <= data_in[6]; x_devls <= data_in[7]; end
                    7'd1: x_addr <= data_in[6:0];
                    7'd2: x_ep <= data_in[3:0];
                    7'd3: begin
                        x_len <= (x_type == 2'd2) ? 7'd0 : len_in;
                        if (x_type == 2'd2 || len_in == 7'd0) start_req <= 1'b1;
                    end
                    default: if (cnt4 < x_len) begin
                        txbuf_we <= 1'b1; txbuf_wa <= cnt4[5:0]; txbuf_wd <= data_in;
                        if (cnt4 == x_len - 7'd1) start_req <= 1'b1;
                    end
                endcase
                default: ;
                endcase
            end
        end
    end
endmodule
