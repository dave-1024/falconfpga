// dsp56_porta.v - pin-level Port A strobes. PRIVATE. (BLI-58 pass 2)
// Address, PS, DS, X/Y are registered by dsp56_core on the T0 rising edge of clk_dsp.
// Clocks: clk_dsp = EXTAL 32 MHz, rising edge starts T0/T2, falling edge starts T1/T3 (one T phase = half a clock).
//         clk_q   = the same 32 MHz shifted +90 deg (Gowin PLL phase output). Its edges fall at the MIDDLE of
//                   each T phase: rise = mid-T0 / mid-T2 / mid-TW(high), fall = mid-T1 / mid-T3 / mid-TW(low).
// Pin rules, UM DSP56000/DSP56001 User's Manual Sec. 9.2, Fig. 9-7 (p. 9-8, no wait states) and
// Fig. 9-8 (p. 9-9, two wait states). The figures draw the strobes a delay (B, C) after the phase edge; the
// data sheet gives a min..max range, we take the fast end = the next quarter-phase point (decision, see doc):
//   RD            low from mid-T1 to the start of T3 (Fig. 9-7 and 9-8).
//   WR, W=0       low from mid-T1 to the start of T3 (Fig. 9-7).
//   WR, W>0       low from the start of T2 to the start of T3 (Fig. 9-8; Sec. 9.2 "delayed from T1 to T2").
//   DATA OUT      driven from mid-T2 to mid-T0 of the next cycle (Fig. 9-7/9-8: data out starts after T2 begins,
//                 is held past the next T0 edge).
//   DATA IN       latched at the start of T3 ("DATA LATCHED HERE", Fig. 9-8), the edge that raises RD.
// WT (external wait) and BR/BG arbitration are not implemented yet.
`default_nettype none
// pass 22: Q_FALLBACK = 1 when clk_q is tied to clk_dsp (no +90 deg PLL output, e.g. the Falcon integration). Then the
// clk_q flops sample on the same edges as rd_req/wr_req and never overlap them: with Q_FALLBACK = 0 a zero-wait RD/WR
// NEVER asserted (found pass 22, tests/tb_porta_fb). Fallback rule: RD and WR (any W) low from the start of T2 to the
// start of T3, i.e. inside the UM Fig. 9-7/9-8 window (mid-T1 .. T3) and never early; data drive starts at T2.
// pass 25: RD_PASS = 1 for a synchronous external RAM whose read data is a rising-edge register (Falcon integration: DSP
// RAM BSRAM, address at T0, data clocked at T2 and every later TW rise, address held to the next T0). The core then takes
// pa_d_in straight at the T0 edge instead of the T3 falling-edge latch: same word (the RAM output cannot change between
// T3 and T0), but a full-period timing path instead of a half-period one. Pins (RD/WR/data/address) are unchanged.
module dsp56_porta #(parameter Q_FALLBACK = 0, parameter RD_PASS = 0) (
    input  wire        clk_dsp,
    input  wire        clk_q,
    input  wire        reset_n,
    input  wire [4:0]  rcnt,
    input  wire [3:0]  cur_w,
    input  wire        acc_v,
    input  wire        acc_wr,
    input  wire [23:0] acc_wd,
    output wire [23:0] rdata,
    input  wire [23:0] pa_d_in,
    output wire [23:0] pa_d_out,
    output wire        pa_d_oe,
    output wire        pa_rd_n,
    output wire        pa_wr_n
);
    // falling clk_dsp: start of T1 (cycle request latched), start of T3 (end of strobes, data latch)
    reg rd_req, wr_req, w0; reg [23:0] wd, rdata_l;
    assign rdata = RD_PASS ? pa_d_in : rdata_l;
    always @(negedge clk_dsp) begin
        if (!reset_n) begin rd_req <= 1'b0; wr_req <= 1'b0; w0 <= 1'b1; end
        else if (rcnt == 5'd0) begin                         // start of T1
            rd_req <= acc_v & ~acc_wr;
            wr_req <= acc_v &  acc_wr;
            w0     <= (cur_w == 4'd0);
            if (acc_v & acc_wr) wd <= acc_wd;                // held until the next write: covers the T0 hold
        end else if (rcnt == {1'b0, cur_w} + 5'd1) begin     // start of T3
            if (rd_req) rdata_l <= pa_d_in;                    // Fig. 9-8 "DATA LATCHED HERE"
            rd_req <= 1'b0; wr_req <= 1'b0;
        end
    end
    // falling clk_q: mid-T1 (and mid-T3 / mid low TWs) -> qualifies RD and zero-wait WR
    reg rd_q, wr_q;
    always @(negedge clk_q) begin
        if (!reset_n) begin rd_q <= 1'b0; wr_q <= 1'b0; end
        else begin rd_q <= rd_req; wr_q <= wr_req; end
    end
    // rising clk_dsp: start of T2 -> WR with wait states
    reg wr_late;
    always @(posedge clk_dsp) begin
        if (!reset_n) wr_late <= 1'b0;
        else if (rcnt == 5'd0) wr_late <= 1'b1;               // edge entering T2
        else if (rcnt == {1'b0, cur_w} + 5'd1) wr_late <= 1'b0; // edge entering T0
    end
    // rising clk_q: mid-T2 starts the data drive, mid-T0 of the next cycle ends it
    reg oe_q;
    always @(posedge clk_q) begin
        if (!reset_n) oe_q <= 1'b0;
        else oe_q <= wr_req;
    end
    assign pa_rd_n  = ~(rd_req & (Q_FALLBACK ? wr_late : rd_q));
    assign pa_wr_n  = ~(wr_req & (Q_FALLBACK ? wr_late : (w0 ? wr_q : wr_late)));
    assign pa_d_oe  = oe_q;
    assign pa_d_out = wd;
endmodule
`default_nettype wire
