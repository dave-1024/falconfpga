// usbh_rx.v - USB low/full-speed packet receiver for the FalconFPGA USB host
// (usbh_sie.v). Plain Verilog-2001, one clock: 48 MHz (4 samples per
// full-speed bit, 32 per low-speed bit).
//
// The line is two single-ended inputs. A J or K is taken only when D+ and D-
// disagree, so the short SE0/SE1 that single-ended inputs show while the two
// lines cross is not a level change. The bit clock restarts at every level
// change; a bit is sampled one clock after the change at full speed (the
// change itself is up to one clock old by then) and in the middle of the bit
// at low speed.
//
// An SE0 counts (as the end of a packet) only when it lasts: two samples in a
// row at full speed, sixteen at low speed. While the lines cross, one sample
// may show both low; taken at a bit strobe, that used to cut the packet short
// (a jitter test shows it: sim/run_usbh_rx_jitter.sh). A real EOP is 160 ns
// (at least 82 ns at a receiver) and 1.3 us (at least 670 ns).
//
//   ls      1: 1.5 Mb/s bit time, 0: 12 Mb/s
//   pol_ls  1: low-speed levels (idle J = D- high), a low-speed device on the
//              root port. 0: full-speed levels (idle J = D+ high). A low-speed
//              device behind a full-speed hub is ls = 1, pol_ls = 0.
//   enable  0 holds the receiver idle (the host is transmitting)
//
// Per packet: `active` rises at the end of SYNC, `valid` pulses once per byte
// (`data`; the first byte is the PID), `eop` pulses when the line is back at J
// after the SE0. With `eop`: `nbytes` (bytes including the PID, stops at 127),
// `crc16_ok` (CRC16 over the bytes after the PID was right at the last whole
// byte), `err` (bit stuffing error, or the packet did not end in an EOP).
// Bits after the last whole byte (dribble) are ignored.
module usbh_rx (
    input            clk,
    input            rst,
    input            dp_i,
    input            dn_i,
    input            ls,
    input            pol_ls,
    input            enable,
    output reg       active,
    output reg [7:0] data,
    output reg       valid,
    output reg       eop,
    output reg       err,
    output reg       crc16_ok,
    output reg [6:0] nbytes,
    output           dp_s,       // synchronised pins, for port status
    output           dn_s
);
    // ---- pins
    reg [1:0] dps = 2'b00, dns = 2'b00;
    always @(posedge clk) begin
        dps <= { dps[0], dp_i };
        dns <= { dns[0], dn_i };
    end
    assign dp_s = dps[1];
    assign dn_s = dns[1];
    wire lj  = pol_ls ? dns[1] : dps[1];    // the line that is high at J
    wire lk  = pol_ls ? dps[1] : dns[1];
    wire se0n = ~dps[1] & ~dns[1];          // this sample
    reg [3:0] se0c = 4'd0;                  // SE0 samples in a row before this one
    always @(posedge clk) se0c <= !se0n ? 4'd0 : (se0c != 4'd15) ? se0c + 4'd1 : se0c;
    wire se0 = se0n && (se0c >= (ls ? 4'd15 : 4'd1));

    // ---- level (1 = J) and bit clock
    reg       lvl = 1'b1, lvl_q = 1'b1;
    reg [4:0] ph = 5'd0;
    wire [4:0] ph_last   = ls ? 5'd31 : 5'd3;
    wire [4:0] ph_sample = ls ? 5'd16 : 5'd1;
    always @(posedge clk) begin
        if (lj & ~lk)      lvl <= 1'b1;
        else if (~lj & lk) lvl <= 1'b0;
        lvl_q <= lvl;
        if (lvl != lvl_q)        ph <= 5'd1;
        else if (ph == ph_last)  ph <= 5'd0;
        else                     ph <= ph + 5'd1;
    end
    // not in the clock that sees a change: the free-running count of an idle
    // line may stand at the sample point just as the first K of a SYNC arrives
    wire strobe = (ph == ph_sample) && (lvl == lvl_q);

    // ---- packet
    localparam S_IDLE = 2'd0, S_SYNC = 2'd1, S_DATA = 2'd2, S_EOP = 2'd3;
    reg [1:0]  state = S_IDLE;
    reg        prev;                // level at the last sample
    reg [2:0]  ones;                // 1 bits in a row
    reg [2:0]  bitn;
    reg [7:0]  sh;
    reg [15:0] crc;
    reg [9:0]  eopt;                // clocks in S_EOP
    wire       b = (lvl == prev);   // NRZI: no change = 1
    wire [15:0] crc_n = { crc[14:0], 1'b0 } ^ ((b ^ crc[15]) ? 16'h8005 : 16'h0000);

    always @(posedge clk) begin
        valid <= 1'b0;
        eop   <= 1'b0;
        if (rst || !enable) begin
            state <= S_IDLE; active <= 1'b0;
        end else case (state)
        S_IDLE: begin
            active <= 1'b0;
            if (strobe && !se0n && !lvl) begin      // a K: SYNC may be starting
                state <= S_SYNC; prev <= 1'b0;
            end
        end
        S_SYNC: if (se0) state <= S_IDLE;
        else if (strobe) begin
            prev <= lvl;
            if (b) begin
                if (!lvl) begin                     // KK: end of SYNC
                    state <= S_DATA; active <= 1'b1;
                    ones <= 3'd1; bitn <= 3'd0; nbytes <= 7'd0;
                    crc <= 16'hFFFF; crc16_ok <= 1'b0;
                end else state <= S_IDLE;           // JJ: not a SYNC
            end
        end
        S_DATA: if (se0) begin                      // at any clock, not only at a strobe
            state <= S_EOP; eopt <= 10'd0;
        end else if (strobe) begin
            prev <= lvl;
            if (ones == 3'd6) begin                 // stuffed bit: must be a 0
                ones <= 3'd0;
                if (b) begin                        // seven 1s: not a packet any more
                    state <= S_IDLE; active <= 1'b0;
                    eop <= 1'b1; err <= 1'b1;
                end
            end else begin
                ones <= b ? ones + 3'd1 : 3'd0;
                sh   <= { b, sh[7:1] };
                bitn <= bitn + 3'd1;
                if (nbytes != 7'd0) crc <= crc_n;
                if (bitn == 3'd7) begin
                    data  <= { b, sh[7:1] };
                    valid <= 1'b1;
                    if (nbytes != 7'd127) nbytes <= nbytes + 7'd1;
                    if (nbytes != 7'd0) crc16_ok <= (crc_n == 16'h800D);
                end
            end
        end
        S_EOP: begin                                // SE0 seen: wait for J
            eopt <= eopt + 10'd1;
            if (lj & ~lk) begin
                state <= S_IDLE; active <= 1'b0;
                eop <= 1'b1; err <= 1'b0;
            end else if (eopt == (ls ? 10'd511 : 10'd63)) begin   // 16 bit times: reset or unplugged
                state <= S_IDLE; active <= 1'b0;
                eop <= 1'b1; err <= 1'b1;
            end
        end
        endcase
    end
endmodule
