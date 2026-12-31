// falcon_core.v - FAL_01: Falcon030 core, clk_cpu domain: WF68K30L + falcon_bus + IO block,
//                 NVRAM, YM stub, VIDEL registers. clk_32 peripherals (MFP, ACIAs, floppy) and
//                 the SDRAM/scanout sit outside on the ports below (falcon_pbus.v, falcon_sdram_arb.v).
//
// FalconFPGA, Falcon030_rtl. Copyright (C) 2026 FalconFPGA project (dave-1024).
// SPDX-License-Identifier: GPL-3.0-or-later
//
// The CPU is the WF68K30L (hdl/cpu030/wf68k30L_*.vhd, local copy) with the
// same generics as the ST build's board bitstreams (CLK_N_EXT 1, FAST_HANDOFF 1). No ST bridge.
// BLI-58: DSP_ENABLE comes from build_sel.vh (written by build_falcon.tcl; the default build includes it; FALCON_DSP=0 leaves it out).
`include "build_sel.vh"
module falcon_core (
    input  wire        clk_cpu,
    input  wire        clk_cpu_n,
    input  wire        reset,           // held by the TOS loader until the ROM copy is in SDRAM
    // SDRAM CPU word port (to the arbiter)
    output wire        mem_req,
    input  wire        ttram_en,        // TT1: EXPERIMENTAL 16 MB TT-RAM, 32-bit decode (falcon_bus.v)
    output wire [24:1] mem_a,
    output wire        mem_we,
    output wire [1:0]  mem_be,
    output wire [15:0] mem_wdata,
    input  wire        mem_ack,
    input  wire [15:0] mem_rdata,
    output wire        mem_rd2,         // BUS-1 burst-2 long read
    input  wire [15:0] mem_rdata2,
    output wire        mem_w2,          // TT2: 32-bit TT-RAM write, second word
    output wire [15:0] mem_wdata2,
    output wire [1:0]  mem_be2,
    input  wire        mem_eack,        // TT5b: TT read early ack
    output wire        mem_rd4,         // TT6: TT burst line read (EXPERIMENTAL)
    input  wire [31:0] mem_bq1, mem_bq2, mem_bq3,   // TT6: burst beat longs 1..3
    input  wire        ext_wr_tog,      // BLI-11h: clk32 toggle per DMA/loader SDRAM write slot
    // clk_32 peripheral sub-bus (MFP, ACIAs, floppy DMA/FDC)
    output wire        p_sel_mfp, p_sel_acia, p_sel_dma, p_sel_dmaaddr,
    output wire [15:1] p_a,
    output wire        p_rw,
    output wire [15:0] p_wdata,
    input  wire [15:0] p_rdata,          // falcon_pbus.v latched read data
    input  wire        p_done,           // falcon_pbus.v cycle finished
    // blitter ($FF8A00-$FF8A3F, falcon_blitter.v on clk_32) register port + bus arbitration
    output wire        p_sel_blt,
    // DMA1: DMA sound + crossbar ($FF8900-$FF8943, falcon_dmasnd.v on clk_32), same io_ext cycle as the blitter
    output wire        p_sel_snd,
    input  wire [15:0] snd_rdata,
    input  wire        snd_done,
    // IDE1: Falcon IDE ($F00000-$F0003F, falcon_ide.v on clk_32), same io_ext cycle as the blitter
    output wire        p_sel_ide,
    input  wire [15:0] ide_rdata,
    input  wire        ide_done,
    output wire        p_uds, p_lds,
    input  wire [15:0] blt_rdata,
    input  wire        blt_done,
    input  wire        blt_br,           // blitter wants/owns the bus (clk_32 level)
    output wire        blt_bg,           // CPU parked between cycles (clk_cpu)
    output wire        cpu_cyc_tog,      // toggles on each CPU bus cycle start
    output wire        p_iack_mfp,
    input  wire [7:0]  mfp_vector,
    input  wire        mfp_dtack,
    input  wire        mfp_irq,          // level 6
`ifdef DSP_ENABLE
    output wire        p_sel_dsp,        // DSP host byte cycle (clk_32 io_ext, falcon_dsp in falcon_soc)
    input  wire [7:0]  dsp_rdata,
    input  wire        dsp_done,
    input  wire        dsp_irq,          // HREQ, clk_32 level: level 6 with the MFP
    input  wire [7:0]  dsp_ivr,
    input  wire [1:0]  dsp_hfl,          // BLI-67: HI {TXDE, RXDF}, clk_32 registers (edges coincide with clk_cpu)
    output wire        p_iack6,
`endif
    input  wire        vbl, hbl,         // level 4 / level 2 autovector
    // video
    input  wire [23:0] vcount,
    input  wire        mon_rgb,          // VID-SPLIT: $FF8006 monitor sense (helper option V)
    input  wire [20:0] jpad_a, jpad_b,   // enhanced joypad ports (falcon_io.v bit map), clk_32 levels
    output wire [7:0]  jp_sel, jp_wcnt,  // select latch + write count (serial readback)
    output wire [15:0] nat_vdb,
    output wire        nat_vdbl,
    output wire [23:0] fb_base,
    output wire [3:0]  planes,
    output wire        hdbl, vdbl,
    output wire [9:0]  height,
    output wire [11:0] linebytes,
    output wire [11:0] lineoff_b,     // BLI-55 S7: $FF820E line offset in bytes (stride = linebytes + lineoff_b)
    output wire [3:0]  hscroll,       // BLI-77: $FF8265 fine horizontal scroll
    input  wire [3:0]  st_pal_idx,
    output wire [11:0] st_pal_rd,
    output wire [7:0]  fpal_wa,
    output wire [17:0] fpal_wd,
    output wire        fpal_we,
    output wire        stpal_we,
    output wire [3:0]  stpal_wa,
    output wire [11:0] stpal_wd,
    output wire        st_shifter,
    output wire [7:0]  ym_porta,
    output wire [15:0] ym_sample,     // BLI-35: signed YM mix (clk_cpu, held 256 clk after ym_tog changes)
    output wire        ym_tog,
    output wire [1:0]  fdc_hd,
    output wire        cpu_halted_n,
    // debug samples for the always-on HDMI hex overlay (clk_cpu)
    output reg  [31:0] dbg_pc,
    output reg  [15:0] dbg_berr_count,
    output reg  [31:0] dbg_berr_addr,
    output wire        dbg_reset_out,
    output reg  [15:0] dbg_io_addr,
    output reg  [15:0] dbg_io_data,
    output reg  [15:0] dbg_fetch_count,
    output wire [15:0] dbg_hht,
    output wire [15:0] dbg_vft,
    output wire [15:0] dbg_spshift,
    output wire [7:0]  dbg_shmode,
    output wire [15:0] dbg_vco,
    // BLI-55 (screenmodes1): VIDEL timing registers for falcon_videl_geom (HHT = dbg_hht, VDB = nat_vdb)
    output wire [15:0] geom_hbe, geom_hdb, geom_hde, geom_vde, geom_vmode,
    output wire [15:0] geom_hbb, geom_vbb, geom_vbe,   // BLI-55 S27
    output wire        vc_tog,
    output wire [1:0]  vc_sel,
    output wire [7:0]  vc_wd,
    // Packed post-PMMU debug (see falcon_dbg_hud.v): descriptors, table XOR,
    // _phystop, _frclock, VCO, first fetch outside $E0, last table-walk.
    output wire [383:0] dbg_cycs,
    output wire [3:0]   dbg_ncyc,      // [0] = has left $E0 program space
    output reg  [255:0] dbg_io_ring,   // 8 x {addr[15:0], data[15:0]}, oldest in [31:0]
    output reg  [255:0] dbg_pc_ring,   // 8 x pc[31:0], oldest in [31:0]; frozen after leave
    // BLI-112: helper NVRAM persistence bridge
    input  wire        nv_wr_tog,
    input  wire [5:0]  nv_waddr,
    input  wire [7:0]  nv_wdata,
    input  wire [5:0]  nv_raddr,
    output wire [7:0]  nv_rdata,
    input  wire        nv_clr_tog,
    output wire        nv_dirty
);
    wire [31:0] cpu_a, cpu_dout, cpu_din;
    wire        cpu_as_n, cpu_ds_n, cpu_rw, cpu_rmc_n, cpu_reset_out;
    wire [1:0]  cpu_siz, cpu_dsack_n;
    wire        cpu_sterm_n, cpu_cback_n, cpu_cbreq_n;   // TT6 burst fill (TT-RAM only)
    wire [2:0]  cpu_fc;
    wire        cpu_berr_n, cpu_avec_n;
    reg  [2:0]  ipl_r;
    // cache inhibit: IO, IDE, the vector mirror and ST-RAM (DMA'd by the floppy, no snooping: the ST build's rule);
    // only the TOS ROM copy at $E00000-$E7FFFF was cachable.
    // 24 Nov 20:1x bring-up: CIIN asserted for EVERY cycle, like the ST bridge's ST side (the
    // cache was validated there on 32-bit TT-RAM only; I-cache fills over this 16-bit DSACK port
    // are untested). Hybrid030 (Musashi) has no cache model. Re-enable ROM caching once TOS boots.
    // BUS-1 (25 Nov 2026): CIIN now comes from falcon_bus (ROM I+D, ST-RAM instruction fetches only).
    wire cpu_ciin_n;
`ifdef DSP_ENABLE
    wire sel_dsp; wire dsp_hen;
    reg [1:0] dsp_irq_s; always @(posedge clk_cpu) dsp_irq_s <= {dsp_irq_s[0], dsp_irq};
    wire lvl6 = mfp_irq || dsp_irq_s[1];
    assign p_iack6 = (cpu_fc == 3'b111) && !cpu_as_n && cpu_a[19:16] == 4'hF && cpu_a[3:1] == 3'd6;
`else
    wire lvl6 = mfp_irq;
    wire sel_dsp = 1'b0; wire dsp_done = 1'b0; wire [7:0] dsp_rdata = 8'hFF;
`endif
    // P147: VBL request latched until the level-4 IACK (falcon_irq_latch), as on the Falcon/ST; was the 2-line vbl level.
    wire vbl_pend;
    falcon_irq_latch u_vbl_latch (.clk(clk_cpu), .reset(reset), .vbl(vbl), .fc(cpu_fc), .as_n(cpu_as_n), .a(cpu_a[19:1]), .pend(vbl_pend));
    always @(posedge clk_cpu) ipl_r <= lvl6 ? 3'b001 : vbl_pend ? 3'b011 : hbl ? 3'b101 : 3'b111;

    assign dbg_reset_out = cpu_reset_out;
    // Sample on the falling edge of AS (address is valid). Program space is FC x10.
    // BERR is counted on a falling BERRn while AS is still low.
    reg as_d, berr_d;
    always @(posedge clk_cpu) begin
        as_d   <= cpu_as_n;
        berr_d <= cpu_berr_n;
        if (reset) begin
            dbg_pc          <= 32'd0;
            dbg_berr_count  <= 16'd0;
            dbg_berr_addr   <= 32'd0;
            dbg_fetch_count <= 16'd0;
            as_d   <= 1'b1;
            berr_d <= 1'b1;
        end else begin
            if (as_d && !cpu_as_n && cpu_fc[1] && !cpu_fc[0]) begin
                dbg_pc          <= cpu_a;
                dbg_fetch_count <= dbg_fetch_count + 16'd1;
            end
            if (berr_d && !cpu_berr_n) begin
                dbg_berr_count <= dbg_berr_count + 16'd1;
                dbg_berr_addr  <= cpu_a;
            end
        end
    end

    // Post-PMMU / IO / table snoops for the HUD (clk_cpu).
    // Shadow $700..$7FF (PMMU tables), _phystop ($42E), _frclock ($466),
    // last 8 IO writes, last 8 program fetches, first fetch outside $E0xxxx.
    reg [31:0] outpc, prevpc, last_e0_pc, walk_d;
    reg [23:0] walk_a;
    reg        left_e0, dsack_d, walk_pend, fpend;
    reg        berr1_seen, vpend;
    reg [1:0]  vcnt;
    reg [15:0] vaddr;
    reg [31:0] berr1_a, berr1_info, berr1_pc, vlog0, pwalk_d;
    reg [23:0] pwalk_a;
    wire [31:0] vlog1 = 32'd0;                     // dropped (always 000A/398C on 8a0cc24)
    wire [31:0] lastw_a = {8'h00, pwalk_a};       // slot reused: previous FC=5 long read addr
    wire [31:0] vlog2 = pwalk_d;                  // slot reused: previous FC=5 long read data
    wire [23:0] a24w = cpu_a[23:0];
    wire        wr_done = dsack_d && !(&cpu_dsack_n) && !cpu_rw;
    wire        rd_done0 = dsack_d && !(&cpu_dsack_n) &&  cpu_rw;
    // P133: the HUD takes read data one clock after the DSACK edge (with the address of that edge). An early DSACK (ST-RAM
    // reads, TT5b, the DSP port) loads cpu_din one clock after DSACK; the old capture on the DSACK edge saw the previous word.
    // The next cycle's AS cannot be seen before this clock (minimum cycle 3 clocks), so pend flags do not overlap.
    reg         rd_done;
    reg  [23:0] a24_q;
    always @(posedge clk_cpu) begin
        rd_done <= !reset && rd_done0;
        a24_q   <= a24w;
    end
    always @(posedge clk_cpu) begin
        dsack_d <= &cpu_dsack_n;
        if (reset) begin
            outpc <= 32'd0; prevpc <= 32'd0; last_e0_pc <= 32'd0;
            walk_a <= 24'd0; walk_d <= 32'd0;
            left_e0 <= 1'b0; walk_pend <= 1'b0; fpend <= 1'b0;
            berr1_seen <= 1'b0; vpend <= 1'b0; vcnt <= 2'd0; vaddr <= 16'd0;
            berr1_a <= 32'd0; berr1_info <= 32'd0; berr1_pc <= 32'd0;
            vlog0 <= 32'd0; pwalk_a <= 24'd0; pwalk_d <= 32'd0;
            dbg_io_ring <= 256'd0; dbg_pc_ring <= 256'd0;
            dbg_io_addr <= 16'd0; dbg_io_data <= 16'd0;
            dsack_d <= 1'b1;
        end else begin
            // Program-space ring + first fetch outside $00E0xxxx (not the
            // $000000-$000007 vector mirror). Address valid on AS falling.
            // The ring now freezes at the FIRST BERR (so it shows the code
            // that bus-errored); outpc/prevpc still latch the first leave.
            if (as_d && !cpu_as_n && cpu_fc[1] && !cpu_fc[0]) begin
                // FAL_01 20:0x: ring entry = {A15:1, long(SIZ=00), fetched D31:16}
                // (data filled at DSACK) to compare with tos404.img at $E0032A.
                if (!berr1_seen) begin
                    dbg_pc_ring <= {cpu_a[15:1], (cpu_siz == 2'b00), 16'hEEEE, dbg_pc_ring[255:32]};
                    fpend <= 1'b1;
                end
                if (!left_e0) begin
                    if (a24w[23:16] == 8'hE0)
                        last_e0_pc <= cpu_a;
                    else if (a24w[23:3] != 21'd0) begin
                        left_e0 <= 1'b1;
                        outpc   <= cpu_a;
                        prevpc  <= last_e0_pc;
                    end
                end
            end
            if (fpend && rd_done) begin
                fpend <= 1'b0;
                if (!berr1_seen) dbg_pc_ring[239:224] <= cpu_din[31:16];
            end
            if (berr1_seen) fpend <= 1'b0;
            // Last data write address (stack / pointer hint for the BERR).
            // (lastw_a capture dropped 19:10: 8010a45 stalled in routing)
            // First BERR: address, {FC, R/W, SIZ}, last program fetch, last write.
            // SDR-1 bomb chase: the boot-time $FF8E09 probe BERR (every boot) no longer freezes the snapshot, so rows 4/8/9
            // show the first UNEXPECTED bus error (S8 cold boot: repeated BERR @ $E80000): addr, {FC,RW,SIZ}, PC, ring.
            if (berr_d && !cpu_berr_n && !berr1_seen && cpu_a[23:0] != 24'hFF8E09) begin
                berr1_seen <= 1'b1;
                berr1_a    <= cpu_a;
                berr1_info <= {5'd0, cpu_fc, 7'd0, cpu_rw, 6'd0, cpu_siz, 8'hB1};
                berr1_pc   <= dbg_pc;
            end
            // After the first BERR: log the next 3 FC=5 word reads of $8..$3FF
            // (exception vectors), {addr[15:0], data[15:0]}.
            if (berr1_seen && vcnt == 2'd0 && as_d && !cpu_as_n && cpu_fc == 3'b101 && cpu_rw &&
                a24w[23:10] == 14'd0 && a24w[9:3] != 7'd0)
                begin vpend <= 1'b1; vaddr <= a24w[15:0]; end
            if (vpend && rd_done) begin
                vpend <= 1'b0;
                vcnt  <= vcnt + 2'd1;
                case (vcnt)
                    2'd0: vlog0 <= {vaddr, cpu_din[31:16]};
                    default: ;  // vlog2 dropped (routing)
                endcase
            end
            // Last 8 IO writes (shift in at [255:224]; [31:0] is oldest).
            if (io_wr) begin
                dbg_io_addr <= {io_a, 1'b0};
                dbg_io_data <= io_wdata;
                dbg_io_ring <= {{io_a, 1'b0, io_wdata}, dbg_io_ring[255:32]};
            end
            // Table-walk reads (FC=5, $700..$7FF). Accumulate a long.
            // 8a0cc24 showed the 1st BERR is a FC=5 long READ of $00FFFFFC with
            // only writes in flight (= a PMMU table-walk read). Now: any FC=5
            // read, frozen at the 1st BERR; the previous long is kept too, so
            // the HUD shows the two descriptor reads that led to the bad address.
            if (as_d && !cpu_as_n && cpu_fc == 3'b101 && cpu_rw && !berr1_seen)
                walk_pend <= 1'b1;
            if (berr1_seen) walk_pend <= 1'b0;
            else if (walk_pend && rd_done) begin
                walk_pend <= 1'b0;
                if (!a24_q[1]) begin
                    pwalk_a <= walk_a; pwalk_d <= walk_d;
                    walk_a  <= a24_q;
                    walk_d  <= {cpu_din[31:16], 16'h0000};
                end else begin
                    if (a24_q[23:2] != walk_a[23:2]) begin
                        pwalk_a <= walk_a; pwalk_d <= walk_d;
                        walk_d[31:16] <= 16'h0000;
                    end
                    walk_a <= {a24_q[23:2], 2'b00};
                    walk_d[15:0] <= cpu_din[31:16];
                end
            end
        end
    end
    assign dbg_ncyc = {3'b000, left_e0};
    // Row 4 (was $700/$740/$7C0/$7F8): first BERR addr, {FC,RW,SIZ,B1},
    // last fetch PC before it, last data write addr before it.
    // Row 3 (was TBLXOR/_phystop/_frclock): first three vector reads after it.
    assign dbg_cycs = {berr1_a, berr1_info, berr1_pc, lastw_a,
                       vlog2, vlog0, vlog1,
                       dbg_vco, 16'h0000,
                       outpc, prevpc,
                       walk_a, walk_d, 8'h00};

    // BLI-111 Phase 2: with the MC68882 built in, the 030 runs real F-line coprocessor dialogs (CPU-space CIR
    // cycles, CpID 1) with it; without it every F-line takes the line-F exception as before.
`ifdef FPU_ENABLE
    localparam CPU_FPU_CP = 1;
`else
    localparam CPU_FPU_CP = 0;
`endif
    WF68K30L_TOP #(.CLK_N_EXT(1), .CACHES(0), .WA_ADR_HI(0), .WA_ADR_LIM(14680064), .WA_ADR_HI2(1), .FAST_HANDOFF(1), .FPU_CP(CPU_FPU_CP)) cpu (   // BLI-51: CACR WA also in TT-RAM when on
        .CLK(clk_cpu), .CLK_N(clk_cpu_n), .ADR_OUT(cpu_a), .DATA_IN(cpu_din), .DATA_OUT(cpu_dout), .DATA_EN(),
        .BERRn(cpu_berr_n), .RESET_INn(!reset), .RESET_OUT(cpu_reset_out), .HALT_INn(!reset), .HALT_OUTn(cpu_halted_n),
        .FC_OUT(cpu_fc), .AVECn(cpu_avec_n), .IPLn(ipl_r), .IPENDn(), .DSACKn(cpu_dsack_n), .SIZE(cpu_siz),
        .ASn(cpu_as_n), .RWn(cpu_rw), .RMCn(cpu_rmc_n), .DSn(cpu_ds_n), .ECSn(), .OCSn(), .DBENn(), .BUS_EN(),
        .STERMn(cpu_sterm_n), .BRn(1'b1), .BGn(), .BGACKn(1'b1),   // TT6: STERM/CBACK only on TT-RAM burst fills (falcon_bus)
        .CIINn(cpu_ciin_n), .MMU_ON(), .CDISn(1'b1), .WA_HI2_EN(ttram_en), .CBACKn(cpu_cback_n), .CBREQn(cpu_cbreq_n), .CIOUTn());

    wire sel_videl, sel_nv_a, sel_nv_d, sel_ym, sel_mfp, sel_acia, sel_dma;
    // io_a is [15:1] (A15..A1): $FF8A00-$FF8A3F is A15:A6 = $228. The old io_a[15:5] == $450
    // matched only $FF8A00-$FF8A1F (halftone RAM), so every register at $FF8A20-$FF8A3F
    // (addresses, counts, HOP/OP, control) went to falcon_io's $FFFF default: TAS $FF8A3C read
    // $FF forever (board f6e5591: last 8 IO = 8A3C=FFFF, PC around E12BCC..BD6).
    wire sel_blt = io_cyc && (io_a[15:6] == 10'h228);   // $FF8A00-$FF8A3F
    wire sel_snd = io_cyc && (io_a[15:7] == 9'h112) && (io_a[6:1] <= 6'h21);   // $FF8900-$FF8943
    // IDE1: falcon_bus passes $F00000-$F0003F as an IO cycle with io_a = A15:1 = $0000-$001F; every
    // $FF8000 register has A15 set, so io_a[15:6] == 0 is the IDE window.
    wire sel_ide = io_cyc && (io_a[15:6] == 10'h000);
    wire io_ext = sel_mfp || sel_acia || sel_dma || sel_blt || sel_snd || sel_ide || sel_dsp;
    wire fpu_sel; wire [1:0] fpu_dsack_n; wire [31:0] fpu_din; wire fpu_ack;   // BLI-110, BUS-A
    wire io_cyc, io_uds, io_lds, io_wr, io_rw; wire [15:1] io_a; wire [15:0] io_wdata, io_rdata;
    falcon_bus bus (
        .clk(clk_cpu), .reset(reset), .ttram_en(ttram_en),
        .cpu_a(cpu_a), .cpu_dout(cpu_dout), .cpu_din(cpu_din), .cpu_as_n(cpu_as_n), .cpu_ds_n(cpu_ds_n),
        .cpu_rw(cpu_rw), .cpu_siz(cpu_siz), .cpu_fc(cpu_fc), .cpu_dsack_n(cpu_dsack_n), .cpu_berr_n(cpu_berr_n),
        .cpu_avec_n(cpu_avec_n), .cpu_ciin_n(cpu_ciin_n), .mem_rd2(mem_rd2), .mem_rdata2(mem_rdata2), .ext_wr_tog(ext_wr_tog),
        .mem_w2(mem_w2), .mem_wdata2(mem_wdata2), .mem_be2(mem_be2), .mem_eack(mem_eack),
        .mem_rd4(mem_rd4), .mem_bq1(mem_bq1), .mem_bq2(mem_bq2), .mem_bq3(mem_bq3),
        .cpu_sterm_n(cpu_sterm_n), .cpu_cback_n(cpu_cback_n), .cpu_cbreq_n(cpu_cbreq_n),   // TT6
        .mem_req(mem_req), .mem_a(mem_a), .mem_we(mem_we), .mem_be(mem_be), .mem_wdata(mem_wdata),
        .mem_ack(mem_ack), .mem_rdata(mem_rdata),
        .io_cyc(io_cyc), .io_a(io_a), .io_uds(io_uds), .io_lds(io_lds), .io_rw(io_rw), .io_wr(io_wr), .io_wdata(io_wdata),
        .io_rdata(sel_dsp ? {dsp_rdata, dsp_rdata} : sel_blt ? blt_rdata : sel_snd ? snd_rdata : sel_ide ? ide_rdata : io_ext ? p_rdata : io_rdata), .io_ext(io_ext),
        .fpu_sel(fpu_sel), .fpu_dsack_n(fpu_dsack_n), .fpu_din(fpu_din), .fpu_ack(fpu_ack),
        .io_done(sel_dsp ? dsp_done : sel_blt ? blt_done : sel_snd ? snd_done : sel_ide ? ide_done : p_done), .br_want(blt_br), .bus_grant(blt_bg), .cyc_tog(cpu_cyc_tog), .iack_mfp(p_iack_mfp), .mfp_vector(mfp_vector), .mfp_dtack(mfp_dtack)
`ifdef DSP_ENABLE
        , .mfp_irq_i(mfp_irq), .dsp_irq(dsp_irq_s[1]), .dsp_ivr(dsp_ivr), .dsp_hen(dsp_hen), .dsp_hrd(dsp_rdata), .dsp_hfl(dsp_hfl)
`endif
        );

    // BLI-110: MC68882 on clk_cpu (no new clock domain). FPU_ENABLE from build_sel.vh; without it the coprocessor
    // window is empty and every cp cycle bus-errors (F-line trap), as on a Falcon without the FPU fitted.
`ifdef FPU_ENABLE
    fpu68882_top fpu (
        .clk(clk_cpu), .reset(reset), .cpu_a(cpu_a), .cpu_dout(cpu_dout), .cpu_din(fpu_din),
        .cpu_as_n(cpu_as_n), .cpu_ds_n(cpu_ds_n), .cpu_rw(cpu_rw), .cpu_siz(cpu_siz), .cpu_fc(cpu_fc),
        .cp_space(), .fpu_sel(fpu_sel), .fpu_dsack_n(fpu_dsack_n), .fpu_ack(fpu_ack), .fpu_berr_n(), .fpu_null_state());
`else
    assign fpu_sel = 1'b0; assign fpu_dsack_n = 2'b11; assign fpu_din = 32'hFFFF_FFFF; assign fpu_ack = 1'b0;
`endif
    wire [15:0] videl_d; wire [7:0] nv_d, ym_d;
    falcon_io io (
        .clk(clk_cpu), .reset(reset), .mon_rgb(mon_rgb), .cyc(io_cyc), .a(io_a), .uds(io_uds), .lds(io_lds), .wr(io_wr),
        .din(io_wdata), .dout(io_rdata),
        .sel_videl(sel_videl), .sel_nvram_a(sel_nv_a), .sel_nvram_d(sel_nv_d), .sel_ym(sel_ym),
        .sel_mfp(sel_mfp), .sel_acia(sel_acia), .sel_dma(sel_dma),
        .videl_d(videl_d), .nvram_d(nv_d), .ym_d(ym_d), .mfp_d(8'hFF), .acia_d(8'hFF), .dma_d(16'hFFFF),
        .fdc_hd(fdc_hd),
        .jpad_a(jpad_a), .jpad_b(jpad_b), .jp_sel(jp_sel), .jp_wcnt(jp_wcnt)
`ifdef DSP_ENABLE
        , .sel_dsp(sel_dsp)
`endif
        );
    assign p_sel_mfp = sel_mfp; assign p_sel_acia = sel_acia; assign p_sel_dma = sel_dma && !io_a[3];
    assign p_sel_dmaaddr = sel_dma && io_a[3];
    assign p_a = io_a; assign p_rw = io_rw; assign p_wdata = io_wdata;
`ifdef DSP_ENABLE
`ifdef DSP_HI_SYNC
    assign p_sel_dsp = sel_dsp;      // pass 18 io_ext path
`else
    assign p_sel_dsp = dsp_hen;      // pass 19: HEN straight from falcon_bus (zero-wait host port)
`endif
`endif
    assign p_sel_blt = sel_blt; assign p_sel_snd = sel_snd; assign p_sel_ide = sel_ide; assign p_uds = io_uds; assign p_lds = io_lds;

    falcon_nvram nvram (.clk(clk_cpu), .reset(reset), .sel_addr(sel_nv_a), .sel_data(sel_nv_d), .wr(io_wr),
        .din(io_wdata[7:0]), .dout(nv_d),
        .host_wr_tog(nv_wr_tog), .host_waddr(nv_waddr), .host_wdata(nv_wdata),
        .host_raddr(nv_raddr), .host_rdata(nv_rdata),
        .host_clr_tog(nv_clr_tog), .host_dirty(nv_dirty));
    falcon_ym ym (.clk(clk_cpu), .reset(reset), .sel(sel_ym), .a(io_a[1]), .wr(io_wr),
        .din(io_wdata[15:8]), .dout(ym_d), .porta(ym_porta), .sample(ym_sample), .sample_tog(ym_tog));
    videl_regs videl (.clk(clk_cpu), .reset(reset), .sel(sel_videl), .a(io_a), .uds(io_uds), .lds(io_lds),
        .wr(io_wr), .din(io_wdata), .dout(videl_d), .vcount(vcount),
        .fb_base(fb_base), .planes(planes), .hdbl(hdbl), .vdbl(vdbl), .height(height), .linebytes(linebytes),
        .lineoff_b(lineoff_b), .hscroll(hscroll),
        .st_pal_rd(st_pal_rd), .st_pal_idx(st_pal_idx), .fpal_wa(fpal_wa), .fpal_wd(fpal_wd), .fpal_we(fpal_we),
        .stpal_we(stpal_we), .stpal_wa(stpal_wa), .stpal_wd(stpal_wd), .st_shifter(st_shifter),
        .dbg_hht(dbg_hht), .dbg_vft(dbg_vft), .dbg_spshift(dbg_spshift), .dbg_shmode(dbg_shmode),
        .dbg_vco(dbg_vco), .nat_vdb(nat_vdb), .nat_vdbl(nat_vdbl),
        .geom_hbe(geom_hbe), .geom_hdb(geom_hdb), .geom_hde(geom_hde), .geom_vde(geom_vde), .geom_vmode(geom_vmode),
        .geom_hbb(geom_hbb), .geom_vbb(geom_vbb), .geom_vbe(geom_vbe),
        .vc_tog(vc_tog), .vc_sel(vc_sel), .vc_wd(vc_wd));
endmodule
