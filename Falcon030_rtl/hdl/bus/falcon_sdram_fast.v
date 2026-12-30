// falcon_sdram_fast.v - SDR-1: SDRAM controller + arbiter at 80 MHz (clk_sd = pll_160m CLKOUT0, VCO 800 / 10)
//
// FalconFPGA, Falcon030_rtl. Copyright (C) 2026 FalconFPGA project (dave-1024).
// SPDX-License-Identifier: GPL-3.0-or-later
//
// Replaces falcon_sdram_arb.v + sdram.v (32 MHz, fixed 8-clock = 250 ns slots). Same client ports.
// Why 80 and not 64 MHz: 64 MHz cannot come from the 50 MHz board clock on the PLL that makes clk32 /
// clk_cpu030 (needs a 1600 MHz VCO, out of range). The 2025 sdram64 attempt used a second PLL fed from
// clk32; STA could not follow that cascade and the clk32 <-> 64 MHz handover was mistimed (BAD ROM CRC).
// 80 MHz = VCO 800 / 10 on the SAME PLL: clk_cpu030 = clk_sd / 5, clk32 = clk_sd / 2.5, all phase-locked
// and timed by STA (worst clk32 <-> clk_sd edge pair 6.25 ns, clk_cpu <-> clk_sd 12.5 ns).
//
// W9825G6KH-6 at 80 MHz (12.5 ns): CL2, BL1, tRCD 2, tRAS 4, tRP 2, tRC 5, tWR 2, tRFC 6 clocks.
// One slot = 6 clocks (75 ns, was 250 ns), one bank opened and closed per access:
//   read : a0 ACT, a2 READ, a4 PRE       | burst-2: a2 READ, a3 READ (col+1), a4 PRE
//   write: a0 ACT, a2 WRITE (DQ, DQM), a4 PRE | refresh: a0 AUTO REFRESH; next slot a6
// Read data: the DQ input register samples on READ+3 (as sdram.v at 32 MHz; pad clock leads clk_sd),
// the client register is written on READ+4.
// CPU word read (falcon_bus raises mem_req on a clk_cpu edge, idle SDRAM): captured +1, ACT reg +2 (pin +3),
// READ pin +5, DQ +8, cpu_q/ack +9, falcon_bus sees ack on the next clk_cpu edge (+10) = 2 clk_cpu (was 4).
//
// Domains: every input is registered once in clk_sd. cpu_ack/cpu_q/cpu_q2 are clk_sd registers for
// falcon_bus (clk_cpu, 12.5 ns). The clk32 clients (scanout, floppy DMA, loader, blitter on the CPU port,
// debug) get clk32 copies (*_32), so their logic never sees the 6.25 ns clk_sd -> clk32 edge pair.
// 4-phase handshake as before: req held until ack, ack held (internally) until req is seen low.
// Priority per slot: refresh > scanout > floppy DMA > loader > CPU/blitter (as falcon_sdram_arb).
module falcon_sdram_fast #(
    parameter integer INIT_WAIT = 16000,  // clk_sd clocks of NOP after reset (200 us)
    parameter integer REF_INT   = 300     // clk_sd clocks between AUTO REFRESH (3.75 us; 8192 rows in 31 ms)
) (
    input  wire        clk_sd,          // 80 MHz
    input  wire        clk_32,          // 32 MHz, same PLL
    input  wire        reset,           // clk32 domain, active high
    // chip pins
    output wire        sd_clk, sd_cke, sd_cs, sd_we, sd_ras, sd_cas,
    inout  wire [31:0] sd_data,
    output wire [12:0] sd_addr,
    output wire [3:0]  sd_dqm,
    output wire [1:0]  sd_ba,
    output reg         ram_ready,       // clk32 copy
    // scanout (clk32)
    input  wire        vid_req,
    input  wire [23:1] vid_a,
    output reg         vid_ack,
    output reg  [15:0] vid_q,
    output reg  [15:0] vid_q2,
    // M0: scanout LINE FETCH (clk32 side). The scanout sets lf_a/lf_n/lf_bank, then toggles lf_tgl. The controller reads
    // lf_n 8-word bursts (ACT, 8 READs on consecutive clk_sd, PRE: 16 B per 12 clk_sd) from the 8-word aligned word
    // address {lf_a, 3'b000} into the dual-clock raw line buffer (2 banks x 1024 words, write clk_sd, read clk32) at
    // {lf_bank, burst, word}, and toggles lf_done_tgl after the last word is in the RAM. A burst has priority over the
    // floppy DMA / loader, but after each burst one waiting client slot is served first (lf_yield). M0b: a waiting CPU
    // request goes ahead of any burst that has not started
    // M0d: bursts are 4 words (each 8-word group is read as two 4-word bursts), so a CPU request waits for at most
    // one short burst; the CPU never waits longer than with the burst-2 scanout. Refresh still goes first.
    input  wire        lf_tgl,
    input  wire [23:4] lf_a,
    input  wire [6:0]  lf_n,            // bursts (1..96 = 1536 B)
    input  wire        lf_bank,
    output reg         lf_done_tgl,     // clk32
    input  wire [10:0] lf_ra,           // clk32 raw buffer read address {bank, word}
    output wire [15:0] lf_q,            // clk32, registered read (mem[lf_ra] one clk32 after lf_ra)
    // floppy DMA (clk32)
    input  wire        dma_req,
    input  wire        dma_we,
    input  wire [23:1] dma_a,
    input  wire [15:0] dma_d,
    output reg         dma_ack,
    output reg  [15:0] dma_q,
    // TOS loader (clk32, writes only)
    input  wire        ld_req,
    input  wire [23:1] ld_a,
    input  wire [15:0] ld_d,
    output reg         ld_ack,
    // CPU port (falcon_bus on clk_cpu, or the blitter on clk32)
    input  wire        cpu_req,
    input  wire [24:1] cpu_a,           // TT1: A24 = TT-RAM, SDRAM banks 2-3
    input  wire        cpu_we,
    input  wire [1:0]  cpu_be,          // {UDS,LDS} active high
    input  wire [15:0] cpu_d,
    input  wire        cpu_rd2,         // aligned long read: also fetch A+2 (second word -> cpu_q2)
    input  wire        cpu_w2,          // TT2: 32-bit TT-RAM write: also write cpu_d2/cpu_be2 to A+2 in the same slot
    input  wire [15:0] cpu_d2,
    input  wire [1:0]  cpu_be2,
    input  wire        cpu_rd4,         // TT6: TT burst line read: 8 READs (16-byte line, critical long first, wrapping)
    output reg  [31:0] cpu_bq1,         // TT6: beat longs 1..3 of the line (clk_sd regs, stable until the next TT burst slot)
    output reg  [31:0] cpu_bq2,
    output reg  [31:0] cpu_bq3,
    output reg         cpu_eack,        // TT5b: TT read early ack, 5 clk_sd before cpu_q2/cpu_ack (falcon_bus early DSACK)
    output reg         cpu_ack,         // clk_sd (arbiter-internal take_cpu, clk_cpu copy for the blitter port)
    output wire        cpu_ack_b,       // P48: register copy of cpu_ack for falcon_bus only (same value every clk_sd)
    output reg  [15:0] cpu_q,           // clk_sd, valid with cpu_ack
    output reg  [15:0] cpu_q2,          // clk_sd, valid one clk_sd after cpu_ack (TT-RAM read: valid with cpu_ack)
    output reg         cpu_ack_32,      // clk32 copies (blitter, debug write watch)
    output reg  [15:0] cpu_q_32,
    output reg         ext_wr_tog       // toggles when a floppy-DMA / loader write is taken (falcon_bus buf2)
);
    localparam [2:0] CMD_NOP = 3'b111, CMD_ACT = 3'b011, CMD_RD = 3'b101, CMD_WR = 3'b100,
                     CMD_PRE = 3'b010, CMD_REF = 3'b001, CMD_MRS = 3'b000;
    // {WB single, op 00, CL2, sequential, BL1}
    localparam [12:0] MODE = 13'h0220;
    localparam [2:0] W_NONE = 3'd0, W_VID = 3'd2, W_DMA = 3'd3, W_LD = 3'd4, W_CPU = 3'd5, W_LF = 3'd6;

    // SDR-1 S3: fabric command registers (*_f, with enables) feed one IOB register stage that loads every clock (no CE, so
    // Gowin can pack it; S2's sa/sb with CE stayed in fabric: -10.3 ns pad path). Pins are one clk_sd behind the *_f regs.
    reg [2:0]  cmd_f = CMD_NOP;
    reg [15:0] dqo_f = 16'h0000;
    reg [1:0]  dqm_f = 2'b00;
    reg        oe_f  = 1'b0;
    reg        oe_hold = 1'b0;   // S5: keep DQ driven one more clk_sd after the WRITE (turn-off hold margin)
    reg [12:0] sa = 13'h0000;
    reg [1:0]  sb = 2'b00;
    (* syn_useioff = 1 *) reg [2:0]  sd_cmd = CMD_NOP;
    (* syn_useioff = 1 *) reg [15:0] dq_out = 16'h0000;
    (* syn_useioff = 1 *) reg [1:0]  dqm_r  = 2'b00;
    (* syn_useioff = 1 *) reg [15:0] dq_in  = 16'h0000;
    (* syn_useioff = 1 *) reg [12:0] sa_o = 13'h0000;
    (* syn_useioff = 1 *) reg [1:0]  sb_o = 2'b00;
    // S4: one OE register per DQ pin (S3: a single fabric dq_oe fanning out to 16 OEN pins, -9.2 ns).
    // S5: stored active-LOW (1 = tristate) so the register drives the buffer OEN pin with no inverter and can be IOB-packed
    // (S4: active-high per-pin regs stayed in fabric, -1.518 ns).
    (* syn_useioff = 1, syn_preserve = 1 *) reg [15:0] dq_oen = 16'hFFFF;
    always @(posedge clk_sd) begin
        sd_cmd <= cmd_f; sa_o <= sa; sb_o <= sb; dq_out <= dqo_f; dqm_r <= dqm_f; dq_oen <= {16{~oe_f}};
    end
    assign sd_addr = sa_o;
    assign sd_ba   = sb_o;
    assign sd_clk = 1'b0;            // the pad clock comes from pll_160m CLKOUT2
    assign sd_cke = 1'b1;
    assign sd_cs  = 1'b0;
    assign sd_ras = sd_cmd[2];
    assign sd_cas = sd_cmd[1];
    assign sd_we  = sd_cmd[0];
    genvar gi;
    generate for (gi = 0; gi < 16; gi = gi + 1) begin : g_dq
        assign sd_data[gi] = dq_oen[gi] ? 1'bz : dq_out[gi];
    end endgenerate
    assign sd_data[31:16] = 16'bz;
    assign sd_dqm  = {2'bzz, dqm_r};

    // ---- reset into clk_sd ----
    // S4: reset taken into a local clk32 register first (S3: the 868-fanout POR sync drove rst_s directly, -0.032 ns)
    // P162: syn_preserve keeps rst_p a separate flop next to the controller. Without it Gowin merged it with the
    // logically identical u_tos_mnt/hold_s[0] (both <= soc_reset on clk_32), and the far-away hold_s drove rst_s
    // (clk32_core -> clk_sd80 -1.402 ns, report-only quasi-static pair in P160).
    (* syn_preserve = 1 *) reg rst_p = 1'b1;
    always @(posedge clk_32) rst_p <= reset;
    reg [1:0] rst_s = 2'b11;
    always @(posedge clk_sd) rst_s <= {rst_s[0], rst_p};
    wire rst = rst_s[1];

    // ---- clk32 clients: registered once in clk32 first (S1: fdc dma_d logic + the 6.25 ns clk32->clk_sd pair failed) ----
    reg        vreq_p = 1'b0, dreq_p = 1'b0, dwe_p = 1'b0, lreq_p = 1'b0;
    reg [23:1] va_p, da_p, la_p;
    reg [15:0] dd_p, ld_p;
    always @(posedge clk_32) begin
        vreq_p <= vid_req; va_p <= vid_a;
        dreq_p <= dma_req; dwe_p <= dma_we; da_p <= dma_a; dd_p <= dma_d;
        lreq_p <= ld_req;  la_p <= ld_a; ld_p <= ld_d;
    end
    // M0 line fetch: parameters are held by the scanout from before lf_tgl until lf_done_tgl, so they are sampled in
    // clk_sd only after the toggle has passed a 2-flop synchroniser (no multi-bit race).
    reg        lft_p = 1'b0;
    reg [23:4] lfa_p;
    reg [6:0]  lfn_p;
    reg        lfnz_p = 1'b0;   // P160 timing: (lfn_p != 0), registered on the same clk_32 edge as lfn_p (no added latency); takes the 7-bit compare off the clk_32 -> clk_sd lf_lnz path
    reg        lfb_p;
    always @(posedge clk_32) begin lft_p <= lf_tgl; lfa_p <= lf_a; lfn_p <= lf_n; lfnz_p <= (lf_n != 7'd0); lfb_p <= lf_bank; end
    reg [2:0]  lft_s = 3'b000;
    always @(posedge clk_sd) lft_s <= {lft_s[1:0], lft_p};
    wire       lf_start = lft_s[2] != lft_s[1];
    // P163 timing: lfa_p is held from before lf_tgl until lf_done (see above), so it is re-registered in clk_sd first:
    // the clk_32 -> clk_sd crossing is then a plain register pair and the lf_ca load mux sees an in-domain source.
    reg [23:4] lfa_s;
    always @(posedge clk_sd) lfa_s <= lfa_p;
    // ---- input registers (one clk_sd stage, no logic in front) ----
    reg        vreq_r = 1'b0, dreq_r = 1'b0, dwe_r = 1'b0, lreq_r = 1'b0, creq_r = 1'b0, cwe_r = 1'b0, crd2_r = 1'b0, cw2_r = 1'b0, crd4_r = 1'b0;
    reg [15:0] cd2_r;
    reg [1:0]  cbe2_r;
    reg [23:1] va_r, da_r, la_r;
    reg [24:1] ca_r;
    reg [15:0] dd_r, ld_r, cd_r;
    reg [1:0]  cbe_r;
    always @(posedge clk_sd) begin
        vreq_r <= vreq_p; va_r <= va_p;
        dreq_r <= dreq_p; dwe_r <= dwe_p; da_r <= da_p; dd_r <= dd_p;
        lreq_r <= lreq_p; la_r <= la_p; ld_r <= ld_p;
        creq_r <= cpu_req; cwe_r <= cpu_we; ca_r <= cpu_a; cd_r <= cpu_d; cbe_r <= cpu_be; crd2_r <= cpu_rd2; crd4_r <= cpu_rd4;
        cw2_r <= cpu_w2; cd2_r <= cpu_d2; cbe2_r <= cpu_be2;
    end

    // ---- internal acks (clk_sd) ----
    reg vack = 1'b0, dack = 1'b0, lack = 1'b0;
    reg [15:0] vq = 16'h0, vq2 = 16'h0, dq = 16'h0;
    wire take_vid = vreq_r && !vack;
    wire take_dma = dreq_r && !dack;
    wire take_ld  = lreq_r && !lack;
    // TT5b: early DSACK lets the CPU start the next request before this slot's cpu_ack, so block a second TT slot.
    reg  tt_inslot = 1'b0;
    wire take_cpu = creq_r && !cpu_ack && !tt_inslot;
    // P48 (6 Dec 2026): cpu_ack_bq is a second register with the same assignments as cpu_ack (same value every clk_sd), used
    // only by falcon_bus. cpu_ack fans out to take_cpu here and to the clk_cpu copy; in DSP26 its single Q net crossed the chip
    // to the falcon_bus state CE cone (clk_sd80 -> clk_cpu030 -0.029, 85% route). syn_preserve keeps synthesis from merging
    // the copy back, so the placer can put it next to falcon_bus. No cycle changes (sim check below).
    (* syn_preserve = 1 *) reg cpu_ack_bq;
    assign cpu_ack_b = cpu_ack_bq;
`ifdef __ICARUS__
    always @(posedge clk_sd) if (cpu_ack_bq !== cpu_ack) begin $display("P48 CPU_ACK_B MISMATCH t=%0t", $time); $fatal; end
`endif

    // ---- init / refresh / slot state ----
    reg [14:0] icnt = 15'd0;
    reg [3:0]  istep = 4'd0;
    reg        ready = 1'b0;
    reg [8:0]  reftmr = 9'd0;
    reg        ref_pend = 1'b0;
    reg        busy = 1'b0;
    reg [3:0]  sc = 4'd0;            // slot clock of the NEXT edge (1..5; line-fetch burst 1..11)
    reg [2:0]  win = W_NONE;
    reg        s_we = 1'b0, s_rd2 = 1'b0;
    reg [8:0]  s_col = 9'd0;
    reg [1:0]  s_ba = 2'b00;
    reg [1:0]  s_be = 2'b00;
    reg [15:0] s_d = 16'h0;
    reg        s_w2 = 1'b0;          // TT2: second WRITE at a3 (col+1), PRE moves to a5 (tWR 2), slot 7 clocks
    reg [15:0] s_d2 = 16'h0;
    reg [1:0]  s_be2 = 2'b00;
    // TT3: a CPU read of TT-RAM is a normal burst-2 slot (ACT a0, READ a2 + READ a3, PRE a4, 5 clocks) like ST-RAM, but
    // both words (the aligned long) are held back and the CPU is acked once, when the second word is in (cpu_q = A, cpu_q2 = A+2,
    // both valid with cpu_ack), so falcon_bus can answer DSACK 00 with one 32-bit long. No line buffer (TT2's 16-byte line
    // buffer made routing fail). Only the CPU writes TT-RAM (blitter and floppy DMA are 24-bit, ST-RAM only).
    reg        s_ttr = 1'b0;
    reg [4:0]  ttp = 5'd0;           // READ pipeline for the line reads (same latency as rp0)
    reg  [2:0] tt_n = 3'd0;          // TT3: words arrived so far (TT6 burst: 0..7)
    // TT6 (EXPERIMENTAL, TT-RAM only): burst line slot = ACT a0, READ a2..a9 (columns {col[8:3], col[2:0]+0..7}: the critical
    // long first, then the rest of the 16-byte line wrapping, MC68030 burst order), PRE a10, 11 clk_sd. Words 0/1 -> cpu_q/cpu_q2
    // + cpu_ack (and cpu_eack at a3) exactly as TT5b; words 2..7 -> cpu_bq1..3, read by falcon_bus one long per clk_cpu
    // (S_B1..S_B3, >= 4 clk_sd after each write). tt_inslot stays set until word 7 is in.
    reg        s_rd4 = 1'b0;
    wire [3:0] s_pre = s_rd4 ? 4'd10 : s_w2 ? 4'd5 : 4'd4;
    // read pipeline: bit k set k+1 clocks after the READ edge; [3] = dq_in holds the word now
    reg [4:0]  rp0 = 5'd0, rp1 = 5'd0;   // S3: +1 for the IOB stage (pin READ = issue+1, dq_in = issue+4, copy issue+5)
    reg [2:0]  dwin = W_NONE;        // owner of the words in flight (set at the first READ)
    reg        d_rd2 = 1'b0;
    // M0 line fetch state (clk_sd)
    reg        lf_act = 1'b0, lf_yield = 1'b0, lf_bk = 1'b0;
    reg [23:4] lf_ca;                // next burst address (8-word aligned)
    // 30 Dec 2026 (timing margin): separate +1/-1 wires so Gowin infers fast ALU carry chains instead of a 17-level LUT ripple.
    wire [23:4] lf_ca_p1 = lf_ca + 20'd1;
    wire [23:4] lf_ca_m1 = lf_ca - 20'd1;
    reg [6:0]  lf_left = 7'd0;       // bursts not yet issued
    reg        lf_inc  = 1'b0;       // timing: the lf_ca/lf_left/lf_lnz step of a line-fetch slot start is applied one clk_sd later (they are first read again >= 5 clk_sd on), so the slot-start arbitration no longer drives their CE
    reg        lf_lnz  = 1'b0;       // registered (lf_left != 0), updated with every lf_left write (timing: keeps the 7-bit compare off the lf_go CE paths)
    reg [6:0]  lf_bi = 7'd0;         // burst index of the slot in progress
    reg [9:0]  lf_wleft = 10'd0;     // words still to arrive
    reg [9:0]  lf_wix = 10'd0;       // raw-buffer word index of the next arriving word
    reg [4:0]  lfp = 5'd0;           // read pipeline for the burst READs (same latency as rp0)
    reg [2:0]  lf_wo = 3'd0;         // M0b: first column of the next burst inside its 8-word group (after an interrupt)
    reg [2:0]  lf_swo = 3'd0;        // lf_wo of the burst in progress
    reg [3:0]  lf_rdi = 4'd0;        // next column (0..7) of the burst in progress, 8 = all read
    reg        lf_pdone = 1'b0;      // PRE issued, slot ends on the next edge
    reg        lf_fin = 1'b0;        // last word arrived (clk_sd), done toggles after the RAM write stage
    reg        lf_done_sd = 1'b0;
    reg        lf_we_x = 1'b0;
    reg [10:0] lf_wa_x = 11'd0;
    reg [15:0] lf_d_x = 16'h0;
    wire       other_pend = take_dma || take_ld || take_cpu;
    // M0b: a waiting CPU request goes ahead of any line-fetch burst that has not started (the CPU never waits for more
    // than the one burst already on the bus); DMA / loader still get one slot after each burst (lf_yield).
    wire       lf_go = lf_act && lf_lnz && !take_cpu && !(lf_yield && other_pend);

    function [12:0] rowof; input [23:1] a; begin rowof = a[22:10]; end endfunction
    function [8:0]  colof; input [23:1] a; begin colof = a[9:1];   end endfunction
    function [1:0]  bankof; input [23:1] a; begin bankof = {1'b0, a[23]}; end endfunction

    always @(posedge clk_sd) begin
        cmd_f <= CMD_NOP;
        oe_f  <= oe_hold;
        oe_hold <= 1'b0;
        dqm_f <= 2'b00;
        dq_in  <= sd_data[15:0];
        rp0 <= {rp0[3:0], 1'b0};
        rp1 <= {rp1[3:0], 1'b0};
        lfp <= {lfp[3:0], 1'b0};
        ttp <= {ttp[3:0], 1'b0};
        lf_we_x <= 1'b0;
        lf_fin  <= 1'b0;
        // 4-phase: an ack falls once its request is seen low
        if (vack && !vreq_r) vack <= 1'b0;
        if (dack && !dreq_r) dack <= 1'b0;
        if (lack && !lreq_r) lack <= 1'b0;
        if (cpu_ack && !creq_r) begin cpu_ack <= 1'b0; cpu_ack_bq <= 1'b0; end
        if (cpu_eack && !creq_r) cpu_eack <= 1'b0;

        if (rst) begin
            icnt <= 15'd0; istep <= 4'd0; ready <= 1'b0; busy <= 1'b0; sc <= 3'd0;
            reftmr <= 9'd0; ref_pend <= 1'b0; win <= W_NONE; rp0 <= 5'd0; rp1 <= 5'd0;
            lf_act <= 1'b0; lf_yield <= 1'b0; lf_inc <= 1'b0; lfp <= 5'd0; lf_wo <= 3'd0; lf_pdone <= 1'b0; lf_wleft <= 10'd0; lf_fin <= 1'b0;
            vack <= 1'b0; dack <= 1'b0; lack <= 1'b0; cpu_ack <= 1'b0; cpu_ack_bq <= 1'b0; ext_wr_tog <= 1'b0;
            ttp <= 5'd0; s_ttr <= 1'b0; tt_n <= 3'd0; s_rd4 <= 1'b0; tt_inslot <= 1'b0; cpu_eack <= 1'b0;
        end else if (!ready) begin
            // power-up: NOP wait, PRECHARGE ALL, 2 x AUTO REFRESH, LOAD MODE
            icnt <= icnt + 15'd1;
            case (istep)
            4'd0: if (icnt == INIT_WAIT[14:0]) begin cmd_f <= CMD_PRE; sa <= 13'h0400; istep <= 4'd1; icnt <= 15'd0; end
            4'd1: if (icnt == 15'd4)  begin cmd_f <= CMD_REF; istep <= 4'd2; icnt <= 15'd0; end
            4'd2: if (icnt == 15'd8)  begin cmd_f <= CMD_REF; istep <= 4'd3; icnt <= 15'd0; end
            4'd3: if (icnt == 15'd8)  begin cmd_f <= CMD_MRS; sa <= MODE; sb <= 2'b00; istep <= 4'd4; icnt <= 15'd0; end
            4'd4: if (icnt == 15'd4)  begin ready <= 1'b1; end
            default: ;
            endcase
        end else begin
            reftmr <= reftmr + 9'd1;
            if (reftmr == REF_INT[8:0] - 9'd1) begin reftmr <= 9'd0; ref_pend <= 1'b1; end

            if (lf_inc) begin lf_inc <= 1'b0; lf_ca <= lf_ca_p1; lf_left <= lf_left - 7'd1; lf_lnz <= (lf_left != 7'd1); end
            if (lf_start && !lf_act && lf_wleft == 10'd0) begin
                lf_act <= 1'b1; lf_ca <= lfa_s; lf_left <= lfn_p; lf_lnz <= lfnz_p; lf_bk <= lfb_p; lf_wo <= 3'd0;
                lf_wleft <= {lfn_p, 3'b000}; lf_wix <= 10'd0;
            end
            if (busy && win == W_LF) begin
                // line-fetch burst (M0d): ACT a0, READ a2..a5 (4 columns from lf_wo), PRE a6, next ACT a8. An 8-word
                // group is two bursts: after the first half the group and its burst count are given back with lf_wo 4.
                sc <= sc + 4'd1;
                if (lf_pdone) begin busy <= 1'b0; lf_pdone <= 1'b0; end
                else if (sc >= 4'd2) begin
                    if (lf_rdi[3] && sc < 4'd4) begin
                        // a 1-word resumed burst (lf_wo 7): hold the PRE to a4 (tRAS 4)
                    end else if (lf_rdi[3] || (lf_rdi == {1'b0, lf_swo} + 4'd4)) begin
                        cmd_f <= CMD_PRE; sa <= 13'h0000; sb <= s_ba; lf_pdone <= 1'b1;
                        if (lf_rdi[3]) lf_wo <= 3'd0;
                        else begin lf_wo <= lf_rdi[2:0]; lf_ca <= lf_ca_m1; lf_left <= lf_left + 7'd1; lf_lnz <= (lf_left != 7'd127); end
                    end else begin
                        cmd_f <= CMD_RD; sa <= {4'b0000, s_col[8:3], lf_rdi[2:0]}; sb <= s_ba;
                        lfp[0] <= 1'b1; lf_rdi <= lf_rdi + 4'd1;
                    end
                end
            end else if (busy) begin
                sc <= sc + 4'd1;
                if (sc == s_pre + 4'd1) busy <= 1'b0;
                if (sc == 4'd2 && win != W_NONE) begin
                    sb <= s_ba;
                    if (s_we) begin
                        cmd_f <= CMD_WR; sa <= {4'b0000, s_col};
                        dqo_f <= s_d; oe_f <= 1'b1; oe_hold <= 1'b1; dqm_f <= ~s_be;
                    end else if (s_ttr) begin
                        cmd_f <= CMD_RD; sa <= {4'b0000, s_col};
                        ttp[0] <= 1'b1;
                    end else begin
                        cmd_f <= CMD_RD; sa <= {4'b0000, s_col};
                        rp0[0] <= 1'b1; dwin <= win; d_rd2 <= s_rd2;
                        // P133 ST-EACK: early ack for a CPU-port read, 5 clk_sd before cpu_q/cpu_ack (rp0[4] of this READ),
                        // as TT5b. falcon_bus uses it only for ST-RAM reads (cyc_er); the blitter ignores it.
                        if (win == W_CPU) cpu_eack <= 1'b1;
                    end
                end
                if (sc == 4'd3 && win != W_NONE && s_ttr) begin
                    cmd_f <= CMD_RD; sa <= {4'b0000, s_col + 9'd1}; sb <= s_ba;
                    ttp[0] <= 1'b1;
                    cpu_eack <= 1'b1;   // TT5b: cpu_q2/cpu_ack follow 5 clk_sd later (ttp[4] of this READ)
                end
                if (sc >= 4'd4 && sc <= 4'd9 && win != W_NONE && s_ttr && s_rd4) begin   // TT6 burst READs 2..7
                    cmd_f <= CMD_RD; sa <= {4'b0000, s_col[8:3], s_col[2:0] + sc[2:0] - 3'd2}; sb <= s_ba;
                    ttp[0] <= 1'b1;
                end
                if (sc == 4'd3 && win != W_NONE && s_we && s_w2) begin
                    cmd_f <= CMD_WR; sa <= {4'b0000, s_col + 9'd1}; sb <= s_ba;
                    dqo_f <= s_d2; oe_f <= 1'b1; oe_hold <= 1'b1; dqm_f <= ~s_be2;
                end
                if (sc == 4'd3 && win != W_NONE && !s_we && s_rd2 && !s_ttr) begin
                    cmd_f <= CMD_RD; sa <= {4'b0000, s_col + 9'd1}; sb <= s_ba;
                    rp1[0] <= 1'b1;
                end
                // explicit bank PRECHARGE at a4 (tRAS 50 ns, tWR 2 after the a2 WRITE, after the last READ of
                // a burst-2 at a3 with CL2 the data is not cut); next ACT at a6 (tRP 25 ns, tRC 75 ns)
                if (sc == s_pre && win != W_NONE) begin
                    cmd_f <= CMD_PRE; sa <= 13'h0000; sb <= s_ba;
                end
            end else begin
                // slot start: ACT (or REFRESH) on this edge
                sc <= 4'd1;
                if (ref_pend) begin
                    busy <= 1'b1; win <= W_NONE; ref_pend <= 1'b0; cmd_f <= CMD_REF; s_w2 <= 1'b0; s_ttr <= 1'b0; s_rd4 <= 1'b0;
                end else if (lf_go) begin
                    busy <= 1'b1; win <= W_LF; lf_yield <= 1'b1; s_rd4 <= 1'b0;
                    cmd_f <= CMD_ACT; sa <= rowof({lf_ca, 3'b000}); sb <= bankof({lf_ca, 3'b000});
                    s_col <= colof({lf_ca, 3'b000}); s_ba <= bankof({lf_ca, 3'b000});
                    lf_inc <= 1'b1;
                    lf_rdi <= {1'b0, lf_wo}; lf_swo <= lf_wo; lf_pdone <= 1'b0;
                end else if (take_vid) begin
                    busy <= 1'b1; win <= W_VID; s_we <= 1'b0; s_w2 <= 1'b0; s_ttr <= 1'b0; s_rd4 <= 1'b0; s_rd2 <= (va_r[9:1] != 9'h1FF);
                    cmd_f <= CMD_ACT; sa <= rowof(va_r); sb <= bankof(va_r);
                    s_col <= colof(va_r); s_ba <= bankof(va_r);
                end else if (take_dma) begin
                    busy <= 1'b1; win <= W_DMA; s_we <= dwe_r; s_w2 <= 1'b0; s_ttr <= 1'b0; s_rd4 <= 1'b0; s_rd2 <= 1'b0; s_be <= 2'b11; s_d <= dd_r;
                    cmd_f <= CMD_ACT; sa <= rowof(da_r); sb <= bankof(da_r);
                    s_col <= colof(da_r); s_ba <= bankof(da_r);
                    if (dwe_r) begin dack <= 1'b1; ext_wr_tog <= ~ext_wr_tog; end   // posted write
                end else if (take_ld) begin
                    busy <= 1'b1; win <= W_LD; s_we <= 1'b1; s_w2 <= 1'b0; s_ttr <= 1'b0; s_rd4 <= 1'b0; s_rd2 <= 1'b0; s_be <= 2'b11; s_d <= ld_r;
                    cmd_f <= CMD_ACT; sa <= rowof(la_r); sb <= bankof(la_r);
                    s_col <= colof(la_r); s_ba <= bankof(la_r);
                    lack <= 1'b1; ext_wr_tog <= ~ext_wr_tog;
                end else if (take_cpu) begin
                    busy <= 1'b1; win <= W_CPU; s_we <= cwe_r; s_rd2 <= crd2_r && !cwe_r && (ca_r[9:1] != 9'h1FF);
                    s_be <= cbe_r; s_d <= cd_r;
                    s_w2 <= cwe_r && cw2_r && ca_r[24]; s_d2 <= cd2_r; s_be2 <= cbe2_r;   // TT2: TT-RAM only
                    s_ttr <= !cwe_r && ca_r[24];
                    tt_inslot <= !cwe_r && ca_r[24];
                    tt_n <= 3'd0; s_rd4 <= !cwe_r && ca_r[24] && crd4_r;
                    cmd_f <= CMD_ACT; sa <= rowof(ca_r[23:1]); sb <= ca_r[24:23];   // TT1: bank = {A24, A23}
                    s_col <= colof(ca_r[23:1]); s_ba <= ca_r[24:23];
                    if (cwe_r) begin cpu_ack <= 1'b1; cpu_ack_bq <= 1'b1; end   // posted write
                end
            end

            if (!busy && !ref_pend && !lf_go) lf_yield <= 1'b0;
            if (lf_act && !lf_lnz && !(busy && win == W_LF)) lf_act <= 1'b0;   // all bursts issued
            // M0 line-fetch data: one word per clk_sd, same latency as rp0
            if (lfp[4]) begin
                lf_we_x <= 1'b1; lf_wa_x <= {lf_bk, lf_wix}; lf_d_x <= dq_in;
                lf_wix <= lf_wix + 10'd1; lf_wleft <= lf_wleft - 10'd1;
                lf_fin <= (lf_wleft == 10'd1);     // pulse with the last word's RAM write strobe
            end

            // TT3 long words (same latency as rp0): word 0 -> cpu_q, word 1 -> cpu_q2 and the ack
            if (ttp[4]) begin
                tt_n <= tt_n + 3'd1;
                case (tt_n)
                3'd0: cpu_q <= dq_in;
                3'd1: begin cpu_q2 <= dq_in; cpu_ack <= 1'b1; cpu_ack_bq <= 1'b1; if (!s_rd4) tt_inslot <= 1'b0; end
                3'd2: cpu_bq1[31:16] <= dq_in;
                3'd3: cpu_bq1[15:0]  <= dq_in;
                3'd4: cpu_bq2[31:16] <= dq_in;
                3'd5: cpu_bq2[15:0]  <= dq_in;
                3'd6: cpu_bq3[31:16] <= dq_in;
                default: begin cpu_bq3[15:0] <= dq_in; tt_inslot <= 1'b0; end
                endcase
            end
            // read data hand-off (pin READ+4; dq_in was sampled on pin READ+3)
            if (rp0[4]) begin
                case (dwin)
                W_VID: begin vq <= dq_in; if (!d_rd2) vack <= 1'b1; end
                W_DMA: begin dq <= dq_in; dack <= 1'b1; end
                W_CPU: begin cpu_q <= dq_in; cpu_ack <= 1'b1; cpu_ack_bq <= 1'b1; end
                default: ;
                endcase
            end
            if (rp1[4]) begin
                case (dwin)
                W_VID: begin vq2 <= dq_in; vack <= 1'b1; end
                W_CPU: cpu_q2 <= dq_in;
                default: ;
                endcase
            end
        end
    end

    // ---- clk32 copies for the clk32 clients ----
    // S4: one extra clk_sd stage (*_x, acks and data together) so the long route from the DQ IOB side to the clk32 logic
    // is on a 12.5 ns clk_sd pair, not the 6.25 ns clk_sd->clk32 pair (S3: vq -> vid_q -0.475 ns, pure route).
    reg        rdy_x = 1'b0, vack_x = 1'b0, dack_x = 1'b0, lack_x = 1'b0, cack_x = 1'b0;
    reg [15:0] vq_x = 16'h0, vq2_x = 16'h0, dq_x = 16'h0, cq_x = 16'h0;
    always @(posedge clk_sd) begin
        rdy_x <= ready && !rst;
        vack_x <= vack; vq_x <= vq; vq2_x <= vq2;
        dack_x <= dack; dq_x <= dq;
        lack_x <= lack;
        cack_x <= cpu_ack; cq_x <= cpu_q;
    end
    // S8 (VQ-1b): the scanout and floppy-DMA read data cross clk_sd -> clk32 through a dual-clock BSRAM, not a
    // register pair. The SDRAM DQ side sits at the chip edge (R9C156) and the scanout / FDC logic mid-chip, so any
    // clk_sd -> clk32 register hop is a cross-chip route on the 6.25 ns edge pair (was -0.047 / -0.274 ns vq_x/vq2_x ->
    // vid_q/vid_q2 in the DDR3 diag builds; a clk32 landing register alone: -0.417 ns vq2_x -> vq2_c, -0.235 ns
    // dq_x -> dma_q, because the placer still put it next to its consumer). The BSRAM write is a clk_sd -> clk_sd
    // path and the read a clk32 -> clk32 path; STA has no path through the array, and none is needed:
    //   clk_sd edge T0: the word is written and *ack_x rises (one write per access, at the ack's rising edge);
    //   clk32 edge n:   *ack_c samples *ack_x (single bit, the only clk_sd -> clk32 hop left on this path);
    //   clk32 edge n+1: the RAM output register reads the word (>= 31 ns after T0) and *_ack rises with it.
    // The 4-phase handshake means the next write for that client comes only after the client has dropped req, so the
    // word read at n+1 is not overwritten while the client samples it. Cost: each ack edge one clk32 later than S4.
    // M0 raw line buffer: written one clk_sd after the word arrives (lf_*_x), read in clk32. lf_done_sd toggles one clk_sd
    // after the last write; the clk32 side sees it through 2 flops, so every word is in the array well before it reads.
    reg lf_fin_d = 1'b0;
    always @(posedge clk_sd) begin
        lf_fin_d <= lf_fin;                          // the RAM write of the last word happens on this edge
        if (lf_fin_d) lf_done_sd <= ~lf_done_sd;
    end
    falcon_sdp_ram #(.DEPTH(2048), .AW(11), .DW(16)) u_lf (.wclk(clk_sd), .we(lf_we_x), .waddr(lf_wa_x),
        .wdata(lf_d_x), .rclk(clk_32), .raddr(lf_ra), .rdata(lf_q));
    reg [1:0] lfd_s = 2'b00;
    always @(posedge clk_32) begin lfd_s <= {lfd_s[0], lf_done_sd}; lf_done_tgl <= lfd_s[1]; end
    reg        vack_xd = 1'b0, dack_xd = 1'b0, vack_c = 1'b0, dack_c = 1'b0;
    always @(posedge clk_sd) begin vack_xd <= vack_x; dack_xd <= dack_x; end
    wire [31:0] vram_q;
    wire [15:0] dram_q;
    falcon_sdp_ram #(.DEPTH(16), .AW(4), .DW(32)) u_vx (.wclk(clk_sd), .we(vack_x & ~vack_xd), .waddr(4'd0),
        .wdata({vq_x, vq2_x}), .rclk(clk_32), .raddr(4'd0), .rdata(vram_q));
    falcon_sdp_ram #(.DEPTH(16), .AW(4), .DW(16)) u_dx (.wclk(clk_sd), .we(dack_x & ~dack_xd), .waddr(4'd0),
        .wdata(dq_x), .rclk(clk_32), .raddr(4'd0), .rdata(dram_q));
    always @(posedge clk_32) begin
        ram_ready <= rdy_x;
        vack_c <= vack_x; vid_ack <= vack_c;
        dack_c <= dack_x; dma_ack <= dack_c;
        ld_ack  <= lack_x;
        cpu_ack_32 <= cack_x; cpu_q_32 <= cq_x;
    end
    always @(*) begin vid_q = vram_q[31:16]; vid_q2 = vram_q[15:0]; dma_q = dram_q; end
endmodule
