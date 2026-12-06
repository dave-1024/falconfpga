// dsp56_ssi_pins.v - BLI-58 pass 16: SSI bit-level pin engine (DSP56000/56001 UM ch. 11, DSP56001A datasheet Table 2-12).
// PRIVATE. Written from the Motorola documents; no third-party code.
// The core keeps the word-level SSI (TX/RX/TSR registers, TDE/RDF/TUE/ROE/TFS/RFS, interrupts); this module owns the
// pins: bit clock, frame sync, transmit/receive shift registers, output flags, internal clock + frame generation.
// Timing model (32 MHz EXTAL, clk = clk_dsp): input pins are sampled on BOTH clock edges (15.6 ns grain); all actions
// happen at the falling clk edge, so an SCK edge is acted on 0..31.25 ns later:
//   item 100 TXC rising -> STD valid    <= 31.25 ns (DS 40 ns x ck @33 MHz)
//   item 88/89 SRD set-up/hold at RXC falling: the sample used is the first one after the edge, 0..15.6 ns late
//   (DS hold 22 ns), so SRD only has to be valid from 10 ns before to 16 ns after the falling edge.
//   items 102/104/105 FST/FSR are qualified with the same sample as the falling edge.
// Internal clock (SCKD=1): SCK = fosc / (4 * (PM+1) * (PSR ? 8 : 1)) (UM 11.3.2.1.1/4); STD, FS out and OF0/OF1 change
// on the same clk edge as SCK rises (items 95-100/106 i ck).
// Word events go to the core, which applies them (status flags, RX register, TDE/TUE) at its next T0 edge, as the
// slot link does; the shift register itself is loaded here at the pin edge, from the core state at that moment, and the
// core re-orders a TX/TSR write on the applying edge after the slot start, so both views agree.
`default_nettype none
module dsp56_ssi_pins (
    input  wire        clk, reset_n,
    input  wire        ssi_rst,               // PCC 3-8 all 0 (individual reset) or STOP
    input  wire [15:0] cra, crb,
    input  wire [8:0]  pcc,
    input  wire        tde, tsr, txrun,       // core TX state (for the slot-start decision, same rule as ssi_slots)
    input  wire [23:0] txw,                   // TX formatted (WL mask, SHFD), sent from bit 23 down
    input  wire        sck_i, sc0_i, sc1_i, sc2_i, srd_i,
    output reg         sck_o, sc0_o, sc1_o, sc2_o, std_o,
    output wire        sck_oe, sc0_oe, sc1_oe, sc2_oe,
    output reg         std_oe,
    output reg         tx_ev, tx_fr, rx_ev, rx_fr, rx_if0, rx_if1,
    output reg  [23:0] rx_d
);
    wire [1:0] wl = cra[14:13]; wire [4:0] L = (wl == 2'd0) ? 5'd8 : (wl == 2'd1) ? 5'd12 : (wl == 2'd2) ? 5'd16 : 5'd24;
    wire [4:0] dc = cra[12:8]; wire psr = cra[15]; wire [7:0] pm = cra[7:0];
    wire scd0 = crb[2], scd1 = crb[3], scd2 = crb[4], sckd = crb[5], fsl0 = crb[7], fsl1 = crb[8], syn = crb[9],
         gck = crb[10], mod = crb[11], te = crb[12];
    wire od = mod && (dc == 5'd0);            // on-demand mode (UM 11.3.7.4)
    wire tx_bl = fsl1 ^ fsl0, rx_bl = fsl1;   // UM 11.3.2.2.8 table
    // pin directions (UM Fig. 11-45, Table 11-4): outputs only when the pin is an SSI pin (PCC) and set as output
    assign sck_oe = pcc[6] & sckd;
    assign sc2_oe = pcc[5] & scd2;
    assign sc1_oe = pcc[4] & scd1;
    assign sc0_oe = pcc[3] & scd0;
    // ---- input sub-samples: [0] at the previous rising clk edge, [1] at this falling edge
    reg ps_sck, ps_sc0, ps_sc1, ps_sc2, ps_srd;
    always @(posedge clk) begin ps_sck <= sck_i; ps_sc0 <= sc0_i; ps_sc1 <= sc1_i; ps_sc2 <= sc2_i; ps_srd <= srd_i; end
    // ---- internal clock / frame generator
    reg [13:0] g_div; reg g_sck, g_fs, g_run, g_act; reg [4:0] g_bit; reg [4:0] g_word; reg [2:0] g_gap;
    wire [13:0] g_half = {4'b0, {1'b0, pm} + 9'd1, 1'b0} << (psr ? 3 : 0);   // clk cycles per SCK half period: 2(PM+1)(PSR?8:1)
    // ---- engines
    reg t_txc, t_fs, r_rxc, r_fs;                 // last seen levels
    reg t_act, t_skip, t_blarm, t_net, t_hiz, t_hizp; reg [4:0] t_n; reg [23:0] t_sh;
    reg r_act, r_blarm, r_net, r_fr, r_if0, r_if1; reg [4:0] r_n; reg [23:0] r_sh;
    integer k; reg c_txc, c_fs, c_rxc, c_rfs, c_srd, c_sc0, c_sc1;
    task tx_start; input fr; reg drv; begin
        drv = te && (txrun || fr || !mod) && (tde ? !od : !tsr);
        t_sh = txw; std_o = txw[23]; std_oe = drv && pcc[8]; t_act = 1'b1; t_n = 5'd0; t_hiz = 1'b0;
        tx_ev = 1'b1; tx_fr = fr; t_net = mod;
        if (syn && scd0) sc0_o = crb[0];          // OF0/OF1 double-buffered: appear with the word (UM 11.3.2.2.1/2)
        if (syn && scd1) sc1_o = crb[1];
    end endtask
    task tx_rise; begin                            // TXC rising edge (x = actual edge, after FS handling)
        if (gck && !t_act && !od) tx_start(1'b0);
        else if (t_blarm) begin t_blarm = 1'b0; tx_start(1'b1); end
        else if (t_act) begin
            if (t_skip) t_skip = 1'b0;
            else begin
                t_n = t_n + 5'd1;
                if (t_n == L) begin
                    if (t_net && !gck && !od) tx_start(1'b0);              // network: next slot follows at once
                    else begin t_act = 1'b0; std_oe = 1'b0; end            // item 101: STD three-stated at TXC rising
                end else begin t_sh = t_sh << 1; std_o = t_sh[23]; end
            end
        end
    end endtask
    task rx_word_done; begin
        rx_ev = 1'b1; rx_fr = r_fr; rx_d = r_sh; rx_if0 = r_if0; rx_if1 = r_if1; r_act = 1'b0;
    end endtask
    task rx_bit; input d; begin
        r_sh = r_sh | ((d ? 24'h800000 : 24'h0) >> r_n); r_n = r_n + 5'd1;
        if (r_n == L) begin
            rx_word_done;
            if (r_net && !gck && !od) begin r_act = 1'b1; r_n = 0; r_sh = 0; r_fr = 1'b0; end   // next slot
        end
    end endtask
    always @(negedge clk) begin
        if (!reset_n || ssi_rst) begin
            t_act = 0; t_skip = 0; t_blarm = 0; t_net = 0; t_n = 0; t_sh = 0; t_hiz = 0; t_hizp = 0; std_o = 0; std_oe = 0;
            r_act = 0; r_blarm = 0; r_net = 0; r_fr = 0; r_n = 0; r_sh = 0; r_if0 = 0; r_if1 = 0;
            g_div = 0; g_sck = 0; g_fs = 0; g_run = 0; g_act = 0; g_bit = 0; g_word = 0; g_gap = 0;
            sck_o = 0; sc0_o = 0; sc1_o = 0; sc2_o = 0; t_txc = 0; t_fs = 0; r_rxc = 0; r_fs = 0;
            tx_ev = 0; tx_fr = 0; rx_ev = 0; rx_fr = 0; rx_d = 0; rx_if0 = 0; rx_if1 = 0;
        end else begin
            tx_ev = 1'b0; rx_ev = 1'b0;   // pulses last one clk (seen by exactly one rising core edge)
            // -- internal generator first: its edges are seen by the engines on this same edge
            if (sckd) begin
                g_div = g_div + 14'd1;
                if (g_div >= g_half) begin
                    g_div = 0;
                    if (g_gap != 0 && !g_act) g_gap = g_gap - 3'd1;   // 2 SSI clocks = 4 half periods (gated: clock stopped)
                    if (!g_sck) begin                  // rising edge due
                        if (!g_act && g_gap == 0 && (!(gck || od) || (te && !tde))) begin g_act = 1'b1; g_bit = 0; end
                        if (g_act || !gck) begin
                            g_sck = 1'b1;
                            // frame sync out, changes on TXC rising: wl = high through word 0; bl = high during the bit
                            // before the frame's first bit (UM 11.3.2.2.8; DS items 95-98)
                            if (tx_bl) g_fs = g_act && g_word == (od ? 5'd0 : dc) && g_bit == L - 5'd1 && !od ? 1'b1 : 1'b0;
                            else g_fs = g_act && g_word == 5'd0;
                        end
                    end else begin                     // falling edge: count the bit just finished
                        g_sck = 1'b0;
                        if (g_act) begin
                            if (g_bit == L - 5'd1) begin
                                g_bit = 0;
                                if (od) begin g_act = 1'b0; g_gap = 3'd4; end          // 2 extra SSI clocks between words
                                else if (gck) begin g_act = 1'b0; end
                                else g_word = (g_word >= dc) ? 5'd0 : g_word + 5'd1;
                            end else g_bit = g_bit + 5'd1;
                        end
                    end
                end
                sck_o = g_sck; sc2_o = g_fs;
            end else begin g_div = 0; g_sck = 0; g_fs = 0; g_act = 0; g_bit = 0; g_word = 0; g_gap = 0; end
            if (!syn && scd0) sc0_o = sckd ? g_sck : 1'b0;   // async: SC0 = RX clock out, SC1 = RX frame sync out
            if (!syn && scd1) sc1_o = sckd ? g_fs : 1'b0;
            if (t_hizp) begin std_oe = 1'b0; t_act = 1'b0; t_hizp = 1'b0; end   // 101A: one clk after the last falling edge
            // -- two sub-samples, oldest first
            for (k = 0; k < 2; k = k + 1) begin
                c_txc = sckd ? g_sck : (k == 0 ? ps_sck : sck_i);
                c_fs  = scd2 ? g_fs  : (k == 0 ? ps_sc2 : sc2_i);
                c_sc0 = k == 0 ? ps_sc0 : sc0_i; c_sc1 = k == 0 ? ps_sc1 : sc1_i; c_srd = k == 0 ? ps_srd : srd_i;
                c_rxc = syn ? c_txc : (scd0 ? (sckd ? g_sck : 1'b0) : c_sc0);
                c_rfs = syn ? c_fs  : (scd1 ? (sckd ? g_fs : 1'b0) : c_sc1);
                // ---------------- transmitter
                if (!gck && !od || (od && !sckd)) begin
                    if (!tx_bl && c_fs && !t_fs) begin       // word-length FS rising = frame slot start
                        tx_start(1'b1); t_skip = !c_txc;     // SCK low: the next rising edge starts bit 0 (note 1/3)
                        if (c_txc && !t_txc) t_skip = 1'b0;  // same sample as the rising edge
                    end else if (c_txc && !t_txc) tx_rise;
                    if (tx_bl && !c_txc && t_txc && c_fs) t_blarm = 1'b1;   // bit-length FS qualified at TXC falling
                end else begin
                    if (od && sckd && c_txc && !t_txc && !t_act && g_act && g_bit == 0) tx_start(1'b1);
                    else if (c_txc && !t_txc) tx_rise;
                    if (gck && !c_txc && t_txc && t_act && t_n == L - 5'd1) t_hiz = 1'b1;   // 101A: off after last bit
                end
                // ---------------- receiver: data and FS sampled at RXC falling (items 88-92)
                // pass 17 FIX: on-demand RX with a continuous clock needs the external FS, one word per FS (UM 11.3.7.4:
                // "if continuous clock is used, to receive an external frame sync"); only the gated clock runs without FS.
                if (!c_rxc && r_rxc) begin
                    if (gck) begin                       // gated clock: no frame sync, a word per clock burst
                        if (!r_act) begin r_act = 1'b1; r_n = 0; r_sh = 0; r_fr = 1'b1; r_net = 1'b0;
                            r_if0 = c_sc0; r_if1 = c_sc1; end
                        rx_bit(c_srd);
                    end else if (r_blarm) begin
                        r_blarm = 1'b0; r_act = 1'b1; r_n = 0; r_sh = 0; r_fr = 1'b1; r_net = mod && !od;
                        r_if0 = c_sc0; r_if1 = c_sc1; rx_bit(c_srd);
                        if (rx_bl && c_rfs) r_blarm = 1'b1;
                    end else if (!rx_bl && c_rfs && !r_fs) begin
                        r_act = 1'b1; r_n = 0; r_sh = 0; r_fr = 1'b1; r_net = mod && !od; r_if0 = c_sc0; r_if1 = c_sc1;
                        rx_bit(c_srd);
                    end else begin
                        if (r_act) rx_bit(c_srd);
                        if (rx_bl && c_rfs) r_blarm = 1'b1;
                    end
                    r_fs = c_rfs;
                end
                if (!rx_bl && !c_rfs) r_fs = 1'b0;
                if (rx_bl) r_fs = c_rfs;
                t_txc = c_txc; t_fs = c_fs; r_rxc = c_rxc;
            end
            if (t_hiz) begin t_hizp = 1'b1; t_hiz = 1'b0; end
            if (!pcc[8]) std_oe = 1'b0;
        end
    end
endmodule
`default_nettype wire
