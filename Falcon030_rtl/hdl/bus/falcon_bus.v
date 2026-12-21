// falcon_bus.v - FAL_01: Falcon030 address decode and asynchronous DSACK bus for the WF68K30L
//
// FalconFPGA, Falcon030_rtl. Copyright (C) 2026 FalconFPGA project (dave-1024).
// SPDX-License-Identifier: GPL-3.0-or-later
//
// The WF68K30L (hdl/cpu030, local copy) talks to this block directly at
// 16 MHz, both clocked by clk_cpu. There is no ST bridge: the Falcon's 030 bus is async DSACK.
// Every port here is 16 bits wide (DSACK1 only), like the Falcon's ST-RAM/ROM/IO bus; the CPU
// does its own dynamic bus sizing. Map (24-bit bus: A31:24 are not decoded and everything aliases,
// like a stock Falcon and the Hybrid030 BUS=24 default, HOWTO.md), see docs/DESIGN.md:
//   $000000-$000007  ROM vector mirror (reads; writes go to RAM)
//   $000008-$DFFFFF  14 MB ST-RAM in SDRAM  -> mem_* port (ram)
//   $E00000-$E7FFFF  TOS 4.04, SDRAM copy loaded by the helper -> mem_* port (rom, writes dropped)
//   $F00000-$F0003F  IDE, one interface (falcon_m28.c M11q) -> io port, falcon_ide.v (IDE1, clk_32 io_ext)
//   $FA0000-$FBFFFF  cartridge: reads $FFFF
//   $FF8000-$FFFFFF  IO: decoded selects below; whitelisted stubs latch; anything else BERR
//   everything else  BERR  (unmapped space must bus-error: that is how TOS tells the machine)
// Interrupt acknowledge (FC=7, A19:16=F): level 6 = MFP (vectored, iack_mfp), others autovector.
// BLI-110: CPU space (FC=7) is decoded on A19:16 (MC68030 UM 7.4): F = IACK, 2 = coprocessor (CPID A15:13 = 1 ->
// MC68882 CIRs, fpu68882_top, 32-bit port DSACK1+0), everything else (breakpoint 0, MMU 1, other CPIDs) gets BERR
// as on a Falcon with no device there (the 030 turns a coprocessor BERR into an F-line trap, BKPT into illegal).
// BLI-58: DSP_ENABLE comes from build_sel.vh (written by build_falcon.tcl; the default build includes it; FALCON_DSP=0 leaves it out).
`include "build_sel.vh"
module falcon_bus #(
    parameter integer IO_WAIT = 2     // clocks from AS to DSACK for IO (Falcon IO is slow; tune later)
) (
    input  wire        clk,
    input  wire        reset,
    input  wire        ttram_en,      // TT1: EXPERIMENTAL 16 MB TT-RAM on (latched at CPU reset in falcon_soc)
    // CPU
    input  wire [31:0] cpu_a,
    input  wire [31:0] cpu_dout,
    output wire [31:0] cpu_din,       // TT6: din_r, or the burst beat register bdin during S_B1..S_B4
    input  wire        cpu_as_n,
    input  wire        cpu_ds_n,
    input  wire        cpu_rw,
    input  wire [1:0]  cpu_siz,
    input  wire [2:0]  cpu_fc,
    output reg  [1:0]  cpu_dsack_n,
    output reg         cpu_berr_n,
    output reg         cpu_avec_n,
    output reg         cpu_sterm_n,   // TT6: synchronous termination (TT-RAM burst line fill only; TT off: never)
    output reg         cpu_cback_n,   // TT6: cache burst acknowledge (with STERM on the first long)
    input  wire        cpu_cbreq_n,   // TT6: cache burst request from the WF68K30L (CACR IBE/DBE, valid with AS)
    output reg         cpu_ciin_n,    // BUS-1: cache inhibit, registered with the cycle start, held to the next
    // SDRAM word port (RAM and ROM copy), 16-bit, byte enables
    output reg         mem_req,
    output reg  [24:1] mem_a,         // TT1: A24 = TT-RAM (SDRAM banks 2-3)
    output reg         mem_we,
    output reg  [1:0]  mem_be,        // {UDS, LDS}
    output reg  [15:0] mem_wdata,
    input  wire        mem_ack,
    input  wire [15:0] mem_rdata,
    output reg         mem_rd2,       // BUS-1: aligned long read, the arbiter also fetches A+2 (burst-2)
    input  wire [15:0] mem_rdata2,    // BUS-1: that second word
    output reg         mem_w2,        // TT2: 32-bit TT-RAM write, second word (A+2) in the same SDRAM slot
    output reg  [15:0] mem_wdata2,    // TT2: D15:0 -> word A+2
    output reg  [1:0]  mem_be2,       // TT2: {LMD, LLD}
    output reg         mem_rd4,       // TT6: TT burst line read (8 words, critical long first, wrap in the 16-byte line)
    input  wire [31:0] mem_bq1,       // TT6: beat longs 1..3 of that line (clk_sd regs, held until the next burst slot)
    input  wire [31:0] mem_bq2,
    input  wire [31:0] mem_bq3,
    input  wire        mem_eack,      // TT5b: TT read early ack (clk_sd): cpu_q/cpu_q2 are written >= 1 clk_sd before the NEXT clk_cpu edge
    input  wire        ext_wr_tog,    // BLI-11h: clk32 toggle per arbiter DMA/loader write slot (invalidates buf2)
    // IO byte/word port to the peripherals (falcon_io.v)
    output wire        io_cyc,        // valid IO cycle in progress (whitelisted)
    output reg  [15:1] io_a,          // $FF8000 + .., latched with the cycle
    output reg         io_uds, io_lds,
    output reg         io_rw,         // latched R/W (1 = read)
    output reg         io_wr,         // one-clock write strobe
    output reg  [15:0] io_wdata,
    input  wire [15:0] io_rdata,
    input  wire        io_ext,        // this IO cycle goes to a clk_32 peripheral (falcon_pbus.v)
    input  wire        io_done,       // ... which has finished it (data valid on io_rdata)
    output wire        iack_mfp,      // level 6 IACK in progress
    input  wire [7:0]  mfp_vector,
    input  wire        mfp_dtack,     // MFP supplies its vector
`ifdef DSP_ENABLE
    // DSP56001 host port $FFA200-$FFA23F = 8-bit port (DSACK0 only, U44), IVR on a level-6 IACK
    input  wire        mfp_irq_i,     // MFP requesting: it wins the level-6 IACK (daisy chain)
    input  wire        dsp_irq,       // HREQ (synchronised)
    input  wire [7:0]  dsp_ivr,
    // pass 19: zero-wait host port (U44 style): HEN strobe from the cycle start to AS negation, read byte from the HI
    output reg         dsp_hen,       // clk_cpu register; clk_32 edges coincide (falcon_soc), the HI takes it directly
    input  wire [7:0]  dsp_hrd,       // HI read data (combinational from HI registers + latched HA/HR/W)
    input  wire [1:0]  dsp_hfl,       // BLI-67: HI {TXDE, RXDF} (clk_32 registers)
`endif
    // blitter bus arbitration (falcon_blitter.v): BR/BG equivalent without the 030 pins
    input  wire        br_want,       // clk_32 level: blitter requests / owns the bus
    output reg         bus_grant,     // CPU parked in S_IDLE; no new cycle until br_want drops
    output reg         cyc_tog,       // toggles at each CPU cycle start (blitter shared-mode count)
    // BLI-110: MC68882 (fpu68882_top) on the coprocessor CPU-space window
    input  wire        fpu_sel,       // FC=7, A19:16=2, A15:13=CPID 1 (combinational from the address phase)
    input  wire [1:0]  fpu_dsack_n,   // registered in fpu68882_top, held until AS negates
    input  wire        fpu_ack,       // BUS-A: fpu68882_top loads fpu_dsack_n = 00 on this edge (combinational)
    input  wire [31:0] fpu_din        // registered in fpu68882_top
);
    wire [23:0] a24 = cpu_a[23:0];
    // TT1 (3 Dec 2026, EXPERIMENTAL): TT-RAM off = 24-bit bus, A31:24 not decoded (Hybrid030 BUS=24, the mode that
    // matched Hatari and the bench for TOS); exactly the decode before TT1. TT-RAM on = 32-bit decode as on a Falcon
    // with a 32-bit accelerator: $00xxxxxx and $FFxxxxxx = the 24-bit Falcon space (TOS uses $FFFF8xxx short IO),
    // $01000000-$01FFFFFF = 16 MB TT-RAM in SDRAM banks 2-3, everything else bus-errors (that is how TOS / EmuTOS /
    // Maddalt tools find the end of TT-RAM). TT2: TT-RAM is a 32-bit port (see mem_a_c below).
    wire [7:0] a_hi = cpu_a[31:24];
    wire top_ok = !ttram_en || a_hi == 8'h00 || a_hi == 8'hFF;
    wire is_tt  = ttram_en && a_hi == 8'h01;
    wire cpu_sp = (cpu_fc == 3'b111);                                // BLI-110: CPU space
    wire iack   = cpu_sp && (cpu_a[19:16] == 4'hF);                   // interrupt acknowledge only
    wire is_vec = top_ok && (a24[23:3] == 21'd0);                    // $000000-$000007: ROM vector mirror (writes -> BERR)
    wire is_ram = top_ok && !is_vec && (a24 < 24'hE00000);
    wire is_ide = top_ok && (a24[23:6] == 18'h3C000);                 // $F00000-$F0003F
    wire is_rom = top_ok && (a24[23:19] == 5'b11100);                // $E00000-$E7FFFF
    wire is_cart= top_ok && (a24[23:17] == 7'b1111101);              // $FA0000-$FBFFFF
    wire [15:0] r = a24[15:0];
    wire in_io  = top_ok && (a24[23:15] == 9'h1FF);                  // $FF8000-$FFFFFF
    // Falcon IO whitelist (falcon_m28.c falcon_io_valid)
    // SCSI1 (3 Dec 2026): $FF8780-$FF878F removed. falcon_m28.c had a TT-style 5380 stub there, but a
    // real Falcon (and Hatari's Falcon IO table) bus-errors at $FF87xx; its 5380 is reached only
    // through the DMA chip ($FF8604/$FF8606 bit 3, falcon_scsi.v). Drivers that probe TT SCSI must
    // see the bus error, as on the real machine.
    wire io_ok = is_ide || in_io && (
        (r >= 16'h8000 && r <= 16'h800F) || (r >= 16'h8200 && r <= 16'h8211) ||
        (r >= 16'h8240 && r <= 16'h826F) || (r >= 16'h8280 && r <= 16'h82C7) ||
        (r >= 16'h8604 && r <= 16'h860F) ||
        (r >= 16'h8800 && r <= 16'h88FF) || (r >= 16'h8900 && r <= 16'h897F) ||
        (r >= 16'h8A00 && r <= 16'h8A3D) || (r >= 16'h8C80 && r <= 16'h8C87) ||
        (r >= 16'h9200 && r <= 16'h921F) || (r >= 16'h9800 && r <= 16'h9BFF) ||
`ifdef DSP_ENABLE
        (r >= 16'hA200 && r <= 16'hA23F) ||   // U44: A5-A3 not decoded, the 8 HI registers repeat
`else
        (r >= 16'hA200 && r <= 16'hA207) ||
`endif
        (r >= 16'hFA00 && r <= 16'hFA3F) ||
        (r >= 16'hFC00 && r <= 16'hFC07));
    // 16-bit port byte lanes (68030 UM table 7-4 for a 16-bit port): UDS = A0 = 0,
    // LDS = A0 = 1 or SIZ is not byte
    wire uds = !a24[0];
    wire lds = a24[0] || (cpu_siz != 2'b01);
    // mem_a/we/be/wdata are latched on the same clk_cpu edge as mem_req (S_IDLE
    // -> S_MEM). The combo MMU PA and CPU data path is a clk_cpu path (62.5 ns);
    // the arbiter then sees a registered CDC into clk32 (31.25 ns). Leaving them
    // combinational missed that relation by 6.2 ns on 56d6a85 (PF_ACC -> MMU PA
    // -> sd_din, 37.4 ns data delay).
    // Vector mirror: $000000-$000007 reads map to $E00000+A2:A1. ram_a / mem_a
    // are [23:1] (23 bits). The previous concat {20'hE0000, A2:A1} was only 22
    // bits and zero-extended, so A23 was 0 and the read landed at $700000
    // (ST-RAM, zeros) instead of the TOS copy. That loaded PC=0, the 030
    // prefetched $000000/$00000002, and HALTed. Same prefix as tos_loader:
    // {5'b11100, ...} = $E00000.
    // TT2 (3 Dec 2026, EXPERIMENTAL): TT-RAM is a 32-bit port (DSACK1+DSACK0, MC68030 UM 7.2.1 / table 7-4), like the
    // 32-bit fast RAM on a TT or an accelerated Falcon. Every TT-RAM cycle moves the whole aligned long A[23:2] in ONE
    // SDRAM slot (read: burst-2 READ col, col+1; write: WRITE col, WRITE col+1 with per-word DQM), so a long, a cache
    // fill or a MOVEM long is one 030 bus cycle instead of two 16-bit ones. Byte lanes for a 32-bit port:
    wire [1:0] a10 = a24[1:0];
    wire s_byte = cpu_siz == 2'b01, s_long = cpu_siz == 2'b00, s_3b = cpu_siz == 2'b11;
    wire l_uud = a10 == 2'b00;
    wire l_umd = a10 == 2'b01 || (a10 == 2'b00 && !s_byte);
    wire l_lmd = a10 == 2'b10 || (a10 == 2'b00 && (s_long || s_3b)) || (a10 == 2'b01 && !s_byte);
    wire l_lld = a10 == 2'b11 || (a10 == 2'b10 && !s_byte) || (a10 == 2'b01 && (s_long || s_3b)) || (a10 == 2'b00 && s_long);
    wire [24:1] mem_a_c     = is_tt ? {1'b1, a24[23:2], 1'b0} : is_vec ? {1'b0, 5'b11100, 16'd0, a24[2:1]} : {is_tt, a24[23:1]};
    wire        mem_we_c    = !cpu_rw && (is_ram || is_tt);
    wire [1:0]  mem_be_c    = is_tt ? {l_uud, l_umd} : {uds, lds};
    wire [15:0] mem_wdata_c = cpu_dout[31:16];        // the core drives a 16-bit port on D31:16
    // io_a/uds/lds/rw are latched on the S_IDLE -> S_IO edge so the clk32
    // peripheral sub-bus (pbus, MFP, ACIAs, falcon_fdc -> arbiter dma_d) sees a
    // registered CDC, not the combo MMU PA / decode cone. 9bd249a still failed
    // clk_cpu030 -> clk32_core setup (-8.0 ns, FILL_ACC -> mem_a_c -> videl/io/
    // pbus -> sd_din) because those IO signals were left combinational.
    // io_wdata is sampled again in S_IO so a 030 write that presents data after
    // AS is still captured well before the clk32 write strobe.
    assign iack_mfp  = state == S_IACK && cpu_a[3:1] == 3'd6;
    // io_wr is registered and rises on the clock that leaves S_IO, so
    // cyc would already be 0 if it only followed the state. Hold cyc
    // for that one strobe cycle so VIDEL / falcon_io / NVRAM / YM see
    // sel && wr together (otherwise every IO write is silently dropped;
    // board HUD 6d7ae40: HHT stays 0 after TOS's MOVE.W #16,$FF8282,
    // last IO shows $8266 but SPSHIFT is the reset default).
    assign io_cyc    = (state == S_IO) || io_wr;

    reg cyc_dsp = 1'b0;   // BLI-58: this IO cycle is the DSP 8-bit port
`ifdef DSP_ENABLE
    wire is_dsp = in_io && r[15:6] == 10'h288;
`ifdef DSP_HI_SYNC
    wire dsp_fast = 1'b0;      // pass 18 path (io_ext, 2-FF sync + 4 clk_32 HEN + done back): kept for the before/after measurement
`else
    wire dsp_fast = is_dsp;    // pass 19: DSACK0 in the AS-detect edge, read byte at S4, HEN to AS negation (3-clock 030 cycle)
`endif
`else
    wire is_dsp = 1'b0;
`endif
    localparam S_IDLE = 5'd0, S_MEM = 5'd1, S_IO = 5'd2, S_IACK = 5'd3,
               S_END = 5'd4, S_WEND = 5'd5, S_WAITACK = 5'd6, S_CHK = 5'd7, S_TTD = 5'd8,
               S_B1 = 5'd9, S_B2 = 5'd10, S_B3 = 5'd11, S_B4 = 5'd12, S_DSPD = 5'd13, S_DSPW = 5'd14, S_STD = 5'd15,
               S_FPU = 5'd16;   // BLI-110
    // TT6 (3 Dec 2026, EXPERIMENTAL, TT-RAM only, MC68030 UM 7.3.7 / 12.3 burst operation): a TT-RAM read with CBREQ that fits
    // one long is answered as a synchronous burst line fill. The controller reads the whole 16-byte line in one slot (8 READs,
    // critical long first, wrapping), mem_eack as in TT5b; then S_TTD drives long0 with STERM + CBACK (the clock TT5b loads
    // its data, so the first long is still a 5-clock cycle), S_B1..S_B3 one more long per clock (the wrap order A3:2+1..+3,
    // STERM still low), S_B4 negates STERM/CBACK. Line fill 5-1-1-1 = 8 clocks (was 4 x 5-clock cycles plus gaps). Other TT
    // reads keep the TT5b async DSACK 00; writes are unchanged; TT off (is_tt = 0) never asserts STERM or CBACK.
    // The beat longs go through bdin (its own register, one-hot state select) and a flop-selected output mux, so the
    // timed mem_rdata -> din_r path (clk_sd -> clk_cpu, 1.5 ns slack on TT5b) is untouched.
    reg [31:0] din_r, bdin;
    reg        bsel, cyc_bst;
    assign cpu_din = bsel ? bdin : din_r;
    // fits one 32-bit beat (no second portion): byte any, word A1:0 != 3, 3-byte A1:0 <= 1, long A1:0 = 0
    wire tt_fit1 = s_byte || (cpu_siz == 2'b10 && a10 != 2'b11) || (s_3b && !a10[1]) || (s_long && a10 == 2'b00);
    wire bst_c   = is_tt && cpu_rw && !cpu_cbreq_n && tt_fit1;
    // TT5b (3 Dec 2026, EXPERIMENTAL, TT-RAM only): early DSACK for TT-RAM reads, as the MC68030 async bus allows (UM 7.3.1,
    // 7.2.4: DSACKx is recognised at the falling edge of S2, the data is latched at the falling edge of S4, one clock later;
    // spec #31 DSACKx asserted to data valid). The controller raises mem_eack 5 clk_sd (one clk_cpu) before it writes the
    // second word, so DSACK 00 goes out on the clock that sees mem_eack (S_MEM -> S_TTD) and cpu_din is loaded on the next
    // clock (S_TTD), before the S4 falling-edge latch. A TT long read is 5 clk_cpu (AS->DSACK 4) instead of TT3's 6
    // (AS->DSACK 5). The TT5 fast slot start (4 clk_cpu) failed the clk_cpu030 >= 16 MHz gate and was dropped. ST-RAM,
    // ROM and IO cycles are unchanged.
    // BUS-1 (25 Nov 2026): mem_ack and mem_rdata are clk32 registers (the arbiter ack and sdram.v dout,
    // written on the same phase-4 edge) and clk_cpu rises on a clk32 edge, so they are sampled directly
    // (timed clk32 -> clk_cpu path, one clk32 = 31.25 ns) without the old extra mem_ack_s stage.
    // A leftover ack (still high from the previous word) is not accepted:
    // wait for it to fall, then raise mem_req.
    wire       mem_ack_s   = mem_ack;
    wire [15:0] mem_rdata_s = mem_rdata;
    // BUS-1: long-read split buffer. The 030 reads a long from this 16-bit port as SIZ=long at A (A1=0)
    // then SIZ=word at A+2 straight after (UM 7.2.1 dynamic bus sizing). The first portion fetches both
    // words in one SDRAM slot (sd_rd2); the second portion is answered from buf2 with no SDRAM slot.
    // buf2 is good only for the very next cycle (cleared by any other cycle start and by a blitter grant).
    reg [15:0] buf2;
    // BLI-11h (26 Nov 2026): also for CACHABLE byte/word reads at A1=0. On a miss the 030 runs a fill cycle
    // (one word, SIZ=word) for the other word of the long straight after (UM 6.1.3.1, Fig 6-6); that word
    // is A+2, already fetched by the same sd_rd2 slot, so the fill is answered from buf2 with no SDRAM slot.
    // Because the next cycle is no longer guaranteed to be the continuation (D-cache off/frozen, RMC, no
    // fill), buf_hit compares the full physical word address (was A3:1), read, SIZ word or byte.
    // BLI-11h C5 (26 Nov 2026, C4 bombed on GEMBENCH launch): buf2 was valid until the next CPU cycle with no
    // time limit, so a floppy-DMA write to A+2 in between was missed. Now buf2 is also dropped (a) on any
    // arbiter DMA/loader write slot (ext_wr_tog, 2-flop sync; a write still in the sync is ordered after the
    // fill), (b) after BUF_IDLE clocks with no CPU cycle. The byte/word buffer (buf2_lng=0) is checked in
    // S_CHK one clock later against a_eq, registered from a24 in S_IDLE (keeps the 23-bit compare out of the
    // S_IDLE decode; C4 clk_cpu030 16.3 vs C3 17.0 MHz); mem_* are set up in S_IDLE and mem_req only rises in
    // S_CHK on a miss (+1 clock). The long-read continuation (buf2_lng=1) keeps the S_IDLE A3:1 fast hit.
    reg [24:1] buf2_a;
    reg        buf2_v, rd2_pend, buf2_lng, rd2_lng, a_eq;
    // P133 ST-EACK (10 Dec 2026): ST-RAM read cycles = 4 clocks (one wait state), as COMBEL on a real Falcon (logic
    // analyser traces, atari-forum t=45254: no 3-clock RAM cycle, default jumper = 1 wait state, RAM cycles 4 clocks or more).
    // Before: DSACK on the clock that saw cpu_ack = 5 clocks idle. Now DSACK goes out on the clock that sees mem_eack (the
    // controller's READ edge, 5 clk_sd = one clk_cpu before cpu_q/cpu_ack), the word is loaded in S_STD one clock later,
    // before the 030 latches it at the end of S4 (MC68030 UM 7.2.4/7.3.1: DSACKx recognised at the S2 falling edge, data
    // latched at the S4 falling edge one clock later; TT5b uses the same rule for TT-RAM). The buf2 continuation word of an
    // ST-RAM long read gets one wait state (S_BHW), so a long read stays 4+4 = 8 clocks (was 5+3) and no ST-RAM cycle is
    // shorter than the Falcon's 4 clocks. ROM, vector mirror, IO, TT-RAM and writes are unchanged. SDRAM slots unchanged.
    reg        cyc_er;     // this cycle is an ST-RAM read (early DSACK on mem_eack)
    reg        buf2_st;    // buf2 holds the A+2 word of an ST-RAM read (continuation answered with one wait state)
    reg        cyc_tt;     // TT2: this memory cycle is a 32-bit TT-RAM cycle (DSACK 00, both words)
    reg [2:0]  ewt_s;
    reg [2:0]  b_idle;
    localparam [2:0] BUF_IDLE = 3'd4;
    always @(posedge clk) ewt_s <= {ewt_s[1:0], ext_wr_tog};
    wire       ext_wr = ewt_s[2] ^ ewt_s[1];
    wire       long_rd = cpu_rw && cpu_siz == 2'b00 && !a24[1];
    // BLI-11 (25 Nov 2026): instruction fetches from ROM and ST-RAM cachable (bisect4: boots, GEMBENCH
    // CPU 234% vs 218% ROM-I only). Data reads stay inhibited: ROM data caching (bisect3) halts TOS at
    // $E1C3B8, under investigation (WF68K30L D-cache fill path). Full target: (is_rom && !is_vec) || is_ram.
    wire       cachable = !cpu_sp && ((is_rom && !is_vec) || is_ram || is_tt);   // BLI-110: CPU space never cached // BLI-11g BUILD C3: ROM and ST-RAM I+D (with CACR WA in ST-RAM, falcon_core)
    wire       wb_rd2  = cpu_rw && (cpu_siz == 2'b10 || cpu_siz == 2'b01) && !a24[1] && cachable;
    wire       sz_wb   = cpu_siz == 2'b10 || cpu_siz == 2'b01;
    wire       buf_hit = buf2_v && buf2_lng && cpu_rw && cpu_siz == 2'b10 && a24[3:1] == buf2_a[3:1] && buf2_a[24] == is_tt;  // long continuation
    wire       buf_chk = buf2_v && !buf2_lng && cpu_rw && sz_wb;                                       // byte/word: S_CHK
    reg [4:0] state;   // BLI-110: 5 bits (S_FPU)
    // TT2 posted write: a TT-RAM write is acked (DSACK 00) on the clock that sees AS, with mem_req raised on the same edge;
    // wpend holds off the next CPU cycle (and a blitter grant) until the controller has taken the write (its posted ack).
    reg        wpend;
    reg        spec;       // F174: S_CHK entered with a speculative mem_req already raised
    reg [3:0] wcnt;
    reg [5:0] dsp_wc = 6'd0;   // BLI-67 S_DSPW count
    localparam [5:0] DSP_WMAX = 6'd47;   // 48 clk_cpu = 3 us at 16 MHz
    reg [1:0] br_s;
    always @(posedge clk) br_s <= reset ? 2'b00 : {br_s[0], br_want};

    // P2-BUSFIX (15 Dec 2026): Shannon expansion of the state register on mem_ack (clk_sd80 cpu_ack_b, a late arrival
    // from the SDRAM controller). the always_comb below is the state-only next-state logic of the case further down, evaluated for ack = 0 and 1; the
    // two candidates are kept (syn_keep) so mem_ack enters only at the final 2:1 select. Cycle-identical to the old code
    // (lockstep-checked against it); the case below keeps every other register and no longer assigns state.
    (* syn_keep = 1 *) reg [4:0] st_a1;
    (* syn_keep = 1 *) reg [4:0] st_a0;
    reg [4:0] t; reg ak;
    always_comb begin
        st_a0 = S_IDLE; st_a1 = S_IDLE;
        for (int ai = 0; ai < 2; ai = ai + 1) begin
            ak = ai[0];
            t = state;
            case (state)
                S_IDLE: if (wpend) ; else if (bus_grant || br_s[1]) ; else if (!cpu_as_n) begin
                    if (iack) t = S_IACK;
                    else if (cpu_sp) t = fpu_sel ? S_FPU : S_END;
                    else if (buf_hit) t = buf2_st ? S_STD : S_END;
                    else if (is_ram || is_rom || is_vec || is_tt) begin
                        if (!cpu_rw && !is_ram && !is_tt) t = S_END;
                        else if (buf_chk && !is_tt) t = S_CHK;
                        else if (ak) t = S_WAITACK;
                        else if (is_tt && !cpu_rw) t = S_WEND;
                        else t = S_MEM;
                    end
                    else if (is_cart) t = S_END;
`ifdef DSP_ENABLE
                    else if (dsp_fast) begin
`ifndef BLI67_NO_HWAIT
                        if (r[2] && r[1:0] != 2'b00 && (cpu_rw ? !dsp_hfl[0] : !dsp_hfl[1])) t = S_DSPW; else
`endif
                        t = S_DSPD;
                    end
`endif
                    else if (io_ok) t = S_IO;
                    else t = S_END;
                end
                S_CHK: if (a_eq) t = S_END;
                       else if (spec) begin if (cyc_er && mem_eack) t = S_STD; else if (ak) t = S_END; else t = S_MEM; end
                       else if (ak) t = S_WAITACK; else t = S_MEM;
                S_WAITACK: if (!ak) t = S_MEM;
                S_MEM: if (cyc_tt) begin if (mem_eack) t = S_TTD; end
                       else begin if (cyc_er && mem_eack) t = S_STD; else if (ak) t = S_END; end
                S_STD: t = S_END;
                S_TTD: t = cyc_bst ? S_B1 : S_END;
                S_B1: t = S_B2;
                S_B2: t = S_B3;
                S_B3: t = S_B4;
                S_B4: t = cpu_as_n ? S_IDLE : S_END;
                S_IO: if (io_ext ? io_done : (wcnt == IO_WAIT - 1)) t = S_END;
`ifdef DSP_ENABLE
                S_DSPW: if ((io_rw ? dsp_hfl[0] : dsp_hfl[1]) || dsp_wc == DSP_WMAX) t = S_DSPD;
                S_DSPD: t = S_END;
`endif
                S_IACK: if (cpu_a[3:1] == 3'd6) begin
                            if (mfp_dtack) t = S_END;
`ifdef DSP_ENABLE
                            else if (dsp_irq && !mfp_irq_i) t = S_END;
`endif
                        end else t = S_END;
                S_FPU: if (fpu_dsack_n == 2'b00) t = S_END; else if (cpu_as_n) t = S_IDLE;
                S_END, S_WEND: if (cpu_as_n) t = S_IDLE;
                default: t = S_IDLE;
            endcase
            if (ai == 1) st_a1 = t; else st_a0 = t;
        end
    end
    always @(posedge clk) begin
        io_wr <= 1'b0;
        if (reset) begin
            bus_grant <= 1'b0; cyc_tog <= 1'b0;
            state <= S_IDLE; mem_req <= 1'b0;
            mem_a <= 24'd0; mem_we <= 1'b0; mem_be <= 2'b00; mem_wdata <= 16'd0;
            io_a <= 15'd0; io_uds <= 1'b0; io_lds <= 1'b0; io_rw <= 1'b1; io_wdata <= 16'd0;
            cpu_dsack_n <= 2'b11; cpu_berr_n <= 1'b1; cpu_avec_n <= 1'b1;
`ifdef DSP_ENABLE
            dsp_hen <= 1'b0;
`endif
            cpu_ciin_n <= 1'b0; mem_rd2 <= 1'b0; buf2_v <= 1'b0; rd2_pend <= 1'b0;
            cpu_sterm_n <= 1'b1; cpu_cback_n <= 1'b1; mem_rd4 <= 1'b0; cyc_bst <= 1'b0; bsel <= 1'b0;
            mem_w2 <= 1'b0; mem_wdata2 <= 16'd0; mem_be2 <= 2'b00; cyc_tt <= 1'b0;
            wpend <= 1'b0; spec <= 1'b0;
            buf2_lng <= 1'b0; rd2_lng <= 1'b0; a_eq <= 1'b0; b_idle <= 3'd0; cyc_er <= 1'b0; buf2_st <= 1'b0;
        end else case (state)
            S_IDLE: if (wpend) begin
                // TT2: posted write still waiting for the controller; no new cycle, no grant
            end else if (bus_grant || br_s[1]) begin
                bus_grant <= br_s[1];             // grant only between cycles; release when BR drops
                buf2_v <= 1'b0;
            end else if (!cpu_as_n) begin
                wcnt <= 4'd0; cyc_tog <= ~cyc_tog;
                buf2_v <= 1'b0;
                // BUS-1 caching (MC68030 UM 5.7.1 CIIN; real Falcon: TOS flushes the D-cache after
                // blitter and DMA, tos4x hbbitblt.s / dmaread.s). ROM: I and D. ST-RAM: instruction
                // fetches only (program space FC=x10), data reads stay inhibited so blitter/DMA writes
                // can never leave a stale D-cache line. IO, IDE, cartridge, vector mirror: inhibited.
                cpu_ciin_n <= cachable;
                if (iack) ;
                else if (cpu_sp) begin   // BLI-110: coprocessor 1 -> FPU; any other CPU-space cycle: BERR
                    // BUS-A (15 Dec 2026): DSACK on the same edge the FPU answers (it used to wait one clock for the
                    // registered fpu_dsack_n, then register it again: one extra clock per CIR cycle). The data follows on
                    // the next clock (S_FPU loads din_r), as TT5b/P133 do: the 030 latches D at the S4 falling edge, one
                    // clock after DSACKx is recognised (MC68030 UM 7.2.4, spec #31). Negation is unchanged (S_END, AS high).
                    if (fpu_sel) begin if (fpu_ack) cpu_dsack_n <= 2'b00; end else begin cpu_berr_n <= 1'b0; ; end
                end
                else if (buf_hit) begin
                    din_r <= {buf2, buf2};
                    if (buf2_st) ;                   // P133: ST-RAM continuation, one wait state
                    else begin cpu_dsack_n <= 2'b01; ; end
                end
                else if (is_ram || is_rom || is_vec || is_tt) begin
                    if (!cpu_rw && !is_ram && !is_tt) begin cpu_berr_n <= 1'b0; ; end  // ROM / $0-$7 write: BERR
                    else begin
                        mem_a <= mem_a_c; mem_we <= mem_we_c;
                        mem_be <= mem_be_c; mem_wdata <= mem_wdata_c;
                        mem_w2 <= is_tt && !cpu_rw; mem_wdata2 <= cpu_dout[15:0]; mem_be2 <= {l_lmd, l_lld}; cyc_tt <= is_tt; cyc_er <= is_ram && cpu_rw;
                        mem_rd2 <= is_tt ? cpu_rw : (long_rd || wb_rd2); mem_rd4 <= bst_c; cyc_bst <= bst_c; rd2_pend <= !is_tt && (long_rd || wb_rd2); buf2_a <= {is_tt, a24[23:2], 1'b1}; // A1=0 -> A+2
                        rd2_lng <= long_rd;
                        a_eq <= {is_tt, a24[23:1]} == buf2_a;
                        // 4-phase: do not raise req while a leftover ack is still high
                        // F174: a byte/word read with a word buffer to check also raises mem_req now (speculative SDRAM
                        // read in parallel with the S_CHK compare), so a miss costs no extra clock: 4-clock ST-RAM word
                        // read like the Falcon (was 5). A hit answers from buf2 and the read in flight is dropped (wpend).
                        if (buf_chk && !is_tt) begin
                            spec <= !mem_ack_s; if (!mem_ack_s) mem_req <= 1'b1; ;
                        end
                        else if (mem_ack_s) ;
                        else if (is_tt && !cpu_rw) begin   // TT2 posted write: zero wait states
                            mem_req <= 1'b1; wpend <= 1'b1; cpu_dsack_n <= 2'b00; ;
                        end
                        else begin mem_req <= 1'b1; ; end
                    end
                end else if (is_cart) begin din_r <= 32'hFFFFFFFF; cpu_dsack_n <= 2'b01; ; end
`ifdef DSP_ENABLE
                else if (dsp_fast) begin   // BLI-58 pass 19: zero-wait 8-bit port, as the real U44 (DSK0 from address + DS)
                    io_a <= r[15:1]; io_uds <= uds; io_lds <= lds; io_rw <= cpu_rw; io_wdata <= cpu_dout[31:16];
                    cyc_dsp <= 1'b1; dsp_wc <= 6'd0;
                    // BLI-67 (Sonolumineszenz): a data-register byte (HA 5-7) read while RXDF = 0, or written while
                    // TXDE = 0, waits (no HEN, no DSACK) until the HI has the word, at most DSP_WMAX clk_cpu. Avena's
                    // host code reads several RX words back to back with no RXDF poll, relying on the real 030 being
                    // slower than the DSP; this core gets there first and read a stale word -> protocol desync -> hang.
`ifndef BLI67_NO_HWAIT
                    if (r[2] && r[1:0] != 2'b00 && (cpu_rw ? !dsp_hfl[0] : !dsp_hfl[1])) ;
                    else
`endif
                    begin dsp_hen <= 1'b1; cpu_dsack_n <= 2'b10; ; end
                end
`endif
                else if (io_ok) begin
                    io_a <= r[15:1]; io_uds <= uds; io_lds <= lds;
                    io_rw <= cpu_rw; io_wdata <= cpu_dout[31:16]; cyc_dsp <= is_dsp;
                    ;
                end
                else begin cpu_berr_n <= 1'b0; ; end
            end
            S_CHK: if (a_eq) begin   // byte/word buffer hit: the 030 fill for A+2
                din_r <= {buf2, buf2}; cpu_dsack_n <= 2'b01; rd2_pend <= 1'b0; ;
                if (spec) wpend <= 1'b1; else mem_rd2 <= 1'b0;   // F174: drop the speculative read when its ack comes
            end else if (spec) begin   // F174: miss, the read is already running: S_MEM's decision on this clock
                din_r <= {mem_rdata_s, mem_rdata_s};
                if (cyc_er && mem_eack) begin cpu_dsack_n <= 2'b01; ; end
                else if (mem_ack_s) begin mem_req <= 1'b0; ; cpu_dsack_n <= 2'b01; end
                else ;
            end else if (mem_ack_s) ;
            else begin mem_req <= 1'b1; ; end
            S_WAITACK: if (!mem_ack_s) begin mem_req <= 1'b1; ; end
            S_MEM: if (cyc_tt) begin
                // TT5b: TT-RAM read (TT writes are posted, never here): DSACK 00 on mem_eack, the long one clock later
                if (mem_eack) begin if (!cyc_bst) cpu_dsack_n <= 2'b00; ; end   // TT6 burst: STERM in S_TTD instead
            end else begin
                // BLI-58 P41: din_r follows mem_rdata on every S_MEM clock (not only on the ack clock), so the clk_sd80
                // cpu_ack is no longer in the din_r CE cone (DSP15: cpu_ack -> din_r CE -0.231). The value on the
                // ack clock, the DSACK and the cycle count are unchanged; before DSACK the 030 does not sample D.
                din_r <= {mem_rdata_s, mem_rdata_s};
                if (cyc_er && mem_eack) begin cpu_dsack_n <= 2'b01; ; end   // P133: DSACK now, the word next clock
                else if (mem_ack_s) begin mem_req <= 1'b0; ; cpu_dsack_n <= 2'b01; end
            end
            S_STD: begin
                // P133: ST-RAM read after the early DSACK: cpu_q/cpu_ack are written 5 clk_sd after mem_eack, so they are in by
                // this clock (by construction, checked in simulation). Buffer continuation (S_IDLE buf_hit): DSACK here, din_r
                // was loaded in S_IDLE. In both cases the 030 latches din_r at the end of S4, half a clock after this edge.
                if (mem_req) begin din_r <= {mem_rdata_s, mem_rdata_s}; mem_req <= 1'b0; end
                else cpu_dsack_n <= 2'b01;
                ;
            end
            S_TTD: begin   // TT5b: mem_ack and both words are in (by construction of mem_eack): 32-bit port data
                din_r <= {mem_rdata_s, mem_rdata2}; mem_req <= 1'b0;
                if (cyc_bst) begin cpu_sterm_n <= 1'b0; cpu_cback_n <= 1'b0; ; end   // TT6: long0 + STERM + CBACK
                else ;
            end
            // TT6 beats: the core samples one long per rising edge while STERM is low (beat k is in bdin from edge E+1+k)
            S_B1: begin bdin <= mem_bq1; bsel <= 1'b1; ; end
            S_B2: begin bdin <= mem_bq2; ; end
            S_B3: begin bdin <= mem_bq3; ; end
            S_B4: begin   // the 4th long was sampled on this edge: end of the burst
                cpu_sterm_n <= 1'b1; cpu_cback_n <= 1'b1; bsel <= 1'b0; cyc_bst <= 1'b0; mem_rd4 <= 1'b0;
                ;   // the core may still hold AS of this cycle
            end
            S_IO: begin
                io_wdata <= cpu_dout[31:16];
                wcnt <= wcnt + 4'd1;
                if (io_ext ? io_done : (wcnt == IO_WAIT - 1)) begin
                    din_r <= {io_rdata, io_rdata}; io_wr <= !cpu_rw; cpu_dsack_n <= cyc_dsp ? 2'b10 : 2'b01; ;   // DSP: DSACK0 = 8-bit port, byte on D31-24
                end
            end
`ifdef DSP_ENABLE
            S_DSPW: begin   // BLI-67: wait for RXDF (read) / TXDE (write), bounded
                dsp_wc <= dsp_wc + 6'd1; io_wdata <= cpu_dout[31:16];
                if ((io_rw ? dsp_hfl[0] : dsp_hfl[1]) || dsp_wc == DSP_WMAX) begin
                    dsp_hen <= 1'b1; cpu_dsack_n <= 2'b10; ;
                end
            end
            S_DSPD: begin   // S4 edge: read byte for the 030's S4-end latch; write data refreshed (HI latches it at HEN end)
                din_r <= {4{dsp_hrd}}; io_wdata <= cpu_dout[31:16]; ;
            end
`endif
            S_IACK: begin
                if (cpu_a[3:1] == 3'd6) begin
                    if (mfp_dtack) begin din_r <= {4{mfp_vector}}; cpu_dsack_n <= 2'b01; ; end
`ifdef DSP_ENABLE
                    else if (dsp_irq && !mfp_irq_i) begin din_r <= {4{dsp_ivr}}; cpu_dsack_n <= 2'b10; ; end   // U44 HACK -> IVR
`endif
                end else begin cpu_avec_n <= 1'b0; ; end
            end
            S_FPU: begin   // BLI-110: 68882 CIR access; fpu68882_top answers as a 32-bit port
                if (fpu_dsack_n == 2'b00) begin din_r <= fpu_din; cpu_dsack_n <= 2'b00; ; end
                else if (fpu_ack) cpu_dsack_n <= 2'b00;   // BUS-A: late-DS write (T_WAIT -> T_ACC)
                else if (cpu_as_n) ;
            end
            S_END, S_WEND: begin
                // second burst word: written by sdram.v one clk32 after the ack edge, so one clk_cpu later
                if (rd2_pend) begin buf2 <= mem_rdata2; buf2_v <= 1'b1; buf2_lng <= rd2_lng; buf2_st <= cyc_er; rd2_pend <= 1'b0; end
                if (cpu_as_n) begin
                cpu_dsack_n <= 2'b11; cpu_berr_n <= 1'b1; cpu_avec_n <= 1'b1; ;
`ifdef DSP_ENABLE
                dsp_hen <= 1'b0;   // HEN rising with AS negation seen (HEN width = 2 clk_cpu = 125 ns at 16 MHz)
`endif
                end
            end
            default: ;
        endcase
        if (!reset) state <= mem_ack_s ? st_a1 : st_a0;   // P2-BUSFIX
        if (!reset && wpend && mem_ack_s) begin mem_req <= 1'b0; wpend <= 1'b0; end   // TT2: posted write taken
`ifdef __ICARUS__
        // P133 check: the early-DSACK word must be in on the S_STD clock
        if (!reset && state == S_STD && mem_req && !mem_ack_s) begin $display("P133 EACK WITHOUT ACK t=%0t", $time); $fatal; end
`endif
        // BLI-11h C5: buf2 lifetime (after the case so it wins over the S_END capture)
        if (!reset) begin
            b_idle <= (state == S_IDLE && cpu_as_n) ? (b_idle == BUF_IDLE ? b_idle : b_idle + 3'd1) : 3'd0;
            if (ext_wr || (state == S_IDLE && cpu_as_n && b_idle == BUF_IDLE)) buf2_v <= 1'b0;
        end
    end
endmodule
