// falcon_dmasnd.v - DMA1: Falcon030 DMA sound ($FF8900-$FF8913, $FF8920-$FF8925) and the sound
//                   crossbar / codec registers ($FF8930-$FF8943), with the DAC mix for HDMI,
//                   DMA record ($FF8901 b4/b5/b7, $FF8932 b2:1, $FF8936) and digital ADC test tone.
//
// FalconFPGA, Falcon030_rtl. Copyright (C) 2026 FalconFPGA project (dave-1024).
// SPDX-License-Identifier: GPL-3.0-or-later
//
// Behaviour follows Hatari src/falcon/crossbar.c + src/ioMemTabFalcon.c (register meaning, reset
// values, play/record select, loop latch, SNDINT/SOUNDINT, STe and Falcon sample rates, DAC volume
// table) and the Atari Falcon030 hardware/XBIOS docs; design notes in Falcon030_rtl/docs/DMA_SOUND_PLAN.md.
// Clock domain: clk_32 only. The register port is a clk_cpu io_ext cycle like the blitter: sel is a
// level from falcon_bus (clk_cpu registers), we wait 4 clk_32 so io_wdata has settled, do the access
// once, raise done and hold it until sel drops. Memory: word reads (DMA play) and writes (DMA record)
// on the floppy-DMA arbiter port (shared with falcon_fdc through a small owner mux in falcon_soc),
// 16-word play prefetch FIFO and 16-word record write FIFO.
// Implemented: DMA play (1-4 tracks, 8-bit mono, 8-bit stereo, 16-bit stereo, monitored track to the
// DAC), DMA record (1-4 tracks, 8-bit mono, 8-bit stereo, 16-bit stereo, loop & one-shot, ADC/DMA-play/
// DSP sources), end-of-frame clears $8901 bit 0 (play) / bit 4 (record), SNDINT (MFP GPIP7) / SOUNDINT
// (MFP TAI) per $8900. Crossbar DAC source DMA play, DSP or ADC, adder $8937, ADC input select $8938
// (PSG vs microphone/external digital test tone: 500 Hz / 1 kHz, swappable via F12 OSD), ADC gain $8939,
// DAC attenuation $893A, CODEC clip status $893C (Sndstatus) + $8937 bit 3 reset, DAC mute rules.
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
    // memory (4-phase: req held until ack, ack held until req low; m_we=0 read, m_we=1 write)
    output reg         m_req,
    output reg         m_we,
    output reg  [23:1] m_a,
    output reg  [15:0] m_d,
    input  wire        m_ack,
    input  wire [15:0] m_q,
    // interrupt lines, 1 = idle (Hatari CROSSBAR_SOUNDINT_STATE_HIGH)
    output wire        sndint,         // MFP GPIP7
    output wire        soundint,       // MFP timer A input
    // PSG in (clk_cpu domain, held 256 clk_cpu after each toggle)
    input  wire [15:0] ym_sample,
    input  wire        ym_tog,
    // F12 OSD option "I": swap digital ADC test-tone channels (0: L=500Hz/R=1kHz, 1: L=1kHz/R=500Hz)
    input  wire        aud_swap,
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
    // $8932 bits 6:4 = 000); PC5 = DSP-xmit data valid (DSP TX -> DMA record handshake)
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
    reg [23:1] p_cur, p_endl, c_cur, c_endl;
    reg        p_run, p_loop, c_run, c_loop;
    reg [5:0]  wrap, c_wrap;                        // loop restart: line idle for 64 clk_32
    // Play prefetch FIFO
    reg [15:0] fifo [0:15];
    reg [3:0]  f_wp, f_rp;
    reg [4:0]  f_cnt;
    wire       f_empty = (f_cnt == 5'd0);
    wire [15:0] f_head = fifo[f_rp];
    // Record write FIFO
    reg [15:0] rfifo [0:15];
    reg [3:0]  rf_wp, rf_rp;
    reg [4:0]  rf_cnt;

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

    // ---- sample clocks ----
    wire [3:0] div = xdiv[3:0];                      // $8935 internal divider (0 = STe compatible rates)
    wire [1:0] pclk = xsrc[2:1];                     // DMA playback clock: 00 25.175, 01 ext, 10 32 MHz
    reg  [19:0] inc_25, inc;
    always @(*) begin
        // 25.175 MHz CODEC/ADC/DMA table: exact Falcon rates = 25.175 MHz / 256 / (div+1)
        if (div == 4'd0) begin
            // Real Falcon STE-compatible rates, clocked from 25.175 MHz (not the STE/TT 8 MHz table).
            // 25.1 / 50.3, i.e. 25.175 MHz / 256 / 8, 4, 2. Same inc values as Falcon divider 7, 3, 1.
            // Hatari Crossbar_DetectSampleRate still returns Ste_SampleRates 6258/12517/25033/50066
            // when int_freq_divider==0; this is a deliberate difference so Paula pitch matches a Falcon.
            case (r8921[1:0])
                2'd0: inc_25 = 20'd51558;   // 6146 Hz = 25.175 MHz / 4096 if it ran; DAC is muted
                2'd1: inc_25 = 20'd103117;  // 12292 Hz = 25.175 MHz / 256 / 8
                2'd2: inc_25 = 20'd206234;  // 24585 Hz = 25.175 MHz / 256 / 4
                2'd3: inc_25 = 20'd412467;  // 49170 Hz = 25.175 MHz / 256 / 2
            endcase
        end else begin
            case (div)
                4'd1: inc_25 = 20'd412467; 4'd2: inc_25 = 20'd274978; 4'd3: inc_25 = 20'd206234; 4'd4: inc_25 = 20'd164987;
                4'd5: inc_25 = 20'd137489; 4'd6: inc_25 = 20'd117848; 4'd7: inc_25 = 20'd103117; 4'd8: inc_25 = 20'd91659;
                4'd9: inc_25 = 20'd82493;  4'd10: inc_25 = 20'd74994; 4'd11: inc_25 = 20'd68745; 4'd12: inc_25 = 20'd63456;
                4'd13: inc_25 = 20'd58924; 4'd14: inc_25 = 20'd54996; default: inc_25 = 20'd51558;
            endcase
        end

        inc = 20'd0;
        if (div == 4'd0 || pclk == 2'b00) begin
            inc = inc_25;
        end else if (pclk == 2'b10) begin           // 32 MHz / 256 / (div+1)
            case (div)
                4'd1: inc = 20'd524288; 4'd2: inc = 20'd349525; 4'd3: inc = 20'd262144; 4'd4: inc = 20'd209715;
                4'd5: inc = 20'd174763; 4'd6: inc = 20'd149797; 4'd7: inc = 20'd131072; 4'd8: inc = 20'd116508;
                4'd9: inc = 20'd104858; 4'd10: inc = 20'd95325; 4'd11: inc = 20'd87381; 4'd12: inc = 20'd80660;
                4'd13: inc = 20'd74898; 4'd14: inc = 20'd69905; default: inc = 20'd65536;
            endcase
        end                                          // external clock: not connected, no samples
    end
    reg [19:0] inc_r = 20'd0, inc_25_r = 20'd0;
    reg [28:0] nco = 29'd0, nco_25 = 29'd0;
    reg        tick = 1'b0, tick_25 = 1'b0;
    reg        nco_msb = 1'b0;
    reg        half_tick = 1'b0;
    always @(posedge clk) begin
        inc_r     <= reset ? 20'd0 : inc;
        inc_25_r  <= reset ? 20'd0 : inc_25;
        nco       <= reset ? 29'd0 : {1'b0, nco[27:0]} + {9'd0, inc_r};
        nco_25    <= reset ? 29'd0 : {1'b0, nco_25[27:0]} + {9'd0, inc_25_r};
        tick      <= !reset && nco[28];
        tick_25   <= !reset && nco_25[28];
        nco_msb   <= !reset && nco[27];
        half_tick <= !reset && nco[27] && !nco_msb && !nco[28];
    end
    // Hatari Crossbar_Recalculate_Clocks_Cycles: these settings mute the whole DAC output (PSG included)
    wire dac_mute = (div == 4'd0 && r8921[1:0] == 2'd0) || div == 4'd6 || div == 4'd8 || div == 4'd10 ||
                    div >= 4'd12;

    // ---- Digital ADC test-tone generator: exact 500.000 Hz & 1000.000 Hz sine waves ----
    // 32,000,000 Hz / 250 = 128,000 Hz; 128,000 / 256 = 500.000 Hz; 128,000 / 128 = 1000.000 Hz.
    // Peak amplitude = 16384 (-6 dBFS before ADC gain $8939: unclipped for gain 0..13, clips at gain 14..15).
    function [14:0] sin_q;
        input [5:0] idx;
        case (idx)
            6'd0: sin_q = 15'd201; 6'd1: sin_q = 15'd603; 6'd2: sin_q = 15'd1005; 6'd3: sin_q = 15'd1406;
            6'd4: sin_q = 15'd1806; 6'd5: sin_q = 15'd2205; 6'd6: sin_q = 15'd2603; 6'd7: sin_q = 15'd2999;
            6'd8: sin_q = 15'd3393; 6'd9: sin_q = 15'd3786; 6'd10: sin_q = 15'd4176; 6'd11: sin_q = 15'd4563;
            6'd12: sin_q = 15'd4948; 6'd13: sin_q = 15'd5330; 6'd14: sin_q = 15'd5708; 6'd15: sin_q = 15'd6084;
            6'd16: sin_q = 15'd6455; 6'd17: sin_q = 15'd6823; 6'd18: sin_q = 15'd7186; 6'd19: sin_q = 15'd7545;
            6'd20: sin_q = 15'd7900; 6'd21: sin_q = 15'd8250; 6'd22: sin_q = 15'd8595; 6'd23: sin_q = 15'd8935;
            6'd24: sin_q = 15'd9269; 6'd25: sin_q = 15'd9598; 6'd26: sin_q = 15'd9921; 6'd27: sin_q = 15'd10238;
            6'd28: sin_q = 15'd10549; 6'd29: sin_q = 15'd10853; 6'd30: sin_q = 15'd11151; 6'd31: sin_q = 15'd11442;
            6'd32: sin_q = 15'd11727; 6'd33: sin_q = 15'd12004; 6'd34: sin_q = 15'd12274; 6'd35: sin_q = 15'd12537;
            6'd36: sin_q = 15'd12792; 6'd37: sin_q = 15'd13039; 6'd38: sin_q = 15'd13279; 6'd39: sin_q = 15'd13510;
            6'd40: sin_q = 15'd13733; 6'd41: sin_q = 15'd13949; 6'd42: sin_q = 15'd14155; 6'd43: sin_q = 15'd14354;
            6'd44: sin_q = 15'd14543; 6'd45: sin_q = 15'd14724; 6'd46: sin_q = 15'd14896; 6'd47: sin_q = 15'd15059;
            6'd48: sin_q = 15'd15213; 6'd49: sin_q = 15'd15357; 6'd50: sin_q = 15'd15493; 6'd51: sin_q = 15'd15619;
            6'd52: sin_q = 15'd15736; 6'd53: sin_q = 15'd15843; 6'd54: sin_q = 15'd15941; 6'd55: sin_q = 15'd16029;
            6'd56: sin_q = 15'd16107; 6'd57: sin_q = 15'd16176; 6'd58: sin_q = 15'd16235; 6'd59: sin_q = 15'd16284;
            6'd60: sin_q = 15'd16324; 6'd61: sin_q = 15'd16353; 6'd62: sin_q = 15'd16373; 6'd63: sin_q = 15'd16383;
        endcase
    endfunction
    function signed [15:0] sin_full;
        input [7:0] ph;
        reg [14:0] mag;
        begin
            mag = ph[6] ? sin_q(6'd63 - ph[5:0]) : sin_q(ph[5:0]);
            sin_full = ph[7] ? -$signed({1'b0, mag}) : $signed({1'b0, mag});
        end
    endfunction
    reg [7:0]         tone_div = 8'd0;
    reg [7:0]         tone_ph  = 8'd0;
    reg signed [15:0] tone_500 = 16'sd0, tone_1k = 16'sd0;
    always @(posedge clk) begin
        if (reset) begin
            tone_div <= 8'd0; tone_ph <= 8'd0;
            tone_500 <= 16'sd0; tone_1k <= 16'sd0;
        end else if (tone_div == 8'd249) begin
            tone_div <= 8'd0;
            tone_ph  <= tone_ph + 8'd1;
            tone_500 <= sin_full(tone_ph);
            tone_1k  <= sin_full({tone_ph[6:0], 1'b0});
        end else begin
            tone_div <= tone_div + 8'd1;
        end
    end
    wire signed [15:0] tone_l = aud_swap ? tone_1k : tone_500;
    wire signed [15:0] tone_r = aud_swap ? tone_500 : tone_1k;

    // ---- shared mode wires ----
    wire [2:0] ntrk  = {1'b0, r8920[1:0]} + 3'd1;
    wire [2:0] rntrk = {1'b0, x8936[9:8]} + 3'd1;    // $8936 bits 1:0 = record tracks - 1
    wire       is16  = r8921[6];
    wire       mono  = r8921[7] && !is16;
    wire [3:0] nunit = mono ? 4'd1 : {ntrk, 1'b0};
    wire [2:0] mon2  = {r8920[5:4], 1'b0};           // monitored track: units mon2 (L) and mon2+1 (R)

    // Forward declarations for DAC/ADC/DSP signals used by record producer & clip status
    reg signed [15:0] adc_l = 16'sd0, adc_r = 16'sd0;
    reg               clip_l_ev = 1'b0, clip_r_ev = 1'b0;
    reg signed [15:0] dl = 16'sd0, dr = 16'sd0;
    wire signed [15:0] dac_dl = is16 ? dl : {dl[9:0], 6'd0};     // 8-bit x 64 on DAC path only (Hatari crossbar.c)
    wire signed [15:0] dac_dr = is16 ? dr : {dr[9:0], 6'd0};
`ifdef DSP_ENABLE
    reg signed [15:0] dsp_l = 16'sd0, dsp_r = 16'sd0;
    wire signed [15:0] r_src_l = (xdst[2:1] == 2'b11) ? adc_l : (xdst[2:1] == 2'b00) ? dac_dl : (xdst[2:1] == 2'b01) ? dsp_l : 16'sd0;
    wire signed [15:0] r_src_r = (xdst[2:1] == 2'b11) ? adc_r : (xdst[2:1] == 2'b00) ? dac_dr : (xdst[2:1] == 2'b01) ? dsp_r : 16'sd0;
`else
    wire signed [15:0] r_src_l = (xdst[2:1] == 2'b11) ? adc_l : (xdst[2:1] == 2'b00) ? dac_dl : 16'sd0;
    wire signed [15:0] r_src_r = (xdst[2:1] == 2'b11) ? adc_r : (xdst[2:1] == 2'b00) ? dac_dr : 16'sd0;
`endif
    wire rec_tick = (xdst[2:1] == 2'b11) ? tick_25 : tick;

    // ---- registers + DMA play/record memory engine ----
    localparam F_IDLE = 2'd0, F_WAIT = 2'd1, F_DROP = 2'd2;
    reg [1:0]  f_st;
    reg        f_is_rec;       // 0 = DMA play read in flight, 1 = DMA record write in flight
    reg        f_stale;        // a play read in flight across a CPU start/stop: drop its word
    reg        rf_stale;       // a record write in flight across a CPU start/stop: drop its pop
    reg        pop = 1'b0;     // play FIFO pop from consumer
    // Record producer state
    reg        r_busy, r_bsel;
    reg [2:0]  ru;
    reg [7:0]  r_hi;
    reg signed [15:0] rl_lat, rr_lat;
    wire [3:0] r_nwords = is16 ? {rntrk, 1'b0} : {1'b0, rntrk};
    wire       fetch_ok = p_run && f_cnt <= 5'd12 && p_cur < p_endl;
    wire       store_ok = c_run && rf_cnt != 5'd0 && c_cur < c_endl;
    wire       rf_pop   = (f_st == F_WAIT) && f_is_rec && m_ack && c_run && !rf_stale;
    wire       rf_push_mono = rec_tick && c_run && mono && r_bsel && (rf_cnt < 5'd16);
    wire       rf_push_st   = r_busy && c_run && (rf_cnt < 5'd16);
    wire       rf_push      = rf_push_mono || rf_push_st;
    wire [15:0] rf_wdata    = rf_push_mono ? {r_hi, r_src_l[15:8]} :
                              is16         ? ((ru == 3'd0) ? rl_lat : (ru == 3'd1) ? rr_lat : 16'h0000) :
                                             ((ru == 3'd0) ? {rl_lat[15:8], rr_lat[15:8]} : 16'h0000);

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
            p_run <= 1'b0; p_loop <= 1'b0; c_run <= 1'b0; c_loop <= 1'b0;
            wrap <= 6'd0; c_wrap <= 6'd0;
            p_cur <= 23'd0; p_endl <= 23'd0; c_cur <= 23'd0; c_endl <= 23'd0;
            f_st <= F_IDLE; f_is_rec <= 1'b0;
            m_req <= 1'b0; m_we <= 1'b0; m_a <= 23'd0; m_d <= 16'h0000;
            f_stale <= 1'b0; rf_stale <= 1'b0;
            f_wp <= 4'd0; f_rp <= 4'd0; f_cnt <= 5'd0;
            rf_wp <= 4'd0; rf_rp <= 4'd0; rf_cnt <= 5'd0;
            r_busy <= 1'b0; r_bsel <= 1'b0; ru <= 3'd0; r_hi <= 8'h00;
            rl_lat <= 16'sd0; rr_lat <= 16'sd0;
        end else begin
            if (wrap != 6'd0) wrap <= wrap - 6'd1;
            if (c_wrap != 6'd0) c_wrap <= c_wrap - 6'd1;
            if (mw_cnt != 5'd0) begin mw_cnt <= mw_cnt - 5'd1; if (mw_cnt == 5'd1) mw <= ~mw; end

            // CODEC ADC clipping status ($893C bits 8/9 -> Sndstatus bits 4/5)
            if (clip_l_ev) xstat[8] <= 1'b1;
            if (clip_r_ev) xstat[9] <= 1'b1;

            // Play FIFO pop (consumer)
            if (pop) f_rp <= f_rp + 4'd1;

            // Record producer -> rfifo push
            if (rec_tick && c_run) begin
                if (mono) begin
                    if (!r_bsel) begin
                        r_hi <= r_src_l[15:8];
                        r_bsel <= 1'b1;
                    end else begin
                        r_bsel <= 1'b0;
                    end
                end else begin
                    r_busy <= 1'b1;
                    ru <= 3'd0;
                    rl_lat <= r_src_l;
                    rr_lat <= r_src_r;
                end
            end
            if (rf_push) begin
                rfifo[rf_wp] <= rf_wdata;
                rf_wp <= rf_wp + 4'd1;
                if (rf_push_st) begin
                    ru <= ru + 3'd1;
                    if ({1'b0, ru} + 4'd1 == r_nwords) r_busy <= 1'b0;
                end
            end

            // ---- shared memory fetch (play) / store (record) ----
            case (f_st)
                F_IDLE: begin
                    // Frame-end checks for play and record (also empty / illegal frames)
                    if (p_run && p_cur >= p_endl) begin
                        if (p_loop) begin
                            p_cur <= p_start[23:1]; p_endl <= p_end[23:1]; wrap <= 6'd63;
                        end else begin
                            p_run <= 1'b0; r8901[0] <= 1'b0;
                        end
                    end
                    if (c_run && c_cur >= c_endl) begin
                        if (c_loop) begin
                            c_cur <= c_start[23:1]; c_endl <= c_end[23:1]; c_wrap <= 6'd63;
                        end else begin
                            c_run <= 1'b0; r8901[4] <= 1'b0;
                            rf_wp <= 4'd0; rf_rp <= 4'd0; rf_cnt <= 5'd0;
                            r_busy <= 1'b0; r_bsel <= 1'b0;
                        end
                    end else if (!m_ack) begin
                        // Priority: record write if rfifo >= half full, else play read if needed, else record write
                        if (store_ok && (rf_cnt >= 5'd8 || !fetch_ok)) begin
                            m_req <= 1'b1; m_we <= 1'b1; m_a <= c_cur; m_d <= rfifo[rf_rp];
                            f_is_rec <= 1'b1; f_st <= F_WAIT;
                        end else if (fetch_ok && !(p_run && p_cur >= p_endl)) begin
                            m_req <= 1'b1; m_we <= 1'b0; m_a <= p_cur;
                            f_is_rec <= 1'b0; f_st <= F_WAIT;
                        end
                    end
                end
                F_WAIT: if (m_ack) begin
                            m_req <= 1'b0; f_st <= F_DROP;
                            if (!f_is_rec) begin
                                if (p_run && !f_stale) begin
                                    fifo[f_wp] <= m_q; f_wp <= f_wp + 4'd1;
                                    p_cur <= p_cur + 23'd1;
                                end
                            end else begin
                                if (c_run && !rf_stale) begin
                                    rf_rp <= rf_rp + 4'd1;
                                    c_cur <= c_cur + 23'd1;
                                end
                            end
                        end
                F_DROP: if (!m_ack) begin f_st <= F_IDLE; f_stale <= 1'b0; rf_stale <= 1'b0; end
                default: f_st <= F_IDLE;
            endcase
            f_cnt <= f_cnt + ((f_st == F_WAIT && !f_is_rec && m_ack && p_run && !f_stale) ? 5'd1 : 5'd0) - (pop ? 5'd1 : 5'd0);
            if (!(f_st == F_IDLE && c_run && c_cur >= c_endl && !c_loop))
                rf_cnt <= rf_cnt + (rf_push ? 5'd1 : 5'd0) - (rf_pop ? 5'd1 : 5'd0);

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
                    if (f_st == F_WAIT && !f_is_rec && (wd[0] != p_run)) f_stale <= 1'b1;
                    if (f_st == F_WAIT &&  f_is_rec && (wd[4] != c_run)) rf_stale <= 1'b1;
                    // play: start only from idle (loop bit latched now), stop at once
                    if (wd[0] && !p_run) begin
                        p_run <= 1'b1; p_loop <= wd[1];
                        p_cur <= p_start[23:1]; p_endl <= p_end[23:1];
                        f_wp <= 4'd0; f_rp <= 4'd0; f_cnt <= 5'd0;
                    end else if (!wd[0] && p_run) begin
                        p_run <= 1'b0; p_loop <= 1'b0;
                        f_wp <= 4'd0; f_rp <= 4'd0; f_cnt <= 5'd0;
                    end
                    // record: start only from idle (loop bit latched now), stop at once
                    if (wd[4] && !c_run) begin
                        c_run <= 1'b1; c_loop <= wd[5];
                        c_cur <= c_start[23:1]; c_endl <= c_end[23:1];
                        rf_wp <= 4'd0; rf_rp <= 4'd0; rf_cnt <= 5'd0;
                        r_busy <= 1'b0; r_bsel <= 1'b0;
                    end else if (!wd[4] && c_run) begin
                        c_run <= 1'b0; c_loop <= 1'b0;
                        rf_wp <= 4'd0; rf_rp <= 4'd0; rf_cnt <= 5'd0;
                        r_busy <= 1'b0; r_bsel <= 1'b0;
                    end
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
                16'h8936: begin
                    x8936[7:0] <= wd[7:0];
                    if (wd[3]) xstat[9:4] <= 6'd0;    // Sndstatus(1) CODEC reset: clear clip & error bits
                end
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
    wire c_act = c_run && c_wrap == 6'd0;
    assign sndint   = !((p_act && r8900[0]) || (c_act && r8900[1]));
    assign soundint = !((p_act && r8900[2]) || (c_act && r8900[3]));

    // ---------------- play consumer: one frame (all tracks) per sample tick ----------------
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

    // ---------------- ADC & DAC mix, 62.5 kHz (every 512 clk_32) ----------------
    reg [2:0]  yts = 3'd0;
    reg signed [15:0] ym = 16'sd0;
    always @(posedge clk) begin
        yts <= {yts[1:0], ym_tog};
        if (yts[2] ^ yts[1]) ym <= ym_sample;
    end
    reg [8:0] mcnt;
    reg signed [32:0] gl_p, gr_p;                    // (PSG or test-tone) x ADC gain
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
`ifdef DSP_ENABLE
    // DSP receive source = $FF8932 bits 6:5 (00 DMA play, 01 DSP TX (loop), 10 external = 0, 11 ADC); the DAC takes the
    // DSP TX words when $8932 bits 14:13 = 01. Slot boundary 0 at the sample tick, boundary 1 at half_tick (exact 50/50
    // midpoint of the sample NCO period, ~10.17 us each at 49.17 kHz; PC4 handshake: see hs_* above).
    reg ss_slot = 1'b1, ss_run = 1'b0;
    wire slot1_stb = half_tick && ss_run && (ss_slot == 1'b0);
    reg [15:0] hs_shf = 16'h0000;                                        // 32 MHz handshake 2-bit left-shift state (Hatari save_special_transfer)
    wire [15:0] rx_l = (xdst[6:5] == 2'b00) ? dl : (xdst[6:5] == 2'b01) ? dsp_l : (xdst[6:5] == 2'b11) ? adc_l : 16'h0;
    wire [15:0] rx_r = (xdst[6:5] == 2'b00) ? dr : (xdst[6:5] == 2'b01) ? dsp_r : (xdst[6:5] == 2'b11) ? adc_r : 16'h0;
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
    wire signed [18:0] xs_l = (xdst[14:13] == 2'b00) ? {{3{dac_dl[15]}}, dac_dl} : (xdst[14:13] == 2'b11) ? {{3{adc_l[15]}}, adc_l} : (xdst[14:13] == 2'b01) ? {{3{dsp_l[15]}}, dsp_l} : 19'sd0;
    wire signed [18:0] xs_r = (xdst[14:13] == 2'b00) ? {{3{dac_dr[15]}}, dac_dr} : (xdst[14:13] == 2'b11) ? {{3{adc_r[15]}}, adc_r} : (xdst[14:13] == 2'b01) ? {{3{dsp_r[15]}}, dsp_r} : 19'sd0;
`else
    wire signed [18:0] xs_l = (xdst[14:13] == 2'b00) ? {{3{dac_dl[15]}}, dac_dl} : (xdst[14:13] == 2'b11) ? {{3{adc_l[15]}}, adc_l} : 19'sd0;
    wire signed [18:0] xs_r = (xdst[14:13] == 2'b00) ? {{3{dac_dr[15]}}, dac_dr} : (xdst[14:13] == 2'b11) ? {{3{adc_r[15]}}, adc_r} : 19'sd0;
`endif
    wire signed [15:0] raw_adc_l = x8938[9] ? ym : tone_l;   // $8938 bit 1: 1 = PSG, 0 = mic/test-tone
    wire signed [15:0] raw_adc_r = x8938[8] ? ym : tone_r;   // $8938 bit 0: 1 = PSG, 0 = mic/test-tone
    always @(posedge clk) begin
        clip_l_ev <= 1'b0;
        clip_r_ev <= 1'b0;
        if (reset) begin
            mcnt <= 9'd0; out_l <= 16'h0000; out_r <= 16'h0000; out_tog <= 1'b0;
            adc_l <= 16'sd0; adc_r <= 16'sd0;
        end else begin
            mcnt <= mcnt + 9'd1;
            case (mcnt)
                9'd0: begin
                    g_l <= gain(x8938[7:4]); g_r <= gain(x8938[3:0]);      // $8939 LLLLRRRR
                    att_l <= atten(xatt[11:8]); att_r <= atten(xatt[7:4]);  // $893A ....LLLL RRRR....
                end
                9'd1: begin
                    gl_p <= raw_adc_l * $signed({1'b0, g_l});
                    gr_p <= raw_adc_r * $signed({1'b0, g_r});
                end
                9'd2: begin
                    adc_l <= sat({{2{gl_p[32]}}, gl_p[32:14]});
                    adc_r <= sat({{2{gr_p[32]}}, gr_p[32:14]});
                    clip_l_ev <= ($signed(gl_p[32:14]) > 19'sd32767) || ($signed(gl_p[32:14]) < -19'sd32768);
                    clip_r_ev <= ($signed(gr_p[32:14]) > 19'sd32767) || ($signed(gr_p[32:14]) < -19'sd32768);
                end
                9'd3: begin                                              // adder ($8937): bit 0 ADC, bit 1 crossbar
                    sum_l <= (x8936[0] ? {{4{adc_l[15]}}, adc_l} : 20'sd0) + (x8936[1] ? {xs_l[18], xs_l} : 20'sd0);
                    sum_r <= (x8936[0] ? {{4{adc_r[15]}}, adc_r} : 20'sd0) + (x8936[1] ? {xs_r[18], xs_r} : 20'sd0);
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
