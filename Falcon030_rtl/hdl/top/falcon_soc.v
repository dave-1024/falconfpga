// falcon_soc.v - FAL_01: Falcon030 fabric (CPU, bus, SDRAM arbiter, scanout, TOS loader,
//                MFP, ACIAs, IKBD, floppy DMA)
//
// FalconFPGA, Falcon030_rtl. Copyright (C) 2026 FalconFPGA project (dave-1024).
// SPDX-License-Identifier: GPL-3.0-or-later
//
// Glue for falcon_top.sv. clk_32 and clk_cpu are phase-locked (pll_160m, 32/16 MHz).
// clk_pixel is the 25.2 MHz HDMI clock (gowin_pll_hdmi). The TOS loader holds
// cpu_reset until the 512K image has been written to SDRAM $E00000. NVRAM PRESET
// defaults to 0 (Hybrid stock). st_rd2 is used only by the scanout.
// MFP/ACIA/FDC run on clk_32 with the ST core's enables; falcon_pbus holds a
// 68000-style select so each access is seen once (MFP UDR / ACIA RDR).
// BLI-58: DSP_ENABLE comes from build_sel.vh (written by build_falcon.tcl; the default build includes it; FALCON_DSP=0 leaves it out).
`include "build_sel.vh"
module falcon_soc (
    input  wire        clk_32,
    input  wire        clk_sd,           // SDR-1: 80 MHz SDRAM clock (pll_160m CLKOUT0, same VCO as clk_32 / clk_cpu)
    input  wire        clk_cpu,
    input  wire        clk_cpu_n,
    input  wire        clk_pixel,
    input  wire        por,              // async/sync reset, clk_32 domain (includes helper_hold)
    input  wire        loader_reset,     // por32 only: do not hold the loader with helper_hold
    input  wire        user_reset,       // helper OSD warm reset (CPU/chipset only; TOS stays in SDRAM)
    input  wire        cold_reset,       // BLI-144: helper cold reset R[1] (also resets scanout/vtim/blitter pwr_up)
    input  wire        mon_rgb,          // VID-SPLIT: helper option V (sysctrl system_video): 0 VGA 60, 1 RGB 50/60
    input  wire        ttram_on,         // TT1: helper option T (clk32 level), EXPERIMENTAL 16 MB TT-RAM at $01000000
    input  wire        aud_swap,         // BLI-42: helper option I (clk32 level), swap digital ADC test-tone L/R
    // sdram.v chip pins (16-bit)
    output wire        sd_clk, sd_cke, sd_cs, sd_we, sd_ras, sd_cas,
    inout  wire [31:0] sd_data,
    output wire [12:0] sd_addr,
    output wire [3:0]  sd_dqm,
    output wire [1:0]  sd_ba,
    output wire        ram_ready,
    // TOS loader <-> helper SD image slot 4
    input  wire        tos_img_mounted,
    input  wire [31:0] tos_img_size,
    output wire [31:0] tos_sd_lba,
    output wire        tos_sd_rd,
    input  wire        tos_sd_ack,
    input  wire [8:0]  tos_sd_buff_addr,
    input  wire [7:0]  tos_sd_dout,
    input  wire        tos_sd_dout_strobe,
    output wire        tos_err,
    output wire        cpu_reset,        // 1 while the loader runs
    // Floppy A: <-> helper SD image slot 0
    input  wire        fdc_img_mounted,
    input  wire [31:0] fdc_img_size,
    input  wire        fdc_img_wp,
    output wire [31:0] fdc_sd_lba,
    output wire        fdc_sd_rd,
    output wire        fdc_sd_wr,
    input  wire        fdc_sd_ack,
    input  wire        fdc_sd_err,
    input  wire [8:0]  fdc_sd_buff_addr,
    input  wire [7:0]  fdc_sd_dout,
    output wire [7:0]  fdc_sd_din,
    input  wire        fdc_sd_dout_strobe,
    // IDE1: IDE master/slave <-> helper SD image slots 2/3; identity strings from sysctrl cmd 11
    input  wire [1:0]  ide_img_mounted,
    input  wire [39:0] ide_img_size,
    output wire [31:0] ide_sd_lba,
    output wire [1:0]  ide_sd_rd,
    output wire [1:0]  ide_sd_wr,
    input  wire        ide_sd_ack,
    input  wire        ide_sd_err,
    input  wire [8:0]  ide_sd_buff_addr,
    input  wire [7:0]  ide_sd_dout,
    output wire [7:0]  ide_sd_din,
    input  wire        ide_sd_dout_strobe,
    input  wire        ide_id_we,
    input  wire [7:0]  ide_id_addr,
    input  wire [7:0]  ide_id_d,
    input  wire [1:0]  ide_id_set,
    input  wire [1:0]  ide_swap,
    // SCSI1: Falcon SCSI (NCR 5380 behind the DMA chip) <-> helper SD image slots 5/6/7/1; INQUIRY
    // strings and SCSI IDs from sysctrl cmd 12 (falcon_scsi.v, docs/SCSI_PLAN.md)
    input  wire [6:0]  scsi_img_mounted,
    input  wire [39:0] scsi_img_size,
    output wire [31:0] scsi_sd_lba,
    output wire [6:0]  scsi_sd_rd,
    output wire [6:0]  scsi_sd_wr,
    input  wire        scsi_sd_ack,
    input  wire        scsi_sd_err,
    input  wire [8:0]  scsi_sd_buff_addr,
    input  wire [7:0]  scsi_sd_dout,
    output wire [7:0]  scsi_sd_din,
    input  wire        scsi_sd_dout_strobe,
    input  wire        scsi_cfg_we,
    input  wire [7:0]  scsi_cfg_addr,
    input  wire [7:0]  scsi_cfg_d,
    input  wire        scsi_cfg_id_we,
    input  wire [2:0]  scsi_cfg_unit,
    input  wire [2:0]  scsi_cfg_id,
    input  wire        scsi_cfg_wp,
    // IKBD matrix + joystick/mouse (helper HID, clk_32)
    output wire [14:0] keyboard_matrix_out,
    input  wire [7:0]  keyboard_matrix_in,
    input  wire [5:0]  joy0,
    input  wire [4:0]  joy1,
    input  wire [20:0] jpad_a, jpad_b,   // enhanced joypad ports A/B (falcon_io.v bit map, 1 = pressed)
    output wire [7:0]  jp_sel, jp_wcnt,  // select latch + write count (clk_cpu, serial readback)
    // HDMI 640x480 (clk_pixel)
    output wire [9:0]  cx, cy,
    output wire        hsync, vsync, de,
    output wire [7:0]  vr, vg, vb,
    // F1: RGB-monitor pixel stream + geometry for ddr3_f1 (clk_32 / clk_pixel)
    output wire        fb_we,
    output wire [9:0]  fb_x,
    output wire [23:0] fb_d,
    output wire [9:0]  fb_line,
    output wire        fb_on,
    output wire        fb_hdmi,
    output wire [9:0]  fb_vtop,
    output wire [9:0]  fb_vbot,
    output wire        fb_vdbl,
    output wire        fb_vquad,         // BLI-77: RGB native line doubling, 4 HDMI rows per native line
    output wire        vbl, hbl,
    output wire        scan_underrun,
    output wire        cpu_halted_n,
    output wire [15:0] ym_sample,        // BLI-35: YM mix, clk_cpu domain, held 256 clk after ym_tog changes
    output wire        ym_tog,
    output wire [15:0] snd_l, snd_r,     // DMA1: Falcon DAC mix (DMA sound + PSG via the crossbar), clk_32, held 512 clk after snd_tog
    output wire        snd_tog,
    output wire        floppy_step,      // BLI-70: FDC head-step pulse (clk_32, 1 ms per step)
    // raw mount path (clk_32), for the colour-bar debug tray / helper port_status
    input  wire        dbg_mnt,          // sd_card image_mounted[4] pulse
    input  wire [31:0] dbg_mnt_size,
    input  wire        dbg_hold,         // soc_reset = por32|helper_hold
    input  wire [15:0] dbg_lock,         // S8d DEBUG: {pll_wdog status, main-PLL lock losses since config} (clk_g, sticky)
    input  wire        dbg_sticky,       // tos_mount_latch waiting
    output wire [31:0] loader_status,    // flags[31:16], sect[9:0]
    output wire [18:0] dsp_probe,        // sd7q (BLI-103): {dsp_rst_n, HI ireset, HC ack, DSP PC} -> dspq in falcon_top
    // BLI-112: helper NVRAM persistence bridge
    input  wire        nv_wr_tog,
    input  wire [5:0]  nv_waddr,
    input  wire [7:0]  nv_wdata,
    input  wire [5:0]  nv_raddr,
    output wire [7:0]  nv_rdata,
    input  wire        nv_clr_tog,
    output wire        nv_dirty
);
    wire        mem_req, mem_we, mem_ack;
    wire        mem_ack_b;            // P48: falcon_bus copy of the clk_sd ack (falcon_sdram_fast cpu_ack_b)
    wire [24:1] mem_a;            // TT1: A24 = TT-RAM (SDRAM banks 2-3), only from the CPU
    wire [1:0]  mem_be;
    wire [15:0] mem_wdata, mem_rdata, mem_rdata2;
    wire        mem_ack32;            // SDR-1: clk_32 copies of the CPU-port ack / data (blitter, write watch)
    wire [15:0] mem_rdata32;
    wire        mem_rd2;
    wire        mem_w2;               // TT2: 32-bit TT-RAM write (second word)
    wire [15:0] mem_wdata2;
    wire [1:0]  mem_be2;
    wire        mem_eack;             // TT5b: TT read early ack
    wire        mem_rd4;              // TT6: TT burst line read (EXPERIMENTAL)
    wire [31:0] mem_bq1, mem_bq2, mem_bq3;   // TT6: burst beat longs 1..3
    wire        ext_wr_tog;   // BLI-11h: arbiter DMA/loader write slot toggle -> falcon_bus buf2 invalidate

    wire        ld_req, ld_ack;
    wire [23:1] ld_a;
    wire [15:0] ld_d;

    wire        vid_req, vid_ack, vid_rd2;
    wire [23:1] vid_a;
    wire [15:0] vid_q, vid_q2;

    wire        dma_req, dma_we, dma_ack;
    wire [23:1] dma_a;
    wire [15:0] dma_d, dma_q;


    // CPU and falcon_bus reset must live in clk_cpu, like cpu030_st_bridge.v.
    // por / cpu_reset / user_reset are clk32 signals. clk_cpu rising coincides
    // with a clk32 edge, but the in-between clk32 tick is clk_cpu_n. Releasing
    // RESET_INn / HALT_INn on that tick lets the CLK and CLK_N halves of
    // WF68K30L leave reset a half-cycle apart; the 030 then double-faults on
    // the first vector reads (board HUD: HALT after two fetches at $00000002,
    // PC loaded as 0 because those reads returned 0). Sync, then hold both
    // pins low for RESET_HOLD clk_cpu cycles (>=16 required by the core;
    // 128 matches the ST bridge).
    localparam [7:0] RESET_HOLD = 8'd128;
    (* syn_preserve = 1 *) reg [1:0] rst_sync = 2'b11;
    reg [7:0] rst_cnt = 8'd0;
    reg       core_reset = 1'b1;
    wire      rst_src = por | cpu_reset | user_reset | cold_reset;
    always @(posedge clk_cpu) begin
        rst_sync <= {rst_sync[0], rst_src};
        if (rst_sync[1]) begin
            rst_cnt    <= 8'd0;
            core_reset <= 1'b1;
        end else if (rst_cnt != RESET_HOLD) begin
            rst_cnt    <= rst_cnt + 8'd1;
            core_reset <= 1'b1;
        end else
            core_reset <= 1'b0;
    end
    // TT1: option T is sampled only while the CPU is held in reset, so the memory map never changes under a
    // running TOS (change it in F12, then cold boot / reload TOS). 2-flop sync from clk32.
    (* syn_preserve = 1 *) reg [1:0] tt_sync = 2'b00;
    reg       tt_en = 1'b0;
    always @(posedge clk_cpu) begin
        tt_sync <= {tt_sync[0], ttram_on};
        if (core_reset) tt_en <= tt_sync[1];
    end

    // loader and CPU share the lowest arbiter port: loader only while cpu_reset.
    // Register the reset gate so cpu_reset (clk32) is not combinational on the
    // clk32_core -> clk_sd80 request path (O1 build: setup cpu_reset_s1 -> creq_r
    // -1.500 ns without it; first seen and fixed in S8i-DBG3 053b732). One clk_cpu
    // cycle of extra delay on request enable is harmless around reset.
    reg         cpu_run = 1'b0;
    always @(posedge clk_cpu) cpu_run <= ~cpu_reset;
    wire        cpu_req  = cpu_run & mem_req;
    wire        use_ld   = cpu_reset & ld_req;

    // blitter master shares the CPU arbiter port while falcon_bus has parked the CPU (blt_g32)
    wire        blt_g32, blt_mtgl, blt_mwe;
    wire [23:1] blt_ma;
    wire [15:0] blt_mwd;
    // SDR-1 S8f clock rules kept: the blitter (clk_32) reaches the 80 MHz controller only through clk_cpu registers
    // (clk_32 -> clk_cpu >= 31.25 ns, clk_cpu -> clk_sd >= 12.5 ns, as falcon_bus does), never directly.
    // P160: the request / acknowledge loop with the controller moved into falcon_blt_port.v (one clock domain, clk_cpu):
    // posted blitter writes, early read ack, toggle handshake. m_ack_c / m_rdata_c are its clk_cpu copies of the controller's
    // ack and data (for the blitter and the write watch below); a_cpu_* is the arbiter CPU-port mux.
    wire        blt_g_c, blt_acc_tgl, blt_g_busy, blt_m_eack, m_ack_c, blt_cpu_ph;
    wire [15:0] m_rdata_c;
    wire        a_cpu_req, a_cpu_we;
    wire [24:1] a_cpu_a;                  // blitter: 24-bit, ST-RAM only
    wire [1:0]  a_cpu_be;
    wire [15:0] a_cpu_d;
    falcon_blt_port blt_port (
        .clk_cpu(clk_cpu),
        .blt_g32(blt_g32), .m_tgl(blt_mtgl), .m_a(blt_ma), .m_we(blt_mwe), .m_wdata(blt_mwd),
        .acc_tgl(blt_acc_tgl), .g_busy(blt_g_busy), .m_eack(blt_m_eack), .m_ack(m_ack_c), .m_rdata(m_rdata_c), .cpu_ph(blt_cpu_ph),
        .mem_ack(mem_ack), .mem_eack(mem_eack), .mem_rdata(mem_rdata),
        .cpu_req(cpu_req), .cpu_a(mem_a), .cpu_we(mem_we), .cpu_be(mem_be), .cpu_d(mem_wdata),
        .blt_g_c(blt_g_c), .a_cpu_req(a_cpu_req), .a_cpu_a(a_cpu_a), .a_cpu_we(a_cpu_we), .a_cpu_be(a_cpu_be), .a_cpu_d(a_cpu_d)
    );

    // Dialog debug 6 (BLI-9): write watch on the 8-byte plane group the scanout probe shows (native line 100,
    // col 320). Every write accepted on the arbiter CPU port (CPU or blitter) to that group is logged into an
    // 8-entry ring {blitter, A2:1 (plane), UDS, LDS, seq11, data16}, HUD slot 0 oldest; w_cnt = {all, blitter} counts.
    reg         w_ack_q = 1'b0;
    reg [255:0] w_ring = 256'd0;
    reg [10:0]  w_seq = 11'd0;
    reg [15:0]  w_nblt = 16'd0;
    always @(posedge clk_32) begin
        w_ack_q <= m_ack_c;
        if (a_cpu_req && a_cpu_we && m_ack_c && !w_ack_q && !a_cpu_a[24] && a_cpu_a[23:3] == scan_probe_a[23:3]) begin
            w_ring <= {blt_g_c, a_cpu_a[2:1], a_cpu_be, w_seq, a_cpu_d, w_ring[255:32]};
            w_seq  <= w_seq + 11'd1;
            if (blt_g_c) w_nblt <= w_nblt + 16'd1;
        end
    end

    // SDR-1 (26 Nov 2026): 80 MHz controller + arbiter (replaces falcon_sdram_arb + sdram.v at 32 MHz).
    // falcon_bus takes the clk_sd ack/data; the blitter and the write watch (clk_32) take the clk_32 copies.
    // M0: scanout line fetch (8-word bursts into the raw line buffer inside falcon_sdram_fast)
    wire        lf_tgl, lf_bank, lf_done_tgl;
    wire [23:4] lf_a;
    wire [6:0]  lf_n;
    wire [10:0] lf_ra;
    wire [15:0] lf_q;
    falcon_sdram_fast sdram (
        .clk_sd(clk_sd), .clk_32(clk_32), .reset(por),
        .sd_clk(sd_clk), .sd_cke(sd_cke), .sd_cs(sd_cs), .sd_we(sd_we), .sd_ras(sd_ras), .sd_cas(sd_cas),
        .sd_data(sd_data), .sd_addr(sd_addr), .sd_dqm(sd_dqm), .sd_ba(sd_ba), .ram_ready(ram_ready),
        .vid_req(vid_req), .vid_a(vid_a), .vid_ack(vid_ack), .vid_q(vid_q), .vid_q2(vid_q2),
        .dma_req(dma_req), .dma_we(dma_we), .dma_a(dma_a), .dma_d(dma_d), .dma_ack(dma_ack), .dma_q(dma_q),
        .ld_req(use_ld), .ld_a(ld_a), .ld_d(ld_d), .ld_ack(ld_ack),
        .cpu_req(a_cpu_req), .cpu_a(a_cpu_a), .cpu_we(a_cpu_we), .cpu_be(a_cpu_be), .cpu_d(a_cpu_d),
        .cpu_rd2(!blt_g_c && cpu_run && mem_rd2),
        .cpu_w2(!blt_g_c && mem_w2), .cpu_d2(mem_wdata2), .cpu_be2(mem_be2),
        .cpu_eack(mem_eack),
        .cpu_rd4(!blt_g_c && cpu_run && mem_rd4), .cpu_bq1(mem_bq1), .cpu_bq2(mem_bq2), .cpu_bq3(mem_bq3),   // TT6
        .cpu_ack(mem_ack), .cpu_ack_b(mem_ack_b), .cpu_q(mem_rdata), .cpu_q2(mem_rdata2),
        .cpu_ack_32(), .cpu_q_32(), .ext_wr_tog(ext_wr_tog),
        .lf_tgl(lf_tgl), .lf_a(lf_a), .lf_n(lf_n), .lf_bank(lf_bank), .lf_done_tgl(lf_done_tgl), .lf_ra(lf_ra), .lf_q(lf_q)
    );

    // ---- clk_32 enables, same idea as atarist.v (no GSTMCU) ----
    reg [1:0] div8;
    reg [2:0] div4;
    always @(posedge clk_32) begin
        if (por) begin div8 <= 2'd0; div4 <= 3'd0; end
        else begin
            div8 <= div8 + 2'd1;
            div4 <= div4 + 3'd1;
        end
    end
    wire clk8_en = (div8 == 2'd0);   // 8 MHz enable
    wire mhz4_en = (div4 == 3'd0);   // 4 MHz enable (MFP register clock)

    // 2.4576 MHz MFP timer clock. Board clk_32 is 32.000 MHz exact (PLL).
    localparam SYSTEM_CLOCK = 32'd32_000_000;
    localparam MFP_CLOCK    = 32'd2_457_600;
    reg [31:0] clk_cnt_mfp;
    reg        clk_mfp_en;
    always @(posedge clk_32) begin
        if (por) begin
            clk_cnt_mfp <= 32'd0;
            clk_mfp_en  <= 1'b0;
        end else if (clk_cnt_mfp < SYSTEM_CLOCK) begin
            clk_cnt_mfp <= clk_cnt_mfp + MFP_CLOCK;
            clk_mfp_en  <= 1'b0;
        end else begin
            clk_cnt_mfp <= clk_cnt_mfp - SYSTEM_CLOCK + MFP_CLOCK;
            clk_mfp_en  <= 1'b1;
        end
    end

    wire        p_sel_mfp, p_sel_acia, p_sel_dma, p_sel_dmaaddr, p_iack_mfp;
    wire [15:1] p_a;
    wire        p_rw;
    wire [15:0] p_wdata;
    wire [15:0] p_rdata;
    wire        p_done;
    wire [7:0]  mfp_vector;
    wire        mfp_dtack, mfp_irq;
`ifdef DSP_ENABLE
    wire        p_sel_dsp, dsp_done, dsp_irq, p_iack6; wire [7:0] dsp_rdata, dsp_ivr; wire [1:0] dsp_hfl;
`endif
    wire        tb_de;      // MFP TBI = native DE from falcon_videl_timing (VID-SPLIT; FB-1 had it from the scanout)
    wire [15:0] nat_vdb;
    wire        nat_vdbl;
    wire [9:0]  scan_vtop, scan_vbot;
    wire        scan_fs_tgl;
    wire [7:0]  ym_porta;

    wire [23:0] fb_base, vcount;
    wire [3:0]  planes;
    wire        hdbl, vdbl;
    assign fb_vtop = scan_vtop;
    assign fb_vbot = scan_vbot;
    assign fb_vdbl = vdbl;
    wire [9:0]  height;
    wire [11:0] linebytes;
    wire [11:0] lineoff_b;     // BLI-55 S7: $FF820E line offset in bytes
    wire [3:0]  hscroll;       // BLI-77: $FF8265 fine horizontal scroll
    wire [11:0] st_pal_rd;
    wire [3:0]  st_pal_idx;
    wire [7:0]  fpal_wa;
    wire [17:0] fpal_wd;
    wire        fpal_we, stpal_we;
    wire [3:0]  stpal_wa;
    wire [11:0] stpal_wd;
    wire        st_shifter;
    wire [191:0] scan_pal;    // debug: scanout ST palette copy, 16 x 12

    // SDR-1 S3: blitter register write data re-registered in clk_32 (the clk_cpu io_wdata -> halftone BSRAM hold path was
    // -0.045/-0.066 ns in S1/S2). The blitter starts its AS only after it has seen sel (>= 1 clk_32), the data is held all cycle.
    reg [15:0] blt_wd32 = 16'h0000;
    always @(posedge clk_32) blt_wd32 <= p_wdata;

    falcon_core core (
        .clk_cpu(clk_cpu), .clk_cpu_n(clk_cpu_n), .reset(core_reset), .ttram_en(tt_en),
        .mem_req(mem_req), .mem_a(mem_a), .mem_we(mem_we), .mem_be(mem_be),
        .mem_wdata(mem_wdata), .mem_ack(mem_ack_b), .mem_rdata(mem_rdata),
        .mem_rd2(mem_rd2), .mem_rdata2(mem_rdata2), .ext_wr_tog(ext_wr_tog),
        .mem_w2(mem_w2), .mem_wdata2(mem_wdata2), .mem_be2(mem_be2), .mem_eack(mem_eack),
        .mem_rd4(mem_rd4), .mem_bq1(mem_bq1), .mem_bq2(mem_bq2), .mem_bq3(mem_bq3),   // TT6
        .p_sel_mfp(p_sel_mfp), .p_sel_acia(p_sel_acia), .p_sel_dma(p_sel_dma), .p_sel_dmaaddr(p_sel_dmaaddr),
        .p_a(p_a), .p_rw(p_rw), .p_wdata(p_wdata), .p_rdata(p_rdata), .p_done(p_done),
        .p_sel_snd(p_sel_snd), .snd_rdata(snd_rdata), .snd_done(snd_done),
`ifdef DSP_ENABLE
        .p_sel_dsp(p_sel_dsp), .dsp_rdata(dsp_rdata), .dsp_done(dsp_done), .dsp_irq(dsp_irq), .dsp_ivr(dsp_ivr), .dsp_hfl(dsp_hfl), .p_iack6(p_iack6),
`endif
        .p_sel_ide(p_sel_ide), .ide_rdata(ide_rdata), .ide_done(ide_done),
        .p_sel_blt(p_sel_blt), .p_uds(p_uds), .p_lds(p_lds), .blt_rdata(blt_rdata), .blt_done(blt_done),
        .blt_br(blt_br), .blt_bg(blt_bg), .cpu_cyc_tog(cpu_cyc_tog),
        .p_iack_mfp(p_iack_mfp), .mfp_vector(mfp_vector), .mfp_dtack(mfp_dtack),
        .mfp_irq(mfp_irq), .vbl(vbl), .hbl(hbl),
        .vcount(vcount), .mon_rgb(mon_rgb), .jpad_a(jpad_a), .jpad_b(jpad_b), .jp_sel(jp_sel), .jp_wcnt(jp_wcnt), .nat_vdb(nat_vdb), .nat_vdbl(nat_vdbl), .fb_base(fb_base), .planes(planes), .hdbl(hdbl), .vdbl(vdbl),
        .height(height), .linebytes(linebytes), .lineoff_b(lineoff_b), .hscroll(hscroll),
        .st_pal_idx(st_pal_idx), .st_pal_rd(st_pal_rd),
        .fpal_wa(fpal_wa), .fpal_wd(fpal_wd), .fpal_we(fpal_we),
        .stpal_we(stpal_we), .stpal_wa(stpal_wa), .stpal_wd(stpal_wd), .st_shifter(st_shifter),
        .ym_porta(ym_porta), .ym_sample(ym_sample), .ym_tog(ym_tog), .fdc_hd(), .cpu_halted_n(cpu_halted_n),
        .dbg_pc(dbg_pc), .dbg_berr_count(dbg_berr_count), .dbg_berr_addr(dbg_berr_addr),
        .dbg_reset_out(dbg_reset_out), .dbg_io_addr(dbg_io_addr), .dbg_io_data(dbg_io_data),
        .dbg_fetch_count(dbg_fetch_count),
        .dbg_hht(dbg_hht), .dbg_vft(dbg_vft), .dbg_spshift(dbg_spshift), .dbg_shmode(dbg_shmode),
        .dbg_vco(dbg_vco),
        .geom_hbe(geom_hbe), .geom_hdb(geom_hdb), .geom_hde(geom_hde), .geom_vde(geom_vde), .geom_vmode(geom_vmode),   // BLI-55
        .geom_hbb(geom_hbb), .geom_vbb(geom_vbb), .geom_vbe(geom_vbe),
        .vc_tog(vc_tog), .vc_sel(vc_sel), .vc_wd(vc_wd),                                                   // BLI-55 S27
        .dbg_cycs(dbg_cycs), .dbg_ncyc(dbg_ncyc),
        .dbg_io_ring(dbg_io_ring), .dbg_pc_ring(dbg_pc_ring),
        .nv_wr_tog(nv_wr_tog), .nv_waddr(nv_waddr), .nv_wdata(nv_wdata),
        .nv_raddr(nv_raddr), .nv_rdata(nv_rdata),
        .nv_clr_tog(nv_clr_tog), .nv_dirty(nv_dirty)
    );

    wire [31:0] dbg_pc, dbg_berr_addr;
    wire [15:0] dbg_berr_count, dbg_io_addr, dbg_io_data, dbg_fetch_count;
    wire [15:0] dbg_hht, dbg_vft, dbg_spshift;
    wire [7:0]  dbg_shmode;
    wire [15:0] dbg_vco;
    wire [15:0] geom_hbe, geom_hdb, geom_hde, geom_vde, geom_vmode;   // BLI-55
    wire [15:0] geom_hbb, geom_vbb, geom_vbe;                          // BLI-55 S27
    wire        vc_tog;
    wire [1:0]  vc_sel;
    wire [7:0]  vc_wd;
    wire [23:0] vc_base;
    wire        vc_dirty;
    wire        dbg_reset_out;
    wire [383:0] dbg_cycs;
    wire [3:0]   dbg_ncyc;
    wire [255:0] dbg_io_ring, dbg_pc_ring;

    // ---- blitter $FF8A00 (falcon_blitter.v wraps the proven stBlitter.sv) ----
    wire        p_sel_snd;
    wire        p_sel_blt, p_uds, p_lds, blt_done, blt_br, blt_bg, cpu_cyc_tog, blt_irq_n;
    wire [15:0] blt_rdata;
    wire [127:0] blt_dbg;
    wire [255:0] blt_snap;
    wire [31:0]  scan_probe = 32'h0;     // f1s: scanout debug probe removed
    wire [23:1]  scan_probe_a = 23'h0;
    // BLI-46: blitter bus-master port to the IDE window
    wire        bi_ide_sel, bi_ide_rw, bi_ide_uds, bi_ide_lds;
    wire [5:1]  bi_ide_a;
    wire [15:0] bi_ide_wdata;
    falcon_blitter blitter (
        .clk_32(clk_32), .reset(por | user_reset | cold_reset), .pwr_up(por | cold_reset),
        .sel(p_sel_blt), .a(p_a[5:1]), .rw(p_rw), .uds(p_uds), .lds(p_lds), .wdata(blt_wd32),
        .rdata(blt_rdata), .done(blt_done),
        .br_want(blt_br), .bus_grant(blt_bg), .cpu_cyc_tog(cpu_cyc_tog),
        .grant_32(blt_g32), .m_tgl(blt_mtgl), .m_a(blt_ma), .m_we(blt_mwe), .m_wdata(blt_mwd),
        .acc_tgl(blt_acc_tgl), .g_busy(blt_g_busy), .m_eack(blt_m_eack), .m_ack(m_ack_c), .m_rdata(m_rdata_c), .cpu_ph(blt_cpu_ph), .irq_n(blt_irq_n), .dbg(blt_dbg), .dbg_snap(),
        .ide_sel(bi_ide_sel), .ide_a(bi_ide_a), .ide_rw(bi_ide_rw), .ide_uds(bi_ide_uds), .ide_lds(bi_ide_lds),
        .ide_wdata(bi_ide_wdata), .ide_rdata(ide_rdata), .ide_done(ide_done)
    );

    // ---- peripheral sub-bus (clk_32) ----
    // BLI-58 CDC: the clk_32 peripherals (MFP, ACIAs, floppy DMA) take the IO address from a clk_32 copy of io_a
    // (p_a32), not the clk_cpu flop through their read muxes (DSP13: io_a_1 -> pbus rdata / dma_d_r -0.66 ns).
    // io_a is latched on the same clk_cpu edge that raises io_cyc (and so the p_sel_* levels falcon_pbus samples
    // in its idle state), so p_a32 holds the new address from that same clk_32 edge on: mfp_cs / acia_cs / dma_cs
    // rise one clk_32 later and see it exactly as before - no added cycle. io_a only changes on the next cycle start.
    reg  [15:1] p_a32 = 15'd0;
    always @(posedge clk_32) p_a32 <= p_a;
    // MFP_CLK=24 / DMA_CLK=16: enough 4/8 MHz enables for dtack and the dma.v edge.
    wire        mfp_cs, mfp_ds_n, acia_cs, dma_cs, acia_E;
    wire [7:0]  mfp_d, acia_d;
    wire [15:0] fdc_cpu_d;
    falcon_pbus #(.MFP_CLK(24), .DMA_CLK(16)) pbus (
        .clk_32(clk_32), .reset(por | user_reset),
        .sel_mfp(p_sel_mfp), .sel_acia(p_sel_acia), .sel_dma(p_sel_dma), .sel_addr(p_sel_dmaaddr),
        .mfp_d(mfp_d), .acia_d(acia_d), .dma_d(fdc_cpu_d),
        .mfp_cs(mfp_cs), .mfp_ds_n(mfp_ds_n), .acia_cs(acia_cs), .dma_cs(dma_cs),
        .E(acia_E), .rdata(p_rdata), .done(p_done)
    );

    reg dma_cs_d;
    always @(posedge clk_32) dma_cs_d <= dma_cs;
    wire dma_wr_stb = dma_cs && !dma_cs_d && !p_rw;

    // DMA1: the arbiter's DMA port is shared by the floppy DMA and the DMA sound fetch. Owner mux in clk_32,
    // outputs registered (the controller samples them in clk_sd, keep that a flop-to-flop path). The owner only
    // changes while the registered request, the current owner's request and the ack are all low; floppy first.
    wire        fdc_req, fdc_we, snd_mreq, snd_mwe;
    wire [23:1] fdc_a, snd_ma;
    wire [15:0] fdc_d, snd_md;
    reg         own_snd = 1'b0;
    reg         dma_req_r = 1'b0, dma_we_r = 1'b0;
    reg  [23:1] dma_a_r = 23'd0;
    reg  [15:0] dma_d_r = 16'h0000;
    wire        own_req = own_snd ? snd_mreq : fdc_req;
    always @(posedge clk_32) begin
        dma_req_r <= own_req;
        dma_we_r  <= own_snd ? snd_mwe : fdc_we;
        dma_a_r   <= own_snd ? snd_ma : fdc_a;
        dma_d_r   <= own_snd ? snd_md : fdc_d;
        if (!dma_req_r && !own_req && !dma_ack) own_snd <= fdc_req ? 1'b0 : snd_mreq ? 1'b1 : own_snd;
    end
    assign dma_req = dma_req_r; assign dma_we = dma_we_r; assign dma_a = dma_a_r; assign dma_d = dma_d_r;
    wire        fdc_ack = dma_ack && !own_snd;
    wire        snd_mack = dma_ack && own_snd;

    // DMA1: DMA sound + crossbar
    wire        snd_done, sndint, soundint;
    wire [15:0] snd_rdata;
    reg  [15:0] snd_wd32 = 16'h0000;
    always @(posedge clk_32) snd_wd32 <= p_wdata;
    falcon_dmasnd dmasnd (
        .clk(clk_32), .reset(por | user_reset),
        .sel(p_sel_snd), .a(p_a[6:1]), .rw(p_rw), .uds(p_uds), .lds(p_lds), .wdata(snd_wd32),
        .rdata(snd_rdata), .done(snd_done),
        .m_req(snd_mreq), .m_we(snd_mwe), .m_a(snd_ma), .m_d(snd_md), .m_ack(snd_mack), .m_q(dma_q),
        .sndint(sndint), .soundint(soundint),
        .ym_sample(ym_sample), .ym_tog(ym_tog), .aud_swap(aud_swap),
        .out_l(snd_l), .out_r(snd_r), .out_tog(snd_tog)
`ifdef DSP_ENABLE
        , .ssi_slot_stb(ssi_stb), .ssi_tx_frame(ssi_txfr), .ssi_rx_frame(ssi_rxfr), .ssi_rx_en(ssi_rxen),
        .ssi_rx_data(ssi_rxd), .ssi_tx_data(ssi_txd), .ssi_tx_drv(ssi_drv),
        .ssi_hs_req(ssi_hsreq), .ssi_pc5(ssi_pc5)
`endif
    );
    wire [15:0] dsp_dbgpc;   // P100 HUD probe
`ifndef DSP_ENABLE
    wire [1:0] dsp_hfl = 2'b00;
    assign dsp_dbgpc = 16'h0; assign dsp_probe = 19'h0;
`endif
`ifdef DSP_ENABLE
    // DSP56001 (hdl/dsp/falcon_dsp.v). Reset = POR | user reset | YM port A bit 4.
    wire ssi_stb, ssi_txfr, ssi_rxfr, ssi_rxen, ssi_drv, ssi_hsreq, ssi_pc5; wire [15:0] ssi_rxd, ssi_txd;
    reg [7:0] dsp_wd32 = 8'hFF; always @(posedge clk_32) dsp_wd32 <= p_wdata[15:8];
    falcon_dsp dsp (
        .clk_32(clk_32), .reset(por | user_reset), .ym_rst(ym_porta[4]),
        .sel(p_sel_dsp), .a({p_a[5:1], !p_uds}), .rw(p_rw), .wdata(dsp_wd32), .rdata(dsp_rdata), .done(dsp_done),
        .iack6(p_iack6), .mfp_int(mfp_irq), .ext_int_n(1'b1), .irq(dsp_irq), .ivr(dsp_ivr), .hflags(dsp_hfl),
        .ssi_slot_stb(ssi_stb), .ssi_tx_frame(ssi_txfr), .ssi_rx_frame(ssi_rxfr), .ssi_rx_en(ssi_rxen),
        .ssi_rx_data(ssi_rxd), .ssi_tx_data(ssi_txd), .ssi_tx_drv(ssi_drv),
        .ssi_hs_play_req(ssi_hsreq), .ssi_tx_valid(ssi_pc5), .dbg_dsp_pc(), .dbg_flags());
    assign dsp_dbgpc = 16'h0;   // f1s: DSP debug export removed
    assign dsp_probe = 19'h0;   // f1s: Hmmm DSP probe removed
`endif

    // IDE1: Falcon IDE, two devices on SD image slots 2/3 (falcon_ide.v, docs/IDE_PLAN.md)
    wire        p_sel_ide, ide_done, ide_irq;
    wire [15:0] ide_rdata;
    reg  [15:0] ide_wd32 = 16'h0000;
    always @(posedge clk_32) ide_wd32 <= p_wdata;
    // BLI-46: the register port is shared by the CPU and the blitter's bus-master cycles in $F00000-$F0003F. They cannot
    // overlap: falcon_bus grants the blitter only in S_IDLE, between CPU cycles, and starts no CPU cycle until the
    // blitter releases the bus (br_want, which stays up until the blitter's last cycle has ended), so p_sel_ide is low
    // whenever bi_ide_sel is high. The blitter side is all clk_32 registers; the mux only feeds falcon_ide's inputs.
    wire        ide_h_sel = p_sel_ide | bi_ide_sel;
    wire [5:1]  ide_h_a   = bi_ide_sel ? bi_ide_a   : p_a[5:1];
    wire        ide_h_rw  = bi_ide_sel ? bi_ide_rw  : p_rw;
    wire        ide_h_uds = bi_ide_sel ? bi_ide_uds : p_uds;
    wire        ide_h_lds = bi_ide_sel ? bi_ide_lds : p_lds;
    wire [15:0] ide_h_wd  = bi_ide_sel ? bi_ide_wdata : ide_wd32;
    falcon_ide ide (
        .clk(clk_32), .reset(por | user_reset),
        .sel(ide_h_sel), .a(ide_h_a), .rw(ide_h_rw), .uds(ide_h_uds), .lds(ide_h_lds), .wdata(ide_h_wd),
        .rdata(ide_rdata), .done(ide_done), .irq(ide_irq),
        .id_we(ide_id_we), .id_addr(ide_id_addr), .id_d(ide_id_d), .id_set(ide_id_set), .cfg_swap(ide_swap),
        .img_mounted(ide_img_mounted), .img_size(ide_img_size),
        .sd_lba(ide_sd_lba), .sd_rd(ide_sd_rd), .sd_wr(ide_sd_wr), .sd_ack(ide_sd_ack), .sd_err(ide_sd_err),
        .sd_buff_addr(ide_sd_buff_addr), .sd_dout(ide_sd_dout), .sd_din(ide_sd_din), .sd_dout_strobe(ide_sd_dout_strobe),
        .dbg()
    );

    wire fdc_irq;
    wire       scsi_reg_wr, scsi_reg_rd, scsi_drq, scsi_dack, scsi_dma_busy, scsi_irq;
    wire [2:0] scsi_reg_a;
    wire [7:0] scsi_reg_wdata, scsi_reg_rdata, scsi_dack_wdata, scsi_dack_rdata;
    falcon_fdc fdc (
        .clk_32(clk_32), .clk8_en(clk8_en), .reset(por | user_reset),
        .sel_dma(dma_cs && !p_a32[3]), .sel_addr(dma_cs && p_a32[3]),
        .a(p_a32[3:1]), .rw(p_rw), .wr_stb(dma_wr_stb), .din(p_wdata), .dout(fdc_cpu_d),
        .irq(fdc_irq), .ym_porta(ym_porta),
        .ram_req(fdc_req), .ram_we(fdc_we), .ram_a(fdc_a), .ram_wdata(fdc_d),
        .ram_ack(fdc_ack), .ram_rdata(dma_q),
        .img_mounted(fdc_img_mounted), .img_size(fdc_img_size), .img_wp(fdc_img_wp),
        .sd_lba(fdc_sd_lba), .sd_rd(fdc_sd_rd), .sd_wr(fdc_sd_wr), .sd_ack(fdc_sd_ack),
        .sd_err(fdc_sd_err), .sd_buff_addr(fdc_sd_buff_addr), .sd_dout(fdc_sd_dout),
        .sd_din(fdc_sd_din), .sd_dout_strobe(fdc_sd_dout_strobe),
        .scsi_reg_wr(scsi_reg_wr), .scsi_reg_rd(scsi_reg_rd), .scsi_reg_a(scsi_reg_a), .scsi_reg_wdata(scsi_reg_wdata),
        .scsi_reg_rdata(scsi_reg_rdata), .scsi_drq(scsi_drq), .scsi_dack(scsi_dack), .scsi_dack_wdata(scsi_dack_wdata),
        .scsi_dack_rdata(scsi_dack_rdata), .scsi_dma_busy(scsi_dma_busy),
        .floppy_step(floppy_step)
    );

    // SCSI1: Falcon SCSI-2 port, NCR 5380 + disk targets (SCSI ID 0-6) on SD image slots 5/6/7/1/8/9/10 (falcon_scsi.v)
    falcon_scsi scsi (
        .clk(clk_32), .reset(por | user_reset),
        .reg_a(scsi_reg_a), .reg_wr(scsi_reg_wr), .reg_rd(scsi_reg_rd), .reg_wdata(scsi_reg_wdata), .reg_rdata(scsi_reg_rdata),
        .drq(scsi_drq), .dack(scsi_dack), .dack_wdata(scsi_dack_wdata), .dack_rdata(scsi_dack_rdata), .dma_busy(scsi_dma_busy),
        .irq(scsi_irq),
        .cfg_we(scsi_cfg_we), .cfg_addr(scsi_cfg_addr), .cfg_d(scsi_cfg_d), .cfg_id_we(scsi_cfg_id_we), .cfg_unit(scsi_cfg_unit),
        .cfg_id(scsi_cfg_id), .cfg_wp(scsi_cfg_wp),
        .img_mounted(scsi_img_mounted), .img_size(scsi_img_size),
        .sd_lba(scsi_sd_lba), .sd_rd(scsi_sd_rd), .sd_wr(scsi_sd_wr), .sd_ack(scsi_sd_ack), .sd_err(scsi_sd_err),
        .sd_buff_addr(scsi_sd_buff_addr), .sd_dout(scsi_sd_dout), .sd_din(scsi_sd_din), .sd_dout_strobe(scsi_sd_dout_strobe),
        .dbg()
    );

    wire        kbd_acia_irq, midi_acia_irq;
    wire [7:0]  kbd_acia_d, midi_acia_d;
    wire        ikbd_tx, ikbd_rx;
    wire        acia_irq = kbd_acia_irq | midi_acia_irq;
    assign acia_d = p_a32[2] ? midi_acia_d : kbd_acia_d;

    // Keyboard ACIA + IKBD: the ST core's real path (atarist.v), unchanged modules.
    // ikbd.sv (HD63701 + MCU_BIROM ikbd.hex) on clk_32 with DIV=4 (2 MHz enables,
    // as the ST core); acia.v on the pbus E enable, 500 kHz rx/tx clock from clk_32.
    // Matrix/mouse/joystick come from the same helper hid.v as the ST core.
    // falcon_ikbd_acia.v (Hybrid030 M5 stub) is no longer instantiated.
    ikbd #(.DIV(4)) ikbd (
        .clk(clk_32), .res(por | user_reset),
        .tx(ikbd_tx), .rx(ikbd_rx),
        .matrix_out(keyboard_matrix_out), .matrix_in(keyboard_matrix_in),
        .caps_lock(),
        .joystick0({joy0[5:4], joy0[0], joy0[1], joy0[2], joy0[3]}),
        .joystick1({joy1[4], joy1[0], joy1[1], joy1[2], joy1[3]})
    );

    acia #(.INPUT_FILTER(0)) kbd_acia (
        .clk(clk_32), .E(acia_E), .reset(por | user_reset),
        .din(p_wdata[15:8]), .sel(acia_cs && !p_a32[2]), .rs(p_a32[1]), .rw(p_rw),
        .dout(kbd_acia_d), .irq(kbd_acia_irq),
        .rxtxclk_sel(1'b0), .dout_strobe(),
        .rx(ikbd_tx), .tx(ikbd_rx)
    );

    // HUD: keyboard ACIA traffic (clk_32). RX = CPU reads of RDR ($FFFC02),
    // TX = CPU writes of TDR. joy_chg counts changes of the helper mouse/joy0 bits.
    wire kacc = acia_cs && !p_a32[2] && p_a32[1];
    reg  kacc_d;
    reg [15:0] k_rxc;
    reg [11:0] k_txc;
    reg [7:0]  k_rxd, k_txd, k_jch;
    reg [5:0]  joy0_d;
    always @(posedge clk_32) begin
        kacc_d <= kacc;
        joy0_d <= joy0;
        if (por) begin
            k_rxc <= 16'd0; k_txc <= 12'd0; k_rxd <= 8'd0; k_txd <= 8'd0; k_jch <= 8'd0;
        end else begin
            if (kacc && !kacc_d && p_rw)  begin k_rxc <= k_rxc + 16'd1; k_rxd <= kbd_acia_d; end
            if (kacc && !kacc_d && !p_rw) begin k_txc <= k_txc + 12'd1; k_txd <= p_wdata[15:8]; end
            if (joy0 != joy0_d) k_jch <= k_jch + 8'd1;
        end
    end
    // s6 = {rx count, last rx, last tx}; s7 = {tx count, 0, 0, kbd irq, GPIP4 pin, joy changes, 00, joy0}
    wire [63:0] ikbd_dbg = { {k_txc, 2'b00, kbd_acia_irq, !acia_irq, k_jch, 2'b00, joy0},
                             {k_rxc, k_rxd, k_txd} };

    acia midi_acia (
        .clk(clk_32), .E(acia_E), .reset(por | user_reset),
        .din(p_wdata[15:8]), .sel(acia_cs && p_a32[2]), .rs(p_a32[1]), .rw(p_rw),
        .dout(midi_acia_d), .irq(midi_acia_irq),
        .rxtxclk_sel(1'b0), .dout_strobe(),
        .rx(1'b1), .tx()
    );

    // GPIP: Hybrid030 / DESIGN.md. DMA1: GPIP7 = SNDINT, timer A input = SOUNDINT (falcon_dmasnd, 1 = idle). GPIP5 = !FDC IRQ
    // (IDE1: wired-OR with the IDE INTRQ, as Hatari MFP_GPIP_LINE_FDC_HDC). GPIP4 = !ACIA IRQ. GPIP3 = blitter INTn (low = done), as atarist.v.
    wire [7:0] mfp_gpio_in = {sndint, 1'b1, !(fdc_irq || ide_irq || scsi_irq), !acia_irq, blt_irq_n, 2'b11, 1'b1};
    wire       mfp_int;
    assign mfp_irq = mfp_int;
    assign mfp_vector = mfp_d;   // during IACK, mfp.v puts the vector on dout

    mfp mfp (
        .clk(clk_32), .clk_en(mhz4_en), .reset(por | user_reset),
        .din(p_wdata[7:0]), .sel(mfp_cs), .addr(p_a32[5:1]), .ds(mfp_ds_n), .rw(p_rw),
        .dout(mfp_d), .irq(mfp_int), .iack(p_iack_mfp), .dtack(mfp_dtack),
        .serial_status_out(),
        .serial_data_out_available(), .serial_strobe_out(1'b0), .serial_data_out(),
        .serial_data_in_free(), .serial_strobe_in(1'b0), .serial_data_in(8'd0),
        .clk_ext(clk_mfp_en), .t_i({tb_de, soundint}), .i(mfp_gpio_in)
    );

    wire        nat_go;     // VID-SPLIT 3: native line start (RGB frame-buffer decode)
    wire [9:0]  nat_line;
    wire [23:0] fb_base_v;   // FB-LATCH: base latched at the picture start (VDB) by vtim (BLI-55 S25)
    wire        vt_base_ld;  // BLI-55 S25: vtim reloaded fb_base_v (VGA scanout first-line prefetch)
    // TT1 timing: Videl mode registers (clk_cpu030) feed the scanout line-fetch length (nb_now -> lf_n) through a long
    // combinational cone; TT1 placement failed clk_cpu030 -> clk32_core by 4.3 ns (spshift -> lf_n, 35.7 ns data).
    // One clk_32 register stage (quasi-static values, one clk_32 of latency is invisible), like falcon_videl_timing.
    (* syn_preserve = 1 *) reg [3:0]  planes_s32 = 4'd0;
    (* syn_preserve = 1 *) reg        st_shifter_s32 = 1'b1, hdbl_s32 = 1'b0, vdbl_s32 = 1'b0;
    (* syn_preserve = 1 *) reg [9:0]  height_s32 = 10'd0;
    (* syn_preserve = 1 *) reg [11:0] linebytes_s32 = 12'd0;
    (* syn_preserve = 1 *) reg [11:0] lineoff_s32 = 12'd0;   // BLI-55 S7
    (* syn_preserve = 1 *) reg [3:0]  hscroll_s32 = 4'd0;    // BLI-77
    // BLI-77: RGB monitor (15 kHz) with Videl line doubling (VMODE bit 0): every native line is two monitor lines, each
    // shown on two HDMI rows, so 4 rows per native line. videl_regs' height is already halved for VMODE bit 0, so the
    // picture only gets this when 4 x height fits the 480 rows (<= 120 lines; Sonolumineszenz 3D scenes: 100). VGA
    // (31 kHz, where VMODE bit 0 is the normal double scan) keeps 2 rows.
    // BLI-66: 100 Hz VGA (short vertical total: VFT in 256..767 half-lines = 129..384 monitor lines at 31.5 kHz,
    // e.g. $0275/$0277 = 315/316 lines ~100 Hz, vs 60 Hz VGA $0419 = 525 lines). Like 15 kHz RGB (~313 lines),
    // each monitor line spans 2 HDMI rows on 640x480@60 (so VMODE[0]=1 line doubling gives 4 HDMI rows/native line,
    // vquad), and the native 100 Hz beam runs free-running through the triple-buffered DDR3 frame buffer (use_fb).
    (* syn_preserve = 1 *) reg        vga100_s32 = 1'b0;
    (* syn_preserve = 1 *) reg        vquad_s32 = 1'b0;
    always @(posedge clk_32) begin
        planes_s32 <= planes; st_shifter_s32 <= st_shifter; hdbl_s32 <= hdbl; vdbl_s32 <= vdbl;
        height_s32 <= height; linebytes_s32 <= linebytes;
        lineoff_s32 <= lineoff_b;
        hscroll_s32 <= hscroll;
        vga100_s32 <= !mon_rgb && ((dbg_vft[10:8] == 3'd1) || (dbg_vft[10:8] == 3'd2));
        vquad_s32  <= (mon_rgb || vga100_s32) && nat_vdbl && vdbl && (height != 10'd0) && (height <= 10'd120);
    end
    assign fb_vquad = vquad_s32;

    // BLI-55 (screenmodes1): VIDEL timing registers for falcon_videl_geom, one clk_32 register stage in the same
    // quasi-static _s32 style (clk_cpu030 -> clk_32, values stable for whole frames). No new kind of crossing.
    // HHT = dbg_hht, VDB = nat_vdb. The Vsetmode word the model uses is rebuilt here from what the hardware has:
    //   VGA (bit 4) = ~mon_rgb (helper option V); bpp code = planes; ST-compat (bit 7) = st_shifter (approximate);
    //   80 col (bit 3) = virtual line width linebytes*8/bpp >= 512 (40-col 320/384, 80-col 640/768/832).
    (* syn_preserve = 1 *) reg [15:0] geom_hht_s32 = 16'd0, geom_hbe_s32 = 16'd0, geom_hdb_s32 = 16'd0, geom_hde_s32 = 16'd0;
    (* syn_preserve = 1 *) reg [15:0] geom_vdb_s32 = 16'd0, geom_vde_s32 = 16'd0, geom_vmode_s32 = 16'd0;
    (* syn_preserve = 1 *) reg [15:0] geom_mode_s32 = 16'd0;
    (* syn_preserve = 1 *) reg [15:0] geom_hbb_s32 = 16'd0, geom_vbb_s32 = 16'd0, geom_vbe_s32 = 16'd0, geom_vft_s32 = 16'd0;   // S27
    reg  [15:0] geom_vw;          // virtual line width in pixels = linebytes * 8 / bpp
    reg  [2:0]  geom_bppc;
    always @(*) begin
        case (planes_s32)
            4'd0:    begin geom_bppc = 3'd4; geom_vw = {5'd0, linebytes_s32[11:1]}; end   // true colour, 16 bpp
            4'd1:    begin geom_bppc = 3'd0; geom_vw = {1'd0, linebytes_s32, 3'd0}; end
            4'd2:    begin geom_bppc = 3'd1; geom_vw = {2'd0, linebytes_s32, 2'd0}; end
            4'd8:    begin geom_bppc = 3'd3; geom_vw = {4'd0, linebytes_s32};       end
            default: begin geom_bppc = 3'd2; geom_vw = {3'd0, linebytes_s32, 1'd0}; end   // 4 planes
        endcase
    end
    always @(posedge clk_32) begin
        geom_hht_s32   <= dbg_hht;
        geom_hbe_s32   <= geom_hbe;
        geom_hdb_s32   <= geom_hdb;
        geom_hde_s32   <= geom_hde;
        geom_vdb_s32   <= nat_vdb;
        geom_vde_s32   <= geom_vde;
        geom_vmode_s32 <= geom_vmode;
        geom_hbb_s32   <= geom_hbb; geom_vbb_s32 <= geom_vbb; geom_vbe_s32 <= geom_vbe; geom_vft_s32 <= dbg_vft;   // S27
        geom_mode_s32  <= {8'd0, st_shifter_s32, 2'd0, ~mon_rgb, (geom_vw >= 16'd512), geom_bppc};
    end
    wire [11:0] geom_width;
    wire [10:0] geom_height;
    wire signed [12:0] geom_hoff;
    wire        geom_st_path;
    wire signed [11:0] geom_xsh, geom_ysh;   // BLI-55 S27: picture position from the Videl border registers
    falcon_videl_geom u_videl_geom (   // outputs feed falcon_scanout geom_* (GEOM_PLACE) below
        .clk_32(clk_32), .mode(geom_mode_s32),
        .hht(geom_hht_s32), .hbe(geom_hbe_s32), .hdb(geom_hdb_s32), .hde(geom_hde_s32),
        .vdb(geom_vdb_s32), .vde(geom_vde_s32), .vmode(geom_vmode_s32),
        .hbb(geom_hbb_s32), .vbb(geom_vbb_s32), .vbe(geom_vbe_s32), .vft(geom_vft_s32), .hdbl(hdbl_s32), .vdbl(vdbl_s32),
        .xsh(geom_xsh), .ysh(geom_ysh),
        .width(geom_width), .height(geom_height), .hoff(geom_hoff), .st_path(geom_st_path)
    );
    falcon_scanout #(.GEOM_PLACE(1)) scanout (   // BLI-55: centre non-stock Falcon pictures
        .clk_32(clk_32), .clk_pixel(clk_pixel), .reset(por | cold_reset),
        .fb_base(fb_base_v), .planes(planes_s32), .st_shifter(st_shifter_s32), .hdbl(hdbl_s32), .vdbl(vdbl_s32),
        .height(height_s32), .linebytes(linebytes_s32), .lineoff_b(lineoff_s32), .hscroll(hscroll_s32), .vquad(vquad_s32), .dbg_pal(),
        .geom_width(geom_hht_s32 == 16'd0 ? 12'd0 : geom_width), .geom_height(geom_height), .geom_st_path(geom_st_path), .geom_xsh(geom_xsh), .geom_ysh(geom_ysh),   // BLI-55, clk_32; S14: HHT 0 (Videl not programmed, reset) = never placed
        .use_fb(mon_rgb || vga100_s32), .nat_go(nat_go), .base_ld(vt_base_ld), .vc_base(vc_base), .vc_dirty(vc_dirty), .nat_line(nat_line), .dbg_probe(), .dbg_probe_a(),
        .stpal_we(stpal_we), .stpal_wa(stpal_wa), .stpal_wd(stpal_wd),
        .fpal_we(fpal_we), .fpal_wa(fpal_wa), .fpal_wd(fpal_wd),
        .ram_req(vid_req), .ram_rd2(vid_rd2), .ram_a(vid_a),
        .ram_ack(vid_ack), .ram_q(vid_q), .ram_q2(vid_q2),
        .lf_tgl(lf_tgl), .lf_a(lf_a), .lf_n(lf_n), .lf_bank(lf_bank), .lf_done_tgl(lf_done_tgl), .lf_ra(lf_ra), .lf_q(lf_q),
        .cx(cx), .cy(cy), .hsync(hsync), .vsync(vsync), .de(de),
        .vr(scan_r), .vg(scan_g), .vb(scan_b),
        .vbl(), .hbl(), .tb_de(), .vcount(), .underrun(scan_underrun),
        .vtop_o(scan_vtop), .vbot_o(scan_vbot), .fs_tgl(scan_fs_tgl),
        .fb_we_o(fb_we), .fb_x_o(fb_x), .fb_d_o(fb_d), .fb_line_o(fb_line),
        .fb_on_o(fb_on), .fb_hdmi_o(fb_hdmi)
    );

    // VID-SPLIT step 1+2: native Videl beam timing (clk_32) drives TBI, HBL, VBL and the
    // $FF8205/07/09 counter, as gstmcu does in the ST core; HDMI stays a reader.
    // fb_base / linebytes: clk_cpu -> clk_32 through a dual-clock BSRAM (falcon_fb_base_x,
    // same idea as VQ2). The live clk_cpu fb_base -> vtim.line_base hop failed
    // timing_pairs on D3P9 (-0.522 ns) and D3P10 (-2.342 ns).
    wire [23:0] fb_base_32;
    wire [11:0] linebytes_32;
    wire [11:0] lineoff_32;    // BLI-55 S7
    reg  [1:0]  por_c = 2'b11;
    always @(posedge clk_cpu) por_c <= {por_c[0], por | cold_reset};
    falcon_fb_base_x u_fbx (
        .clk_cpu(clk_cpu), .clk_32(clk_32), .reset_cpu(por_c[1]),
        .fb_base_c(fb_base), .linebytes_c(linebytes), .lineoff_c(lineoff_b),
        .fb_base_32(fb_base_32), .linebytes_32(linebytes_32), .lineoff_32(lineoff_32)
    );
    falcon_videl_timing vtim (
        .clk_32(clk_32), .reset(por | cold_reset), .mon_rgb(mon_rgb),
        .vft(dbg_vft), .vdb(nat_vdb), .vdbl(nat_vdbl), .height(height),
        .fb_base(fb_base_32), .linebytes(linebytes_32), .lineoff_b(lineoff_32),
        .hdmi_vtop(scan_vtop), .hdmi_fs_tgl(scan_fs_tgl),
        .fb_base_l(fb_base_v), .de(tb_de), .hbl(hbl), .vbl(vbl), .frame_start(), .vcount(vcount),
        .line_go(nat_go), .base_ld(vt_base_ld), .pline_o(nat_line), .vl_o(), .hc_o(),
        .vc_tog(vc_tog), .vc_sel(vc_sel), .vc_wd(vc_wd),
        .line_base_o(vc_base), .vc_dirty(vc_dirty)
    );

    // Colour bars + a bottom debug tray while the TOS loader holds the CPU
    // in reset (or on a bad image). 3196a13c board grabs had a navy tray and
    // no yellow bar: that is also what busy=1 and sect=0 looks like, so it
    // does not prove the loader never started. The 3196a13c helper log had
    // "DRV 4: inserted. Size = 524288", "enable direct mapping @744008", then
    // "spourious interrupt" — sd_card only raises that IRQ on a rising
    // rstart/wstart while direct_enable is still 0, so tos_sd_rd likely went
    // high before CMD 6 finished. The tray now has sticky coloured blocks
    // so one grab shows where the path stopped.
    wire [7:0] scan_r, scan_g, scan_b;
    wire       ld_busy;
    wire [9:0] ld_sect;

    // Sticky flags on clk_32 (por32 only). Live bits 6/7/10 follow the inputs.
    // margin-clean: the 12 status dots (and loader_status[31:16] for the helper's port status, which no helper code reads)
    // are only built with `define LOADER_FLAGS (off by default: 0 = no dot lit, same as "nothing seen yet").
    // The tray, the sector bits and the yellow progress strip stay.
`ifdef LOADER_FLAGS
    reg [15:0] ld_flags;
    always @(posedge clk_32) begin
        if (loader_reset) begin
            ld_flags <= 16'd0;
        end else begin
            if (dbg_mnt)                         ld_flags[0]  <= 1'b1; // mount-seen
            if (dbg_mnt && dbg_mnt_size == 32'd524288)
                                                 ld_flags[1]  <= 1'b1; // size-ok
            if (dbg_mnt && dbg_mnt_size != 32'd524288)
                                                 ld_flags[11] <= 1'b1; // size-bad (eject or wrong)
            if (tos_img_mounted)                 ld_flags[2]  <= 1'b1; // go-seen
            if (ld_busy)                         ld_flags[3]  <= 1'b1; // busy-seen
            if (tos_sd_rd)                       ld_flags[4]  <= 1'b1; // sd_rd issued
            if (tos_sd_ack)                      ld_flags[5]  <= 1'b1; // sd_ack seen
            ld_flags[6]  <= ram_ready;                                 // live
            ld_flags[7]  <= dbg_hold;                                  // live
            if (tos_sd_dout_strobe)              ld_flags[8]  <= 1'b1; // byte strobe
            if (ld_ack)                          ld_flags[9]  <= 1'b1; // ram ack
            ld_flags[10] <= dbg_sticky;                                // live, waiting
        end
    end
`else
    wire [15:0] ld_flags = 16'd0;
`endif
    assign loader_status = { ld_flags, 6'd0, ld_sect };

    reg  [1:0] rst_s, busy_s, err_s;
    reg  [9:0] sect_s, sect_p;
`ifdef LOADER_FLAGS
    reg [15:0] flg_s, flg_p;
`else
    wire [15:0] flg_p = 16'd0;
`endif
    always @(posedge clk_pixel) begin
        rst_s  <= { rst_s[0],  cpu_reset };
        busy_s <= { busy_s[0], ld_busy   };
        err_s  <= { err_s[0],  tos_err   };
        sect_s <= ld_sect;
        sect_p <= sect_s;
`ifdef LOADER_FLAGS
        flg_s  <= ld_flags;
        flg_p  <= flg_s;
`endif
    end
    // 8 CEA-style 75% bars across 640 px (cx[9:7]).
    reg [23:0] bar_rgb;
    always @(*) begin
        case (cx[9:7])
            3'd0: bar_rgb = 24'hC0C0C0;
            3'd1: bar_rgb = 24'hC0C000;
            3'd2: bar_rgb = 24'h00C0C0;
            3'd3: bar_rgb = 24'h00C000;
            3'd4: bar_rgb = 24'hC000C0;
            3'd5: bar_rgb = 24'hC00000;
            3'd6: bar_rgb = 24'h0000C0;
            default: bar_rgb = 24'h000000;
        endcase
    end
    // 12 x 16 px flag blocks at the left of the tray, then 10 sector bits
    // (8 px each, x=192..271), then a yellow progress strip from x=272.
    // 0 mount-seen white, 1 size-ok green, 2 go yellow, 3 busy magenta,
    // 4 sd_rd blue, 5 sd_ack cyan, 6 ram_ready lime (live), 7 hold red (live),
    // 8 strobe teal, 9 ram_ack pink, 10 sticky orange (live), 11 size-bad maroon.
    reg [23:0] flag_rgb;
    always @(*) begin
        case (cx[7:4])
            4'd0:  flag_rgb = 24'hF0F0F0;
            4'd1:  flag_rgb = 24'h00C000;
            4'd2:  flag_rgb = 24'hF0C000;
            4'd3:  flag_rgb = 24'hC000C0;
            4'd4:  flag_rgb = 24'h3060FF;
            4'd5:  flag_rgb = 24'h00C0C0;
            4'd6:  flag_rgb = 24'h80FF00;
            4'd7:  flag_rgb = 24'hFF2020;
            4'd8:  flag_rgb = 24'h00E0C0;
            4'd9:  flag_rgb = 24'hFF80C0;
            4'd10: flag_rgb = 24'hFF8000;
            default: flag_rgb = 24'h800000;
        endcase
    end
    wire [3:0]  flag_i   = cx[7:4];
    wire        flag_on  = (flag_i < 4'd12) && flg_p[flag_i];
    wire        in_flags = (cy >= 10'd464) && (cx < 10'd192);
    // 10 sector bits at x=192..271, 8 px each, MSB at the left (no divider)
    wire [6:0]  bit_raw  = cx[9:3] - 7'd24;      // (cx-192)>>3, valid when in_bits
    wire [3:0]  bit_div  = bit_raw[3:0];
    wire        in_bits  = (cy >= 10'd464) && (cx >= 10'd192) && (cx < 10'd272);
    wire        bit_on   = in_bits && sect_p[4'd9 - bit_div];
    wire [12:0] prog_x   = 13'd272 + ({3'd0, sect_p} * 13'd23 / 13'd64); // 272..639
    wire        in_tray  = (rst_s[1] | err_s[1]) && (cy >= 10'd464);
    wire        in_prog  = in_tray && (cx >= 10'd272) && ({3'd0, cx} < prog_x);
    wire        show_bar = rst_s[1] | err_s[1];
    wire [7:0]  tray_r, tray_g, tray_b;
    assign tray_r = in_flags ? (flag_on ? flag_rgb[23:16] : 8'h18) :
                    in_bits  ? (bit_on  ? 8'hF0 : 8'h18) :
                    in_prog  ? 8'hFF :
                               8'h20;
    assign tray_g = in_flags ? (flag_on ? flag_rgb[15:8]  : 8'h18) :
                    in_bits  ? (bit_on  ? 8'hF0 : 8'h18) :
                    in_prog  ? 8'hC0 :
                               8'h20;
    assign tray_b = in_flags ? (flag_on ? flag_rgb[7:0]   : 8'h18) :
                    in_bits  ? (bit_on  ? 8'hF0 : 8'h18) :
                    in_prog  ? 8'h00 :
                               8'h40;
    // Always-on hex overlay (clk_pixel). Sampled at the start of each frame
    // so a grab is internally consistent. 2-flop the source bits first.
    reg [31:0] pc_s, pc_p, ba_s, ba_p, crc_s, crc_p;
    reg [15:0] ioa_s, ioa_p, iod_s, iod_p, bc_s, bc_p, fc_s, fc_p;
    reg [15:0] hht_s, hht_p, vft_s, vft_p, sp_s, sp_p;
    reg [11:0] lb_s, lb_p;
    reg [23:0] vb_s, vb_p;
    reg [9:0]  ht_s, ht_p;
    reg [7:0]  sh_s, sh_p;
    reg [3:0]  pl_s, pl_p;
    reg        ro_s, ro_p, hl_s, hl_p, rr_s, rr_p, vbll_s, vbll_p, hd_s, hd_p, vd_s, vd_p;
    reg [383:0] cycs_s, cycs_p;
    reg [3:0]   ncyc_s, ncyc_p;
    reg [255:0] ioring_s, ioring_p, pcring_s, pcring_p;
    always @(posedge clk_pixel) begin
        pc_s  <= dbg_pc;           pc_p  <= pc_s;
        ba_s  <= {4'hD, 2'b00, dsp_hfl, 8'h00, dsp_dbgpc};   ba_p  <= ba_s;   // P100: HUD berr_addr = D,flags{TXDE,RXDF},DSP PC
        crc_s <= tos_crc;          crc_p <= crc_s;
        ioa_s <= dbg_io_addr;      ioa_p <= ioa_s;
        iod_s <= dbg_io_data;      iod_p <= iod_s;
        bc_s  <= dbg_berr_count;   bc_p  <= bc_s;
        fc_s  <= dbg_fetch_count;  fc_p  <= fc_s;
        hht_s <= dbg_hht;          hht_p <= hht_s;
        vft_s <= dbg_vft;          vft_p <= vft_s;
        sp_s  <= dbg_spshift;      sp_p  <= sp_s;
        lb_s  <= linebytes;        lb_p  <= lb_s;
        vb_s  <= fb_base;          vb_p  <= vb_s;
        ht_s  <= height;           ht_p  <= ht_s;
        sh_s  <= dbg_shmode;       sh_p  <= sh_s;
        pl_s  <= planes;           pl_p  <= pl_s;
        ro_s  <= dbg_reset_out;    ro_p  <= ro_s;
        hl_s  <= ~cpu_halted_n;    hl_p  <= hl_s;
        rr_s  <= ram_ready;        rr_p  <= rr_s;
        vbll_s<= vbl;              vbll_p<= vbll_s;
        hd_s  <= hdbl;             hd_p  <= hd_s;
        vd_s  <= vdbl;             vd_p  <= vd_s;
        // S8d DEBUG: HUD row 3 yellow slot (old _frclock, vlog1 = 0 since 8a0cc24) = 0000 + {pll_wdog status, lock losses}
        cycs_s<= {dbg_cycs[383:192], 16'h0000, dbg_lock, dbg_cycs[159:0]};   cycs_p<= cycs_s;
        ncyc_s<= dbg_ncyc;         ncyc_p<= ncyc_s;
        // (dialog debug build 2: rows 6-7 = frozen blitter start ring, slot k = entry k, oldest first)
        ioring_s<= w_ring;
        ioring_p<= ioring_s;
        // HUD row 9: slots 4-5 live blitter debug, slots 6-7 keyboard ACIA/IKBD, once the ring has frozen at
        // the first BERR (always the expected $FF8E09 probe); row 8 keeps the frozen context.
        // (dialog debug build: slots 4-7 = blitter flags, {halftone0, fills}, fill history; IKBD dropped)
        // (BLI-9: row 9 slot 7 = scanout pixel probe at native line 100, col 320 instead of blitter d_first)
        pcring_s<= (dbg_berr_count != 16'd0) ? {scan_probe, {5'd0, w_seq, w_nblt}, {8'd0, scan_probe_a, 1'b0}, blt_dbg[31:0], dbg_pc_ring[127:0]} : dbg_pc_ring;
        pcring_p<= pcring_s;
    end
    // Freeze a consistent snapshot at the first pixel of the frame.
    reg [31:0] pc_f, ba_f, crc_f;
    reg [15:0] ioa_f, iod_f, bc_f, fc_f, hht_f, vft_f, sp_f;
    reg [11:0] lb_f;
    reg [23:0] vb_f;
    reg [9:0]  ht_f;
    reg [7:0]  sh_f, frame_f, frame_c;
    reg [3:0]  pl_f;
    reg        ro_f, hl_f, rr_f, vbll_f, hd_f, vd_f, crst_f, terr_f;
    reg [383:0] cycs_f;
    reg [3:0]   ncyc_f;
    reg [255:0] ioring_f, pcring_f;
    always @(posedge clk_pixel) begin
        if (cx == 10'd0 && cy == 10'd0) begin
            pc_f   <= pc_p;
            ba_f   <= ba_p;
            crc_f  <= crc_p;
            ioa_f  <= ioa_p;
            iod_f  <= iod_p;
            bc_f   <= bc_p;
            fc_f   <= fc_p;
            hht_f  <= hht_p;
            vft_f  <= vft_p;
            sp_f   <= sp_p;
            lb_f   <= lb_p;
            vb_f   <= vb_p;
            ht_f   <= ht_p;
            sh_f   <= sh_p;
            pl_f   <= pl_p;
            ro_f   <= ro_p;
            hl_f   <= hl_p;
            rr_f   <= rr_p;
            vbll_f <= vbll_p;
            hd_f   <= hd_p;
            vd_f   <= vd_p;
            crst_f <= rst_s[1];
            terr_f <= err_s[1];
            cycs_f <= cycs_p;
            ncyc_f <= ncyc_p;
            ioring_f <= ioring_p;
            pcring_f <= pcring_p;
            frame_f<= frame_c;
            frame_c<= frame_c + 8'd1;
        end
    end
    wire        hud_hit;
    wire [7:0]  hud_r, hud_g, hud_b;
    wire        crc_ok = (crc_f == 32'h028B561D);
    // flags[7:0] = {hb, vbl, ram_ready, crc_ok, halted, reset_out, tos_err, cpu_reset}
    wire [7:0]  hud_flags = {frame_f[0], vbll_f, rr_f, crc_ok, hl_f, ro_f, terr_f, crst_f};
    wire hud_hit_i; wire [7:0] hud_r_i, hud_g_i, hud_b_i;
    // M1f: the always-on debug readout rows (falcon_dbg_hud) are off in release
    // builds. Set DBG_HUD to 1 to draw them again over the bottom of the picture.
    localparam DBG_HUD = 0;   // B76d: diagnostic HUD off (release setting)
    generate if (DBG_HUD) begin : g_hud
        falcon_dbg_hud u_hud (
            .cx(cx), .cy(cy),
            .pc(pc_f), .io_a(ioa_f), .io_d(iod_f),
            .berr_count(bc_f), .berr_addr(ba_f),
            .vbas(vb_f), .hht(hht_f), .vft(vft_f), .spshift(sp_f), .shmode(sh_f),
            .tos_crc(crc_f), .flags(hud_flags), .fetch_count(fc_f),
            .planes(pl_f), .linebytes(lb_f), .height(ht_f), .hdbl(hd_f), .vdbl(vd_f),
            // P111c (routing): HUD rows 3-9 wide fields (cycs, io ring, pc ring) tied off so their capture
            // flops and the falcon_core rings are trimmed; the 030 PC, DSP PC/flags (berr_addr) and flags rows stay.
            .frame(frame_f), .cycs(384'd0), .ncyc(4'd0),
            .io_ring(256'd0), .pc_ring(256'd0),
            .hit(hud_hit_i), .r(hud_r_i), .g(hud_g_i), .b(hud_b_i)
        );
    end else begin : g_nohud
        assign hud_hit_i = 1'b0;
        assign hud_r_i = 8'h00;
        assign hud_g_i = 8'h00;
        assign hud_b_i = 8'h00;
    end endgenerate
    assign hud_hit = hud_hit_i;
    assign hud_r = hud_r_i;
    assign hud_g = hud_g_i;
    assign hud_b = hud_b_i;

    wire [7:0] pic_r = !show_bar ? scan_r : in_tray ? tray_r : err_s[1] ? 8'hC0 : bar_rgb[23:16];
    wire [7:0] pic_g = !show_bar ? scan_g : in_tray ? tray_g : err_s[1] ? 8'h00 : bar_rgb[15:8];
    wire [7:0] pic_b = !show_bar ? scan_b : in_tray ? tray_b : err_s[1] ? 8'h00 : bar_rgb[7:0];
    assign vr = hud_hit ? hud_r : pic_r;
    assign vg = hud_hit ? hud_g : pic_g;
    assign vb = hud_hit ? hud_b : pic_b;
    // vid_rd2 is produced by the scanout and also generated by the arbiter from the
    // address; the arbiter's sd_rd2 is what sdram.v sees.

    tos_loader loader (
        .clk(clk_32), .reset(loader_reset),
        .img_mounted(tos_img_mounted), .img_size(tos_img_size),
        .sd_lba(tos_sd_lba), .sd_rd(tos_sd_rd), .sd_ack(tos_sd_ack),
        .sd_buff_addr(tos_sd_buff_addr), .sd_dout(tos_sd_dout), .sd_dout_strobe(tos_sd_dout_strobe),
        .ram_req(ld_req), .ram_a(ld_a), .ram_wdata(ld_d), .ram_ack(ld_ack),
        .cpu_reset(cpu_reset), .err(tos_err), .busy(ld_busy), .sect(ld_sect),
        .crc(tos_crc)
    );
    wire [31:0] tos_crc;
endmodule
