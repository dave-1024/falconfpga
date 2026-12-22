// falcon_dmasnd.v - DMA1: Falcon030 DMA sound ($FF8900-$FF8913, $FF8920-$FF8925) and the sound
//                   crossbar / codec registers ($FF8930-$FF8943), with the DAC mix for HDMI.
//
// FalconFPGA, Falcon030_rtl. Copyright (C) 2026 FalconFPGA project (dave-1024).
// SPDX-License-Identifier: GPL-3.0-or-later
//
// Behaviour follows Hatari src/falcon/crossbar.c + src/ioMemTabFalcon.c (register meaning, reset
// values, play/record select, loop latch, SNDINT/SOUNDINT, STe and Falcon sample rates, DAC volume
// table) and the Atari Falcon030 hardware docs; design notes in Falcon030_rtl/docs/DMA_SOUND_PLAN.md.
// Clock domain: clk_32 only. The register port is a clk_cpu io_ext cycle like the blitter: sel is a
// level from falcon_bus (clk_cpu registers), we wait 4 clk_32 so io_wdata has settled, do the access
// once, raise done and hold it until sel drops. Memory: word reads on the floppy-DMA arbiter port
// (shared with falcon_fdc through a small owner mux in falcon_soc), 16-word prefetch FIFO.
// Implemented: DMA play (1-4 tracks, 8-bit mono, 8-bit stereo, 16-bit stereo, monitored track to the
// DAC), loop with frame registers taken at each frame start, end of frame clears $8901 bit 0, SNDINT
// (MFP GPIP7) / SOUNDINT (MFP TAI) per $8900. Crossbar DAC source DMA play or ADC (PSG), adder
// $8937, ADC (PSG) gain $8939, DAC attenuation $893A, DAC mute rules. Stubbed (registers read back,
// no data): DMA record, DSP, external port, microphone, external clock, handshake modes.
// BLI-58: DSP_ENABLE comes from build_sel.vh (written by build_falcon.tcl; the default build includes it; FALCON_DSP=0 leaves it out).
`include "build_sel.vh"
module falcon_dmasnd (
    input  wire        clk,            // clk_32
    input  wire        reset,
    // register port (clk_cpu io_ext cycle)
    input  wire        sel,
    input  wire [6:1]  a,              // offset in $FF8900-$FF897F
    input  wire        rw,
    input  wire        uds, lds,
    input  wire [15:0] wdata,          // clk_32 copy of io_wdata
    output reg  [15:0] rdata,
    output reg         done,
    // memory (4-phase: req held until ack, ack held until req low)
    output reg         m_req,
    output reg  [23:1] m_a,
    input  wire        m_ack,
    input  wire [15:0] m_q,
    // interrupt lines, 1 = idle (Hatari CROSSBAR_SOUNDINT_STATE_HIGH)
    output wire        sndint,         // MFP GPIP7
    output wire        soundint,       // MFP timer A input
    // PSG in (clk_cpu domain, held 256 clk_cpu after each toggle)
    input  wire [15:0] ym_sample,
    input  wire        ym_tog,
    // DAC out (held 512 clk_32 after each toggle)
    output reg  [15:0] out_l,
    output reg  [15:0] out_r,
    output reg         out_tog
`ifdef DSP_ENABLE
    // DSP SSI word link (dsp56_top slot interface, word level). Two slots (L, R) per crossbar sample
    // tick; at each slot boundary: TX side = start of the next slot (tx_frame = slot 0), RX side = word of the ended slot.
    , output reg       ssi_slot_stb, output reg ssi_tx_frame, output reg ssi_rx_frame, output reg ssi_rx_en,
    output reg  [15:0] ssi_rx_data,
    input  wire [15:0] ssi_tx_data,
    input  wire        ssi_tx_drv,
    // DSP Port C handshake pins (falcon_dsp): PC4 pulse = "send the next DMA-play word" (DMA play -> DSP RX handshake,
    // $8932 bits 6:4 = 000); PC5 = DSP-xmit data valid (DSP TX -> DMA record handshake; record is a stub here, unused)
    input  wire        ssi_hs_req,
    input  wire        ssi_pc5
`endif
);
    // ---------------- registers ----------------
    reg [7:0]  r8900, r8901;
    reg [23:0] p_start, p_end, c_start, c_end;      // play / record frame start, end
    reg [7:0]  r8920, r8921;
    reg [15:0] mw;                                  // $8924 microwire mask (Falcon: NOT, then back)
    reg [4:0]  mw_cnt;
    reg [15:0] xsrc, xdst, xdiv, x8936, x8938, xatt, xstat, x893e, xgpd, xgpo;
    // engine
    reg [23:1] p_cur, p_endl, c_cur;
    reg        p_run, p_loop, c_run;
    reg [5:0]  wrap;                                // loop restart: line idle for 64 clk_32
    // FIFO
    reg [15:0] fifo [0:15];
    reg [3:0]  f_wp, f_rp;
    reg [4:0]  f_cnt;
    wire       f_empty = (f_cnt == 5'd0);
    wire [15:0] f_head = fifo[f_rp];

    wire       psel = r8901[7] == 1'b0;             // 0 = play registers selected

    // ---- register cycle ----
    localparam R_IDLE = 2'd0, R_WAIT = 2'd1, R_DO = 2'd2;
    reg [1:0] r_st;
    reg [2:0] r_cnt;
    wire [15:0] ra = {8'h89, 1'b0, a, 1'b0};

    // read mux (combinational, sampled in R_DO)
    reg [15:0] rd;
    always @(*) begin
        rd = 16'h0000;
        case (ra)
            16'h8900: rd = {r8900, r8901};
            16'h8902: rd = {8'h00, psel ? p_start[23:16] : c_start[23:16]};
            16'h8904: rd = {8'h00, psel ? p_start[15:8]  : c_start[15:8]};
            16'h8906: rd = {8'h00, psel ? p_start[7:0]   : c_start[7:0]};
            16'h8908: rd = {8'h00, psel ? p_cur[23:16]   : c_cur[23:16]};
            16'h890A: rd = {8'h00, psel ? p_cur[15:8]    : c_cur[15:8]};
            16'h890C: rd = {8'h00, psel ? {p_cur[7:1], 1'b0} : {c_cur[7:1], 1'b0}};
            16'h890E: rd = {8'h00, psel ? p_end[23:16]   : c_end[23:16]};
            16'h8910: rd = {8'h00, psel ? p_end[15:8]    : c_end[15:8]};
            16'h8912: rd = {8'h00, psel ? p_end[7:0]     : c_end[7:0]};
            16'h8920: rd = {r8920, r8921};
            16'h8922: rd = 16'h0000;
            16'h8924: rd = mw;
            16'h8930: rd = xsrc;
            16'h8932: rd = xdst;
            16'h8934: rd = xdiv;
            16'h8936: rd = x8936;
            16'h8938: rd = x8938;
            16'h893A: rd = xatt;
            16'h893C: rd = xstat;
            16'h893E: rd = x893e;
            16'h8940: rd = xgpd;
            16'h8942: rd = xgpo;
            default:  rd = 16'h0000;
        endcase
    end

    reg        wr_go = 1'b0;   // one clock: do the write
    reg [15:0] wd;
    reg        wu, wl;
    always @(posedge clk) begin
        wr_go <= 1'b0;
        if (reset) begin
            r_st <= R_IDLE; done <= 1'b0; rdata <= 16'h0000;
        end else case (r_st)
            R_IDLE: if (sel && !done) begin r_cnt <= 3'd0; r_st <= R_WAIT; end
                    else if (!sel) done <= 1'b0;
            R_WAIT: if (!sel) r_st <= R_IDLE;
                    else begin r_cnt <= r_cnt + 3'd1; if (r_cnt == 3'd3) r_st <= R_DO; end
            R_DO: begin
                rdata <= rd;
                wr_go <= !rw; wd <= wdata; wu <= uds; wl <= lds;
                done <= 1'b1; r_st <= R_IDLE;
            end
            default: r_st <= R_IDLE;
        endcase
    end
    // the write itself happens one clock after R_DO (wr_go), with the latched lanes
    wire w_hi = wr_go && wu, w_lo = wr_go && wl;
    reg [15:0] wa;
    wire xdst_wr = (w_hi || w_lo) && wa == 16'h8932;     // any $FF8932/3 write restarts the handshake state
    always @(posedge clk) if (r_st == R_DO) wa <= ra;

    // ---- sample clock ----
    wire [3:0] div = xdiv[3:0];                      // $8935 internal divider (0 = STe compatible rates)
    wire [1:0] pclk = xsrc[2:1];                     // DMA playback clock: 00 25.175, 01 ext, 10 32 MHz
    reg  [19:0] inc;
    always @(*) begin
        inc = 20'd0;
        if (div == 4'd0) begin
            // Real Falcon STE-compatible rates, clocked from 25.175 MHz (not the STE/TT 8 MHz table).
            // Atari Compendium (Devconnect / Soundcmd SETPRESCALE): prescale 0 selects the STe/TT030
            // compatible prescaler; 6.258 kHz is not supported and mutes the sound system (dac_mute).
            // Paula 2.2: F030 in STE mode is 12.3 / 24.6 / 49.2 kHz vs STE 12.5 / 25 / 50 and TT 12.6 /
            // 25.1 / 50.3, i.e. 25.175 MHz / 256 / 8, 4, 2. Same inc values as Falcon divider 7, 3, 1.
            // Hatari Crossbar_DetectSampleRate still returns Ste_SampleRates 6258/12517/25033/50066
            // when int_freq_divider==0; this is a deliberate difference so Paula pitch matches a Falcon.
            case (r8921[1:0])
                2'd0: inc = 20'd51558;   // 6146 Hz = 25.175 MHz / 4096 if it ran; DAC is muted
                2'd1: inc = 20'd103117;  // 12292 Hz = 25.175 MHz / 256 / 8
                2'd2: inc = 20'd206234;  // 24585 Hz = 25.175 MHz / 256 / 4
                2'd3: inc = 20'd412467;  // 49170 Hz = 25.175 MHz / 256 / 2
            endcase
        end else if (pclk == 2'b00) begin           // 25.175 MHz / 256 / (div+1)
            case (div)
                4'd1: inc = 20'd412467; 4'd2: inc = 20'd274978; 4'd3: inc = 20'd206234; 4'd4: inc = 20'd164987;
                4'd5: inc = 20'd137489; 4'd6: inc = 20'd117848; 4'd7: inc = 20'd103117; 4'd8: inc = 20'd91659;
                4'd9: inc = 20'd82493;  4'd10: inc = 20'd74994; 4'd11: inc = 20'd68745; 4'd12: inc = 20'd63456;
                4'd13: inc = 20'd58924; 4'd14: inc = 20'd54996; default: inc = 20'd51558;
            endcase
        end else if (pclk == 2'b10) begin           // 32 MHz / 256 / (div+1)
            case (div)
                4'd1: inc = 20'd524288; 4'd2: inc = 20'd349525; 4'd3: inc = 20'd262144; 4'd4: inc = 20'd209715;
                4'd5: inc = 20'd174763; 4'd6: inc = 20'd149797; 4'd7: inc = 20'd131072; 4'd8: inc = 20'd116508;
                4'd9: inc = 20'd104858; 4'd10: inc = 20'd95325; 4'd11: inc = 20'd87381; 4'd12: inc = 20'd80660;
                4'd13: inc = 20'd74898; 4'd14: inc = 20'd69905; default: inc = 20'd65536;
            endcase
        end                                          // external clock: not connected, no samples
    end
    reg [19:0] inc_r = 20'd0;
    reg [28:0] nco = 29'd0;
    reg        tick = 1'b0;
    reg        nco_msb = 1'b0;
    reg        half_tick = 1'b0;
    always @(posedge clk) begin
        inc_r     <= reset ? 20'd0 : inc;
        nco       <= reset ? 29'd0 : {1'b0, nco[27:0]} + {9'd0, inc_r};
        tick      <= !reset && nco[28];
        nco_msb   <= !reset && nco[27];
        half_tick <= !reset && nco[27] && !nco_msb && !nco[28];
    end
    // Hatari Crossbar_Recalculate_Clocks_Cycles: these settings mute the whole DAC output (PSG included)
    wire dac_mute = (div == 4'd0 && r8921[1:0] == 2'd0) || div == 4'd6 || div == 4'd8 || div == 4'd10 ||
                    div >= 4'd12;

    // ---- registers + engine (one block: $8901 bit 0 is written by both) ----
    localparam F_IDLE = 2'd0, F_WAIT = 2'd1, F_DROP = 2'd2;
    reg [1:0] f_st;
    reg       f_stale;        // a read in flight across a CPU start/stop: drop its word
    reg       pop = 1'b0;     // from the consumer
    reg       p_end_ev;       // frame end reached (fetch side)
    wire      fetch_ok = p_run && f_cnt <= 5'd12 && p_cur < p_endl;
    always @(posedge clk) begin
        if (reset) begin
            r8900 <= 8'h05; r8901 <= 8'h00;
            p_start <= 24'hFFFFFE; p_end <= 24'hFFFFFE; c_start <= 24'hFFFFFE; c_end <= 24'hFFFFFE;
            r8920 <= 8'h00; r8921 <= 8'h03;          // Hatari reset: 1 track, 8-bit stereo, 50 kHz
            mw <= 16'h0000; mw_cnt <= 5'd0;
            xsrc <= 16'h0000; xdst <= 16'h0000; xdiv <= 16'h0000;
            x8936 <= 16'h0003;                       // $8937 = 3: adder takes ADC and crossbar
            x8938 <= 16'h0300;                       // $8938 = 3: ADC L and R from the PSG, $8939 gain 0
            xatt <= 16'h0000; xstat <= 16'h2401; x893e <= 16'h0000; xgpd <= 16'h0000; xgpo <= 16'h0000;
            p_run <= 1'b0; p_loop <= 1'b0; c_run <= 1'b0; wrap <= 6'd0;
            p_cur <= 23'd0; p_endl <= 23'd0; c_cur <= 23'd0;
            f_st <= F_IDLE; m_req <= 1'b0; m_a <= 23'd0; f_stale <= 1'b0;
            f_wp <= 4'd0; f_rp <= 4'd0; f_cnt <= 5'd0;
        end else begin
            if (wrap != 6'd0) wrap <= wrap - 6'd1;
            if (mw_cnt != 5'd0) begin mw_cnt <= mw_cnt - 5'd1; if (mw_cnt == 5'd1) mw <= ~mw; end

            // FIFO pop (consumer) and push (fetch) bookkeeping
            if (pop) f_rp <= f_rp + 4'd1;

            // ---- fetch ----
            case (f_st)
                F_IDLE: if (p_run && p_cur >= p_endl) begin
                            // end of frame (also an empty / illegal frame)
                            if (p_loop) begin
                                p_cur <= p_start[23:1]; p_endl <= p_end[23:1]; wrap <= 6'd63;
                            end else begin
                                p_run <= 1'b0; r8901[0] <= 1'b0;
                            end
                        end else if (fetch_ok && !m_ack) begin
                            m_req <= 1'b1; m_a <= p_cur; f_st <= F_WAIT;
                        end
                F_WAIT: if (m_ack) begin
                            m_req <= 1'b0; f_st <= F_DROP;
                            if (p_run && !f_stale) begin
                                fifo[f_wp] <= m_q; f_wp <= f_wp + 4'd1;
                                p_cur <= p_cur + 23'd1;
                            end
                        end
                F_DROP: if (!m_ack) begin f_st <= F_IDLE; f_stale <= 1'b0; end
                default: f_st <= F_IDLE;
            endcase
            f_cnt <= f_cnt + ((f_st == F_WAIT && m_ack && p_run && !f_stale) ? 5'd1 : 5'd0) - (pop ? 5'd1 : 5'd0);

            // ---- CPU writes ----
            if (w_hi) case (wa)
                16'h8900: r8900 <= wd[15:8];
                16'h8920: r8920 <= wd[15:8];
                16'h8924: begin mw[15:8] <= ~wd[15:8]; mw_cnt <= 5'd16; end
                16'h8930: xsrc[15:8] <= wd[15:8];
                16'h8932: xdst[15:8] <= wd[15:8];
                16'h8934: xdiv[15:8] <= wd[15:8];
                16'h8936: x8936[15:8] <= wd[15:8];
                16'h8938: x8938[15:8] <= wd[15:8];
                16'h893A: xatt[15:8] <= wd[15:8];
                16'h893C: xstat[15:8] <= wd[15:8];
                16'h893E: x893e[15:8] <= wd[15:8];
                16'h8940: xgpd[15:8] <= wd[15:8];
                16'h8942: xgpo[15:8] <= wd[15:8];
                default: ;
            endcase
            if (w_lo) case (wa)
                16'h8900: begin
                    r8901 <= wd[7:0];
                    if (f_st == F_WAIT && (wd[0] != p_run)) f_stale <= 1'b1;
                    // play: start only from idle (loop bit latched now), stop at once
                    if (wd[0] && !p_run) begin
                        p_run <= 1'b1; p_loop <= wd[1];
                        p_cur <= p_start[23:1]; p_endl <= p_end[23:1];
                        f_wp <= 4'd0; f_rp <= 4'd0; f_cnt <= 5'd0;
                    end else if (!wd[0] && p_run) begin
                        p_run <= 1'b0; p_loop <= 1'b0;
                        f_wp <= 4'd0; f_rp <= 4'd0; f_cnt <= 5'd0;
                    end
                    // record: stub (no source), runs until stopped; counter stays at the frame start
                    if (wd[4] && !c_run) begin c_run <= 1'b1; c_cur <= c_start[23:1]; end
                    else if (!wd[4] && c_run) c_run <= 1'b0;
                end
                16'h8902: if (psel) p_start[23:16] <= wd[7:0]; else c_start[23:16] <= wd[7:0];
                16'h8904: if (psel) p_start[15:8]  <= wd[7:0]; else c_start[15:8]  <= wd[7:0];
                16'h8906: if (psel) p_start[7:0]   <= {wd[7:1], 1'b0}; else c_start[7:0] <= {wd[7:1], 1'b0};
                16'h890E: if (psel) p_end[23:16]   <= wd[7:0]; else c_end[23:16]   <= wd[7:0];
                16'h8910: if (psel) p_end[15:8]    <= wd[7:0]; else c_end[15:8]    <= wd[7:0];
                16'h8912: if (psel) p_end[7:0]     <= {wd[7:1], 1'b0}; else c_end[7:0] <= {wd[7:1], 1'b0};
                16'h8920: r8921 <= wd[7:0];
                16'h8924: begin mw[7:0] <= ~wd[7:0]; mw_cnt <= 5'd16; end
                16'h8930: xsrc[7:0] <= wd[7:0];
                16'h8932: xdst[7:0] <= wd[7:0];
                16'h8934: xdiv[7:0] <= wd[7:0];
                16'h8936: x8936[7:0] <= wd[7:0];
                16'h8938: x8938[7:0] <= wd[7:0];
                16'h893A: xatt[7:0] <= wd[7:0];
                16'h893C: xstat[7:0] <= wd[7:0];
                16'h893E: x893e[7:0] <= wd[7:0];
                16'h8940: xgpd[7:0] <= wd[7:0];
                16'h8942: xgpo[7:0] <= wd[7:0];
                default: ;
            endcase
        end
    end

    // SNDINT / SOUNDINT: low while the selected channel's frame is active (Hatari Crossbar_Update_DMA_Sound_Line)
    wire p_act = p_run && wrap == 6'd0;
    assign sndint   = !((p_act && r8900[0]) || (c_run && r8900[1]));
    assign soundint = !((p_act && r8900[2]) || (c_run && r8900[3]));

    // ---------------- consumer: one frame (all tracks) per sample tick ----------------
    wire [2:0] ntrk  = {1'b0, r8920[1:0]} + 3'd1;
    wire       is16  = r8921[6];
    wire       mono  = r8921[7] && !is16;
    wire [3:0] nunit = mono ? 4'd1 : {ntrk, 1'b0};
    wire [2:0] mon2  = {r8920[5:4], 1'b0};           // monitored track: units mon2 (L) and mon2+1 (R)
    reg        c_busy = 1'b0, bsel = 1'b0;
    reg [3:0]  u = 4'd0;
`ifdef DSP_ENABLE
    // DMA play -> DSP RX handshake (Hatari crossbar.c Crossbar_DmaPlayInHandShakeMode; Atari Falcon "DMA play -> DSP with
    // handshake" = $8932 bits 6:4 == 000). The DSP's PC4 write (PCDDR4=1, PCD4 0->1, i.e. ssi_hs_req) asks for ONE
    // crossbar word; the crossbar then moves one DMA frame (L+R) into the DSP RX register pair, one slot (word) per
    // request pair. Before the first PC4 pulse the link free-runs on the sample clock (non-handshake); a $8932 write
    // returns to that state. The request is a flag (a second PC4 before service is not counted, as in Hatari).
    // hs_have = a DMA frame (dl/dr) is loaded and waiting; hs_ph = next word is R (0 = L); hs_req = pending PC4 request.
    reg        hs_on = 1'b0, hs_req = 1'b0, hs_ph = 1'b0, hs_have = 1'b0;
    wire       hs_act = hs_on && (xdst[6:4] == 3'b000);
    wire       tick_c = hs_act ? (p_run && !hs_have) : tick;      // consumer start: one frame per handshake pair, else per tick
    wire       fr_done = c_busy && !pop && !f_empty && (u + 4'd1 == nunit) && !reset;   // the cycle c_busy falls
`else
    wire       tick_c = tick;
`endif
    reg signed [15:0] dl, dr;
    wire [7:0] byte_v = bsel ? f_head[7:0] : f_head[15:8];
    wire signed [15:0] v16 = is16 ? f_head : {{8{byte_v[7]}}, byte_v};         // unscaled for DSP RX; DAC applies x64 below
    always @(posedge clk) begin
        pop <= 1'b0;
        if (reset || (!p_run && f_empty && !pop)) begin
            c_busy <= 1'b0; bsel <= 1'b0; u <= 4'd0;
            if (reset || !c_busy) begin dl <= 16'sd0; dr <= 16'sd0; end
        end else if (!c_busy) begin
            if (tick_c) begin c_busy <= 1'b1; u <= 4'd0; end
        end else if (!pop && !f_empty) begin
            if (mono) begin dl <= v16; dr <= v16; end
            else if (u == {1'b0, mon2})        dl <= v16;
            else if (u == {1'b0, mon2} + 4'd1) dr <= v16;
            if (is16 || bsel) pop <= 1'b1;
            if (!is16) bsel <= ~bsel;
            u <= u + 4'd1;
            if (u + 4'd1 == nunit) c_busy <= 1'b0;
        end
    end

    // ---------------- DAC mix, 62.5 kHz (every 512 clk_32) ----------------
    reg [2:0]  yts = 3'd0;
    reg signed [15:0] ym = 16'sd0;
    always @(posedge clk) begin
        yts <= {yts[1:0], ym_tog};
        if (yts[2] ^ yts[1]) ym <= ym_sample;
    end
    reg [8:0] mcnt;
    reg signed [32:0] gl_p, gr_p;                    // PSG x ADC gain
    reg signed [18:0] adc_l, adc_r;                  // ADC output (PSG or silent microphone)
    reg signed [19:0] sum_l, sum_r;
    reg signed [36:0] pl, pr;
    reg [15:0] g_l, g_r, att_l, att_r;
    function [15:0] atten; input [3:0] i;             // Hatari Crossbar_DAC_volume_table (-1.5 dB steps)
        case (i)
            4'd0: atten = 16'd65535; 4'd1: atten = 16'd55142; 4'd2: atten = 16'd46396; 4'd3: atten = 16'd39037;
            4'd4: atten = 16'd32846; 4'd5: atten = 16'd27636; 4'd6: atten = 16'd23253; 4'd7: atten = 16'd19565;
            4'd8: atten = 16'd16462; 4'd9: atten = 16'd13851; 4'd10: atten = 16'd11654; 4'd11: atten = 16'd9806;
            4'd12: atten = 16'd8250; 4'd13: atten = 16'd6942; 4'd14: atten = 16'd5841; default: atten = 16'd4915;
        endcase
    endfunction
    function [15:0] gain; input [3:0] i;              // Hatari Crossbar_ADC_volume_table (+1.5 dB steps, x4/65536)
        case (i)
            4'd0: gain = 16'd3276;  4'd1: gain = 16'd3894;  4'd2: gain = 16'd4628;  4'd3: gain = 16'd5500;
            4'd4: gain = 16'd6537;  4'd5: gain = 16'd7769;  4'd6: gain = 16'd9234;  4'd7: gain = 16'd10975;
            4'd8: gain = 16'd13043; 4'd9: gain = 16'd15502; 4'd10: gain = 16'd18424; 4'd11: gain = 16'd21897;
            4'd12: gain = 16'd26025; 4'd13: gain = 16'd30931; 4'd14: gain = 16'd36761; default: gain = 16'd43691;
        endcase
    endfunction
    function [15:0] sat; input signed [20:0] v;
        sat = (v > 21'sd32767) ? 16'h7FFF : (v < -21'sd32768) ? 16'h8000 : v[15:0];
    endfunction
    // crossbar -> DAC source ($8932 bits 14:13): 00 DMA play, 11 ADC, 01 DSP / 10 external (not present)
    wire signed [15:0] dac_dl = is16 ? dl : {dl[9:0], 6'd0};     // 8-bit x 64 on DAC path only (Hatari crossbar.c)
    wire signed [15:0] dac_dr = is16 ? dr : {dr[9:0], 6'd0};
`ifdef DSP_ENABLE
    // DSP receive source = $FF8932 bits 6:5 (00 DMA play, 01 DSP TX (loop), 10 external = 0, 11 ADC); the DAC takes the
    // DSP TX words when $8932 bits 14:13 = 01. Slot boundary 0 at the sample tick, boundary 1 at half_tick (exact 50/50
    // midpoint of the sample NCO period, ~10.17 us each at 49.17 kHz; PC4 handshake: see hs_* above).
    reg signed [15:0] dsp_l = 16'sd0, dsp_r = 16'sd0; reg ss_slot = 1'b1, ss_run = 1'b0;
    wire slot1_stb = half_tick && ss_run && (ss_slot == 1'b0);
    reg [15:0] hs_shf = 16'h0000;                                        // 32 MHz handshake 2-bit left-shift state (Hatari save_special_transfer)
    wire [15:0] rx_l = (xdst[6:5] == 2'b00) ? dl : (xdst[6:5] == 2'b01) ? dsp_l : (xdst[6:5] == 2'b11) ? adc_l[18:3] : 16'h0;
    wire [15:0] rx_r = (xdst[6:5] == 2'b00) ? dr : (xdst[6:5] == 2'b01) ? dsp_r : (xdst[6:5] == 2'b11) ? adc_r[18:3] : 16'h0;
    wire [15:0] hs_raw  = hs_ph ? dr : dl;
    wire [15:0] hs_word = (pclk == 2'b10) ? {hs_shf[13:0], hs_raw[15:14]} : hs_raw;
    wire hs_go = hs_act && hs_req && hs_have && p_run;                 // deliver one word at this slot boundary
    always @(posedge clk) begin                                          // handshake state
        if (reset || xdst_wr) begin hs_on <= 1'b0; hs_req <= 1'b0; hs_ph <= 1'b0; hs_have <= 1'b0; hs_shf <= 16'h0000; end
        else begin
            if (!p_run) begin hs_have <= 1'b0; hs_shf <= 16'h0000; end
            else if (hs_act && fr_done) hs_have <= 1'b1;
            if ((tick || slot1_stb) && ss_run && hs_go) begin
                hs_req <= 1'b0; hs_ph <= !hs_ph; if (hs_ph) hs_have <= 1'b0;
                hs_shf <= hs_raw;
            end
            if (ssi_hs_req) begin hs_on <= 1'b1; hs_req <= 1'b1; end   // last: a PC4 pulse at a delivery stays pending
        end
    end
    always @(posedge clk) begin
        ssi_slot_stb <= 1'b0;
        if (reset) begin ss_slot <= 1'b1; ss_run <= 1'b0; ssi_rx_en <= 1'b0; ssi_tx_frame <= 1'b0; ssi_rx_frame <= 1'b0;
                         ssi_rx_data <= 16'h0; dsp_l <= 16'sd0; dsp_r <= 16'sd0; end
        else if (tick || slot1_stb) begin
            if (ss_run) begin       // the slot that ends now: DSP TX word in, crossbar word to the DSP RX
                if (ss_slot == 1'b0) begin if (ssi_tx_drv) dsp_l <= ssi_tx_data; end
                else begin if (ssi_tx_drv) dsp_r <= ssi_tx_data; end
                if (hs_act) begin   // handshake: a word only when the DSP asked (PC4) and a DMA frame is ready
                    ssi_rx_data <= hs_word; ssi_rx_frame <= !hs_ph; ssi_rx_en <= hs_go;
                end else begin
                    ssi_rx_data <= (ss_slot == 1'b0) ? rx_l : rx_r;
                    ssi_rx_frame <= (ss_slot == 1'b0); ssi_rx_en <= 1'b1;
                end
            end
            ss_run <= 1'b1; ss_slot <= !ss_slot; ssi_tx_frame <= ss_slot; ssi_slot_stb <= 1'b1;
        end
    end
    wire signed [18:0] xs_l = (xdst[14:13] == 2'b00) ? {{3{dac_dl[15]}}, dac_dl} : (xdst[14:13] == 2'b11) ? adc_l : (xdst[14:13] == 2'b01) ? {{3{dsp_l[15]}}, dsp_l} : 19'sd0;
    wire signed [18:0] xs_r = (xdst[14:13] == 2'b00) ? {{3{dac_dr[15]}}, dac_dr} : (xdst[14:13] == 2'b11) ? adc_r : (xdst[14:13] == 2'b01) ? {{3{dsp_r[15]}}, dsp_r} : 19'sd0;
`else
    wire signed [18:0] xs_l = (xdst[14:13] == 2'b00) ? {{3{dac_dl[15]}}, dac_dl} : (xdst[14:13] == 2'b11) ? adc_l : 19'sd0;
    wire signed [18:0] xs_r = (xdst[14:13] == 2'b00) ? {{3{dac_dr[15]}}, dac_dr} : (xdst[14:13] == 2'b11) ? adc_r : 19'sd0;
`endif
    always @(posedge clk) begin
        if (reset) begin
            mcnt <= 9'd0; out_l <= 16'h0000; out_r <= 16'h0000; out_tog <= 1'b0;
        end else begin
            mcnt <= mcnt + 9'd1;
            case (mcnt)
                9'd0: begin
                    g_l <= gain(x8938[7:4]); g_r <= gain(x8938[3:0]);      // $8939 LLLLRRRR
                    att_l <= atten(xatt[11:8]); att_r <= atten(xatt[7:4]);  // $893A ....LLLL RRRR....
                end
                9'd1: begin gl_p <= ym * $signed({1'b0, g_l}); gr_p <= ym * $signed({1'b0, g_r}); end
                9'd2: begin                                              // $8938 bit 1 = left PSG, bit 0 = right PSG
                    adc_l <= x8938[9] ? gl_p[32:14] : 19'sd0;
                    adc_r <= x8938[8] ? gr_p[32:14] : 19'sd0;
                end
                9'd3: begin                                              // adder ($8937): bit 0 ADC, bit 1 crossbar
                    sum_l <= (x8936[0] ? {adc_l[18], adc_l} : 20'sd0) + (x8936[1] ? {xs_l[18], xs_l} : 20'sd0);
                    sum_r <= (x8936[0] ? {adc_r[18], adc_r} : 20'sd0) + (x8936[1] ? {xs_r[18], xs_r} : 20'sd0);
                end
                9'd4: begin pl <= sum_l * $signed({1'b0, att_l}); pr <= sum_r * $signed({1'b0, att_r}); end
                9'd5: begin
                    // Hatari Crossbar_GenerateSamples: a muted DAC outputs 0 (PSG included)
                    out_l <= dac_mute ? 16'h0000 : sat(pl[36:16]);
                    out_r <= dac_mute ? 16'h0000 : sat(pr[36:16]);
                    out_tog <= ~out_tog;
                end
                default: ;
            endcase
        end
    end
endmodule
