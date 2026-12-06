// usbh_sie.v - USB 1.1 host transaction engine (low and full speed) for the
// FalconFPGA USB host. Plain Verilog-2001, one clock: 48 MHz.
//
// The engine does what has deadlines in bit times; everything else (which
// transaction, data toggles, retries, enumeration, hubs, HID) is the host
// stack's job in software:
//  - port: attach / detach and speed of the device on the root port, bus reset
//  - one SOF per millisecond (full-speed port) or one keep-alive (low-speed
//    device on the root port), with an 11 bit frame counter
//  - one transaction per `start`: token, data packet, handshake, with CRC5 /
//    CRC16, bit stuffing, the inter-packet gaps and the response timeout
//  - a low-speed device behind a full-speed hub: every host packet of the
//    transaction is sent after a PRE (see usbh_tx.v)
//
// Port
//   ctl_reset  1: drive SE0 (bus reset) for as long as it is held
//   ctl_sof    1: send the SOF / keep-alive every millisecond
//   conn       a device is attached (D+ or D- high and still for CONN_DEBOUNCE
//              clocks; cleared by SE0 for DISC_TIME clocks while nobody drives)
//   conn_ls    it is a low-speed device (D- high at attach)
//   frame      frame counter, sof_tick pulses once per millisecond
//
// Transaction (inputs sampled with `start`, one clock, while not busy)
//   ttype      0 SETUP, 1 OUT, 2 IN
//   addr, ep   device address and endpoint number
//   dev_ls     the target is a low-speed device (behind a hub: PRE; on the
//              root port conn_ls already makes everything low speed)
//   data1      SETUP / OUT: send DATA1, else DATA0
//   len        SETUP / OUT: payload bytes, 0..64, from the TX buffer
//   done       one clock; `result`, and for IN `rx_data1` and `rx_len`, valid
//              from then until the next start
//   result     0 OK       SETUP/OUT: ACK received. IN: data received and ACKed
//              1 NAK      2 STALL
//              3 TIMEOUT  no answer
//              4 ERROR    answer with a bad CRC16, PID or bit stuffing, or a
//                         PID that does not belong there (IN data not ACKed)
//              5 BABBLE   IN data longer than 64 bytes (not ACKed)
//   An IN is ACKed whatever its data toggle is: the stack compares rx_data1
//   with the toggle it expects and drops a repeated packet itself.
//
// A transaction starts only when it fits before the next SOF; a start that
// comes too late in the frame waits for that SOF.
//
// Buffers: 64 bytes each. The TX buffer is written through txbuf_* on buf_clk
// (not during a SETUP / OUT transaction), the RX buffer is read through
// rxbuf_* (payload only, valid after `done`; rxbuf_rd follows rxbuf_ra without
// a clock). buf_clk may be any clock: the two sides never use a buffer at the
// same time.
module usbh_sie #(
    parameter [16:0] CONN_DEBOUNCE = 17'd96000,     // 2 ms
    parameter [12:0] DISC_TIME     = 13'd4800       // 100 us
) (
    input             clk,
    input             rst,
    input             dp_i,
    input             dn_i,
    output            dp_o,
    output            dn_o,
    output            oe,
    input             ctl_reset,
    input             ctl_sof,
    output reg        conn,
    output reg        conn_ls,
    output reg [10:0] frame,
    output reg        sof_tick,
    input             start,
    input       [1:0] ttype,
    input       [6:0] addr,
    input       [3:0] ep,
    input             dev_ls,
    input             data1,
    input       [6:0] len,
    output reg        busy,
    output reg        done,
    output reg  [2:0] result,
    output reg        rx_data1,
    output reg  [6:0] rx_len,
    input             buf_clk,
    input             txbuf_we,
    input       [5:0] txbuf_wa,
    input       [7:0] txbuf_wd,
    input       [5:0] rxbuf_ra,
    output      [7:0] rxbuf_rd
);
    localparam R_OK = 3'd0, R_NAK = 3'd1, R_STALL = 3'd2, R_TIMEOUT = 3'd3, R_ERROR = 3'd4, R_BABBLE = 3'd5;
    localparam T_SETUP = 2'd0, T_OUT = 2'd1, T_IN = 2'd2;
    localparam [15:0] FRAME_CLKS = 16'd48000;
    // a transaction must start this many clocks before the next SOF at the latest:
    // the longest one (every gap at its limit) plus a margin. Full speed: 64 byte
    // data. Low speed: 8 byte data, the low-speed packet limit; a longer low-speed
    // packet late in a frame would delay the SOF
    localparam [15:0] GUARD_FS = 16'd3200, GUARD_LS = 16'd7200;

    // ---------------- CRC
    function [4:0] crc5;                    // the five bits as they go into byte 2, bits 7:3
        input [10:0] v;
        reg [4:0] c; integer i;
        begin
            c = 5'h1F;
            for (i = 0; i < 11; i = i + 1)
                c = { c[3:0], 1'b0 } ^ ((v[i] ^ c[4]) ? 5'h05 : 5'h00);
            crc5 = ~{ c[0], c[1], c[2], c[3], c[4] };
        end
    endfunction
    function [15:0] crc16_byte;
        input [15:0] cin; input [7:0] d;
        reg [15:0] c; integer i;
        begin
            c = cin;
            for (i = 0; i < 8; i = i + 1)
                c = { c[14:0], 1'b0 } ^ ((d[i] ^ c[15]) ? 16'h8005 : 16'h0000);
            crc16_byte = c;
        end
    endfunction

    // ---------------- transmitter and receiver
    reg        tx_start, tx_ls, tx_pre, tx_eop_only;
    reg  [7:0] tx_data;
    reg        tx_more;
    wire       tx_rd, tx_busy, tx_dp, tx_dn, tx_oe;
    wire       bus_ls = conn_ls;            // low-speed device on the root port
    usbh_tx tx (
        .clk(clk), .rst(rst), .ls(tx_ls), .pol_ls(bus_ls), .pre(tx_pre), .eop_only(tx_eop_only),
        .start(tx_start), .data(tx_data), .more(tx_more), .rd(tx_rd), .busy(tx_busy),
        .dp_o(tx_dp), .dn_o(tx_dn), .oe(tx_oe));
    assign oe   = tx_oe | ctl_reset;
    assign dp_o = tx_dp & ~ctl_reset;
    assign dn_o = tx_dn & ~ctl_reset;

    reg        rx_en;
    reg        l_ls;                        // bit rate of the transaction in progress
    wire       rx_active, rx_valid, rx_eop, rx_err, rx_crc_ok, dp_s, dn_s;
    wire [7:0] rx_byte;
    wire [6:0] rx_n;
    usbh_rx rx (
        .clk(clk), .rst(rst), .dp_i(dp_i), .dn_i(dn_i), .ls(l_ls), .pol_ls(bus_ls), .enable(rx_en),
        .active(rx_active), .data(rx_byte), .valid(rx_valid), .eop(rx_eop), .err(rx_err),
        .crc16_ok(rx_crc_ok), .nbytes(rx_n), .dp_s(dp_s), .dn_s(dn_s));

    // ---------------- port: attach, detach, speed
    reg [16:0] ccnt = 17'd0;
    reg [12:0] dcnt = 13'd0;
    reg        ldp, ldn;
    always @(posedge clk) begin
        ldp <= dp_s; ldn <= dn_s;
        if (rst) begin
            conn <= 1'b0; conn_ls <= 1'b0; ccnt <= 17'd0; dcnt <= 13'd0;
        end else if (oe) begin
            ccnt <= 17'd0; dcnt <= 13'd0;
        end else begin
            if (dp_s | dn_s) dcnt <= 13'd0;
            else if (dcnt == DISC_TIME) begin conn <= 1'b0; conn_ls <= 1'b0; end
            else dcnt <= dcnt + 13'd1;
            if (conn || !(dp_s ^ dn_s) || dp_s != ldp || dn_s != ldn) ccnt <= 17'd0;
            else if (ccnt == CONN_DEBOUNCE) begin conn <= 1'b1; conn_ls <= dn_s; end
            else ccnt <= ccnt + 17'd1;
        end
    end

    // ---------------- frame timer
    reg [15:0] ft = 16'd0;
    reg        sof_req = 1'b0;
    reg        sof_take;                    // the main machine has started the SOF
    always @(posedge clk) begin
        sof_tick <= 1'b0;
        if (rst) begin ft <= 16'd0; frame <= 11'd0; sof_req <= 1'b0; end
        else begin
            if (sof_take) sof_req <= 1'b0;
            if (ft == FRAME_CLKS - 16'd1) begin
                ft <= 16'd0; frame <= frame + 11'd1; sof_tick <= 1'b1;
                if (ctl_sof && conn && !ctl_reset) sof_req <= 1'b1;
            end else ft <= ft + 16'd1;
        end
    end

    // ---------------- buffers
    reg [7:0] txbuf [0:63];
    reg [7:0] rxbuf [0:63];
    reg [7:0] txbuf_q;
    reg [6:0] txi;                          // byte of the packet being sent
    wire [6:0] txa = (txi == 7'd0) ? 7'd0 : txi - 7'd1;
    always @(posedge buf_clk) if (txbuf_we) txbuf[txbuf_wa] <= txbuf_wd;
    always @(posedge clk) txbuf_q <= txbuf[txa[5:0]];
    assign rxbuf_rd = rxbuf[rxbuf_ra];

    // ---------------- transaction
    localparam M_IDLE = 4'd0, M_SOF = 4'd1, M_TOKEN = 4'd2, M_DGAP = 4'd3, M_DATA = 4'd4,
               M_RXWAIT = 4'd5, M_RX = 4'd6, M_AGAP = 4'd7, M_ACK = 4'd8, M_FIN = 4'd9;
    localparam P_TOKEN = 2'd0, P_DATA = 2'd1, P_ACK = 2'd2, P_SOF = 2'd3;
    reg [3:0]  m = M_IDLE;
    reg [1:0]  psel;
    reg        pend;                        // a start is waiting for its slot
    reg [1:0]  l_type;
    reg [6:0]  l_addr, l_len;
    reg [3:0]  l_ep;
    reg        l_data1, l_devls;
    reg [15:0] crc;
    reg [10:0] gap;                         // clocks to keep off the bus
    reg [10:0] tmo;
    reg [6:0]  rxi;
    reg [7:0]  rxpid;
    reg        tx_seen;                     // the transmitter has taken the start

    wire        l_pre   = l_devls & ~bus_ls;
    wire [10:0] gap2    = l_ls ? 11'd64 : 11'd8;            // two bit times
    wire [10:0] tmo_len = l_ls ? 11'd960 : 11'd120;         // 18 bit times + SYNC + margin
    wire [15:0] guard   = (l_devls | bus_ls) ? GUARD_LS : GUARD_FS;
    wire        slot_ok = (ft < FRAME_CLKS - guard) && !sof_req && gap == 11'd0 && !tx_busy;
    wire [7:0]  tok_pid = (l_type == T_SETUP) ? 8'h2D : (l_type == T_OUT) ? 8'hE1 : 8'h69;
    wire [10:0] tok_v   = { l_ep, l_addr };
    wire [7:0]  crc_lo  = ~{ crc[8], crc[9], crc[10], crc[11], crc[12], crc[13], crc[14], crc[15] };
    wire [7:0]  crc_hi  = ~{ crc[0], crc[1], crc[2], crc[3], crc[4], crc[5], crc[6], crc[7] };
    wire [6:0]  l_len1  = l_len + 7'd1, l_len2 = l_len + 7'd2;
    wire        pid_ok  = (rxpid[3:0] == ~rxpid[7:4]);

    // bytes of the packet being sent
    always @* begin
        tx_data = 8'h00; tx_more = 1'b0;
        case (psel)
        P_TOKEN: begin
            tx_data = (txi == 7'd0) ? tok_pid : (txi == 7'd1) ? tok_v[7:0] : { crc5(tok_v), tok_v[10:8] };
            tx_more = (txi <= 7'd2);
        end
        P_SOF: begin
            tx_data = (txi == 7'd0) ? 8'hA5 : (txi == 7'd1) ? frame[7:0] : { crc5(frame), frame[10:8] };
            tx_more = (txi <= 7'd2);
        end
        P_DATA: begin
            tx_data = (txi == 7'd0) ? (l_data1 ? 8'h4B : 8'hC3) :
                      (txi == l_len1) ? crc_lo : (txi == l_len2) ? crc_hi : txbuf_q;
            tx_more = (txi <= l_len2);
        end
        default: tx_data = 8'hD2;           // ACK
        endcase
    end

    always @(posedge clk) begin
        done <= 1'b0; tx_start <= 1'b0; sof_take <= 1'b0;
        if (gap != 11'd0) gap <= gap - 11'd1;
        if (tx_busy) tx_seen <= 1'b1;
        if (tx_rd) begin
            txi <= txi + 7'd1;
            if (psel == P_DATA && txi != 7'd0 && txi <= l_len) crc <= crc16_byte(crc, txbuf_q);
        end
        if (rx_valid) begin
            if (rxi == 7'd0) rxpid <= rx_byte;
            else if (rxi <= 7'd64) rxbuf[rxi[5:0] - 6'd1] <= rx_byte;
            if (rxi != 7'd127) rxi <= rxi + 7'd1;
        end

        if (rst) begin
            m <= M_IDLE; busy <= 1'b0; pend <= 1'b0; rx_en <= 1'b0; gap <= 11'd0; l_ls <= 1'b0;
            l_devls <= 1'b0; result <= R_OK;
        end else begin
            if (start && !busy) begin
                busy <= 1'b1; pend <= 1'b1;
                l_type <= ttype; l_addr <= addr; l_ep <= ep; l_len <= (len > 7'd64) ? 7'd64 : len;
                l_data1 <= data1; l_devls <= dev_ls;
            end
            case (m)
            M_IDLE: begin
                rx_en <= 1'b0;
                if (sof_req && gap == 11'd0 && !tx_busy) begin
                    // full-speed port: SOF. Low-speed device on the port: keep-alive
                    sof_take <= 1'b1;
                    psel <= P_SOF; txi <= 7'd0; tx_seen <= 1'b0;
                    tx_ls <= bus_ls; tx_pre <= 1'b0; tx_eop_only <= bus_ls; tx_start <= 1'b1;
                    m <= M_SOF;
                end else if (pend && slot_ok) begin
                    pend <= 1'b0;
                    l_ls <= l_devls | bus_ls;
                    psel <= P_TOKEN; txi <= 7'd0; tx_seen <= 1'b0;
                    tx_ls <= l_devls | bus_ls; tx_pre <= l_pre; tx_eop_only <= 1'b0; tx_start <= 1'b1;
                    m <= M_TOKEN;
                end
            end
            M_SOF: if (tx_seen && !tx_busy) begin
                gap <= bus_ls ? 11'd64 : 11'd8;
                m <= M_IDLE;
            end
            M_TOKEN: if (tx_seen && !tx_busy) begin
                if (l_type == T_IN) begin
                    rxi <= 7'd0; tmo <= tmo_len; rx_en <= 1'b1; m <= M_RXWAIT;
                end else begin
                    gap <= l_ls ? 11'd32 : 11'd4; m <= M_DGAP;
                end
            end
            M_DGAP: if (gap == 11'd0) begin
                psel <= P_DATA; txi <= 7'd0; crc <= 16'hFFFF; tx_seen <= 1'b0;
                tx_start <= 1'b1;
                m <= M_DATA;
            end
            M_DATA: if (tx_seen && !tx_busy) begin
                rxi <= 7'd0; tmo <= tmo_len; rx_en <= 1'b1; m <= M_RXWAIT;
            end
            M_RXWAIT: begin
                tmo <= tmo - 11'd1;
                if (rx_active) m <= M_RX;
                else if (tmo == 11'd0) begin
                    result <= R_TIMEOUT; rx_en <= 1'b0; m <= M_FIN;
                end
            end
            M_RX: if (rx_eop) begin
                rx_en <= 1'b0;
                gap <= gap2;
                m <= M_FIN;
                if (rx_err || !pid_ok)        result <= R_ERROR;
                else if (rxpid == 8'h5A)      result <= R_NAK;
                else if (rxpid == 8'h1E)      result <= R_STALL;
                else if (l_type == T_IN) begin
                    if (rxpid != 8'hC3 && rxpid != 8'h4B) result <= R_ERROR;
                    else if (!rx_crc_ok || rx_n < 7'd3)   result <= R_ERROR;
                    else if (rx_n > 7'd67)                result <= R_BABBLE;
                    else begin
                        result <= R_OK; rx_data1 <= rxpid[3]; rx_len <= rx_n - 7'd3;
                        m <= M_AGAP;
                    end
                end else result <= (rxpid == 8'hD2) ? R_OK : R_ERROR;
            end
            M_AGAP: if (gap == 11'd0) begin
                psel <= P_ACK; txi <= 7'd0; tx_seen <= 1'b0;
                tx_start <= 1'b1;
                m <= M_ACK;
            end
            M_ACK: if (tx_seen && !tx_busy) begin
                gap <= gap2; m <= M_FIN;
            end
            default: begin                  // M_FIN
                busy <= 1'b0; done <= 1'b1; m <= M_IDLE;
            end
            endcase
        end
    end
endmodule
