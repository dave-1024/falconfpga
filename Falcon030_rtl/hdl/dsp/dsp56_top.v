// dsp56_top.v - DSP56001 candidate for falconfpga.
// BLI-58 first attempt: core + phase + Port A wired; host port, SSI, interrupts still TODO. Written from the Motorola UM; no third-party code.
// Clocking: clk_dsp = clk_32 (32 MHz). Logic uses BOTH edges; each edge is one T phase
// (T0/T2 start on rising edges, T1/T3 on falling edges). See DSP56001_CANDIDATE.md Sec. 2.
`default_nettype none
module dsp56_top #(parameter Q_FALLBACK = 0, parameter RD_PASS = 0, parameter RST_PRE = 0) (   // pass 112: RST_PRE see below   // pass 25: RD_PASS see dsp56_porta
   // pass 22: 1 = clk_q tied to clk_dsp (see dsp56_porta)
    input  wire        clk_dsp,        // 32 MHz, = EXTAL of the DSP56001
    input  wire        clk_q,          // 32 MHz +90 deg (PLL phase output): quarter-phase points for Port A pins
    input  wire        reset_n,        // DSP reset (POR | user reset | YM port A bit 4), level
    input  wire        reset_pre_n,    // pass 112: the reset_n synchroniser stage one clk_dsp BEFORE reset_n (used if RST_PRE)
    input  wire        moda_irqa_n,    // MODA/IRQA sampled at reset release
    input  wire        modb_irqb_n,    // MODB/IRQB
    input  wire        nmi_n,

    // ---- 68030 side host port (Falcon: HEN = U44 XDSP_CS, HD7-0 = DATA15-8, 8-bit port with DSACK0 from U44) ----
    input  wire [23:0] h_addr,         // 030 address (A23-A6 to U44, A2-A0 = HA2-HA0)
    input  wire        h_ds,           // data strobe qualifier for U44 (active high, as in the LCR)
    input  wire        h_rw,           // 1 = 68030 read
    input  wire [7:0]  h_wdata,        // DATA15-8
    output wire [7:0]  h_rdata,
    output wire        h_rdata_oe,     // DSP drives DATA15-8 (read cycle or IVR during HACK)
    output wire        h_dsack0_n,     // U44 DSK0: 8-bit port termination
    input  wire        h_iack_n,       // level-6 IACK
    input  wire        h_ieomfp,       // MFP IEO
    input  wire        h_mfpint_n,     // the shared XMFPINT line (MFP IRQ wire-ORed with HREQ)
    output wire        hreq_n,         // open drain: 0 = pull XMFPINT low
    output wire [7:0]  ivr,            // host vector (also driven on DATA15-8 during HACK)
    output wire [1:0]  h_flags,        // BLI-67: host-side {ISR.TXDE, ISR.RXDF} for the bus RX/TX wait (falcon_bus S_DSPW)

    // ---- SSI slot link to the crossbar (falcon_dmasnd) ----
    input  wire        ssi_slot_stb,   // one pulse per slot event
    input  wire        ssi_tx_en,
    input  wire        ssi_rx_en,
    input  wire        ssi_tx_frame,
    input  wire        ssi_rx_frame,
    input  wire [15:0] ssi_rx_data,
    output wire [15:0] ssi_tx_data,
    output wire        ssi_tx_valid,   // Port C PC5 handshake
    output wire        ssi_hs_play_req,// Port C PC4 pulse
    output wire        ssi_tx_drv,     // pass 8: STD driven in the current TX slot (0 = TSR / TE off)
    // ---- pass 16: SSI pins, bit level (used when ssi_bitmode = 1; the slot link above is then ignored) ----
    input  wire        ssi_bitmode,
    input  wire        ssi_sck_i, ssi_sc0_i, ssi_sc1_i, ssi_sc2_i, ssi_srd_i,
    output wire        ssi_sck_o, ssi_sc0_o, ssi_sc1_o, ssi_sc2_o, ssi_std_o,
    output wire        ssi_sck_oe, ssi_sc0_oe, ssi_sc1_oe, ssi_sc2_oe, ssi_std_oe,

    // ---- pass 17: SCI pins (not bonded out on the Falcon part: tie sci_rxd_i = 1, sci_sclk_i = 0 in falconfpga) ----
    input  wire        sci_rxd_i, sci_sclk_i,
    output wire        sci_txd_o, sci_txd_oe, sci_sclk_o, sci_sclk_oe,

    // ---- Port A, phase-level view (internal to the FPGA: Falcon DSP RAM in BSRAM) ----
    output wire [15:0] pa_a,
    output wire [23:0] pa_d_out,
    input  wire [23:0] pa_d_in,
    output wire        pa_d_oe,
    output wire        pa_ps_n,
    output wire        pa_ds_n,
    output wire        pa_xy,          // 1 = X space select
    output wire        pa_rd_n,
    output wire        pa_wr_n,
    output wire        pa_bs_n,
    input  wire        pa_wt_n,
    input  wire        pa_br_n,
    output wire        pa_bg_n,

    // ---- debug / verification traces ----
    output wire [1:0]  dbg_phi,        // 00=T0 01=T1 10=T2 11=T3 (TW flagged separately)
    output wire        dbg_tw,
    output wire        dbg_slot_end,   // end of a bus slot (instruction cycle)
    output wire [15:0] dbg_pc,
    output wire [23:0] dbg_ir_e,       // instruction in execute stage
    output wire        dbg_retire,
    output wire [15:0] dbg_cpc,        // sd7u (BLI-103): core c_pc (wires only)
    output wire        dbg_irst,       // sd7q (BLI-103): HI individual reset net (wire only)
    output wire        dbg_hcack
);
    wire [4:0]  rcnt; wire icyc_last; wire [3:0] cur_w;
    // pass 112 (timing, fan-out): reset_n drove ~2,300 loads from one flop. With RST_PRE = 1 every block gets its own
    // registered copy of reset_pre_n (the stage before reset_n, same clock), i.e. the same value as reset_n on every
    // edge (sim check P112 RSTCOPY). RST_PRE = 0 (stand-alone benches): every copy is reset_n itself.
    reg rn_t0 /* synthesis syn_preserve = 1 */;
    reg rn_x  /* synthesis syn_preserve = 1 */;
    reg rn_ph /* synthesis syn_preserve = 1 */;
    reg rn_pa /* synthesis syn_preserve = 1 */;
    reg rn_hi /* synthesis syn_preserve = 1 */;
    reg rn_sc /* synthesis syn_preserve = 1 */;
    reg rn_ss /* synthesis syn_preserve = 1 */;
    always @(posedge clk_dsp) begin rn_t0 <= reset_pre_n; rn_x <= reset_pre_n; rn_ph <= reset_pre_n; rn_pa <= reset_pre_n;
                                    rn_hi <= reset_pre_n; rn_sc <= reset_pre_n; rn_ss <= reset_pre_n; end
    wire rst_t0_n = RST_PRE ? rn_t0 : reset_n, rst_x_n = RST_PRE ? rn_x : reset_n, rst_ph_n = RST_PRE ? rn_ph : reset_n,
         rst_pa_n = RST_PRE ? rn_pa : reset_n, rst_hi_n = RST_PRE ? rn_hi : reset_n, rst_sc_n = RST_PRE ? rn_sc : reset_n,
         rst_ss_n = RST_PRE ? rn_ss : reset_n;
`ifdef __ICARUS__   // Gowin compiles this file before dsp56_core (which defines DSP56_SYN), so test the simulator directly
    always @(negedge clk_dsp) if (RST_PRE && $time > 0 && {rst_t0_n, rst_x_n, rst_ph_n, rst_pa_n, rst_hi_n, rst_sc_n, rst_ss_n} !== {7{reset_n}})
        $display("P112 RSTCOPY MISMATCH t=%0t", $time);
`endif
    wire        acc_v, acc_wr; wire [1:0] acc_sp; wire [23:0] acc_wd, rdata;
    wire        illegal;
    wire        hi_irst, hi_swr;
    wire p_txev, p_txfr, p_rxev, p_rxfr, p_if0, p_if1, s_rst, s_tde, s_tsr, s_txrun; wire [23:0] p_rxd, s_txw;
    wire [15:0] s_cra, s_crb; wire [8:0] s_pcc;
    dsp56_ssi_pins u_ssip (.clk(clk_dsp), .reset_n(rst_ss_n), .ssi_rst(s_rst | !ssi_bitmode), .cra(s_cra), .crb(s_crb), .pcc(s_pcc),
        .tde(s_tde), .tsr(s_tsr), .txrun(s_txrun), .txw(s_txw), .sck_i(ssi_sck_i), .sc0_i(ssi_sc0_i), .sc1_i(ssi_sc1_i),
        .sc2_i(ssi_sc2_i), .srd_i(ssi_srd_i), .sck_o(ssi_sck_o), .sc0_o(ssi_sc0_o), .sc1_o(ssi_sc1_o), .sc2_o(ssi_sc2_o),
        .std_o(ssi_std_o), .sck_oe(ssi_sck_oe), .sc0_oe(ssi_sc0_oe), .sc1_oe(ssi_sc1_oe), .sc2_oe(ssi_sc2_oe), .std_oe(ssi_std_oe),
        .tx_ev(p_txev), .tx_fr(p_txfr), .rx_ev(p_rxev), .rx_fr(p_rxfr), .rx_if0(p_if0), .rx_if1(p_if1), .rx_d(p_rxd));
    wire [15:0] c_scr, c_sccr; wire c_srst, c_stxt, c_stxa, c_ssrt, c_srxt, c_iackt, c_tackt, c_rwuct; wire [7:0] c_stxd, c_ssr, c_srx;
    wire c_irx, c_irxe, c_itx, c_iidle, c_itim;
    dsp56_sci u_sci (.clk(clk_dsp), .reset_n(rst_sc_n), .sci_rst(c_srst), .scr(c_scr), .sccr(c_sccr), .pcc(s_pcc[2:0]),
        .stx_t(c_stxt), .stx_d(c_stxd), .stx_a(c_stxa), .ssr_t(c_ssrt), .srx_t(c_srxt), .idle_ack_t(c_iackt), .tim_ack_t(c_tackt),
        .rwu_clr_t(c_rwuct), .ssr(c_ssr), .srx(c_srx), .irq_rx(c_irx), .irq_rxe(c_irxe), .irq_tx(c_itx), .irq_idle(c_iidle), .irq_tim(c_itim),
        .rxd_i(sci_rxd_i), .sclk_i(sci_sclk_i), .txd_o(sci_txd_o), .txd_oe(sci_txd_oe), .sclk_o(sci_sclk_o), .sclk_oe(sci_sclk_oe));
    dsp56_phase u_phase (.clk_dsp(clk_dsp), .reset_n(rst_ph_n), .cur_w(cur_w), .rcnt(rcnt), .icyc_last(icyc_last));
    dsp56_core  u_core  (.clk(clk_dsp), .reset_n(reset_n), .reset_t0_n(rst_t0_n), .reset_x_n(rst_x_n), .icyc_last(icyc_last), .icyc_pre(rcnt == {1'b0, cur_w}), .pa_rdata(rdata), .cur_w(cur_w),
                         .moda(moda_irqa_n), .modb(modb_irqb_n), .irqa_n(moda_irqa_n), .irqb_n(modb_irqb_n), .nmi_n(nmi_n), .hi_txf(hi_txf), .hi_txd(hi_txd),
                         .hi_rxe(hi_rxe), .hi_hc(hi_hc), .hi_hv(hi_hv), .hi_hf0(hi_hf0), .hi_hf1(hi_hf1), .hi_dma(hi_dma),
                         .hi_init_tx(hi_itx), .hi_init_rx(hi_irx), .hi_tx_take(hi_take), .hi_rx_load(hi_load),
                         .hi_init_ack(hi_iack), .hi_rx_d(hi_rxd), .hcr(hi_hcr), .hrdf(hi_hrdf), .hc_ack(hi_hcack), .hi_ireset(hi_irst), .hi_swrst(hi_swr),
                         .ssi_tx_ev(ssi_slot_stb & ssi_tx_en & !ssi_bitmode), .ssi_tx_fr(ssi_tx_frame), .ssi_rx_ev(ssi_slot_stb & ssi_rx_en & !ssi_bitmode),
                         .ssi_ptx_ev(p_txev & ssi_bitmode), .ssi_ptx_fr(p_txfr), .ssi_prx_ev(p_rxev & ssi_bitmode), .ssi_prx_fr(p_rxfr),
                         .ssi_pif0(p_if0), .ssi_pif1(p_if1), .ssi_prx_d(p_rxd), .ssi_cra(s_cra), .ssi_crb(s_crb), .ssi_pcc(s_pcc),
                         .ssi_rst_o(s_rst), .ssi_tde(s_tde), .ssi_tsr(s_tsr), .ssi_txrun(s_txrun), .ssi_txw(s_txw),
                         .ssi_rx_fr(ssi_rx_frame), .ssi_rx_d(ssi_rx_data), .ssi_txd(ssi_tx_data), .ssi_tx_drv(ssi_tx_drv),
                         .ssi_pc5(ssi_tx_valid), .ssi_pc4p(ssi_hs_play_req),
                         .acc_v(acc_v), .acc_sp(acc_sp), .acc_wr(acc_wr), .acc_wd(acc_wd), .pa_a(pa_a),
                         .pa_ps_n(pa_ps_n), .pa_ds_n(pa_ds_n), .pa_xy(pa_xy),
                         .sci_scr(c_scr), .sci_sccr(c_sccr), .sci_rst_o(c_srst), .sci_stx_t(c_stxt), .sci_stx_a(c_stxa), .sci_ssr_t(c_ssrt),
                         .sci_srx_t(c_srxt), .sci_iack_t(c_iackt), .sci_tack_t(c_tackt), .sci_stx_d(c_stxd), .sci_ssr(c_ssr), .sci_srx(c_srx),
                         .sci_irx(c_irx), .sci_irxe(c_irxe), .sci_itx(c_itx), .sci_iidle(c_iidle), .sci_itim(c_itim), .sci_rwuc_t(c_rwuct),
                         .dbg_istart(dbg_retire), .dbg_pc(dbg_pc), .dbg_cpc(dbg_cpc), .dbg_op(dbg_ir_e), .dbg_illegal(illegal));
    assign dbg_irst = hi_irst; assign dbg_hcack = hi_hcack;   // sd7q: wires only
    dsp56_porta #(.Q_FALLBACK(Q_FALLBACK), .RD_PASS(RD_PASS)) u_porta (.clk_dsp(clk_dsp), .clk_q(clk_q), .reset_n(rst_pa_n), .rcnt(rcnt), .cur_w(cur_w), .acc_v(acc_v),
                         .acc_wr(acc_wr), .acc_wd(acc_wd), .rdata(rdata), .pa_d_in(pa_d_in), .pa_d_out(pa_d_out),
                         .pa_d_oe(pa_d_oe), .pa_rd_n(pa_rd_n), .pa_wr_n(pa_wr_n));
    assign pa_bs_n = 1'b1;  assign pa_bg_n = 1'b1;          // BS/BG: not modelled yet
    assign dbg_phi = (rcnt == 5'd0) ? 2'b00 : 2'b10;      // rising-edge phase; falling phases derived in TB
    assign dbg_tw  = (rcnt > 5'd1);
    assign dbg_slot_end = icyc_last;
    // host interface: U44 decode + 030-side registers (dsp56_hi) + DSP side in the core
    wire u44_cs_n, u44_hack_n, u44_axdsp;
    dsp56_u44 u_u44 (.a(h_addr[23:6]), .dspds(h_ds), .ieomfp(h_ieomfp), .iack_n(h_iack_n), .mfpint_n(h_mfpint_n),
                     .axdsp(u44_axdsp), .dspcs_n(u44_cs_n), .dsk0_n(h_dsack0_n), .hack_n(u44_hack_n));
    wire hi_txf, hi_rxe, hi_hc, hi_hf0, hi_hf1, hi_dma, hi_itx, hi_irx, hi_take, hi_load, hi_iack, hi_hcack, hi_hrdf, hi_hreq;
    wire [23:0] hi_txd, hi_rxd; wire [4:0] hi_hv, hi_hcr;
    dsp56_hi u_hi (.clk(clk_dsp), .reset_n(rst_hi_n), .ireset(hi_irst), .swreset(hi_swr), .cs(~u44_cs_n), .hack(~u44_hack_n), .rw(h_rw), .ha(h_addr[2:0]),
                   .wd(h_wdata), .rd(h_rdata), .hreq(hi_hreq), .tx_full(hi_txf), .tx_data(hi_txd), .tx_take(hi_take),
                   .rx_empty(hi_rxe), .rx_load(hi_load), .rx_in(hi_rxd), .hc(hi_hc), .hv(hi_hv), .hc_ack(hi_hcack),
                   .hf0(hi_hf0), .hf1(hi_hf1), .dma(hi_dma), .hf2(hi_hcr[3]), .hf3(hi_hcr[4]), .hrdf(hi_hrdf),
                   .init_tx(hi_itx), .init_rx(hi_irx), .init_ack(hi_iack));
    assign h_rdata_oe = h_rw & (~u44_cs_n | ~u44_hack_n);
    assign hreq_n = ~hi_hreq;
    assign h_flags = {~hi_txf, ~hi_rxe};
    assign ivr = u_hi.ivr;
endmodule
`default_nettype wire
