// falcon_dsp.v - BLI-58 (DSP56001): DSP56001 core (dsp56_top) inside falconfpga.
// Compiled only with `define DSP_ENABLE (else the module is empty and the Falcon keeps the $FFA202 stub).
// All in clk_32 (= DSP EXTAL). No clk_q: the no-clk_q fallback of docs/INTEGRATION.md (Port A RD/WR on the
// clk_32 edges; Port A is the internal BSRAM below, so the quarter-phase pin detail is invisible).
// Host port: falcon_bus/falcon_core run the DSP range $FFA200-$FFA23F as an io_ext byte cycle (DSACK0 only, so the
// 030 sizes word/long accesses into byte cycles as with the real U44). Here: sel (clk_cpu level) -> 2-FF sync ->
// HEN (U44 dspds) for DS_CLKS clk_32 = the real 030 byte cycle's DS width (S2..S5 at 16 MHz = 125 ns; 56001
// DS item 31: >= TC+37 ns for ICR/ISR/RXL reads) -> read byte latched, HEN released (write latched by the HI on
// the HEN rising edge) -> done (held until sel drops).
// Interrupt: HREQ -> level 6 (falcon_core ORs it with the MFP); IACK level 6 with the MFP not requesting -> U44
// HACK -> IVR (ivr output, DSACK0). Reset: POR/user reset OR YM port A bit 4 (Dsp_ExecBoot / Dsp_Reset).
// Mode pins: MODA high, MODB low at reset release = bootstrap from the host port (Falcon wiring, see candidate 15.x).
// SSI: word-level slot link to falcon_dmasnd (ssi_bitmode = 0). SCI pins tied off (not bonded out on the Falcon part).
// BLI-58: DSP_ENABLE comes from build_sel.vh (written by build_falcon.tcl; the default build includes it; FALCON_DSP=0 leaves it out).
`include "build_sel.vh"
`default_nettype none
module falcon_dsp #(parameter integer DS_CLKS = 4) (
    input  wire        clk_32,
    input  wire        reset,          // POR | user reset (level)
    input  wire        ym_rst,         // YM port A bit 4 (1 = DSP held in reset)
    // host byte cycle (clk_cpu side signals are stable for the whole io cycle)
    input  wire        sel,
    input  wire [5:0]  a,              // A5..A0 (A5-A3 not decoded by U44: registers repeat every 8 bytes)
    input  wire        rw,
    input  wire [7:0]  wdata,          // D31-24 of the 8-bit port
    output wire [7:0]  rdata,
    output wire        done,
    input  wire        iack6,          // level-6 IACK in progress (clk_cpu level)
    input  wire        mfp_int,        // MFP requesting (U44: MFP wins the daisy chain)
    input  wire        ext_int_n,      // pass 19: DSP connector pin 22 "DSP Interrupt" -> MODA/IRQA (inferred: MODB/IRQB is tied to
                                       // reset, NMI = 10 V on MODB; Service Guide 2.3.11.1). Pull-up high = mode A at reset.
    output wire        irq,            // HREQ active
    output wire [7:0]  ivr,
    output wire [1:0]  hflags,         // BLI-67: {TXDE, RXDF} (host side), clk_32 registers
    // SSI word link (falcon_dmasnd)
    input  wire        ssi_slot_stb, ssi_tx_frame, ssi_rx_frame, ssi_rx_en,
    input  wire [15:0] ssi_rx_data,
    output wire [15:0] ssi_tx_data,
    output wire        ssi_tx_drv,
    // Port C handshake pins (GPIO outputs): PC4 = DMA-play request pulse, PC5 = DSP-xmit data-valid level
    output wire        ssi_hs_play_req,
    output wire        ssi_tx_valid,
    output reg  [15:0] dbg_dsp_pc,     // P100 HUD probe: DSP PC (dsp56_core dbg_pc), clk_32 register
    output wire [2:0]  dbg_flags       // sd7q (BLI-103): {dsp_rst_n, HI individual reset, HC ack} wires, registered outside
);
`ifdef DSP_ENABLE
    // DSP reset: synchronised level, MODA/MODB presented through reset (MODB low = mode 1/2 boot from host)
    reg [2:0] rs; always @(posedge clk_32) rs <= {rs[1:0], !(reset || ym_rst)};
    wire dsp_rst_n = rs[2];
    assign dbg_flags = 3'b000;   // f1s
    wire [7:0] h_rd; wire h_rd_oe, h_dsack0_n, hreq_n; wire [15:0] dsp_pc_w;
`ifdef DSP_HI_SYNC
    // pass 18 path: sel -> 2-FF sync -> HEN for DS_CLKS clk_32 -> done back to falcon_bus (S_IO, io_ext)
    reg [1:0] ss; always @(posedge clk_32) ss <= {ss[0], sel};
    reg h_ds = 1'b0; reg [2:0] dcnt = 3'd0; reg st = 1'b0; reg done_r = 1'b0; reg [7:0] rdata_r = 8'hFF;
    assign done = done_r; assign rdata = rdata_r;
    always @(posedge clk_32) begin
        if (reset) begin h_ds <= 1'b0; st <= 1'b0; done_r <= 1'b0; rdata_r <= 8'hFF; dcnt <= 3'd0; end
        else if (!st) begin
            if (ss[1] && !done_r) begin h_ds <= 1'b1; dcnt <= 3'd0; st <= 1'b1; end
            else if (!ss[1]) done_r <= 1'b0;
        end else begin
            dcnt <= dcnt + 3'd1;
            if (dcnt == DS_CLKS - 1) begin rdata_r <= h_rd; h_ds <= 1'b0; done_r <= 1'b1; st <= 1'b0; end
        end
    end
`else
    // pass 19: zero-wait host port. sel = falcon_bus dsp_hen (clk_cpu register, set in the AS-detect edge = S2 start,
    // cleared when AS negation is seen = next S0; clk_32/clk_cpu edges coincide, so no synchroniser is needed - the real
    // HI is asynchronous too). HEN width 125 ns at 16 MHz (>= DS item 31 TC+37 = 68 ns at 32 MHz); HA/HR/W are stable
    // the whole time (io_a/io_rw registers, items 39-44); read byte combinational from the HI, taken by falcon_bus at S4
    // (item 36: valid 31 ns after HEN); write byte held to HEN end (items 33/34).
    wire h_ds = sel;
    assign rdata = h_rd; assign done = 1'b0;
`endif
    // Port A: Falcon 3 x 32K x 8 = 32K x 24 zero-wait SRAM -> one BSRAM. A14 = PS ? DSP A14 : X/Y (U39A);
    // A15 not connected. Write on the WR rising edge as the SRAM, read data while RD is low.
    wire [15:0] pa_a; wire [23:0] pa_do; wire pa_oe, pa_ps_n, pa_ds_n, pa_xy, pa_rd_n, pa_wr_n;
    reg  [23:0] dram [0:32767];
    // pass 20: BSRAM powers up as 0 (Gowin default), so P:$C000 (= SRAM $4000) D23 reads 0 at the first boot and the
    // bootstrap ROM takes the host-interface path (UM 3.3.5.2: D23 = 0 -> host, 1 -> byte-wide EPROM). Without this the
    // sim read X there and the DSP PC went xxxx. Open: a later DSP program that leaves D23 = 1 at P:$C000 makes a warm
    // DSP reset take the EPROM path - on a real Falcon the same SRAM cell decides (A15 not connected; not verified).
    // pass 21: the init loop is sim-only. Gowin synthesis stops on it (EX3934 loop count limit 2000) and BSRAM
    // powers up as 0 without an init file anyway.
`ifdef __ICARUS__
    integer dk; initial for (dk = 0; dk < 32768; dk = dk + 1) dram[dk] = 24'h0;
`endif
    wire [14:0] pidx = {!pa_ps_n ? pa_a[14] : pa_xy, pa_a[13:0]};
    reg  [23:0] pa_q;
    // pass 23: with Q_FALLBACK the zero-wait WR is low only from the T2 rising edge to the T3 falling edge, so no
    // rising edge sees it. Like the real asynchronous SRAM (written while WR is low), WR is sampled on the falling
    // edge (T3, and the low TWs) and the BSRAM is written at the next rising edge, which still sees this cycle's
    // address/strobes (dsp56_core changes them on that T0 edge) and data (held until the next write).
    reg dram_we = 1'b0;
    always @(negedge clk_32) dram_we <= !pa_wr_n && !(pa_ps_n && pa_ds_n);
    // pass 24: Gowin normal write mode (PA2122: GW5AST single-port BSRAM has no read-before-write). pa_q holds during a
    // write edge; the core ignores Port A read data in write Icycs and a read re-clocks pa_q at its own T2 edge.
    always @(posedge clk_32) begin if (dram_we) dram[pidx] <= pa_do; else pa_q <= dram[pidx]; end
    // pass 21: synchronous BSRAM read. The address is registered at the T0 rising edge; pa_q is clocked at the next
    // rising edge (start of T2, one full clk_32 later) and dsp56_porta latches pa_d_in at the T3 falling edge (zero
    // wait) or a later one (wait states, address unchanged, so pa_q stays valid). Replaces the async read.
    wire [23:0] pa_di = pa_q;
    dsp56_top #(.Q_FALLBACK(1), .RD_PASS(1), .RST_PRE(1)) dsp (   // pass 112: RST_PRE - per-block reset copies made from rs[1]
   // pass 25: RD_PASS - core takes pa_q (T2-clocked BSRAM data) at T0, full-period path   // pass 23: clk_q tied to clk_32 -> Port A fallback strobes (RD/WR low T2..T3)
        .clk_dsp(clk_32), .clk_q(clk_32), .reset_n(dsp_rst_n), .reset_pre_n(rs[1]), .moda_irqa_n(dsp_rst_n ? ext_int_n : 1'b1), .modb_irqb_n(dsp_rst_n), .nmi_n(1'b1),
        .h_addr({8'hFF, 10'h288, a}), .h_ds(h_ds), .h_rw(rw), .h_wdata(wdata), .h_rdata(h_rd), .h_rdata_oe(h_rd_oe),
        .h_dsack0_n(h_dsack0_n), .h_iack_n(!iack6), .h_ieomfp(!mfp_int), .h_mfpint_n(!(mfp_int || !hreq_n)),
        .hreq_n(hreq_n), .ivr(ivr), .h_flags(hflags),
        .ssi_slot_stb(ssi_slot_stb), .ssi_tx_en(1'b1), .ssi_rx_en(ssi_rx_en), .ssi_tx_frame(ssi_tx_frame),
        .ssi_rx_frame(ssi_rx_frame), .ssi_rx_data(ssi_rx_data), .ssi_tx_data(ssi_tx_data), .ssi_tx_valid(ssi_tx_valid),
        .ssi_hs_play_req(ssi_hs_play_req), .ssi_tx_drv(ssi_tx_drv),
        .ssi_bitmode(1'b0), .ssi_sck_i(1'b0), .ssi_sc0_i(1'b0), .ssi_sc1_i(1'b0), .ssi_sc2_i(1'b0), .ssi_srd_i(1'b0),
        .ssi_sck_o(), .ssi_sc0_o(), .ssi_sc1_o(), .ssi_sc2_o(), .ssi_std_o(),
        .ssi_sck_oe(), .ssi_sc0_oe(), .ssi_sc1_oe(), .ssi_sc2_oe(), .ssi_std_oe(),
        .sci_rxd_i(1'b1), .sci_sclk_i(1'b0), .sci_txd_o(), .sci_txd_oe(), .sci_sclk_o(), .sci_sclk_oe(),
        .pa_a(pa_a), .pa_d_out(pa_do), .pa_d_in(pa_di), .pa_d_oe(pa_oe), .pa_ps_n(pa_ps_n), .pa_ds_n(pa_ds_n),
        .pa_xy(pa_xy), .pa_rd_n(pa_rd_n), .pa_wr_n(pa_wr_n), .pa_bs_n(), .pa_wt_n(1'b1), .pa_br_n(1'b1), .pa_bg_n(),
        .dbg_phi(), .dbg_tw(), .dbg_slot_end(), .dbg_pc(), .dbg_cpc(), .dbg_ir_e(), .dbg_retire(),   // f1s: dbg exports unconnected   // sd7u: probe core c_pc, not dbg_pc (dbg_pc logic stays swept as in movem4)
        .dbg_irst(), .dbg_hcack());
    assign irq = !hreq_n;
    always @(posedge clk_32) dbg_dsp_pc <= 16'h0;   // f1s
`else
    reg done_r = 1'b0; always @(posedge clk_32) done_r <= sel; assign done = done_r; assign rdata = 8'hFF;
    assign irq = 1'b0; assign ivr = 8'h0F; assign hflags = 2'b11; assign ssi_tx_data = 16'h0; assign ssi_tx_drv = 1'b0; assign ssi_hs_play_req = 1'b0; assign ssi_tx_valid = 1'b0;
    always @(posedge clk_32) dbg_dsp_pc <= 16'h0;
    assign dbg_flags = 3'b000;
`endif
endmodule
`default_nettype wire
