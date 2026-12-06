// dsp56_sci.v - BLI-58 pass 17: SCI (DSP56000/56001 UM 11.2), written from the Motorola UM only. PRIVATE.
// Falcon note: the Falcon's 80-pin DSP part has no RXD/TXD/SCLK pins (SCI not bonded out), so in falconfpga the pins
// are tied off (RXD = 1, SCLK in = 0, TXD/SCLK out unused). The registers, flags, interrupts and the SCI timer still
// behave as on the die, which is what DSP software can see. Pins are kept here for verification.
// Clocking (UM 11.2.2.3, Fig. 11-13/11-36): 12-bit divider at Icyc (fosc/2), reload CD -> /(CD+1), prescaler SCP /8,
// then /2 = SCI clock: one SCI clock = 4(CD+1)(SCP?8:1) EXTAL clocks. Async = 16 SCI clocks per bit, sync = 2 per bit.
// Timer: every 16 SCI clocks. External clock (TCM/RCM=1): SCLK rising (after SCKP) = one SCI clock (async 16x) or
// the bit clock (sync).
// Async receive: the falling edge to 0 after a 1 starts the bit counter; each bit is taken as the majority of the
// 7th/8th/9th SCI-clock samples of its 16 (start bit rejected when the majority is 1). DECISION (UM shows 16x
// sampling, gives no sample positions in the text read): 7/8/9 majority.
`default_nettype none
module dsp56_sci (
    input  wire        clk, reset_n,
    input  wire        sci_rst,               // individual reset: PCC0-2 all 0, or STOP (status only, SCR/SCCR kept)
    input  wire [15:0] scr, sccr,
    input  wire [2:0]  pcc,
    input  wire        stx_t, input wire [7:0] stx_d, input wire stx_a,   // toggle = STX/STXA write (stx_a = STXA)
    input  wire        ssr_t, srx_t,                                      // toggle = SSR read / SRX read
    input  wire        idle_ack_t, tim_ack_t,                             // toggle = interrupt taken
    output reg         rwu_clr_t,                                         // toggle = wakeup hardware clears RWU
    output wire [7:0]  ssr,
    output reg  [7:0]  srx,
    output wire        irq_rx, irq_rxe, irq_tx, irq_idle, irq_tim,
    input  wire        rxd_i, sclk_i,
    output reg         txd_o, output wire txd_oe,
    output reg         sclk_o, output wire sclk_oe
);
    wire [2:0] wds = scr[2:0]; wire ssftd = scr[3], sbk = scr[4], wake = scr[5], rwu = scr[6];
    wire re = scr[8], te = scr[9], ilie = scr[10], rie = scr[11], tie = scr[12], tmie = scr[13], sckp = scr[15];
    wire [11:0] cd = sccr[11:0]; wire cod = sccr[12], scp = sccr[13], rcm = sccr[14], tcm = sccr[15];
    wire sync = (wds == 3'd0); wire [3:0] N = wds[2] ? 4'd11 : 4'd10;
    assign txd_oe = pcc[1]; assign sclk_oe = pcc[2] & !tcm & !rcm;
    // ---- clock generator
    reg [14:0] dv; reg sciclk, ick; reg [1:0] es; reg [3:0] tmc, oc;
    wire [14:0] dvp = ({3'b0, cd} + 15'd1) << (scp ? 4 : 1);   // EXTAL clocks per SCI-clock half: 2(CD+1)(SCP?8:1)
    // ---- state
    reg tdre, tx_busy, pre_pend, brk_was, te_q, t8, tsh_a; reg [7:0] stx; reg [10:0] tsh; reg [3:0] tbit, tn, tph;
    reg rdrf, idle, orr, pe, fe, r8, ssr_rd, idle_req, idle_arm, tim_req;
    reg [3:0] rst_n; reg [7:0] rcnt; reg [10:0] rsh; reg [2:0] rmaj; reg rhunt, rone, rbusy, rre; reg [9:0] icnt;
    reg brk_q, sbk_q;   // pass 18: SBK rising edge latched (a set-then-clear SBK still sends one break frame, UM 11.2.2.1.3)
    reg stx_q, ssr_q, srx_q, iack_q, tack_q; reg [1:0] rx_s;
    reg [3:0] sbit; reg sph, sbusy; reg [7:0] ssh, srsh;
    assign ssr = {r8, fe, pe, orr, idle, rdrf, tdre, tdre && !tx_busy && !pre_pend};
    assign irq_rx = rie && rdrf && !(pe || fe || orr); assign irq_rxe = rie && rdrf && (pe || fe || orr);
    assign irq_tx = tie && tdre; assign irq_idle = ilie && idle_req; assign irq_tim = tmie && tim_req;
    function [7:0] rev8; input [7:0] v; integer i; for (i = 0; i < 8; i = i + 1) rev8[i] = v[7 - i]; endfunction
    task tx_frame; input [7:0] d; input a; reg [7:0] o; begin   // bit k of tsh goes out k-th (start first)
        o = ssftd ? rev8(d) : d;
        tsh = 11'h7FF; tsh[0] = 1'b0; tsh[8:1] = o;
        if (N == 4'd11) begin tsh[9] = (wds == 3'd4) ? ^d : (wds == 3'd5) ? ~^d : a; tsh[10] = 1'b1; end else tsh[9] = 1'b1;
    end endtask
    task rx_done; input [10:0] f; reg [7:0] d; reg ab, okp; begin
        d = ssftd ? rev8(f[8:1]) : f[8:1];
        ab = (wds == 3'd6) ? f[9] : f[8];   // address bit: 9th (multidrop) or the 8th data bit (last received)
        okp = (wds == 3'd4) ? (f[9] == ^d) : (wds == 3'd5) ? (f[9] == ~^d) : 1'b1;
        if (rwu && wake && ab) rwu_clr_t = !rwu_clr_t;
        if (!rwu || (wake && ab)) begin
            if (rdrf) begin orr = 1'b1; pe = 1'b0; fe = 1'b0; end
            else if (!fe) begin
                srx = d; rdrf = 1'b1; fe = !f[N - 1]; pe = !okp;
                if (wds == 3'd6) r8 = f[9];
            end
            idle_arm = 1'b1;
        end
    end endtask
    always @(posedge clk) begin
        if (!reset_n) begin
            dv = 0; sciclk = 0; ick = 0; es = 0; tmc = 0; oc = 0; tim_req = 0; stx_q = 0; ssr_q = 0; srx_q = 0; iack_q = 0; tack_q = 0;
            rwu_clr_t = 0; rx_s = 2'b11;
        end
        // clock generator (runs regardless of the individual reset: the timer needs no SCI pins, UM 11.2.2.1.12)
        ick = 1'b0; dv = dv + 15'd1;
        if (dv >= dvp) begin dv = 0; sciclk = !sciclk; if (sciclk) ick = 1'b1; end
        es = {es[0], sclk_i ^ sckp};
        if (ick) begin tmc = tmc + 4'd1; if (tmc == 4'd0) tim_req = 1'b1; oc = oc + 4'd1; end
        if (tim_ack_t != tack_q) begin tack_q = tim_ack_t; tim_req = 1'b0; end
        rx_s = {rx_s[0], pcc[0] ? rxd_i : 1'b1};
        if (!reset_n || sci_rst) begin
            tdre = 1; tx_busy = 0; pre_pend = 0; brk_was = 0; te_q = 0; t8 = 0; tsh_a = 0; stx = 0; tsh = 11'h7FF; tbit = 0; tn = 0; tph = 0;
            rdrf = 0; idle = 0; orr = 0; pe = 0; fe = 0; r8 = 0; ssr_rd = 0; idle_req = 0; idle_arm = 0; rcnt = 0; rsh = 0; rmaj = 0;
            rhunt = 1; rone = 0; rbusy = 0; rre = 0; icnt = 0; brk_q = 0; sbk_q = 0; srx = 0; txd_o = 1; sclk_o = sckp ? 1'b0 : 1'b1; sbit = 0; sph = 0; sbusy = 0;
            ssh = 0; srsh = 0; stx_q = stx_t; ssr_q = ssr_t; srx_q = srx_t; iack_q = idle_ack_t;
        end else begin
            // register side
            if (stx_t != stx_q) begin stx_q = stx_t; stx = stx_d; t8 = stx_a; tdre = 1'b0; end
            if (ssr_t != ssr_q) begin ssr_q = ssr_t; ssr_rd = 1'b1; end
            if (srx_t != srx_q) begin srx_q = srx_t; rdrf = 1'b0; if (ssr_rd) begin orr = 0; pe = 0; fe = 0; ssr_rd = 0; end end
            if (idle_ack_t != iack_q) begin iack_q = idle_ack_t; idle_req = 1'b0; end
            if (te && !te_q && !sync) pre_pend = 1'b1;       // TE set: preamble of N ones (UM 11.2.2.1.8)
            te_q = te; if (sbk && !sbk_q) brk_q = 1'b1; sbk_q = sbk;
            if (!sync) begin
                // ---------------- asynchronous transmitter (tick = SCI clock, 16 per bit)
                if (tcm ? (es == 2'b01) : ick) begin
                    if (tx_busy) begin tph = tph + 4'd1; if (tph == 4'd0) begin tbit = tbit + 4'd1; if (tbit == tn) tx_busy = 1'b0; else txd_o = tsh[tbit]; end end
                    if (!tx_busy) begin            // frame boundary: preamble > break > data (UM 11.2.2.5)
                        if (pre_pend && te) begin pre_pend = 0; tsh = 11'h7FF; tn = N; tx_busy = 1; end
                        else if ((sbk || brk_q) && te) begin tsh = 11'h000; tn = N; tx_busy = 1; brk_was = 1; brk_q = 1'b0; end
                        else if (brk_was) begin brk_was = 0; tsh = 11'h7FF; tn = 4'd1; tx_busy = 1; end   // at least one 1 after a break
                        else if (te && !tdre) begin tx_frame(stx, t8); tn = N; tx_busy = 1; tdre = 1'b1; end
                        if (tx_busy) begin tbit = 0; tph = 0; txd_o = tsh[0]; end else txd_o = 1'b1;
                    end
                end
                // ---------------- asynchronous receiver
                if (rcm ? (es == 2'b01) : ick) begin
                    if (rhunt) begin
                        if (rx_s[1]) begin rone = 1'b1;
                            if (icnt != 10'h3FF) icnt = icnt + 10'd1;
                            if (icnt == {N, 4'b0}) begin
                                if (!idle && idle_arm) begin idle_req = 1'b1; idle_arm = 1'b0; end
                                idle = 1'b1; if (rwu && !wake) rwu_clr_t = !rwu_clr_t;
                            end
                        end else begin icnt = 0; if (rone && re) begin rhunt = 0; rcnt = 0; rmaj = 0; rsh = 0; end end
                    end else begin
                        rcnt = rcnt + 8'd1;
                        if (rcnt[3:0] >= 4'd7 && rcnt[3:0] <= 4'd9) rmaj = rmaj + (rx_s[1] ? 3'd1 : 3'd0);
                        if (rcnt[3:0] == 4'd9) begin
                            rsh[rcnt[7:4]] = (rmaj >= 3'd2); rmaj = 0;
                            if (rcnt[7:4] == 4'd0) begin if (rsh[0]) begin rhunt = 1; rone = 1; end else begin idle = 1'b0; idle_arm = 1'b1; end end   // false start; valid start arms the idle IRQ (UM 11.2.2.1.9)
                            else if (rcnt[7:4] == N - 4'd1) begin rx_done(rsh); rhunt = 1; rone = rsh[N - 1]; icnt = 0; end
                        end
                    end
                end
                sclk_o = (cod ? sciclk : oc[3]) ^ sckp;
            end else begin
                // ---------------- synchronous (8-bit shift register mode): 2 SCI clocks per bit, gated clock
                if (tcm ? (es == 2'b10 || es == 2'b01) : ick) begin
                    if (!sbusy && te && !tdre && (!tcm || es == 2'b10)) begin
                        ssh = ssftd ? rev8(stx) : stx; tdre = 1'b1; sbusy = 1'b1; sbit = 0; sph = 0; srsh = 0;
                    end
                    if (sbusy) begin
                        if (!sph) begin txd_o = ssh[sbit]; if (!tcm) sclk_o = sckp; sph = 1'b1; end            // clock active: data out
                        else begin                                                                         // clock edge back: sample
                            if (!tcm) sclk_o = !sckp;
                            srsh[sbit] = rx_s[1]; sph = 1'b0; sbit = sbit + 4'd1;
                            if (sbit == 4'd8) begin
                                sbusy = 1'b0;
                                if (re) begin if (rdrf) orr = 1'b1; else begin srx = ssftd ? rev8(srsh) : srsh; rdrf = 1'b1; end end
                            end
                        end
                    end
                end
                if (!sbusy && !tcm) sclk_o = !sckp;
                tx_busy = sbusy;
            end
        end
    end
endmodule
`default_nettype wire
