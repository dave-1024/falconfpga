// usbh_tx.v - USB low/full-speed packet transmitter for the FalconFPGA USB
// host (usbh_sie.v). Plain Verilog-2001, one clock: 48 MHz, so a full-speed
// bit is exactly 4 clocks and a low-speed bit 32.
//
// `start` (one clock, while not busy) sends one packet: one bit time of J,
// SYNC, then bytes from `data` (the first is the PID) for as long as `more` is
// high when a byte ends, then the EOP (two bit times SE0, one J) and the line
// is released. `rd` pulses when a byte has been taken: the next byte, and
// `more` for the one after it, must be there before the taken byte has been
// sent (8 bit times). Bit stuffing and NRZI are done here.
//
//   ls        packet bit rate: 1 = 1.5 Mb/s, 0 = 12 Mb/s
//   pol_ls    1: low-speed levels (J = D- high), a low-speed device on the
//             root port; 0: full-speed levels
//   pre       send a full-speed PRE first (SYNC, PID 0x3C, no EOP), hold J for
//             four full-speed bit times (hub setup), then the packet at the
//             low-speed bit rate with full-speed levels: a low-speed device
//             behind a full-speed hub. Use with ls = 1, pol_ls = 0.
//   eop_only  no packet, only the EOP: the low-speed keep-alive
// The four are sampled with `start`.
module usbh_tx (
    input            clk,
    input            rst,
    input            ls,
    input            pol_ls,
    input            pre,
    input            eop_only,
    input            start,
    input      [7:0] data,
    input            more,
    output reg       rd,
    output reg       busy,
    output reg       dp_o,
    output reg       dn_o,
    output reg       oe
);
    localparam S_IDLE = 4'd0, S_PSYNC = 4'd1, S_PPID = 4'd2, S_PGAP = 4'd3, S_SYNC = 4'd4,
               S_BYTE = 4'd5, S_END = 4'd6, S_EOP1 = 4'd7, S_EOP2 = 4'd8, S_EOPJ = 4'd9;
    reg [3:0] st = S_IDLE;
    reg       cur_ls, pol;
    reg [4:0] cnt;
    reg       lvl;              // 1 = J
    reg       se0;
    reg       drv = 1'b0;
    reg [2:0] ones, bitn, gap;
    reg [7:0] sh;
    wire      tick = (cnt == (cur_ls ? 5'd31 : 5'd3));

    always @(posedge clk) begin
        rd <= 1'b0;
        if (rst) begin
            st <= S_IDLE; drv <= 1'b0; busy <= 1'b0;
        end else if (st == S_IDLE) begin
            cnt <= 5'd0;
            if (start) begin
                busy <= 1'b1; drv <= 1'b1; lvl <= 1'b1; se0 <= 1'b0;
                ones <= 3'd0; bitn <= 3'd0; sh <= 8'h80; pol <= pol_ls;
                if (eop_only)  begin st <= S_END;   cur_ls <= ls;   end
                else if (pre)  begin st <= S_PSYNC; cur_ls <= 1'b0; end
                else           begin st <= S_SYNC;  cur_ls <= ls;   end
            end
        end else begin
            cnt <= tick ? 5'd0 : cnt + 5'd1;
            if (tick) case (st)
            S_PSYNC, S_PPID, S_SYNC, S_BYTE:
                if (ones == 3'd6) begin             // stuffed 0
                    lvl <= ~lvl; ones <= 3'd0;
                end else begin
                    if (!sh[0]) lvl <= ~lvl;
                    ones <= sh[0] ? ones + 3'd1 : 3'd0;
                    sh   <= { 1'b0, sh[7:1] };
                    bitn <= bitn + 3'd1;
                    if (bitn == 3'd7) case (st)
                        S_PSYNC: begin sh <= 8'h3C; st <= S_PPID; end
                        S_PPID:  begin st <= S_PGAP; gap <= 3'd0; end
                        S_SYNC:  begin sh <= data; rd <= 1'b1; st <= S_BYTE; end
                        default: if (more) begin sh <= data; rd <= 1'b1; end
                                 else st <= S_END;
                    endcase
                end
            S_PGAP: begin                           // J for four full-speed bit times
                lvl <= 1'b1; ones <= 3'd0; gap <= gap + 3'd1;
                if (gap == 3'd4) begin              // first bit of the low-speed SYNC
                    lvl <= 1'b0; cur_ls <= 1'b1;
                    sh <= 8'h40; bitn <= 3'd1; st <= S_SYNC;
                end
            end
            S_END:
                if (ones == 3'd6) begin lvl <= ~lvl; ones <= 3'd0; end
                else begin se0 <= 1'b1; st <= S_EOP1; end
            S_EOP1: st <= S_EOP2;
            S_EOP2: begin se0 <= 1'b0; lvl <= 1'b1; st <= S_EOPJ; end
            default: begin drv <= 1'b0; busy <= 1'b0; st <= S_IDLE; end
            endcase
        end
    end

    // registered pins: no glitch when SE0 and the level change together
    always @(posedge clk) begin
        oe   <= drv;
        dp_o <= ~se0 &  (lvl ^ pol);
        dn_o <= ~se0 & ~(lvl ^ pol);
    end
endmodule
