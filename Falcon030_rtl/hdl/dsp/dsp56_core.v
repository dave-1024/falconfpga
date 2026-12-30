// dsp56_core.v - DSP56001 candidate core, first RTL attempt (BLI-58).
// Written from the Motorola DSP56000/DSP56001 User's Manual (UM). No third-party code.
//
// Structure (see DSP56001_CANDIDATE.md Sec. 0, 3, 4 and PROGRESS.md):
//  * All architectural state changes on the rising clk edge that starts T0 of an instruction cycle
//    (Icyc). An Icyc is T0 T1 T2 (TW TW)*W T3 = 2+W clocks of clk_dsp (= EXTAL, 32 MHz).
//  * At that edge: finish the ending Icyc (read data, register writes, ALU, flow), then plan the
//    next Icyc (decode of the incoming instruction, AGU, bus slot assignment, fetch).
//  * Three-stage pipeline: FL (fetched word, being decoded), EL (word executing), fpc (fetch addr).
//    A 2-word instruction spends one Icyc with the opcode in EL (K_TW) and one with the
//    extension word in EL, where it really executes.  A change of flow redirects the fetch in the
//    Icyc it executes and turns the stale FL into a bubble.  Instruction lengths are therefore
//    produced by the pipeline and the bus schedule, not by a table.
//  * One external Port A access per Icyc. Priority: executing instruction's data (X before Y),
//    then the instruction fetch. Internal X/Y/P memories have their own buses.
//  * AGU address formation and Rn update happen at decode time from the pre-edge Rn values
//    (UM p. 8-2 "pipeline effect": MOVE #xx,Rn ; MOVE X:(Rn),A uses the OLD Rn).
// Behavioural first attempt: one large combinational step at the T0 edge. Timing-closure plan
// (plan at the last T2/TW edge, multiplier in 2 DSP blocks, internal RAM in BSRAM) is in PROGRESS.md.
// ROM image paths. $readmemh opens a path relative to the tool's cwd, not the source file: Gowin gw_sh runs from
// the worktree root, so the Falcon build tcl copies dsp56_xrom.hex / dsp56_yrom.hex there and DSP_ENABLE (Falcon
// integration) selects the bare names. Standalone benches (tools/run_tests.py, cwd = repo root) keep rtl/.
// Override with +define+DSP56_XROM_HEX="..." if needed.
`ifndef DSP56_XROM_HEX
`ifdef DSP_ENABLE
`define DSP56_XROM_HEX "dsp56_xrom.hex"
`define DSP56_YROM_HEX "dsp56_yrom.hex"
`else
`define DSP56_XROM_HEX "rtl/dsp56_xrom.hex"
`define DSP56_YROM_HEX "rtl/dsp56_yrom.hex"
`endif
`endif
// pass 23: DSP56_SYN = synthesis view (combinational decode block, no sim checks). yosys defines SYNTHESIS; Gowin
// defines neither SYNTHESIS nor __ICARUS__, so anything that is not Icarus is treated as synthesis.
`ifdef SYNTHESIS
`define DSP56_SYN
`elsif __ICARUS__
`else
`define DSP56_SYN
`endif
`default_nettype none
module dsp56_core #(
    parameter [15:0] RESET_PC = 16'h0000,
    parameter [7:0]  RESET_OMR = 8'h02,
    parameter        XROM_HEX = `DSP56_XROM_HEX,
    parameter        YROM_HEX = `DSP56_YROM_HEX
)(
    input  wire        clk,
    input  wire        reset_n,
    // pass 112 (timing, fan-out): registered copies of the DSP reset (same value on the same edge as reset_n, made by
    // dsp56_top from the stage before it, sim check P112 RST): reset_t0_n = T0 block, reset_x_n = fdecide / T2 /
    // decode blocks. reset_n itself is only left on sim checks. Unused copies are tied to reset_n by dsp56_top.
    input  wire        reset_t0_n,
    input  wire        reset_x_n,
    input  wire        icyc_last,     // this rising edge starts T0 of the next Icyc
    input  wire        icyc_pre,      // this rising edge is the last T2/TW edge of the Icyc (pass 3 predecode)
    input  wire [23:0] pa_rdata,      // Port A read data, latched by dsp56_porta at T3
    input  wire        moda, modb,    // mode pins (= IRQA/IRQB pins), sampled while reset is active -> OMR MB:MA
    input  wire        irqa_n, irqb_n, nmi_n,   // external interrupt pins (Falcon: IRQA = MODA tied to DSP reset)
    // host interface, DSP side (UM ch. 10): HCR X:$FFE8, HSR X:$FFE9, HRX/HTX X:$FFEB live here; dsp56_hi is the
    // 68030 side. All transfers happen at T0 edges; the pulses below are one clock wide.
    input  wire        hi_txf,  input wire [23:0] hi_txd,   // host TX registers full / data
    input  wire        hi_rxe,                              // host RX registers empty
    input  wire        hi_hc,  input wire [4:0] hi_hv,     // CVR HC and HV
    input  wire        hi_hf0, hi_hf1, hi_dma, hi_init_tx, hi_init_rx,
    output reg         hi_tx_take, hi_rx_load, hi_init_ack, output reg [23:0] hi_rx_d,
    output reg  [4:0]  hcr,           // HRIE HTIE HCIE HF2 HF3
    output reg         hrdf,
    output reg         hc_ack,        // pulse: host command taken (second vector word fetched) -> HI clears HC
    output reg         hi_ireset,     // pass 8: HI held in individual reset (STOP, UM 8.5) -> dsp56_hi host-side flags
    output reg         hi_swrst,      // pass 18: one-clk pulse, RESET instruction (UM Table 10-5 SW column) -> dsp56_hi
    // pass 8: SSI (UM ch. 11) word/slot link, external bit clock + frame sync from the crossbar. *_ev = one clock
    // pulse per time slot (TX: start of the slot, RX: end of the slot = word received); *_fr = first slot of a frame.
    input  wire        ssi_tx_ev, ssi_tx_fr, ssi_rx_ev, ssi_rx_fr, input wire [15:0] ssi_rx_d,
    // pass 16: bit-level pin engine (dsp56_ssi_pins) word events (applied at the next T0, like the slot link), and the
    // core state the engine needs for its slot-start decision
    input  wire        ssi_ptx_ev, ssi_ptx_fr, ssi_prx_ev, ssi_prx_fr, ssi_pif0, ssi_pif1, input wire [23:0] ssi_prx_d,
    output wire [15:0] ssi_cra, ssi_crb, output wire [8:0] ssi_pcc, output wire ssi_rst_o, ssi_tde, ssi_tsr, ssi_txrun,
    output wire [23:0] ssi_txw,
    output reg  [15:0] ssi_txd,       // word shifted out in the current TX slot (MSB-justified, WL/SHFD applied)
    output reg         ssi_tx_drv,    // STD driven in the current slot (0 = TSR slot / TE off / not started)
    output reg         ssi_pc5,       // PC5 as GPIO output (Falcon DSP-play handshake level)
    output reg         ssi_pc4p,      // PC4 GPIO output written to 1 (Falcon DSP-record handshake request pulse)
    output reg  [3:0]  cur_w,         // wait states of the current Icyc
    output reg         acc_v,         // Port A access in the current Icyc
    output reg  [1:0]  acc_sp,        // 0=P 1=X 2=Y
    output reg         acc_wr,
    output reg  [23:0] acc_wd,
    output reg  [15:0] pa_a,
    output reg         pa_ps_n,
    output reg         pa_ds_n,
    output reg         pa_xy,
    output reg         dbg_istart,    // an instruction starts executing in this Icyc
    output reg  [15:0] dbg_pc,
    output wire [15:0] dbg_cpc,       // sd7u (BLI-103): c_pc (PC of the executing instruction), existing register, wires only
    output reg  [23:0] dbg_op,
    output wire        dbg_illegal,   // sticky: an unimplemented opcode was executed
    // pass 17: SCI (dsp56_sci): SCR/SCCR live here, the SCI module owns status/data; toggles carry the access events
    output reg  [15:0] sci_scr, sci_sccr, output wire sci_rst_o,
    output reg         sci_stx_t, sci_stx_a, sci_ssr_t, sci_srx_t, sci_iack_t, sci_tack_t, output reg [7:0] sci_stx_d,
    input  wire [7:0]  sci_ssr, sci_srx, input wire sci_irx, sci_irxe, sci_itx, sci_iidle, sci_itim, sci_rwuc_t
);
    // DSP-side HI state (blocking, inside the T0 process) and its non-blocking copies on the ports (no sim race)
    reg hi_tx_take_v, hi_rx_load_v, hi_init_ack_v, hrdf_v, hc_ack_v; reg [23:0] hi_rx_d_v; reg [4:0] hcr_v;
    // ------------------------------------------------------------------ programmer's model
    reg [23:0] x0, x1, y0, y1;
    reg [55:0] a, b;
    reg [15:0] r [0:7];
    reg [15:0] n [0:7];
    reg [15:0] m [0:7];
    // pass 38 step 5 (timing): per-register modifier decode kept with Mn (written wherever Mn is written): mk = smear(Mn)
    // (modulo mask), ml = linear (Mn = $FFFF or bit 15), mr = reverse carry (Mn = 0). The AGU skips the smear/compare.
    reg [15:0] mk [0:7]; reg ml [0:7]; reg mr [0:7];
    // pass 39 step 7 (timing): mq = Mn + 1 (the modulus M+1) kept with Mn, so the AGU has no 16-bit +1 (Gowin built it
    // as a 12-LUT ripple on the m -> mod -> r1 -> d_aext path). Only used in the modulo case (Mn 1..$7FFF, mq <= $8000).
    reg [15:0] mq [0:7];
    reg [7:0]  rwmask;
    reg        mv_go = 1'b0; reg [5:0] mv_dst = 6'd0; reg [15:0] mv_val = 16'd0;   // BLI-103: early-commit write, done at the end of the T0 edge
    reg        c_mvme = 1'b0;   // BLI-103: MOVEM internal-P read already committed to Rn/Nn/Mn in its dead Icyc
    reg [15:0] sr;
    reg [7:0]  omr;
    reg        htde, hcp, hsf0, hsf1; reg [23:0] hrx, htx;   // HSR bits / HI data (DSP side)
    reg [3:0]  sp;
    // system stack: two 16x16 arrays, ONE write port each per T0 edge (LUTRAM, Gowin RAM16SDP style: sync write,
    // async read). Writes are collected in sh_*/sl_* and done with one non-blocking write at the end of the edge;
    // reads in the same edge go through SSH()/SSL(), which bypass the pending write (pass 3).
    reg [15:0] ssh [0:15];
    reg [15:0] ssl [0:15];
    reg        sshi [0:15];   // pass 141 (timing): (ssh word < 512) of each ssh word, written with it (RTS/RTI target internal-P flag)
    integer    p141_i; initial for (p141_i = 0; p141_i < 16; p141_i = p141_i + 1) sshi[p141_i] = 1'b1;   // = (0 < 512): ssh powers up 0
    reg [3:0]  sslq [0:15];   // pass 129 (timing): lqv() of each ssl word, written with it (LC==1..4 flags for a popped LC)
    reg        sh_we, sl_we; reg [3:0] sh_wa, sl_wa; reg [15:0] sh_wd, sl_wd;
    // pass 41 step C (timing): control-flow stack traffic kept apart from MOVE-type stack traffic. sh_*/sl_* = writes by
    // moves / bit ops to SSH/SSL; shc_*/slc_* = pushes by JSR / DO / long interrupt. spl = SP as changed by control-flow
    // only (pre-edge SP, JSR/DO push, RTS/RTI pop, loop pop). The flow-control readers of the stack in the T0 edge (loop
    // pop at LA, RTS/RTI target and RTI SR, loop start eSSH) use spl and SSHC/SSLC, which do not see a same-edge
    // MOVE/bit op to SP/SSH/SSL. UM 8.1.2 (p. 8-6/8-7) makes every such sequence illegal: SP/SSH/SSL/SR/LA/LC as a
    // destination (or SSH as a source) at LA-2, LA-1, LA; MOVE/bit op to SSH, SSL or SP (or MOVE from SSH) immediately
    // before RTS/RTI/DO/ENDDO. In legal code spl == SP and SSHC == SSH there (sim check P41 STK -> ILL), so the move value
    // -> SP -> stack address -> pop -> LC/SR/target chain leaves the flow decision. Data readers (MOVE from SSH/SSL/SP)
    // keep the exact forwarding (MOVE x,SSH then MOVE SSH,y is legal).
    // pass 41 step D (timing): spd = SP for the T0-edge DATA readers of SSH/SSL (late_fix move-source reads: MOVE/
    // MOVEC/MOVEM/MOVEP from SSH/SSL, REP SSH). It follows every SP change of the edge except a MOVE-type / bit-op write
    // TO SP (MOVEC/MOVEM to SP, BCHG/BCLR/BSET SP). UM 8.1.2 p.8-7: MOVEC/MOVEM to SP or BCHG/BCLR/BSET SP followed by
    // MOVEC/MOVEM/MOVEP from SSH or SSL (or JCLR/JSET/JSCLR/JSSET SSH/SSL) is illegal, so in legal code spd == SP at every
    // such read (sim check P41 SPD -> ILL). The move value -> SP -> stack address -> SSH/SSL -> move source chain leaves
    // c_awd / acc_wd. DOCUMENTED CHOICE: REP SSH right after a write to SP (not listed by the UM) is treated the same way.
    // Reading SP itself keeps the exact value.
    reg [3:0]  spd; reg [3:0] rrq_spd;
    // pass 41 step E (timing): splt = spl without the immediate loop exit of a DO with a memory count (cy_fdo: the
    // pass-13 exit decided at the DO's completing T0 edge from the word just read, ard0_e1). The instruction taken on
    // that edge is the one-word loop body at LA, and UM 8.1.2 p.8-6 forbids RTS/RTI at LA, so the RTS/RTI target read
    // (SSHC) never needs that pop (sim check P41 FDOT -> ILL). The memory word -> LC==1 -> loop pop -> SP -> SSH ->
    // RTS target -> fetch address -> Port A (cur_w) chain leaves the T0 cone. eSSH / RTI SR keep spl.
    reg [3:0]  splt;
    reg [3:0]  spl; reg shc_we, slc_we; reg [3:0] shc_wa, slc_wa; reg [15:0] shc_wd, slc_wd;
    reg [15:0] la, lc, bcr, ipr;
    // 30 Dec 2026 (timing margin): precompute lc-1 and rep_tmp-1 directly from FFs so p_rpt/ff_dec
    // do not cascade a 16-bit subtractor behind wr24(c_adst[0], c_ard[0]) (14-level LUT ripple).
    wire [15:0] lc_m1_pre = lc - 16'd1;
    wire [15:0] rt_m1_pre = rep_tmp - 16'd1;
    reg [15:0] lc_pre_adst;
    reg lc_wr_ard0, lc_wr_other, lc_from_rt;
    reg [15:0] p109_ssl, p111_ssl; reg eLFr;   // pass 110/111: RTI loop-end LF (stacked SSL); p109_ssl/eLFr = P110 reference (sim only)
    // pass 8 SSI + Port C state (CRA X:$FFEC, CRB $FFED, SSISR/TSR $FFEE, RX/TX $FFEF, PCC $FFE1, PCDDR $FFE3, PCD $FFE5)
    reg [15:0] cra, crb; reg [8:0] pcc, pcddr, pcd;
    reg        s_rdf, s_tde, s_roe, s_tue, s_rfs, s_tfs, s_tsr, s_txrun, s_rxrun, s_srtue, s_srroe, pc4p_v;
    reg [23:0] s_rx, s_tx, s_sh;
    reg        sp_tx, sp_txf, sp_rx, sp_rxf, sp_if0, sp_if1, s_if0, s_if1; reg [23:0] sp_rxd;
    reg        sp_pin, w_txhit, w_txa0, q_tde, q_tsr, q_tue, q_srtue; reg [23:0] w_txv, q_tx;
    function [4:0] wlen; input [1:0] w; wlen = (w == 2'd0) ? 5'd8 : (w == 2'd1) ? 5'd12 : (w == 2'd2) ? 5'd16 : 5'd24; endfunction
    // pass 22: loop-free (was a 24-step loop with a variable bit index). Keep the top L bits; SHFD = LSB first: the
    // top L bits reversed in place, o[23-k] = v[24-L+k] for k < L  ==  bit-reverse of the whole masked word << (24-L).
    function [23:0] brev24; input [23:0] v; brev24 = {brev(v[15:0]), v[16],v[17],v[18],v[19],v[20],v[21],v[22],v[23]}; endfunction
    function [23:0] wfmt; input [23:0] v; input [1:0] w; input shfd; reg [23:0] o, r; begin
        case (w) 2'd0: o = v & 24'hFF0000; 2'd1: o = v & 24'hFFF000; 2'd2: o = v & 24'hFFFF00; default: o = v; endcase
        r = brev24(o);
        case (w) 2'd0: r = r << 16; 2'd1: r = r << 12; 2'd2: r = r << 8; default: ; endcase
        wfmt = shfd ? r : o; end endfunction
    // pass 23 (synthesis step 7): other on-chip peripheral registers. pio = the generic X:$FFC0-$FFFF store with ONE
    // write port (pio_we/wa/wd, written at the end of the T0 edge like the RAMs); PBC/PBDDR (read inside the edge by the
    // HI reset logic) and the TB-dump copies of PCC/PCDDR/PCD/CRA/CRB/SCR/SCCR are plain registers. pio_rd = old view.
    reg [23:0] pio [0:63];
    reg [23:0] pio_pbc, pio_pbddr, pio_pcc, pio_pcddr, pio_pcd, pio_cra, pio_crb, pio_scr, pio_sccr;
    reg pio_we; reg [5:0] pio_wa; reg [23:0] pio_wd;
    function [23:0] pio_rd; input [5:0] k; begin
        case (k) 6'h20: pio_rd = pio_pbc; 6'h22: pio_rd = pio_pbddr; 6'h21: pio_rd = pio_pcc; 6'h23: pio_rd = pio_pcddr;
        6'h25: pio_rd = pio_pcd; 6'h2C: pio_rd = pio_cra; 6'h2D: pio_rd = pio_crb; 6'h30: pio_rd = pio_scr; 6'h32: pio_rd = pio_sccr;
        default: pio_rd = pio[k]; endcase end endfunction
    // pass 19: HI individual reset (UM 10.2.2.5 / Table 10-1/10-5 IR column) = PBC bit 0 cleared after it was set.
    // GAP (documented): from HW reset until the first PBC0=1 the model still accepts host accesses (real chip: HEN is GPIO
    // PB12 then); Falcon TOS Dsp_ExecBoot relies on the boot ROM setting PBC0 before its first TXH write.
    reg pbc0_seen = 1'b0;
    wire hi_ir = pbc0_seen && !pio_pbc[0];
    // internal memories (behavioural; BSRAM mapping noted in PROGRESS.md)
    // 23 Dec 2026 (timing cleanup pass 2): pack precomputed [15:0]==1 (bit 24) and ==2 (bit 25) flags into
    // unused SDPB BSRAM bits [25:24] on write (zero extra BSRAMs; removes 16-bit comparators from e1p0/e2p0).
    reg [25:0] pram [0:511];
    reg [25:0] xram [0:255];
    reg [25:0] yram [0:255];
    // pass 8: on-chip data ROMs (UM 3.2), X:$100-$1FF Mu/A-law, Y:$100-$1FF sine, enabled by OMR DE (bit 2).
    // Generated by tools/datarom.py (matches Hatari; possibly not bit-exact with the mask ROM).
    reg [23:0] xrom [0:255];
    reg [23:0] yrom [0:255];
    initial begin
        $readmemh(XROM_HEX, xrom); $readmemh(YROM_HEX, yrom);
`ifndef DSP56_SYN
        begin : chk_rom_e12
            integer ri;
            for (ri = 0; ri < 256; ri = ri + 1) begin
                if (xrom[ri][15:0] == 16'd1 || xrom[ri][15:0] == 16'd2 ||
                    yrom[ri][15:0] == 16'd1 || yrom[ri][15:0] == 16'd2) begin
                    $display("ERROR: XROM/YROM entry %0d has [15:0]==1 or 2", ri);
                    $finish;
                end
            end
        end
`endif
    end
    // pass 22 (synthesis): the T0 process collects at most one write per internal RAM per edge (pw_/xw_/yw_) and does
    // it with one non-blocking write at the end of the edge, like the stack. Before, the blocking writes inside the big
    // process made yosys/Gowin turn pram/xram/yram into 12k+ flip-flops. mw_dup flags two writes to one RAM in an edge.
    reg pw_e, xw_e, yw_e, mw_dup; reg [8:0] pw_a; reg [7:0] xw_a, yw_a; reg [23:0] pw_d, xw_d, yw_d;

    // ------------------------------------------------------------------ pipeline
    reg        el_v, el_ext, el_last;  reg [23:0] el_w; reg [15:0] el_a;
    reg        fl_v, fl_last;          reg [23:0] fl_w; reg [15:0] fl_a;
    reg [15:0] fpc;
    // pass 25 (timing): LC / TEMP equality with 1 without a decrement carry chain. Inside one T0 edge each count is a
    // base value (lc_b/rt_b: the value loaded or held) minus a small number of decrements (lc_s/rt_s), so "count == 1"
    // = "base == 1 + decrements" (parallel compares). fpc_p1/faddr_p1 = fpc+1/faddr+1 formed from the candidates.
    reg [15:0] lc_b, rt_b, fnx_p1, fpc_p1, faddr_p1; reg [1:0] lc_s, rt_s; reg eLC1;
    function lceq1; input [15:0] b; input [1:0] k; lceq1 = (k == 2'd0) ? (b == 16'd1) : (k == 2'd1) ? (b == 16'd2) : (k == 2'd2) ? (b == 16'd3) : (b == 16'd4); endfunction
    // pass 31 (timing): lq[k] = (lc_b == k+1) for the CURRENT lc_b, set wherever lc_b is written (compare on each
    // source, before the write mux), so lcq(1'b0) == lq[lc_s]. Sim: every use is checked (P31 LQ -> ILL).
    reg [3:0] lq; reg p31_bad = 1'b0;
    // pass 130 (timing): lq_np = lq without the stack pops (loop_pop, REP-end restore from rt_b). The REP terms
    // c_rep && !lcq (fl_free in plan_cycle, rr in pre_sel) use it. Whenever lq takes a popped (ssl) value, c_rep is 0
    // at plan_cycle (loop_pop writes lq only when !rep_arm && !c_rep; the REP-end restore clears c_rep; c_rep is set
    // again only from rep_arm), so the term is 0 either way: same value on every edge (sim check P130 LQNP -> ILL).
    // Takes the SP -> stack RAM read out of the fl_free / abort / f_doom -> nf_nd / nf_lf / q_pddec cone.
    reg [3:0] lq_np;
    function [3:0] lqv; input [15:0] v; lqv = {v == 16'd4, v == 16'd3, v == 16'd2, v == 16'd1}; endfunction
    function crep_lc; input dummy; begin crep_lc = c_rep && !lq_np[lc_s];   // pass 130: = c_rep && !lcq(1'b0)
`ifndef DSP56_SYN
        if (crep_lc !== (c_rep && !lcq(1'b0))) begin p31_bad = 1'b1; $display("P130 LQNP MISMATCH t=%0t", $time); end
`endif
    end endfunction
    function lcq; input dummy; begin lcq = lq[lc_s];
`ifndef DSP56_SYN
        if (lcq !== lceq1(lc_b, lc_s)) begin p31_bad = 1'b1; $display("P31 LQ MISMATCH t=%0t", $time); end
`endif
    end endfunction
    reg        fl_iw, el_iw;           // FL/EL word is an interrupt vector word (fetched from V / V+1)
    // ------------------------------------------------------------------ interrupt controller (UM Sec. 8.2.5-8.2.7)
    reg        irqa_q, irqb_q, nmi_q, edge_a, edge_b, pend_nmi, pend_swi;
    reg [1:0]  ic_cnt, ic_vf;          // control cycles left / vector fetches left
    reg [15:0] iv_vec, iv_ret, ires, vaddr; reg [1:0] iv_lvl; reg [3:0] iv_src; reg vint, cy_fiv;
    reg        w_v; reg [15:0] w_vec; reg [1:0] w_lvl; reg [3:0] w_src;
    // pass 41 step A (timing): arbitration out of the T0 cone. Its result (ic_cnt = 2, iv_*) is only read at the NEXT T0
    // edge, so the T0 edge only SNAPSHOTS the arbitration inputs exactly as arb saw them (as_*, as_ok = arb ran and the
    // vector-word gates passed); arb_s evaluates the snapshot at the T2 edge (ar_*) and the next T0 edge applies it first
    // thing, i.e. with the same values the old code left in ic_cnt/iv_* (sim check P41 ARB -> ILL).
    reg        as_ok, as_pa, as_pb, as_swi, as_nmi, as_sitim, as_siidle, as_sitx, as_sirx, as_sirxe, as_scirst, as_ssirst;
    reg        as_te, as_re, as_tde, as_tue, as_rdf, as_roe, as_htde, as_hrdf, as_hcp; reg [2:0] as_hcr; reg [4:0] as_hv;
    reg [15:0] as_ipr; reg [1:0] as_msk;
    reg        ar_v; reg [15:0] ar_vec; reg [1:0] ar_lvl; reg [3:0] ar_src;
    reg        aw_v; reg [15:0] aw_vec; reg [1:0] aw_lvl; reg [3:0] aw_src;
`ifndef DSP56_SYN
    reg        o_av; reg [15:0] o_avec; reg [1:0] o_alvl; reg [3:0] o_asrc;
`endif
    reg [7:0]  q_sssr, q_ssrx; reg q_sirx, q_sirxe, q_sitx, q_siidle, q_sitim, q_rwuc, sci_srxr, sci_stxw;   // pass 17: SCI state sampled at T0
    reg        rep_arm; reg [15:0] rep_tmp;

    // ------------------------------------------------------------------ instruction context
    localparam K_BUB=0, K_TW=1, K_NOP=2, K_PAR=3, K_JMP=4, K_JSR=5, K_RTS=6, K_RTI=7, K_DO=8,
               K_REP=9, K_ENDDO=10, K_MOV=11, K_ANDI=12, K_ORI=13, K_LUA=14, K_ILL=15, K_SWI=16,
               K_DIV=17, K_NORM=18, K_TCC=19,   // pass 6
               K_WAIT=20, K_STOP=21,            // pass 7
               K_RST=22;                        // pass 18: RESET instruction
    reg        swrst_v;
    reg [1:0]  stop_st; reg [15:0] stop_cnt; reg cy_hold;   // pass 7 STOP state: 0 run, 1 stopped (osc off), 2 SD delay
    wire       sci_rst = (pcc[2:0] == 3'd0) || (stop_st != 2'd0);   // pass 17: SCI individual reset (PCC 0-2 = 0) or STOP
    assign sci_rst_o = sci_rst;
    wire       ssi_rst = (pcc[8:3] == 6'd0) || (stop_st != 2'd0);   // individual reset (UM 8.x: PCC 3-8 = 0) or STOP
    reg [4:0]  c_k; reg c_iw;
    reg [23:0] c_op, c_ext;
    reg [15:0] c_pc;
    reg [15:0] dbg_lc_r = 16'h0; always @(posedge clk) if (c_pc != 16'h0) dbg_lc_r <= c_pc; assign dbg_cpc = dbg_lc_r;   // sd7s-g (BLI-103): back to c_pc (sd7w exported LC here), one clk registered, bubbles (c_pc 0) held
    reg [1:0]  c_len;
    reg        c_last, c_rep, c_cond;
    reg [1:0]  c_dead;
    reg        c_seq;                  // accesses are sequential (acc1 uses acc0 read data)
    reg        c_pmv;                  // pass 14: P-memory MOVEP completes in the Icyc after its 2nd access
    reg        c_av [0:1]; reg c_aext [0:1]; reg c_awr [0:1]; reg c_done [0:1];
    reg [1:0]  c_asp [0:1]; reg [15:0] c_aa [0:1]; reg [23:0] c_awd [0:1]; reg [23:0] c_ard [0:1];
    reg t2e; reg c_lfr, c_popL; reg [23:0] c_awd0 [0:1]; reg [23:0] c_awdL [0:1]; reg [23:0] acc_wd0;   // pass 45 (see p45t2)
    reg c_repS; reg [15:0] c_cntL;   // pass 46: REP S count formed at the T2 edge (see p45t2)
    reg [5:0]  c_adst [0:1];
    reg        c_intdone;
    reg        c_lmove; reg [2:0] c_lcode;
    reg        c_lset;
    reg        c_imm; reg [5:0] c_immdst; reg [23:0] c_immv;
    reg        c_rr;  reg [5:0] c_rrsrc, c_rrdst;
    reg        c_redir; reg [15:0] c_tgt;
    reg [7:0]  c_alu;
    reg [15:0] c_cnt;                  // DO/REP count
    reg        c_cnt_e1;               // pass 38 step 4: c_cnt == 1 for K_DO (take: d_cnt; DO S: registered candidates)
    reg [15:0] c_lua;
    reg        c_bit; reg [1:0] c_bop; reg [4:0] c_bno; reg [23:0] jb_val; reg c_jb;

    // pass 3: decoded context of the NEXT instruction, built at the last T2/TW edge (predecode)
    reg [4:0]  d_k; reg d_iw;
    reg [23:0] d_op, d_ext;
    reg [15:0] d_pc;
    reg [1:0]  d_len;
    reg        d_last, d_rep, d_cond;
    reg [1:0]  d_dead;
    reg        d_seq;                  // accesses are sequential (acc1 uses acc0 read data)
    reg        d_pmv;                  // pass 14: see c_pmv
    reg        d_av [0:1]; reg d_aext [0:1]; reg d_awr [0:1]; reg d_done [0:1];
    reg [1:0]  d_asp [0:1]; reg [15:0] d_aa [0:1]; reg [23:0] d_awd [0:1]; reg [23:0] d_ard [0:1];
    reg [5:0]  d_adst [0:1];
    reg        d_intdone;
    reg        d_lmove; reg [2:0] d_lcode;
    reg        d_lset;
    reg        d_imm; reg [5:0] d_immdst; reg [23:0] d_immv;
    reg        d_rr;  reg [5:0] d_rrsrc, d_rrdst;
    reg        d_redir; reg [15:0] d_tgt;
    reg [7:0]  d_alu;
    reg [15:0] d_cnt;                  // DO/REP count
    reg [15:0] d_lua;
    reg [5:0] d_rs0, c_rs0;   // pass 35: shared register read port select (late_fix)
    reg        d_bit; reg [1:0] d_bop; reg [4:0] d_bno; reg d_jb;
    reg        jlr_v; reg [15:0] jlr_s;
    reg        lsn1_r;   // BLI-ELN 2: 1-word Jcc/JScc at LA (registered at icyc_pre)
    reg        lsn_r, c_lsn; reg [15:0] lsn_s, lsn_s1;   // BLI-103: 2-word conditional flow at LA-1, not taken -> loop start   // pass 67: JSR long at LA-1 return select (see jlr block)
    reg        d_twr, c_twr, f_doom;   // pass 54: K_TW opcode is a 2-word refill (isredir2); this Icyc's fetch is flushed later

    // pass 3: deferred (late) decode items, resolved at the T0 edge after finish (see predecode below)
    reg        c_asrcv [0:1]; reg [5:0] c_asrc [0:1]; reg d_asrcv [0:1]; reg [5:0] d_asrc [0:1];
    reg        c_ccv, d_ccv, c_jbv, d_jbv; reg [3:0] c_cc, d_cc; reg [15:0] c_jt, d_jt;
    // pass 26 (timing): target +1 / fall-through candidates precomputed at icyc_pre (no adder after the condition)
    reg [15:0] c_tgt_p1, c_jt_p1, c_pcl, c_pcl_p1; reg [1:0] c_tsel; reg rsel, fa_eq;
    reg c_p1x, nf_p1x;   // pass 38 step 3: RTS/RTI target +1 formed in fdecide (not at T0)
    reg        d_pv [0:1]; reg [2:0] d_prn [0:1]; reg [15:0] d_pr [0:1]; reg pidx;   // deferred AGU write-backs
    reg        d_istart; reg [15:0] d_dbgpc; reg [23:0] d_dbgop;
    reg        p_eliw, p_rpt, p_shift, p_elv, p_elext, p_ellast, p_take; reg [23:0] p_elw; reg [15:0] p_ela;
    // ------------------------------------------------------------------ current Icyc plan
    reg        cy_dead, cy_int, cy_cmp, cy_pa, cy_shift_plan;
    reg        cy_pa_idx;
    reg        cy_fetch, cy_fext, cy_fdec, cy_fexit, cy_fdo;
    reg [15:0] cy_faddr, cy_fnext;

    // ------------------------------------------------------------------ temporaries
    integer i;
    reg        shift, rpt, tmpb, pdata_int, fl_free, fint, eLF;
    reg [23:0] fw, v24, h24, l24;
    reg        fw2, fl_2w, el_2w, q_el2w;   // pass 41 step B2: op2w() of fw / fl_w / el_w / q_elw, carried with the words
    reg [15:0] eLA, eLC, eSSH, faddr, v16;
    // pass 33 (timing): parallel fetch targets. c_tgtT/c_tgtN = c_tgt for c_cond = 1/0; the Port A controls and
    // iv_ret are built for both and c_cond is the last mux level (was: c_cond -> c_tgt -> faddr -> fint -> cy_fetch -> Port A).
    reg [15:0] c_tgtT, c_tgtN, faddrT, faddrN, iresT, iresN; reg fintT, fintN, fetchT, fetchN;
    reg [26:0] paT, paN; reg p134_wr;
    reg p134_fiT, p134_fiN, p134_vf, p134_vint, p134_rep, p134_x; reg [26:0] p134_old;   // pass 134 factored Port A enable
    // pass 33 step 2: +1 / tsel candidates; the icyc_pre snapshot (nf_*) keeps both and fdecide selects with nf_cond
    reg [15:0] c_tp1T, c_tp1N, fa1T, fa1N; reg [1:0] c_tselT, c_tselN;
    // {acc_v, acc_sp, pa_a, acc_wr, pa_xy, pa_ps_n, pa_ds_n, cur_w} for one fetch candidate (no side effects)
    function [26:0] pa_sel(input fe, input fi, input [15:0] fa);
        reg v; reg [1:0] sp; reg [15:0] aa; reg wr, xy, ps, ds; reg [3:0] w; begin
        // pass 134 (timing): acc_wr no longer holds in an Icyc without a Port A access. Every reader qualifies it with acc_v
        // (dsp56_porta rd_req/wr_req = acc_v & ~/acc_wr, the core's acc_wd write and P45 check), so the held value was never
        // seen; it is now cy_pa & c_awr, which drops the late fetch decision (fl_free/fint/vector) from its CE cone.
        // Same value whenever acc_v = 1 (sim check P134 ACCWR -> ILL).
        v = 1'b0; sp = acc_sp; aa = pa_a; wr = cy_pa && c_awr[cy_pa_idx]; xy = pa_xy;
        if (cy_pa) begin v = 1'b1; sp = c_asp[cy_pa_idx]; aa = c_aa[cy_pa_idx]; wr = c_awr[cy_pa_idx]; end
        else if (fe && !fi) begin v = 1'b1; sp = 2'd0; aa = fa; wr = 1'b0; end
        if (v) begin ps = (sp != 2'd0); ds = (sp == 2'd0); xy = (sp != 2'd2);
            w = (sp == 2'd0) ? bcr[7:4] : (sp == 2'd1) ? bcr[15:12] : bcr[11:8]; end
        else begin ps = 1'b1; ds = 1'b1; w = 4'd0; end
        pa_sel = {v, sp, aa, wr, xy, ps, ds, w};
    end endfunction
    // pass 135 (timing): the bus-slot plan of plan_cycle (cy_hold = 0 part) as a pure function of the executing
    // instruction's fields. {cy_dead, cy_int, cy_cmp, cmp_is_flv, cy_pa, cy_pa_idx, pdata_int}; cmp_is_flv: K_TW, where
    // cy_cmp = fl_v is applied at T0. Same branches and priorities as plan_cycle (sim check P135 PLAN -> ILL).
    function [6:0] p135_plan(input [4:0] k, input [23:0] op, input [1:0] dead, input seq, input pmv, input jb, input intdone,
                             input av0, input av1, input ax0, input ax1, input dn0, input dn1, input [1:0] sp0, input [1:0] sp1);
        reg dd, ci, cc, cf, cp, cx, pd; reg [1:0] np; begin
        dd = 0; ci = 0; cc = 0; cf = 0; cp = 0; cx = 0; pd = 0;
        if (dead != 2'd0) begin
            dd = 1'b1;
            if (dead == 2'd1 && k == K_MOV && op[23:16] == 8'h07 && op[7] && av0 && !ax0 && !intdone) begin ci = 1'b1; pd = 1'b1; end
        end
        else if (k == K_TW) begin
            cf = 1'b1;
            if (jb && !dn0) begin if (ax0) begin cp = 1'b1; cx = 1'b0; end else ci = 1'b1; end
        end
        else if (seq) begin
            if (!dn0) begin if (ax0) begin cp = 1'b1; cx = 1'b0; end else begin ci = 1'b1; pd = (sp0 == 2'd0); end end
            else if (!dn1) begin
                if (ax1) begin cp = 1'b1; cx = 1'b1; end else begin ci = 1'b1; pd = (sp1 == 2'd0); end
                cc = !pmv;
            end else cc = 1'b1;
        end else begin
            np = 2'd0;
            if (av1 && ax1 && !dn1) begin np = np + 2'd1; cp = 1'b1; cx = 1'b1; end
            if (av0 && ax0 && !dn0) begin np = np + 2'd1; cp = 1'b1; cx = 1'b0; end
            if (!intdone) begin
                ci = 1'b1;
                if ((av0 && !ax0 && sp0 == 2'd0) || (av1 && !ax1 && sp1 == 2'd0)) pd = 1'b1;
            end
            cc = (np <= 2'd1);
        end
        p135_plan = {dd, ci, cc, cf, cp, cx, pd};
    end endfunction
    reg [55:0] t56;
    reg [5:0]  code6;
    reg [15:0] ea_addr, ea_newr; reg [2:0] ea_rn; reg ea_upd, ea_abs, ea_imm, ea_extra, ea_bad;
    reg        lim_flag;
    // ALU temporaries
    reg [55:0] alu_d, alu_o, alu_s, alu_r; reg [56:0] alu_t; reg alu_we, alu_c, alu_v;
    reg [7:0]  ccr;
    reg signed [23:0] ms1, ms2; reg signed [47:0] mp, mp_r; reg [55:0] frac; reg t2_edge;
    reg [23:0] mtmp;
    // pass 22: registered per-memory reads at the T2 edge, muxed afterwards (same values as the old mux-then-register)
    reg [25:0] pq0_r, xq0_r, yq0_r;
    wire [23:0] pq0 = pq0_r[23:0], xq0 = xq0_r[23:0], yq0 = yq0_r[23:0];
    wire pq0_e1 = pq0_r[24], pq0_e2 = pq0_r[25], xq0_e1 = xq0_r[24], xq0_e2 = xq0_r[25], yq0_e1 = yq0_r[24], yq0_e2 = yq0_r[25];
    reg [23:0] pq1, xq1, yq1, xr0, xr1, yr0, yr1, oq0, oq1, fq, fb; reg [1:0] rs0, rs1; reg [15:0] ra0, ra1; reg fsel;
    wire [23:0] fw_pre = fsel ? fb : fq;
    // pass 28 step 3: the memsel choice is registered one-hot at the T2 edge (qs*: P, IO, XROM, XRAM, YROM, YRAM) from the
    // T0-stable c_asp/c_aa, so the read data only passes an AND-OR after the memory registers (sim check P28 MEMSEL -> ILL)
    function [5:0] msel1h; input [1:0] s; input [15:0] ad; begin
        msel1h = 6'b0;
        if (s == 2'd0) msel1h[0] = 1'b1;
        else if (s == 2'd1) begin if (ad >= 16'hFFC0) msel1h[1] = 1'b1; else if (ad[8]) msel1h[2] = 1'b1; else msel1h[3] = 1'b1; end
        else begin if (ad[8]) msel1h[4] = 1'b1; else msel1h[5] = 1'b1; end
        end endfunction
    reg [5:0] qs0, qs1;
    // pass 32 step 2 (timing): Jbit bit select as a one-hot mask (jm, registered at the T2 edge from c_op[4:0]) applied
    // per pre-read source before the source select, so the 24:1 bit mux leaves the memory-read -> condition -> fetch cone
    reg p141_rts, p141_ri;
    reg [23:0] jm; reg ard0_b, jb_b; reg rr_cb;   // rr_cb: pass 41 B1
    wire jbp0 = (qs0[0] & |(pq0 & jm)) | (qs0[1] & |(oq0 & jm)) | (qs0[2] & |(xr0 & jm)) | (qs0[3] & |(xq0 & jm)) | (qs0[4] & |(yr0 & jm)) | (qs0[5] & |(yq0 & jm));
    // pass 38 step 2 (timing): "count word == 1" formed per memory register in parallel with the read mux, and
    // ard0_e1 = (c_ard[0][15:0] == 1) tracked wherever c_ard[0] is written (like ard0_b). The DO memory-count exit
    // (cy_fdo) and the K_DO LC==1 test use it instead of c_ard -> lc -> lq (sim checks P38 E1/FDO -> ILL).
    // 23 Dec 2026 (timing cleanup pass 2): use precomputed RAM flags in bits [25:24] and omit XROM/YROM (no entry has [15:0]==1 or ==2).
    wire e1p0 = (qs0[0] & pq0_e1) | (qs0[1] & oq0_e1) | (qs0[3] & xq0_e1) | (qs0[5] & yq0_e1);
    reg ard0_e1;
    // pass 50 (timing): ard0_m1 = c_ard[0][15:0] - 1 tracked like ard0_e1 (DO memory count: LC = count - 1 in the same
    // edge without the 16-bit borrow ripple behind the read mux). Sim check P50 M1 -> ILL.
    reg [15:0] ard0_m1; wire [15:0] m1p0 = ard_pre0[15:0] - 16'd1; wire [15:0] m1pa = pa_rdata[15:0] - 16'd1;
    // pass 43 (timing): oq0_e1 = (oq0[15:0] == 1) registered with oq0 at the T2 edge (compare on the memrd_io value
    // before the register), so the DO memory-count exit (cy_fdo -> loop_pop -> spd -> SSH/SSL -> acc_wd) starts at a
    // flop instead of oq0 + a 16-bit compare.
    reg oq0_e1;
    // pass 48 (timing, LC cut): LC == 1 / == 2 flags per MOVE-type source (wr24 to LC). lq after a MOVE-type LC write is
    // {0, 0, lw2, lw1} from flags formed before the write mux (rr_v / rr_bm at icyc_pre, c_immv at take, the c_ard[0] /
    // pre-read words like ard0_e1), so the source value -> LC -> 16-bit compare -> REP / loop-end decision chain is cut.
    // At most one LC decrement follows a write in one edge (REP repeat or loop count), so bits 3:2 are never read
    // (P31 LQ check). Exact for every sequence, incl. a REPeated MOVEC/MOVEM/MOVEP/bit op to LC (UM A-185).
    reg lcw; reg oq0_e2, ard0_e2, lw1, lw2, rr_v1, rr_v2, rr_bm1, rr_bm2, c_immv1, c_immv2;
    wire e2p0 = (qs0[0] & pq0_e2) | (qs0[1] & oq0_e2) | (qs0[3] & xq0_e2) | (qs0[5] & yq0_e2);
    wire [23:0] ard_pre0 = ({24{qs0[0]}} & pq0) | ({24{qs0[1]}} & oq0) | ({24{qs0[2]}} & xr0) | ({24{qs0[3]}} & xq0) | ({24{qs0[4]}} & yr0) | ({24{qs0[5]}} & yq0);
    wire [23:0] ard_pre1 = ({24{qs1[0]}} & pq1) | ({24{qs1[1]}} & oq1) | ({24{qs1[2]}} & xr1) | ({24{qs1[3]}} & xq1) | ({24{qs1[4]}} & yr1) | ({24{qs1[5]}} & yq1);
    reg [23:0] lg;

    // ================================================================== helpers
    // BOOTROM BEGIN (generated by tools/bootrom.py: own bootstrap program, host load, a56-checked)
    function [23:0] bootrom; input [4:0] a; begin case (a)
        5'd0: bootrom = 24'h300000;
        5'd1: bootrom = 24'h62f400;
        5'd2: bootrom = 24'h00ffe9;
        5'd3: bootrom = 24'h07f08e;
        5'd4: bootrom = 24'h00c000;
        5'd5: bootrom = 24'h0ace37;
        5'd6: bootrom = 24'h000016;
        5'd7: bootrom = 24'h060082;
        5'd8: bootrom = 24'h000012;
        5'd9: bootrom = 24'h0aa020;
        5'd10: bootrom = 24'h0aa983;
        5'd11: bootrom = 24'h00000e;
        5'd12: bootrom = 24'h00008c;
        5'd13: bootrom = 24'h0c0013;
        5'd14: bootrom = 24'h0a6280;
        5'd15: bootrom = 24'h00000a;
        5'd16: bootrom = 24'h54f000;
        5'd17: bootrom = 24'h00ffeb;
        5'd18: bootrom = 24'h07588c;
        5'd19: bootrom = 24'h0502ba;
        5'd20: bootrom = 24'h0000b9;
        5'd21: bootrom = 24'h0c0000;
        5'd22: bootrom = 24'h0c0016;
        5'd23: bootrom = 24'h000000;
        5'd24: bootrom = 24'h000000;
        5'd25: bootrom = 24'h000000;
        5'd26: bootrom = 24'h000000;
        5'd27: bootrom = 24'h000000;
        5'd28: bootrom = 24'h000000;
        5'd29: bootrom = 24'h000000;
        5'd30: bootrom = 24'h000000;
        5'd31: bootrom = 24'h000000;
        default: bootrom = 24'h000000; endcase end endfunction
    // BOOTROM END
    function [15:0] SSH; input [3:0] ad; SSH = (sh_we && sh_wa == ad) ? sh_wd : (shc_we && shc_wa == ad) ? shc_wd : ssh[ad]; endfunction
    function [15:0] SSL; input [3:0] ad; SSL = (sl_we && sl_wa == ad) ? sl_wd : (slc_we && slc_wa == ad) ? slc_wd : ssl[ad]; endfunction
    function [15:0] SSHC; input [3:0] ad; SSHC = (shc_we && shc_wa == ad) ? shc_wd : ssh[ad]; endfunction   // pass 41 C
    function [15:0] SSLC; input [3:0] ad; SSLC = (slc_we && slc_wa == ad) ? slc_wd : ssl[ad]; endfunction
    function SSHCI; input [3:0] ad; SSHCI = (shc_we && shc_wa == ad) ? (shc_wd < 16'd512) : sshi[ad]; endfunction   // pass 141: = (SSHC(ad) < 512)
    function [3:0] SSLQC; input [3:0] ad; SSLQC = (slc_we && slc_wa == ad) ? lqv(slc_wd) : sslq[ad]; endfunction   // pass 129: = lqv(SSLC(ad))
    task sh_write; input [3:0] ad; input [15:0] v; begin
`ifndef DSP56_SYN
        if (sh_we || shc_we) begin dbg_ill_t0 = 1'b1; $display("SSH: second write in one edge"); end
`endif
        sh_we = 1'b1; sh_wa = ad; sh_wd = v; end endtask
    task sl_write; input [3:0] ad; input [15:0] v; begin
`ifndef DSP56_SYN
        if (sl_we || slc_we) begin dbg_ill_t0 = 1'b1; $display("SSL: second write in one edge"); end
`endif
        sl_we = 1'b1; sl_wa = ad; sl_wd = v; end endtask
    function [55:0] sx24;  input [23:0] v; sx24 = {{8{v[23]}}, v, 24'h0}; endfunction
    function [55:0] sx48;  input [47:0] v; sx48 = {{8{v[47]}}, v}; endfunction
    // pass 7: scaling modes S1:S0 = SR[11:10] (UM 6.4.2.9, p.6-12): 00 none (round bit 23), 01 scale down (1-bit
    // arithmetic right shift, round bit 24), 10 scale up (1-bit left shift, round bit 22), 11 reserved (treated as 00).
    // E bit / limiting use the scaled integer portion (UM 6.4.2.6), U bit the scaled MSP (6.4.2.5). Shifting and limiting
    // only when the whole A or B goes out over XDB/YDB (UM 4.1.3); A0/A1/A2 reads are never shifted.
    function ext_used;     input [55:0] v; begin
        case (sr[11:10])
        2'b01:   ext_used = !((v[55:48] == 8'h00) || (v[55:48] == 8'hFF));
        2'b10:   ext_used = !((v[55:46] == 10'h000) || (v[55:46] == 10'h3FF));
        default: ext_used = !((v[55:47] == 9'h000) || (v[55:47] == 9'h1FF));
        endcase end endfunction
    function [55:0] scl56; input [55:0] v; begin
        case (sr[11:10]) 2'b01: scl56 = {v[55], v[55:1]}; 2'b10: scl56 = {v[54:0], 1'b0}; default: scl56 = v; endcase
        end endfunction
    function unorm; input [55:0] v; begin
        case (sr[11:10]) 2'b01: unorm = !(v[48] ^ v[47]); 2'b10: unorm = !(v[46] ^ v[45]); default: unorm = !(v[47] ^ v[46]); endcase
        end endfunction
    function [23:0] lim24; input [55:0] v; reg [55:0] t; begin t = scl56(v);
        lim24 = ext_used(v) ? (v[55] ? 24'h800000 : 24'h7FFFFF) : t[47:24]; end endfunction
    function [47:0] lim48; input [55:0] v; reg [55:0] t; begin t = scl56(v);
        lim48 = ext_used(v) ? (v[55] ? 48'h800000000000 : 48'h7FFFFFFFFFFF) : t[47:0]; end endfunction
    function [55:0] rnd56; input [55:0] v; reg [55:0] t; begin   // convergent rounding at the scaling-mode bit
        case (sr[11:10])
        2'b01: begin t = v + 56'h1000000; if (v[24:0] == 25'h1000000) t[25] = 1'b0; t[24:0] = 25'h0; end
        2'b10: begin t = v + 56'h400000;  if (v[22:0] == 23'h400000)  t[23] = 1'b0; t[22:0] = 23'h0; end
        default: begin t = v + 56'h800000; if (v[23:0] == 24'h800000) t[24] = 1'b0; t[23:0] = 24'h0; end
        endcase
        rnd56 = t; end endfunction
    function [15:0] smear; input [15:0] v; reg [15:0] t; begin
        t = v; t = t | (t >> 1); t = t | (t >> 2); t = t | (t >> 4); t = t | (t >> 8); smear = t; end endfunction
    function [15:0] brev; input [15:0] v; brev = {v[0],v[1],v[2],v[3],v[4],v[5],v[6],v[7],v[8],v[9],v[10],v[11],v[12],v[13],v[14],v[15]}; endfunction   // pass 22: loop-free
    // UM Sec. 5.3 address modifiers: linear ($FFFF), reverse carry ($0000), modulo M+1 (1..$7FFF)
    // pass 31 (timing): mag/sub form - the offset is the magnitude (N or 1) and sub says subtract; no -N in front of
    // the adders (Gowin mapped -N as a 10-LUT OR ripple on the n -> d_aext path). Same results as the pass-26 agu with
    // off = sub ? -mag : mag (offs = sext16(-mag) = -{hi,hi,mag}, hi = mag > $8000).
    function [15:0] agu; input [15:0] rv; input [15:0] mag; input [15:0] mv; input sub;
        reg [15:0] mask, base; reg [17:0] rel, mod, offs, sm, low, r0, r1, r2; reg hi; begin
        if (mv == 16'hFFFF || mv[15]) agu = sub ? rv - mag : rv + mag;
        else if (mv == 16'h0000) agu = sub ? brev(brev(rv) - brev(mag)) : brev(brev(rv) + brev(mag));
        else begin
            mask = smear(mv); base = rv & ~mask; mod = {2'b00, mv} + 18'd1; low = {2'b00, rv & mask};
            hi = mag[15] && (mag[14:0] != 15'h0); sm = {hi, hi, mag}; offs = {{2{mag[15]}}, mag};
            if (sub) begin r0 = low - sm; r1 = low - (sm + mod); r2 = low - (sm - mod); end
            else begin r0 = low + offs; r1 = low + (offs - mod); r2 = low + (offs + mod); end
            rel = !r1[17] ? r1 : (r0[17] ? r2 : r0);
            agu = base + rel[15:0];
        end end endfunction
    // pass 38 step 5: agu with the predecoded modifier (mask/lin/rev) and the three modulo results formed as rv + x
    // in parallel (base + rel == rv + x whenever rel is the selected in-range value), so the last adder is not behind
    // the r0/r1/r2 select. Sim check in agu_m: == agu() -> else ILL (P38 AGU MISMATCH).
    function [15:0] agu2; input [15:0] rv; input [15:0] mag; input [15:0] mq; input [15:0] mask; input lin; input rev; input sub;
        reg [17:0] mod, offs, sm, low, r0, r1, r2; reg [15:0] x0, x1, x2; reg hi; begin
        if (lin) agu2 = sub ? rv - mag : rv + mag;
        else if (rev) agu2 = sub ? brev(brev(rv) - brev(mag)) : brev(brev(rv) + brev(mag));
        else begin
            mod = {2'b00, mq}; low = {2'b00, rv & mask};
            hi = mag[15] && (mag[14:0] != 15'h0); sm = {hi, hi, mag}; offs = {{2{mag[15]}}, mag};
            if (sub) begin r0 = low - sm; r1 = low - (sm + mod); r2 = low - (sm - mod);
                x0 = rv - sm[15:0]; x1 = rv - (sm[15:0] + mod[15:0]); x2 = rv - (sm[15:0] - mod[15:0]); end
            else begin r0 = low + offs; r1 = low + (offs - mod); r2 = low + (offs + mod);
                x0 = rv + offs[15:0]; x1 = rv + (offs[15:0] - mod[15:0]); x2 = rv + (offs[15:0] + mod[15:0]); end
            agu2 = !r1[17] ? x1 : (r0[17] ? x2 : x0);
        end end endfunction
    function cond; input [3:0] cc; input [7:0] s; reg C,V,Z,N,U,E,L; begin
        C=s[0]; V=s[1]; Z=s[2]; N=s[3]; U=s[4]; E=s[5]; L=s[6];
        case (cc)
        4'h0: cond = !C;            4'h8: cond = C;
        4'h1: cond = !(N^V);        4'h9: cond = (N^V);
        4'h2: cond = !Z;            4'hA: cond = Z;
        4'h3: cond = !N;            4'hB: cond = N;
        4'h4: cond = !(Z | (!U & !E)); 4'hC: cond = (Z | (!U & !E));
        4'h5: cond = !E;            4'hD: cond = E;
        4'h6: cond = !L;            4'hE: cond = L;
        4'h7: cond = !(Z | (N^V));  default: cond = (Z | (N^V));
        endcase end endfunction
    // UM Table A-6 lengths: is this opcode two words?
    function isdo; input [23:0] op; begin   // DO #, DO S, DO X:/Y:ea, DO X:/Y:aa (all 2 words)
        isdo = (op[7:4] == 4'h8) || (op[15:14] == 2'b11 && op[7:0] == 8'h00) || (!op[15] && !op[7] && op[5:0] == 6'h00); end endfunction
    function op2w; input [23:0] op; begin
        op2w = 1'b0;
        if (op[23]) op2w = 1'b0;                                           // XY move
        else if (op[23:22] == 2'b01) op2w = op[14] && (op[13:11] == 3'b110);   // X:, Y:, L:
        else if (op[23:20] == 4'h1)   op2w = op[14] ? (op[13:11]==3'b110) : (op[13:11]==3'b110); // X:R, R:Y
        else if (op[23:21] == 3'b001) op2w = 1'b0;
        else case (op[19:16])
            4'h6: op2w = isdo(op);
            4'h5: op2w = op[14] && !op[7] && (op[13:11] == 3'b110);
            4'h7: op2w = op[14] && op[7] && (op[13:11] == 3'b110);
            4'h8, 4'h9: op2w = op[14] && (op[7:6] != 2'b00) && (op[13:11] == 3'b110);
            4'hA, 4'hB: op2w = (op[15:14] == 2'b11) ? ((op[7:6] == 2'b00) || (op[7:6] == 2'b10 && op[13:11] == 3'b110))
                                                    : (op[7] || (op[15:14] == 2'b01 && op[13:11] == 3'b110));
            default: op2w = 1'b0;
        endcase end endfunction

    // bit ops: 00 BCLR 01 BSET 10 BCHG 11 BTST
    function [23:0] bitmod; input [23:0] v; input [1:0] bop; input [4:0] bn; reg [23:0] t; begin
        t = v;
        case (bop) 2'd0: t[bn] = 1'b0; 2'd1: t[bn] = 1'b1; 2'd2: t[bn] = ~v[bn]; default: ; endcase
        bitmod = t; end endfunction
    // one-word instructions aborted when fetched just before ii1 (UM 8.2.3): REP, STOP, WAIT, RESET, RTI, RTS, J/JS(cc)
    function isflow1; input [23:0] op; begin
        isflow1 = 1'b0;
        if (op == 24'h000004 || op == 24'h00000C || op == 24'h000084 || op == 24'h000086 || op == 24'h000087) isflow1 = 1'b1;
        else if (op[23:18] == 6'b000011) isflow1 = 1'b1;                                     // short J/JS/Jcc/JScc
        else if (op[23:16] == 8'h06 && (op[7:4] == 4'hA || (op[15:14] == 2'b11 && op[7:0] == 8'h20) || (!op[15] && !op[7] && op[5:0] == 6'h20))) isflow1 = 1'b1; // REP
        else if (op[23:17] == 7'b0000101 && op[15:14] == 2'b11 && (op[7:5] == 3'b100 || op[7:4] == 4'hA)) isflow1 = 1'b1; // J ea
        end endfunction
    // pass 54: two-word instructions that refill the pipeline (DO, JCLR/JSET/JSCLR/JSSET all forms, JMP/JSR/Jcc/JScc ea
    // long). Only asked in their K_TW opcode Icyc (the opcode is known to be 2 words there).
    function isredir2; input [23:0] op; begin
        isredir2 = (op[23:16] == 8'h06) ||
                   (op[23:17] == 7'b0000101 && (op[15:14] != 2'b11 ? op[7] : (op[7:6] == 2'b00 || op[7:5] == 3'b100 || op[7:4] == 4'hA)));
        end endfunction
    // arbitration (UM 8.2.5, Table 8-3): highest IPL wins; level 3 NMI > SWI; levels 0-2 IRQA > IRQB > HC > HRX > HTX.
    // IPR (X:$FFFF): [1:0] IAL, [2] IAL2 edge mode, [4:3] IBL, [5] IBL2, [11:10] HPL; 00 = off, 01/10/11 = IPL 0/1/2.
    // Accepted when IPL >= I1:I0 (mask 00 accepts all; NMI/SWI always).
    task arb; reg pa, pb; integer lv; begin
        w_v = 1'b0; w_vec = 0; w_lvl = 0; w_src = 0;
        pa = ipr[2] ? edge_a : !irqa_q; pb = ipr[5] ? edge_b : !irqb_q;
        for (lv = 0; lv < 3; lv = lv + 1) begin      // ascending: a higher level overwrites
            // pass 17 SCI (UM Table 8-3, lowest first): timer $1C, idle line $1A, TX $18, RX $14 / RX exception $16
            if (q_sitim && ipr[15:14] == lv + 1 && lv >= sr[9:8]) begin w_v = 1; w_vec = 16'h001C; w_lvl = lv; w_src = 9; end
            if (q_siidle && ipr[15:14] == lv + 1 && lv >= sr[9:8]) begin w_v = 1; w_vec = 16'h001A; w_lvl = lv; w_src = 8; end
            if (!sci_rst && q_sitx && ipr[15:14] == lv + 1 && lv >= sr[9:8]) begin w_v = 1; w_vec = 16'h0018; w_lvl = lv; w_src = 10; end
            if (!sci_rst && (q_sirx || q_sirxe) && ipr[15:14] == lv + 1 && lv >= sr[9:8]) begin w_v = 1; w_vec = q_sirxe ? 16'h0016 : 16'h0014; w_lvl = lv; w_src = 10; end
            if (!ssi_rst && crb[14] && s_tde && ipr[13:12] == lv + 1 && lv >= sr[9:8]) begin w_v = 1; w_vec = s_tue ? 16'h0012 : 16'h0010; w_lvl = lv; w_src = 7; end
            if (!ssi_rst && crb[15] && s_rdf && ipr[13:12] == lv + 1 && lv >= sr[9:8]) begin w_v = 1; w_vec = s_roe ? 16'h000E : 16'h000C; w_lvl = lv; w_src = 7; end
            if (hcr_v[1] && htde && ipr[11:10] == lv + 1 && lv >= sr[9:8]) begin w_v = 1; w_vec = 16'h0022; w_lvl = lv; w_src = 6; end
            if (hcr_v[0] && hrdf_v && ipr[11:10] == lv + 1 && lv >= sr[9:8]) begin w_v = 1; w_vec = 16'h0020; w_lvl = lv; w_src = 5; end
            if (hcr_v[2] && hcp && ipr[11:10] == lv + 1 && lv >= sr[9:8]) begin w_v = 1; w_vec = {10'h0, hi_hv, 1'b0}; w_lvl = lv; w_src = 4; end
            if (pb && ipr[4:3] == lv + 1 && lv >= sr[9:8]) begin w_v = 1; w_vec = 16'h000A; w_lvl = lv; w_src = 3; end
            if (pa && ipr[1:0] == lv + 1 && lv >= sr[9:8]) begin w_v = 1; w_vec = 16'h0008; w_lvl = lv; w_src = 2; end
        end
        if (pend_swi) begin w_v = 1; w_vec = 16'h0006; w_lvl = 3; w_src = 1; end
        if (pend_nmi) begin w_v = 1; w_vec = 16'h001E; w_lvl = 3; w_src = 0; end
    end endtask
    // pass 41 step A: arb on the T0 snapshot (same priority order as arb)
    task arb_s; integer lv; begin
        aw_v = 1'b0; aw_vec = 0; aw_lvl = 0; aw_src = 0;
        for (lv = 0; lv < 3; lv = lv + 1) begin
            if (as_sitim && as_ipr[15:14] == lv + 1 && lv >= as_msk) begin aw_v = 1; aw_vec = 16'h001C; aw_lvl = lv; aw_src = 9; end
            if (as_siidle && as_ipr[15:14] == lv + 1 && lv >= as_msk) begin aw_v = 1; aw_vec = 16'h001A; aw_lvl = lv; aw_src = 8; end
            if (!as_scirst && as_sitx && as_ipr[15:14] == lv + 1 && lv >= as_msk) begin aw_v = 1; aw_vec = 16'h0018; aw_lvl = lv; aw_src = 10; end
            if (!as_scirst && (as_sirx || as_sirxe) && as_ipr[15:14] == lv + 1 && lv >= as_msk) begin aw_v = 1; aw_vec = as_sirxe ? 16'h0016 : 16'h0014; aw_lvl = lv; aw_src = 10; end
            if (!as_ssirst && as_te && as_tde && as_ipr[13:12] == lv + 1 && lv >= as_msk) begin aw_v = 1; aw_vec = as_tue ? 16'h0012 : 16'h0010; aw_lvl = lv; aw_src = 7; end
            if (!as_ssirst && as_re && as_rdf && as_ipr[13:12] == lv + 1 && lv >= as_msk) begin aw_v = 1; aw_vec = as_roe ? 16'h000E : 16'h000C; aw_lvl = lv; aw_src = 7; end
            if (as_hcr[1] && as_htde && as_ipr[11:10] == lv + 1 && lv >= as_msk) begin aw_v = 1; aw_vec = 16'h0022; aw_lvl = lv; aw_src = 6; end
            if (as_hcr[0] && as_hrdf && as_ipr[11:10] == lv + 1 && lv >= as_msk) begin aw_v = 1; aw_vec = 16'h0020; aw_lvl = lv; aw_src = 5; end
            if (as_hcr[2] && as_hcp && as_ipr[11:10] == lv + 1 && lv >= as_msk) begin aw_v = 1; aw_vec = {10'h0, as_hv, 1'b0}; aw_lvl = lv; aw_src = 4; end
            if (as_pb && as_ipr[4:3] == lv + 1 && lv >= as_msk) begin aw_v = 1; aw_vec = 16'h000A; aw_lvl = lv; aw_src = 3; end
            if (as_pa && as_ipr[1:0] == lv + 1 && lv >= as_msk) begin aw_v = 1; aw_vec = 16'h0008; aw_lvl = lv; aw_src = 2; end
        end
        if (as_swi) begin aw_v = 1; aw_vec = 16'h0006; aw_lvl = 3; aw_src = 1; end
        if (as_nmi) begin aw_v = 1; aw_vec = 16'h001E; aw_lvl = 3; aw_src = 0; end
    end endtask
    // ---------------------------------------------------------------- register file access (6-bit codes)
    // reads use the current (post-finish) values; A/B as 24-bit sources are limited (UM Sec. 3/4)
    task rd24; input [5:0] c; output [23:0] v; output lim; begin
        lim = 1'b0;
        case (c)
        6'h04: v = x0; 6'h05: v = x1; 6'h06: v = y0; 6'h07: v = y1;
        6'h08: v = a[23:0]; 6'h09: v = b[23:0];
        6'h0A: v = {{16{a[55]}}, a[55:48]}; 6'h0B: v = {{16{b[55]}}, b[55:48]};
        6'h0C: v = a[47:24]; 6'h0D: v = b[47:24];
        6'h0E: begin v = lim24(a); lim = ext_used(a); end
        6'h0F: begin v = lim24(b); lim = ext_used(b); end
        6'h39: v = {8'h0, sr}; 6'h3A: v = {16'h0, omr}; 6'h3B: v = {20'h0, sp};
        6'h3C: v = {8'h0, SSH(spd)}; 6'h3D: v = {8'h0, SSL(spd)}; 6'h3E: v = {8'h0, la}; 6'h3F: v = {8'h0, lc};   // pass 41 D: spd
        default: begin
            if (c[5:3] == 3'b010) v = {8'h0, r[c[2:0]]};
            else if (c[5:3] == 3'b011) v = {8'h0, n[c[2:0]]};
            else if (c[5:3] == 3'b100) v = {8'h0, m[c[2:0]]};
            else v = 24'h0;
        end
        endcase end endtask
    task wr24; input [5:0] c; input [23:0] v; begin
        case (c)
        6'h04: x0 = v; 6'h05: x1 = v; 6'h06: y0 = v; 6'h07: y1 = v;
        6'h08: a[23:0] = v; 6'h09: b[23:0] = v;
        6'h0A: a[55:48] = v[7:0]; 6'h0B: b[55:48] = v[7:0];
        6'h0C: a[47:24] = v; 6'h0D: b[47:24] = v;
        6'h0E: a = sx24(v); 6'h0F: b = sx24(v);
        6'h39: sr = v[15:0]; 6'h3A: omr = v[7:0]; 6'h3B: sp = v[3:0];
        6'h3C: begin sp = sp + 4'd1; spd = spd + 4'd1; sh_write(sp, v[15:0]); end          // write SSH = push (pass 41 D: spd)
        6'h3D: sl_write(sp, v[15:0]); 6'h3E: la = v[15:0]; 6'h3F: begin lc = v[15:0]; lc_b = v[15:0]; lq = {2'b00, lw2, lw1}; lq_np = {2'b00, lw2, lw1}; lc_s = 2'd0; lcw = 1'b1;   // pass 48: per-source flags
`ifndef DSP56_SYN
            if ({lw2, lw1} !== {v[15:0] == 16'd2, v[15:0] == 16'd1}) begin dbg_ill_t0 = 1'b1; $display("P48 LW MISMATCH t=%0t", $time); end
`endif
            end
        default: begin
            if (c[5:3] == 3'b010) begin r[c[2:0]] = v[15:0]; rwmask[c[2:0]] = 1'b1; end
            else if (c[5:3] == 3'b011) n[c[2:0]] = v[15:0];
            else if (c[5:3] == 3'b100) begin m[c[2:0]] = v[15:0]; mk[c[2:0]] = smear(v[15:0]); mq[c[2:0]] = v[15:0] + 16'd1; ml[c[2:0]] = (v[15:0] == 16'hFFFF) || v[15]; mr[c[2:0]] = (v[15:0] == 16'h0000); end
        end
        endcase end endtask

    // pass 39 step 8 (timing): wr24 without the stack destinations SP/SSH/SSL (6'h3B-3D), for the register-to-register
    // and bit-op destinations whose stack side is done from the rrq_* flags registered at icyc_pre. Passing 6'h00 into
    // wr24 left the c_rrdst == SP/SSH decode in the SP cone (synthesis cannot see that the mask covers it).
    task wr24ns; input [5:0] c; input [23:0] v; begin
        if (c != 6'h3B && c != 6'h3C && c != 6'h3D) wr24(c, v); end endtask

    // ---------------------------------------------------------------- memories
    function isint; input [1:0] s; input [15:0] ad; begin
        case (s)
        2'd0: isint = (ad < 16'd512);
        2'd1: isint = (ad < 16'd256) || (ad >= 16'hFFC0) || (omr[2] && ad[15:8] == 8'h01);
        default: isint = (ad < 16'd256) || (omr[2] && ad[15:8] == 8'h01);
        endcase end endfunction
    task memrd; input [1:0] s; input [15:0] ad; output [23:0] v; begin
        if (s == 2'd0) v = pram[ad[8:0]][23:0];
        else if (s == 2'd1) begin
            if (ad >= 16'hFFC0) begin
                if (ad == 16'hFFFE) v = {8'h0, bcr}; else if (ad == 16'hFFFF) v = {8'h0, ipr};
                else if (ad == 16'hFFE8) v = {19'h0, hcr_v}; else if (ad == 16'hFFE9) v = {16'h0, hi_dma, 2'b00, hsf1, hsf0, hcp, htde, hrdf_v};
                else if (ad == 16'hFFEB) v = hrx;
                else if (ad == 16'hFFEC) v = {8'h0, cra}; else if (ad == 16'hFFED) v = {8'h0, crb};
                else if (ad == 16'hFFEE) v = {16'h0, s_rdf, s_tde, s_roe, s_tue, s_rfs, s_tfs, s_if1 & crb[9] & !crb[3], s_if0 & crb[9] & !crb[2]};   // pass 16: IF1/IF0 (UM 11.3.2.3.1/2)
                else if (ad == 16'hFFEF) v = s_rx;
                else if (ad == 16'hFFF0) v = {8'h0, sci_scr}; else if (ad == 16'hFFF1) v = {16'h0, q_sssr}; else if (ad == 16'hFFF2) v = {8'h0, sci_sccr};
                else if (ad == 16'hFFF4) v = {16'h0, q_ssrx}; else if (ad == 16'hFFF5) v = {8'h0, q_ssrx, 8'h0}; else if (ad == 16'hFFF6) v = {q_ssrx, 16'h0};
                else if (ad == 16'hFFE1) v = {15'h0, pcc}; else if (ad == 16'hFFE3) v = {15'h0, pcddr}; else if (ad == 16'hFFE5) v = {15'h0, pcd};
                else v = (ad == 16'hFFE0) ? pio_pbc : (ad == 16'hFFE2) ? pio_pbddr : pio[ad[5:0]];
            end else if (ad[8]) v = xrom[ad[7:0]]; else v = xram[ad[7:0]][23:0];
        end else if (ad[8]) v = yrom[ad[7:0]]; else v = yram[ad[7:0]][23:0];
        end endtask
    // pass 22: on-chip peripheral register read (the X:$FFC0-$FFFF part of memrd), for the registered T2 pre-read
    task memrd_io; input [15:0] ad; output [23:0] v; begin
                if (ad == 16'hFFFE) v = {8'h0, bcr}; else if (ad == 16'hFFFF) v = {8'h0, ipr};
                else if (ad == 16'hFFE8) v = {19'h0, hcr_v}; else if (ad == 16'hFFE9) v = {16'h0, hi_dma, 2'b00, hsf1, hsf0, hcp, htde, hrdf_v};
                else if (ad == 16'hFFEB) v = hrx;
                else if (ad == 16'hFFEC) v = {8'h0, cra}; else if (ad == 16'hFFED) v = {8'h0, crb};
                else if (ad == 16'hFFEE) v = {16'h0, s_rdf, s_tde, s_roe, s_tue, s_rfs, s_tfs, s_if1 & crb[9] & !crb[3], s_if0 & crb[9] & !crb[2]};   // pass 16: IF1/IF0 (UM 11.3.2.3.1/2)
                else if (ad == 16'hFFEF) v = s_rx;
                else if (ad == 16'hFFF0) v = {8'h0, sci_scr}; else if (ad == 16'hFFF1) v = {16'h0, q_sssr}; else if (ad == 16'hFFF2) v = {8'h0, sci_sccr};
                else if (ad == 16'hFFF4) v = {16'h0, q_ssrx}; else if (ad == 16'hFFF5) v = {8'h0, q_ssrx, 8'h0}; else if (ad == 16'hFFF6) v = {q_ssrx, 16'h0};
                else if (ad == 16'hFFE1) v = {15'h0, pcc}; else if (ad == 16'hFFE3) v = {15'h0, pcddr}; else if (ad == 16'hFFE5) v = {15'h0, pcd};
                else v = (ad == 16'hFFE0) ? pio_pbc : (ad == 16'hFFE2) ? pio_pbddr : pio[ad[5:0]];
    end endtask
    // pass 22: final pre-read mux after the per-memory read registers (BSRAM-style registered reads)
    function [23:0] memsel; input [1:0] s; input [15:0] ad; input [23:0] pq, xq, yq, xr, yr, oq; begin
        if (s == 2'd0) memsel = pq;
        else if (s == 2'd1) memsel = (ad >= 16'hFFC0) ? oq : ad[8] ? xr : xq;
        else memsel = ad[8] ? yr : yq;
        end endfunction
    task memwr; input [1:0] s; input [15:0] ad; input [23:0] v; begin
        if (s == 2'd0) begin if (pw_e) mw_dup = 1'b1; pw_e = 1'b1; pw_a = ad[8:0]; pw_d = v; end   // pass 22: one write port, done at the end of the edge
        else if (s == 2'd1) begin
            if (ad >= 16'hFFC0) begin
                if (ad == 16'hFFFE) bcr = v[15:0]; else if (ad == 16'hFFFF) ipr = v[15:0];
                else if (ad == 16'hFFE8) hcr_v = v[4:0]; else if (ad == 16'hFFEB) begin htx = v; htde = 1'b0; end
                else if (ad == 16'hFFEC) begin cra = v[15:0]; pio_cra = v; end   // pio copy: TB dump only
                else if (ad == 16'hFFED) begin crb = v[15:0]; pio_crb = v; end
                else if (ad == 16'hFFEE || ad == 16'hFFEF) begin   // TSR / TX write (UM 11.3.2.3.12/13)
                    if (ad[0]) s_tx = v; s_tsr = !ad[0]; s_tde = 1'b0; if (s_srtue) begin s_tue = 1'b0; s_srtue = 1'b0; end
                    w_txhit = 1'b1; w_txa0 = ad[0]; w_txv = v; end   // pass 16: kept for the pin-event ordering fix-up
                else if (ad == 16'hFFF0) begin sci_scr = v[15:0] & 16'hBFFF; pio_scr = v; end    // SCR bit 14 reserved, reads 0
                else if (ad == 16'hFFF2) begin sci_sccr = v[15:0]; pio_sccr = v; end
                else if (ad >= 16'hFFF3 && ad <= 16'hFFF6) begin   // STXA ($FFF3, bits 7-0) / STX low, mid, high byte lanes
                    sci_stx_d = (ad == 16'hFFF5) ? v[15:8] : (ad == 16'hFFF6) ? v[23:16] : v[7:0]; sci_stx_a = (ad == 16'hFFF3); sci_stx_t = !sci_stx_t; sci_stxw = 1'b1; end
                else if (ad == 16'hFFE1) begin pcc = v[8:0]; pio_pcc = v; end
                else if (ad == 16'hFFE3) begin pcddr = v[8:0]; pio_pcddr = v; end
                else if (ad == 16'hFFE5) begin pcd = v[8:0]; pio_pcd = v; if (!pcc[4] && pcddr[4] && v[4]) pc4p_v = 1'b1; end
                else if (ad == 16'hFFE0) pio_pbc = v; else if (ad == 16'hFFE2) pio_pbddr = v;
                else if (ad != 16'hFFE9) begin pio_we = 1'b1; pio_wa = ad[5:0]; pio_wd = v; end
            end else if (!ad[8]) begin if (xw_e) mw_dup = 1'b1; xw_e = 1'b1; xw_a = ad[7:0]; xw_d = v; end   // ROM writes are ignored
        end else if (!ad[8]) begin if (yw_e) mw_dup = 1'b1; yw_e = 1'b1; yw_a = ad[7:0]; yw_d = v; end
        end endtask

    // ---------------------------------------------------------------- AGU (decode time, old Rn)
    // pass 35 (area): the AGU adders are built once per address slot of the decode (ag_pre = precomputed result for this
    // call), not once per ea_calc call site (Gowin inlined ~10 copies of the modulo/reverse-carry adders). The caller
    // passes the slot's precomputed agu(); the sim check recomputes it from this call's mode (P35 AGU MISMATCH -> ILL).
    function [15:0] agu_m; input [5:0] mode; reg [15:0] off; reg sub; begin
        case (mode[5:3])
        3'd0: begin off = n[mode[2:0]]; sub = 1'b1; end
        3'd1, 3'd5: begin off = n[mode[2:0]]; sub = 1'b0; end
        3'd3: begin off = 16'h0001; sub = 1'b0; end
        default: begin off = 16'h0001; sub = 1'b1; end
        endcase
        agu_m = agu2(r[mode[2:0]], off, mq[mode[2:0]], mk[mode[2:0]], ml[mode[2:0]], mr[mode[2:0]], sub);
`ifndef DSP56_SYN
        if (agu_m !== agu(r[mode[2:0]], off, m[mode[2:0]], sub) || mk[mode[2:0]] !== smear(m[mode[2:0]])
            || ml[mode[2:0]] !== (m[mode[2:0]] == 16'hFFFF || m[mode[2:0]][15]) || mr[mode[2:0]] !== (m[mode[2:0]] == 16'h0)
            || mq[mode[2:0]] !== m[mode[2:0]] + 16'd1) begin
            agu_bad = 1'b1; $display("P38 AGU MISMATCH t=%0t", $time); end
`endif
        end endfunction
    reg agu_bad = 1'b0;
    // pass 132 (timing): internal-address flags of an address, hf = {ad[15:9]==0, ad[15:8]==0, ad[15:8]==1, ad[15:6]==$3FF};
    // isint(s, ad) == isint_h(s, hflags(ad)). For an AGU result the flags are formed per adder candidate without the high
    // carry: a+b+c == K over bits n..15 is tested carry-free for both carries into bit n (eqk), the low-part carry picks one,
    // and the AGU's own candidate select (lin / rev / modulo r1, r0) picks last (agu2h). So d_aext no longer waits for the
    // 16-bit sum and a compare behind the select and the ea mux. Sim: P132 HF (flags == hflags(address)) -> ILL.
    function [3:0] hflags; input [15:0] v; hflags = {v[15:9] == 7'h0, v[15:8] == 8'h0, v[15:8] == 8'h1, v[15:6] == 10'h3FF}; endfunction
    function isint_h; input [1:0] s; input [3:0] hf; begin
        case (s)
        2'd0: isint_h = hf[3];
        2'd1: isint_h = hf[2] || hf[0] || (omr[2] && hf[1]);
        default: isint_h = hf[2] || (omr[2] && hf[1]);
        endcase end endfunction
    function eqk; input [9:0] a; input [9:0] b; input c; input [9:0] k; input integer w; reg [9:0] t, cy; reg [9:0] msk; begin
        msk = (10'h3FF >> (10 - w)); cy = ((a & b) | ((a | b) & ~k)) << 1; cy[0] = c;
        t = (a ^ b ^ k ^ cy) & msk; eqk = (t == 10'h0); end endfunction
    function [3:0] sumhf; input [15:0] a; input [15:0] b; input cin; reg c6, c8, c9; reg [9:0] e; begin
        c6 = ({1'b0, a[5:0]} + {1'b0, b[5:0]} + cin) >> 6;
        c8 = ({1'b0, a[7:0]} + {1'b0, b[7:0]} + cin) >> 8;
        c9 = ({1'b0, a[8:0]} + {1'b0, b[8:0]} + cin) >> 9;
        sumhf[3] = c9 ? eqk({3'h0, a[15:9]}, {3'h0, b[15:9]}, 1'b1, 10'h0, 7) : eqk({3'h0, a[15:9]}, {3'h0, b[15:9]}, 1'b0, 10'h0, 7);
        sumhf[2] = c8 ? eqk({2'h0, a[15:8]}, {2'h0, b[15:8]}, 1'b1, 10'h0, 8) : eqk({2'h0, a[15:8]}, {2'h0, b[15:8]}, 1'b0, 10'h0, 8);
        sumhf[1] = c8 ? eqk({2'h0, a[15:8]}, {2'h0, b[15:8]}, 1'b1, 10'h1, 8) : eqk({2'h0, a[15:8]}, {2'h0, b[15:8]}, 1'b0, 10'h1, 8);
        sumhf[0] = c6 ? eqk(a[15:6], b[15:6], 1'b1, 10'h3FF, 10) : eqk(a[15:6], b[15:6], 1'b0, 10'h3FF, 10);
    end endfunction
    function [3:0] agu2h; input [15:0] rv; input [15:0] mag; input [15:0] mq; input [15:0] mask; input lin; input rev; input sub;
        reg [17:0] mod, offs, sm, low, r0, r1, r2; reg hi; reg [3:0] h0, h1, h2; begin
        if (lin) agu2h = sub ? sumhf(rv, ~mag, 1'b1) : sumhf(rv, mag, 1'b0);
        else if (rev) agu2h = hflags(sub ? brev(brev(rv) - brev(mag)) : brev(brev(rv) + brev(mag)));
        else begin
            mod = {2'b00, mq}; low = {2'b00, rv & mask};
            hi = mag[15] && (mag[14:0] != 15'h0); sm = {hi, hi, mag}; offs = {{2{mag[15]}}, mag};
            if (sub) begin r0 = low - sm; r1 = low - (sm + mod);
                h0 = sumhf(rv, ~sm[15:0], 1'b1); h1 = sumhf(rv, ~(sm[15:0] + mod[15:0]), 1'b1); h2 = sumhf(rv, ~(sm[15:0] - mod[15:0]), 1'b1); end
            else begin r0 = low + offs; r1 = low + (offs - mod);
                h0 = sumhf(rv, offs[15:0], 1'b0); h1 = sumhf(rv, offs[15:0] - mod[15:0], 1'b0); h2 = sumhf(rv, offs[15:0] + mod[15:0], 1'b0); end
            agu2h = !r1[17] ? h1 : (r0[17] ? h2 : h0);
        end end endfunction
    function [3:0] agu_mh; input [5:0] mode; reg [15:0] off; reg sub; begin   // pass 132: = hflags(agu_m(mode))
        case (mode[5:3])
        3'd0: begin off = n[mode[2:0]]; sub = 1'b1; end
        3'd1, 3'd5: begin off = n[mode[2:0]]; sub = 1'b0; end
        3'd3: begin off = 16'h0001; sub = 1'b0; end
        default: begin off = 16'h0001; sub = 1'b1; end
        endcase
        agu_mh = agu2h(r[mode[2:0]], off, mq[mode[2:0]], mk[mode[2:0]], ml[mode[2:0]], mr[mode[2:0]], sub);
        end endfunction
    reg [15:0] ag_pre;   // slot result handed to ea_calc by its caller
    reg [3:0]  ag_pre_h, ea_hf;   // pass 132: hflags of ag_pre / of ea_addr
    task ea_calc; input [5:0] mode; input [15:0] ext; reg [15:0] R, ea_t; begin
        ea_rn = mode[2:0]; R = r[ea_rn];
        ea_upd = 0; ea_abs = 0; ea_imm = 0; ea_extra = 0; ea_bad = 0; ea_newr = R; ea_addr = R; ea_hf = hflags(R);
        ea_t = ag_pre;
`ifndef DSP56_SYN
        if (mode[5:3] != 3'd4 && mode[5:3] != 3'd6 && ea_t !== agu_m(mode)) begin dbg_ill_t0 = 1'b1; $display("P35 AGU MISMATCH t=%0t", $time); end
`endif
        case (mode[5:3])
        3'd0, 3'd1, 3'd2, 3'd3: begin ea_newr = ea_t; ea_upd = 1; end
        3'd4: ;
        3'd5: begin ea_addr = ea_t; ea_hf = ag_pre_h; ea_extra = 1; end
        3'd7: begin ea_newr = ea_t; ea_addr = ea_t; ea_hf = ag_pre_h; ea_upd = 1; ea_extra = 1; end
        default: begin
            if (mode[2:0] == 3'd0) begin ea_abs = 1; ea_addr = ext[15:0]; ea_hf = hflags(ext[15:0]); end
            else if (mode[2:0] == 3'd4) ea_imm = 1;
            else ea_bad = 1;
        end
        endcase end endtask
    // AGU write-back: a move that wrote Rn in the finishing instruction wins (open issue, PROGRESS.md)
    task ea_commit; begin if (ea_upd) begin d_pv[pidx] = 1'b1; d_prn[pidx] = ea_rn; d_pr[pidx] = ea_newr; pidx = 1'b1; end end endtask
    // XY / update 2-bit modes: 00 (Rn) 01 (Rn)+Nn 10 (Rn)- 11 (Rn)+
    function [5:0] mm2ea; input [1:0] mm; input [2:0] rn;
        mm2ea = {(mm == 2'b00) ? 3'b100 : (mm == 2'b01) ? 3'b001 : (mm == 2'b10) ? 3'b010 : 3'b011, rn}; endfunction

    // ---------------------------------------------------------------- access list helpers
    task acc_clear; begin
        d_av[0]=0; d_aext[0]=0; d_awr[0]=0; d_done[0]=0; d_asp[0]=0; d_aa[0]=0; d_awd[0]=0; d_ard[0]=0; d_adst[0]=0;   // pass 22: unrolled
        d_av[1]=0; d_aext[1]=0; d_awr[1]=0; d_done[1]=0; d_asp[1]=0; d_aa[1]=0; d_awd[1]=0; d_ard[1]=0; d_adst[1]=0;
        d_intdone = 0; d_seq = 0; d_pmv = 0; d_lmove = 0; d_lcode = 0; d_lset = 0; d_imm = 0; d_immdst = 0; d_immv = 0;
        d_rr = 0; d_rrsrc = 0; d_rrdst = 0; d_redir = 0; d_tgt = 0; d_alu = 8'h00; d_dead = 0; d_cnt = 0;
        d_cond = 1; d_lua = 0; d_bit = 0; d_bop = 0; d_bno = 0; d_jb = 0;
        d_asrcv[0] = 0; d_asrcv[1] = 0; d_asrc[0] = 0; d_asrc[1] = 0; d_ccv = 0; d_cc = 0; d_jt = 0; d_jbv = 0;
        d_pv[0] = 0; d_pv[1] = 0; d_prn[0] = 0; d_prn[1] = 0; d_pr[0] = 0; d_pr[1] = 0; pidx = 0;
    end endtask
    // one memory move: W=1 memory -> register (code), W=0 register -> memory
    task acc_set; input integer k; input [1:0] s; input [15:0] ad; input w_mem2reg; input [5:0] code; begin
        acc_seth(k, s, ad, hflags(ad), w_mem2reg, code); end endtask
    task acc_seth; input integer k; input [1:0] s; input [15:0] ad; input [3:0] hf; input w_mem2reg; input [5:0] code;   // pass 132
        reg l; reg [23:0] v; begin
`ifndef DSP56_SYN
        if (hf !== hflags(ad) || isint_h(s, hf) !== isint(s, ad)) begin dbg_ill_t0 = 1'b1; $display("P132 HF MISMATCH t=%0t", $time); end
`endif
        d_av[k] = 1; d_asp[k] = s; d_aa[k] = ad; d_aext[k] = !isint_h(s, hf); d_awr[k] = !w_mem2reg;
        d_adst[k] = code;
        d_asrcv[k] = !w_mem2reg; d_asrc[k] = code;   // register source read late (T0 edge, after finish)
        // pass 22: the register source value is read in late_fix at the T0 edge (c_asrcv); the old early rd24 here was
        // always overwritten there (and c_lset too), so it is gone (decode is now combinational, see below).
    end endtask
    // X: or Y: style single move with a 6-bit ea (handles immediate/absolute/short), space s
    task move_ea; input integer k; input [1:0] s; input [5:0] mode; input [23:0] ext; input w; input [5:0] code; begin
        ea_calc(mode, ext[15:0]);
        if (ea_imm) begin d_imm = 1; d_immdst = code; d_immv = ext; end      // #xxxxxx,D
        else begin acc_seth(k, s, ea_addr, ea_hf, w, code); ea_commit; end
        if (ea_extra) d_dead = 1;                                                // UM Table A-13 +2
    end endtask

    // ================================================================== decode (incoming instruction)
    task decode; input [23:0] op; input [23:0] ext; input [15:0] pc; input [1:0] len;
        reg [5:0] d5; reg [1:0] s; reg l; reg [23:0] v; reg [2:0] rx, ry; reg [15:0] ag0, ag1; reg [3:0] ag0h, ag1h; begin
        acc_clear;
        d_op = op; d_ext = ext; d_pc = pc; d_len = len; d_k = K_ILL;
        // pass 35: AGU slot 0 (every ea_calc except the XY Y: half) and slot 1 (XY Y: half)
        ag0 = agu_m(op[23] ? mm2ea(op[12:11], op[10:8]) : op[13:8]);
        ag1 = agu_m(mm2ea(op[21:20], {~op[10], op[14:13]}));
        ag0h = agu_mh(op[23] ? mm2ea(op[12:11], op[10:8]) : op[13:8]); ag1h = agu_mh(mm2ea(op[21:20], {~op[10], op[14:13]}));   // pass 132
        ag_pre = ag0; ag_pre_h = ag0h;
        if (op[23] || op[23:22] == 2'b01 || op[23:20] == 4'h1 || op[23:21] == 3'b001) begin
            // ---------------- parallel instruction: move field op[23:8], ALU op[7:0] (UM Table A-?)
            d_k = K_PAR; d_alu = op[7:0];
            if (op[23]) begin                                            // X: Y: (XY) move
                rx = op[10:8]; ry = {~op[10], op[14:13]};
                ea_calc(mm2ea(op[12:11], rx), 16'h0);
                acc_seth(0, 2'd1, ea_addr, ea_hf, op[15], (op[19:18]==2'd0)?6'h04:(op[19:18]==2'd1)?6'h05:(op[19:18]==2'd2)?6'h0E:6'h0F);
                ea_commit;
                ag_pre = ag1; ag_pre_h = ag1h; ea_calc(mm2ea(op[21:20], ry), 16'h0);
                acc_seth(1, 2'd2, ea_addr, ea_hf, op[22], (op[17:16]==2'd0)?6'h06:(op[17:16]==2'd1)?6'h07:(op[17:16]==2'd2)?6'h0E:6'h0F);
                ea_commit;
            end else if (op[23:20] == 4'h4 && !op[18]) begin             // L: move
                d_lmove = 1; d_lcode = {op[19], op[17:16]};
                if (op[14]) ea_calc(op[13:8], ext[15:0]); else begin ea_calc(6'b100000, 0); ea_addr = {10'h0, op[13:8]}; ea_hf = hflags({10'h0, op[13:8]}); ea_upd = 0; end
                d_av[0]=1; d_asp[0]=2'd1; d_aa[0]=ea_addr; d_aext[0]=!isint_h(2'd1, ea_hf); d_awr[0]=!op[15];
                d_av[1]=1; d_asp[1]=2'd2; d_aa[1]=ea_addr; d_aext[1]=!isint_h(2'd2, ea_hf); d_awr[1]=!op[15];
                // pass 22: L: register -> memory data is read in late_fix (c_lmove && c_awr[0]); the early copy here was dead
                ea_commit; if (ea_extra) d_dead = 1;
            end else if (op[23:22] == 2'b01) begin                       // X: or Y: move
                d5 = {op[21:20], op[18:16]}; s = op[19] ? 2'd2 : 2'd1;
                if (op[14]) move_ea(0, s, op[13:8], ext, op[15], {1'b0, d5});
                else acc_set(0, s, {10'h0, op[13:8]}, op[15], {1'b0, d5});   // short absolute
            end else if (op[23:20] == 4'h1) begin                        // X:R / R:Y class I
                if (!op[14]) begin   // 0001 ffdF W0MM MRRR : X move + S2(A/B) -> D2(Y0/Y1)
                    d_rr = 1; d_rrsrc = op[17] ? 6'h0F : 6'h0E; d_rrdst = op[16] ? 6'h07 : 6'h06;
                    move_ea(0, 2'd1, op[13:8], ext, op[15],
                        (op[19:18]==2'd0)?6'h04:(op[19:18]==2'd1)?6'h05:(op[19:18]==2'd2)?6'h0E:6'h0F);
                end else begin       // 0001 deff W1MM MRRR : S1(A/B) -> D1(X0/X1) + Y move
                    d_rr = 1; d_rrsrc = op[19] ? 6'h0F : 6'h0E; d_rrdst = op[18] ? 6'h05 : 6'h04;
                    move_ea(0, 2'd2, op[13:8], ext, op[15],
                        (op[17:16]==2'd0)?6'h06:(op[17:16]==2'd1)?6'h07:(op[17:16]==2'd2)?6'h0E:6'h0F);
                end
            end else begin                                               // 001x xxxx
                d5 = op[20:16];
                if (d5 >= 5'd4) begin                                    // #xx,D short immediate
                    d_imm = 1; d_immdst = {1'b0, d5};
                    // data ALU registers X0..Y1, A, B: left justified; others right justified
                    if (d5 <= 5'd7 || d5 == 5'd14 || d5 == 5'd15) d_immv = {op[15:8], 16'h0};
                    else d_immv = {16'h0, op[15:8]};
                end else if (op[17:13] >= 5'd4) begin                    // register to register
                    d_rr = 1; d_rrsrc = {1'b0, op[17:13]}; d_rrdst = {1'b0, op[12:8]};
                end else if (op[17:13] == 5'd2) begin                    // Rn update
                    ea_calc({1'b0, op[12:11], op[10:8]}, 16'h0); ea_commit;
                end
            end
        end else begin
            // ---------------- 0000 xxxx non-parallel
            casez (op[19:16])
            4'h0: begin
                if (op == 24'h000000) d_k = K_NOP;
                else if (op == 24'h00000C) begin d_k = K_RTS; d_redir = 1; end   // target = SSH, read late
                else if (op == 24'h000004) begin d_k = K_RTI; d_redir = 1; end
                else if (op == 24'h00008C) d_k = K_ENDDO;
                else if (op == 24'h000006) d_k = K_SWI;
                // pass 7: WAIT / STOP (UM 8.4/8.5): the next word (n4) is aborted -> refetched at pc+1 (redirect)
                else if (op == 24'h000086) begin d_k = K_WAIT; d_redir = 1; d_tgt = pc + 16'd1; end
                else if (op == 24'h000087) begin d_k = K_STOP; d_redir = 1; d_tgt = pc + 16'd1; end
                // pass 18: RESET (UM A-196, 4 clocks): next word aborted and refetched like WAIT/STOP
                else if (op == 24'h000084) begin d_k = K_RST; d_redir = 1; d_tgt = pc + 16'd1; end
                else if (op[7:2] == 6'b101110) d_k = K_ANDI;
                else if (op[7:2] == 6'b111110) d_k = K_ORI;
            end
            4'h1: begin                                                 // pass 6: DIV / NORM (UM A-62, A-178): 2 clocks
                if (op[15:8] == 8'h80 && op[7:6] == 2'b01 && op[2:0] == 3'b000) d_k = K_DIV;      // 0000 0001 1000 0000 01JJ d000
                else if (op[15:11] == 5'b11011 && op[7:4] == 4'h1 && op[2:0] == 3'b101) d_k = K_NORM; // 0000 0001 1101 1RRR 0001 d101
            end
            4'h2, 4'h3: begin                                           // pass 6: Tcc S1,D1 [S2,D2] (UM A-214): 2 clocks
                if (op[11] == 1'b0 && op[7] == 1'b0 && (op[16] || (op[10:8] == 3'b000 && op[2:0] == 3'b000)) &&
                    (op[6:4] != 3'b001 && op[6:4] != 3'b010 && op[6:4] != 3'b011)) begin
                    d_k = K_TCC; d_ccv = 1'b1; d_cc = op[15:12]; d_cond = 1'b1;   // condition read late (CCR of the finishing instr)
                end
            end
            4'h4: begin
                if (op[15:13] == 3'b010 && op[7:4] == 4'h1) begin       // LUA ea,D : 4 clocks
                    d_k = K_LUA; ea_calc({1'b0, op[12:11], op[10:8]}, 16'h0); d_lua = ea_newr; d_dead = 1;
                end else if (op[14] && op[7:5] == 3'b101) begin         // MOVEC reg <-> ctrl
                    d_k = K_MOV; d_rr = 1;
                    if (op[15]) begin d_rrsrc = op[13:8]; d_rrdst = {1'b1, op[4:0]}; end
                    else begin d_rrsrc = {1'b1, op[4:0]}; d_rrdst = op[13:8]; end
                end
            end
            4'h5: begin                                                 // MOVEC
                if (op[7:5] == 3'b101) begin d_k = K_MOV; d_imm = 1; d_immdst = {1'b1, op[4:0]}; d_immv = {16'h0, op[15:8]}; end
                else if (op[5] && !op[7]) begin
                    d_k = K_MOV;
                    if (op[14]) move_ea(0, op[6] ? 2'd2 : 2'd1, op[13:8], ext, op[15], {1'b1, op[4:0]});
                    else acc_set(0, op[6] ? 2'd2 : 2'd1, {10'h0, op[13:8]}, op[15], {1'b1, op[4:0]});
                end
            end
            4'h6: begin                                                 // DO / REP
                if (op[7:4] == 4'h8) begin d_k = K_DO; d_cnt = {4'h0, op[3:0], op[15:8]}; end
                else if (op[7:4] == 4'hA) begin d_k = K_REP; d_cnt = {4'h0, op[3:0], op[15:8]}; end
                else if (op[15:14] == 2'b11 && op[7:0] == 8'h00) begin d_k = K_DO; end      // count register read late
                else if (op[15:14] == 2'b11 && op[7:0] == 8'h20) begin d_k = K_REP; end
                // pass 7: DO/REP X:/Y: count (UM A-?: DO X:ea/X:aa 6+mv, REP X:ea/X:aa 4+mv; same clocks as #/S, the read
                // is done in the completing Icyc; S bit op[6] = Y). ea = (Rn) forms only (no absolute/immediate).
                else if (!op[15] && op[5:0] == 6'h00 && !op[7]) begin d_k = op[5] ? K_REP : K_DO;
                    if (op[14]) move_ea(0, op[6] ? 2'd2 : 2'd1, op[13:8], ext, 1'b1, 6'h00);
                    else acc_set(0, op[6] ? 2'd2 : 2'd1, {10'h0, op[13:8]}, 1'b1, 6'h00); end
                else if (!op[15] && op[5:0] == 6'h20 && !op[7]) begin d_k = K_REP;
                    if (op[14]) move_ea(0, op[6] ? 2'd2 : 2'd1, op[13:8], ext, 1'b1, 6'h00);
                    else acc_set(0, op[6] ? 2'd2 : 2'd1, {10'h0, op[13:8]}, 1'b1, 6'h00); end
                if (d_k == K_DO) begin d_redir = 1; d_tgt = pc + 16'd2; end   // DO refills the pipeline
                if (d_k == K_REP) begin d_redir = 1; d_tgt = pc + 16'd1; end  // REP refetches the repeated word
            end
            4'h7: begin                                                 // MOVEM P:ea <-> reg : 6+ea+ap
                if (op[7]) begin d_k = K_MOV;  // 3 Icyc = 6 clocks (+2 for an ea extension word)
                    if (op[14]) move_ea(0, 2'd0, op[13:8], ext, op[15], op[5:0]);
                    else acc_set(0, 2'd0, {10'h0, op[13:8]}, op[15], op[5:0]);
                    d_dead = (op[14] && ea_extra) ? 2'd3 : 2'd2;
                end
            end
            4'h8, 4'h9: begin                                           // MOVEP (4+mvp)
                d_k = K_MOV;
                if (op[14] && op[7:6] == 2'b00) begin                   // register <-> X/Y:pp
                    acc_set(0, op[16] ? 2'd2 : 2'd1, {10'h3FF, op[5:0]}, !op[15], op[13:8]);
                    d_dead = 1;   // peripheral move takes a second Icyc (UM: 4 clocks); placed first
                end else if (op[14]) begin                              // X/Y/P:ea <-> X/Y:pp, two sequential slots
                    ea_calc(op[13:8], ext[15:0]);
                    s = op[7] ? (op[6] ? 2'd2 : 2'd1) : 2'd0;
                    if (op[15]) begin   // write peripheral from memory
                        if (ea_imm) begin acc_set(0, op[16] ? 2'd2 : 2'd1, {10'h3FF, op[5:0]}, 1'b0, 6'h00);
                                          d_awd[0] = ext; d_asrcv[0] = 0; d_dead = 1; end
                        else begin d_seq = 1; acc_seth(0, s, ea_addr, ea_hf, 1'b1, 6'h00);
                                   acc_set(1, op[16] ? 2'd2 : 2'd1, {10'h3FF, op[5:0]}, 1'b1, 6'h00); d_awr[1] = 1; end
                    end else begin       // peripheral -> memory
                        d_seq = 1; acc_set(0, op[16] ? 2'd2 : 2'd1, {10'h3FF, op[5:0]}, 1'b1, 6'h00);
                        acc_seth(1, s, ea_addr, ea_hf, 1'b1, 6'h00); d_awr[1] = 1;
                    end
                    if (!ea_imm) ea_commit;
                    // pass 13 (UM Table A-9 + A-13): +2 for (Rn+Nn)/-(Rn) as a leading dead Icyc.
                    // pass 14: a P memory operand (2+ea+ap, +2) is a third Icyc AFTER the two accesses: the P access
                    // blocks that Icyc's fetch slot, so the MOVEP completes in the next Icyc with a normal fetch
                    // (no bubble charged to the next instruction).
                    if (!ea_imm) begin d_dead = {1'b0, ea_extra}; d_pmv = (s == 2'd0); end
                end else d_k = K_ILL;
            end
            4'hA, 4'hB: begin                                           // JMP/JSR/Jcc/JScc ea, bit ops (UM App. A)
                if (op[15:14] != 2'b11 ? op[7] : (op[7:6] == 2'b00)) begin   // JCLR/JSET/JSCLR/JSSET (ext cycle)
                    d_k = op[16] ? K_JSR : K_JMP;
                    d_jbv = 1; d_jt = ext[15:0];
                    d_cond = 1'b1;   // bit test resolved late
                    d_redir = 1; d_tgt = d_cond ? ext[15:0] : pc + 16'd2;
                end else if (op[15:14] != 2'b11 || op[7:6] == 2'b01) begin      // BCLR/BSET/BCHG/BTST
                    d_k = K_MOV; d_bit = 1; d_bop = {op[16], op[5]}; d_bno = op[4:0];
                    s = op[6] ? 2'd2 : 2'd1;
                    if (op[15:14] == 2'b11) begin d_dead = 1; d_rr = 1; d_rrsrc = op[13:8]; d_rrdst = op[13:8]; end
                    else begin
                        if (op[15:14] == 2'b01) begin ea_calc(op[13:8], ext[15:0]); ea_commit; if (ea_extra) d_dead = 1; end
                        else begin ea_addr = (op[15:14] == 2'b00) ? {10'h0, op[13:8]} : {10'h3FF, op[13:8]}; ea_hf = hflags(ea_addr); end
                        acc_seth(0, s, ea_addr, ea_hf, 1'b1, 6'h00);
                        if (d_bop == 2'd3) d_dead = d_dead + 2'd1;          // BTST: 4+mvb, read only
                        else begin d_seq = 1; acc_seth(1, s, ea_addr, ea_hf, 1'b1, 6'h00); d_awr[1] = 1'b1; end
                    end
                end else if (op[15:14] == 2'b11 && op[7:5] == 3'b100 || op[15:14] == 2'b11 && op[7:4] == 4'hA) begin
                    d_k = op[16] ? K_JSR : K_JMP;
                    ea_calc(op[13:8], ext[15:0]);
                    d_cond = 1'b1; d_ccv = (op[7:4] == 4'hA); d_cc = op[3:0]; d_jt = ea_abs ? ext[15:0] : ea_addr;
                    d_redir = 1; d_tgt = d_cond ? (ea_abs ? ext[15:0] : ea_addr) : pc + {14'h0, len};
                    if (!ea_abs) begin ea_commit; if (ea_extra) d_dead = 1; end   // pass 13: UM Table A-11 Jxxx 4+ea (A-13)
                end
            end
            4'hC, 4'hD, 4'hE, 4'hF: begin                              // short JMP/JSR/Jcc/JScc
                if (op[19:17] == 3'b110 && op[15:12] != 4'h0) d_k = K_ILL;
                else begin
                    d_k = op[16] ? K_JSR : K_JMP;
                    d_cond = 1'b1; d_ccv = op[17]; d_cc = op[15:12]; d_jt = {4'h0, op[11:0]};
                    d_redir = 1; d_tgt = d_cond ? {4'h0, op[11:0]} : pc + 16'd1;    // Jcc always refills (4 clocks)
                end
            end
            default: d_k = K_ILL;
            endcase
        end
    end endtask

    // ================================================================== ALU (UM Ch. 4, Appendix A)
    task alu_flags; input [55:0] rr; input cflag; input vflag; begin
        ccr[0] = cflag; ccr[1] = vflag; ccr[2] = (rr == 56'h0); ccr[3] = rr[55];
        ccr[4] = unorm(rr); ccr[5] = ext_used(rr); ccr[6] = ccr[6] | vflag;
    end endtask

    // ================================================================== instruction completion
    task push; input [15:0] h; input [15:0] l; begin   // pass 41 C: control-flow push (JSR / DO / long interrupt) at spl
`ifndef DSP56_SYN
        if (spl !== sp) begin dbg_ill_t0 = 1'b1; $display("P41 STK MISMATCH push t=%0t", $time); end
        if (sh_we || shc_we || sl_we || slc_we) begin dbg_ill_t0 = 1'b1; $display("SSH/SSL: second write in one edge (push)"); end
`endif
        sp = sp + 4'd1; spl = spl + 4'd1; splt = splt + 4'd1; spd = spd + 4'd1; shc_we = 1'b1; shc_wa = spl; shc_wd = h; slc_we = 1'b1; slc_wa = spl; slc_wd = l; end endtask
    task stk_chk; input [3:0] ad; begin   // pass 41 C: control reader vs the exact view (illegal sequence -> ILL)
`ifndef DSP56_SYN
        if (spl !== sp || SSHC(ad) !== SSH(ad) || SSLC(ad) !== SSL(ad)) begin dbg_ill_t0 = 1'b1; $display("P41 STK MISMATCH t=%0t", $time); end
`endif
    end endtask
    task loop_pop; begin
        stk_chk(spl); stk_chk(spl - 4'd1);   // pass 41 C: control view (spl, SSHC/SSLC)
`ifndef DSP56_SYN
        if (cy_fdo && fdo_pop) begin dbg_ill_t0 = 1'b1; $display("P112 FDO POP TWICE t=%0t", $time); end
`endif
        if (cy_fdo) fdo_pop = 1'b1;   // pass 112: spl = splt - 2 from here on (splt does not see this pop)
        v16 = SSLC(spl); sr[15] = v16[15]; sp = sp - 4'd1; spl = spl - 4'd1; spd = spd - 4'd1; if (!cy_fdo) splt = splt - 4'd1;            // pop PC/SR: restore LF
        la = SSHC(spl); if (rep_arm || c_rep) begin rep_tmp = SSLC(spl); rt_b = SSLC(spl); rt_s = 2'd0; end else begin lc = SSLC(spl); lc_b = SSLC(spl); lq = SSLQC(spl); lc_s = 2'd0;
`ifndef DSP56_SYN
            if (lq !== lqv(SSLC(spl))) begin dbg_ill_t0 = 1'b1; $display("P129 SSLQ MISMATCH t=%0t", $time); end
`endif
        end sp = sp - 4'd1; spl = spl - 4'd1; spd = spd - 4'd1; if (!cy_fdo) splt = splt - 4'd1;   // pop LA/LC (LC parked in TEMP while a REP runs)
    end endtask
    // DO/REP count: immediate/register (c_cnt) or the X:/Y: word read by this instruction (pass 7). In plan (pre=1)
    // an internal read is not done yet: use the pre-read word (same value, checked by PRE-READ MISMATCH).
    function [15:0] cnt_now; input pre; begin
        if (!c_av[0] || c_k == K_TW) cnt_now = c_repS ? c_cntL : c_cnt;   // pass 46: REP S count from the T2 edge
        else if (c_done[0] || !pre) cnt_now = c_ard[0][15:0];
        else cnt_now = ard_pre0[15:0];
        end endfunction
    task complete; reg [23:0] rv; reg l; reg [55:0] t2; reg [23:0] s24; reg q1, v1, nd; begin
        case (c_k)
        K_PAR, K_MOV: begin
            if (c_k == K_PAR) begin alu_we = u_alu_we; alu_r = u_alu_r; ccr = u_alu_ccr; if (u_alu_ill) dbg_ill_t0 = 1'b1; end else alu_we = 1'b0;   // pass 23: dsp56_alu
`ifndef DSP56_SYN
            if (c_k == K_PAR && {u_alu_we ? u_alu_r : 56'h0, u_alu_we, u_alu_ccr, u_alu_ill} !== {chk_we ? chk_r : 56'h0, chk_we, chk_ccr, chk_ill}) begin dbg_ill_t0 = 1'b1; $display("P25 ALU MISMATCH t=%0t", $time); end   // pass 26: fuzz sees it as ILL
`endif
            if (c_k == K_PAR) sr[7:0] = sr[7:0]; // CCR committed below (after moves)
            // pass 27 (timing): register-to-register move source registered at icyc_pre (rr_v/rr_l; all rd24 inputs only
            // change on T0 edges and nothing before this point of the T0 edge writes them; sim check below -> ILL)
            if (c_rr) begin
`ifndef DSP56_SYN
                rd24(c_rrsrc, rv, l);
                if ({rv, l} !== {rr_v, rr_l}) begin dbg_ill_t0 = 1'b1; $display("P27 RRSRC MISMATCH t=%0t", $time); end
`endif
                rv = rr_v; l = rr_l; c_lset = c_lset | l; end
            // move destinations
            if (c_bit) begin
                if (!c_rr) rv = c_ard[0];
                // pass 41 step B1 (timing): C = original bit from the per-source precomputed bit: ard0_b (|(c_ard[0] & jm),
                // tracked wherever c_ard[0] is written; jm = 1 << c_op[4:0] = c_bno for a bit op) or rr_cb (rd24f(c_rrsrc)
                // bit c_bno, registered at icyc_pre), not the 24:1 mux after the memory read mux (sim check P41 BITC -> ILL)
`ifndef DSP56_SYN
                if ((c_rr ? rr_cb : ard0_b) !== rv[c_bno] || (!c_rr && jm !== (24'h1 << c_bno))) begin dbg_ill_t0 = 1'b1; $display("P41 BITC MISMATCH t=%0t", $time); end
`endif
                sr[0] = c_rr ? rr_cb : ard0_b;            // C = original bit (UM: bit manipulation)
                // pass 42 FIX (UM A-48 BTST: "For destination operand SSH: SP - Decrement by 1"): BTST #n,SSH pops.
                // (Hatari dsp_btst_reg does not pop = Hatari bug HQ12.)
                if (c_rr && c_bop == 2'd3 && c_rrsrc == 6'h3C) begin sp = sp - 4'd1; spd = spd - 4'd1; end
                // pass 29 step 2a (timing): register-form bit op result registered at icyc_pre (rr_bm = bitmod of the
                // rd24f(c_rrsrc) value; c_bop/c_bno/c_rrsrc only change on T0 edges). Before, synthesis kept the
                // c_ard/pa_rdata leg of rv in front of bitmod -> register -> Jbit register test -> c_cond.
`ifndef DSP56_SYN
                if (c_rr && c_bop != 2'd3 && rr_bm !== bitmod(rv, c_bop, c_bno)) begin dbg_ill_t0 = 1'b1; $display("P29 RRBM MISMATCH t=%0t", $time); end
`endif
                // pass 39 step 8: stack destination of a register bit op from the registered rrq_* flags (same effect
                // as wr24: SP = value, SSH = push, SSL = write at SP; the bit form has no SSH source pop)
                if (c_rr && c_bop != 2'd3) begin
`ifndef DSP56_SYN
                    if ({rrq_spw, rrq_shw, rrq_slw} !== {c_rrdst == 6'h3B, c_rrdst == 6'h3C, c_rrdst == 6'h3D}) begin
                        dbg_ill_t0 = 1'b1; $display("P39 RRBS MISMATCH t=%0t", $time); end
`endif
                    if (rrq_spw) sp = rr_bm[3:0];
                    else if (rrq_shw) begin sp = sp + 4'd1; spd = spd + 4'd1; sh_write(sp, rr_bm[15:0]); end
                    else if (rrq_slw) sl_write(sp, rr_bm[15:0]);
                    lw1 = rr_bm1; lw2 = rr_bm2; wr24ns(c_rrdst, rr_bm);
                end
            end else if (c_rr) begin
                // pass 38 step 6 (timing): the stack side of a register-to-register move (SSH source pop, SP / SSH / SSL
                // destination) is precomputed at icyc_pre (rrq_*: c_rrsrc/c_rrdst/sp/rr_v only change on T0 edges and
                // this is the first SP change of the edge), so the source/destination decode leaves the SP cone.
`ifndef DSP56_SYN
                begin : p38rr reg [3:0] osp; osp = sp; if (c_rrsrc == 6'h3C) osp = osp - 4'd1;
                    if (c_rrdst == 6'h3B) osp = rv[3:0]; else if (c_rrdst == 6'h3C) osp = osp + 4'd1;
                    if (rrq_sp !== osp || rrq_stk !== (c_rrsrc == 6'h3C || c_rrdst == 6'h3B || c_rrdst == 6'h3C || c_rrdst == 6'h3D)
                        || rrq_shw !== (c_rrdst == 6'h3C) || rrq_slw !== (c_rrdst == 6'h3D)) begin
                        dbg_ill_t0 = 1'b1; $display("P38 RRSTK MISMATCH t=%0t", $time); end
                end
`endif
                if (rrq_stk) begin sp = rrq_sp; spd = rrq_spd; if (rrq_shw) sh_write(rrq_sp, rv[15:0]); if (rrq_slw) sl_write(rrq_sp, rv[15:0]); end
                lw1 = rr_v1; lw2 = rr_v2; wr24ns(c_rrdst, rv);   // stack destinations done above (pass 39 step 8: wr24ns, no 6'h00 mux)
            end
            if (c_imm) begin lw1 = c_immv1; lw2 = c_immv2; wr24(c_immdst, c_immv); end
            lc_wr_other = lcw; lc_pre_adst = lc;
            if (c_lmove) begin
                if (!c_awr[0]) case (c_lcode)
                    3'd0: a[47:0] = {c_ard[0], c_ard[1]};
                    3'd1: b[47:0] = {c_ard[0], c_ard[1]};
                    3'd2: begin x1 = c_ard[0]; x0 = c_ard[1]; end
                    3'd3: begin y1 = c_ard[0]; y0 = c_ard[1]; end
                    3'd4: a = sx48({c_ard[0], c_ard[1]});
                    3'd5: b = sx48({c_ard[0], c_ard[1]});
                    3'd6: begin a = sx24(c_ard[0]); b = sx24(c_ard[1]); end
                    default: begin b = sx24(c_ard[0]); a = sx24(c_ard[1]); end
                endcase
            end else if (!c_seq && !c_bit) begin
                for (i = 0; i < 2; i = i + 1)
                    if (c_av[i] && !c_awr[i] && !(i == 0 && c_mvme)) begin
                        lw1 = i ? 1'b0 : ard0_e1; lw2 = i ? 1'b0 : ard0_e2;
                        if (i == 0 && c_adst[0] == 6'h3F) lc_wr_ard0 = 1'b1;
                        wr24(c_adst[i], c_ard[i]);
                    end   // pass 48 (slot 1 never LC: P48 LW)
            end
            if (alu_we) begin if (c_alu[3]) b = alu_r; else a = alu_r; end
            if (c_k == K_PAR) sr[7:0] = ccr;
            if (c_lset) sr[6] = 1'b1;
        end
        K_JSR: if (c_cond) begin
                   if (c_iw) begin       // long interrupt (UM 8.2.7): JSR in a vector word stacks the return PC and SR,
                       push(iv_ret, sr); // clears LF, T, S1/S0 and masks the same and lower levels: I1:I0 = level+1
                       sr[15] = 1'b0; sr[13] = 1'b0; sr[11:10] = 2'b00;   // (UM p.8-19 item 4, p.8-24 rule 2; Table 8-3 p.8-19)
                       sr[9:8] = (iv_lvl == 2'd3) ? 2'd3 : iv_lvl + 2'd1;
                   end else begin
`ifndef DSP56_SYN
`ifndef ELN_NO_JLR1
                       if (jlr_v !== (sr[15] && (c_len == 2'd2 ? la == c_pc + 16'd1 : la == c_pc)) || (jlr_v && jlr_s !== SSH(sp))) begin
`else
                       if (jlr_v !== (sr[15] && c_len == 2'd2 && la == c_pc + 16'd1) || (jlr_v && jlr_s !== SSH(sp))) begin
`endif
                           dbg_ill_t0 = 1'b1; $display("P67 JLR MISMATCH t=%0t", $time); end
`endif
                       // pass 67: 2-word JSR/JScc/JSCLR/JSSET at LA-1 with its extension word AT LA (Maggie 26 OBJ
                       // handler). The LA fetch was the loop end (LC-1, refetch from SSH); the return address is
                       // the loop start (= SSH), as the PC already points there. On the final pass the loop has
                       // exited at that fetch (LF/LA from the outer level), so the return is LA+1 = c_pc+2.
                       push(jlr_v ? jlr_s : c_pc + {14'h0, c_len}, sr);
                   end
               end
        K_SWI: pend_swi = 1'b1;
        K_RTS: begin sp = sp - 4'd1; spl = spl - 4'd1; splt = splt - 4'd1; spd = spd - 4'd1; end   // pass 41 C
        K_RTI: begin stk_chk(spl); sr = SSLC(spl); sp = sp - 4'd1; spl = spl - 4'd1; splt = splt - 4'd1; spd = spd - 4'd1; end
        K_DO: begin la = c_ext[15:0];   // LA/LC pushed when the DO opcode Icyc finished
                      lc = cnt_now(0); lc_b = cnt_now(0); lq = lqv(cnt_now(0)); lq_np = lqv(cnt_now(0)); lc_s = 2'd0; push(c_pc + 16'd2, sr); sr[15] = 1'b1; end
        K_REP: begin rep_tmp = lc; rt_b = lc_b; rt_s = lc_s; lc = cnt_now(0); lc_b = cnt_now(0); lq = lqv(cnt_now(0)); lq_np = lqv(cnt_now(0)); lc_s = 2'd0; rep_arm = 1'b1; end
        K_ENDDO: begin loop_pop; lc_wr_other = 1'b1; lc_pre_adst = lc; end
        // pass 18: RESET instruction = software reset of IPR and the on-chip peripherals (UM A-196; Tables 10-1, 10-5,
        // 11-1, 11-8; 11.3.4 "hardware or software reset clears the port control register bits"). Core state (SR, OMR,
        // SP, loop regs, BCR, Rn...) untouched. Port B/C data registers and HRX/HTX/RX/TX data kept (tables: "-").
        K_RST: begin
            ipr = 16'h0; pcc = 0; pcddr = 0; pio_pbc = 0; pio_pbddr = 0;      // PBC, PBDDR (pio-held)
            cra = 0; crb = 0; pio_cra = 0; pio_crb = 0;
            s_rdf = 0; s_tde = 1; s_roe = 0; s_tue = 0; s_rfs = 0; s_tfs = 0; s_if0 = 0; s_if1 = 0;
            sci_scr = 0; sci_sccr = 0; pio_scr = 0; pio_sccr = 0;          // SCI status: SCI individual reset (PCC=0)
            hcr_v = 0; htde = 1'b1; hrdf_v = 1'b0; swrst_v = 1'b1;               // HCR, HSR; host side via hi_swrst
        end
        K_ANDI: case (c_op[1:0]) 2'd0: sr[15:8] = sr[15:8] & c_op[15:8]; 2'd1: sr[7:0] = sr[7:0] & c_op[15:8];
                                 default: omr = omr & c_op[15:8]; endcase
        K_ORI:  case (c_op[1:0]) 2'd0: sr[15:8] = sr[15:8] | c_op[15:8]; 2'd1: sr[7:0] = sr[7:0] | c_op[15:8];
                                 default: omr = omr | c_op[15:8]; endcase
        // ---- pass 6: DIV, NORM, Tcc
        K_DIV: begin   // UM A-61: D[55]^S[23] ? (2D+C)+S : (2D+C)-S (S at bits 47:24); C = !result[55]; V = MSB changed by the shift
            case (c_op[5:4]) 2'd0: s24 = x0; 2'd1: s24 = y0; 2'd2: s24 = x1; default: s24 = y1; endcase
            t2 = c_op[3] ? b : a;
            q1 = t2[55] ^ s24[23]; v1 = t2[55] ^ t2[54];
            t2 = {t2[54:0], sr[0]};
            t2 = q1 ? t2 + sx24(s24) : t2 - sx24(s24);
            // pass 32 step 1 (timing): the 56-bit add/sub is registered at icyc_pre (dv_r/dv_v; inputs c_op, A/B, X/Y,
            // SR[0] only change on T0 edges). Sim check: registered == old combinational result -> else ILL.
`ifndef DSP56_SYN
            if ({t2, v1} !== {dv_r, dv_v}) begin dbg_ill_t0 = 1'b1; $display("P32 DIV MISMATCH t=%0t", $time); end
`endif
            t2 = dv_r; v1 = dv_v;
            if (c_op[3]) b = t2; else a = t2;
            sr[0] = !t2[55]; sr[1] = v1; if (v1) sr[6] = 1'b1;          // other CCR bits unchanged
        end
        K_NORM: begin  // UM A-177: !E & U & !Z -> ASL D, Rn-1; E -> ASR D, Rn+1; else NOP (D unchanged, CCR still set from D: pass 9)
            t2 = c_op[3] ? b : a; nd = 1'b1; v1 = 1'b0;
            if (!sr[5] && sr[4] && !sr[2]) begin v1 = t2[55] ^ t2[54]; t2 = {t2[54:0], 1'b0}; r[c_op[10:8]] = r[c_op[10:8]] - 16'd1; end
            else if (sr[5]) begin t2 = {t2[55], t2[55:1]}; r[c_op[10:8]] = r[c_op[10:8]] + 16'd1; end   // Rn +-1 linear (not Mn)
            else nd = 1'b0;
            if (nd) begin
                rwmask[c_op[10:8]] = 1'b1;
                if (c_op[3]) b = t2; else a = t2;
            end
            // pass 9 FIX (Hatari diff): the UM A-178 CCR list has no NOP exception - flags always come from the D result
            // (unchanged D in the NOP case), so a REP NORM after a non-ALU instruction still converges. C unchanged.
            ccr = sr[7:0]; alu_flags(t2, sr[0], v1); sr[7:0] = ccr;
        end
        K_TCC: if (c_cond) begin   // UM A-213: CCR not affected; R form also Rs -> Rd
            case (c_op[6:4])
            3'd0: t2 = c_op[3] ? a : b;                                 // B,A / A,B
            3'd4: t2 = sx24(x0); 3'd5: t2 = sx24(y0); 3'd6: t2 = sx24(x1); default: t2 = sx24(y1);
            endcase
            if (c_op[3]) b = t2; else a = t2;
            if (c_op[16]) begin r[c_op[2:0]] = r[c_op[10:8]]; rwmask[c_op[2:0]] = 1'b1; end
        end
        K_LUA: begin if (c_op[3]) n[c_op[2:0]] = c_lua; else begin r[c_op[2:0]] = c_lua; rwmask[c_op[2:0]] = 1'b1; end end
        default: ;
        endcase
    end endtask

    // ================================================================== Icyc finish + plan
    // pass 24: finish_cycle internal access for one slot (was a for loop with an i = 2 break: Gowin EX3934)
    reg seq_brk;
    task int_acc; input ii; reg [23:0] v; begin
                    if (c_av[ii] && !c_aext[ii] && !c_done[ii] && !seq_brk && (!c_seq || ii == c_done[0])) begin
                        if (c_awr[ii]) memwr(c_asp[ii], c_aa[ii], (c_seq && ii) ? (c_bit ? bitmod(c_ard[0], c_bop, c_bno) : c_ard[0]) : c_awdL[ii]);   // pass 45: T2 copy
                        else begin
                            memrd(c_asp[ii], c_aa[ii], v);
                            if (c_asp[ii] == 2'd1 && c_aa[ii] == 16'hFFEB) hrdf_v = 1'b0;   // reading HRX empties it
                            if (c_asp[ii] == 2'd1 && c_aa[ii] == 16'hFFF1) sci_ssr_t = !sci_ssr_t;   // pass 17: SSR read (arms OR/PE/FE clear)
                            if (c_asp[ii] == 2'd1 && c_aa[ii] >= 16'hFFF4 && c_aa[ii] <= 16'hFFF6) begin sci_srx_t = !sci_srx_t; sci_srxr = 1'b1; end
                            if (c_asp[ii] == 2'd1 && c_aa[ii] == 16'hFFEE) begin s_srtue = s_tue; s_srroe = s_roe; end   // SSISR read arms TUE/ROE clear
                            if (c_asp[ii] == 2'd1 && c_aa[ii] == 16'hFFEF) begin s_rdf = 1'b0; if (s_srroe) begin s_roe = 1'b0; s_srroe = 1'b0; end end
`ifndef DSP56_SYN
                            if (v !== (ii ? ard_pre1 : ard_pre0)) begin dbg_ill_t0 = 1'b1; $display("PRE-READ MISMATCH data %0d", ii); end
`endif
                            c_ard[ii] = ii ? ard_pre1 : ard_pre0; if (!ii) begin ard0_b = jbp0; ard0_e1 = e1p0; ard0_e2 = e2p0; ard0_m1 = m1p0; end
                        end
                        c_done[ii] = 1'b1;
                        if (c_seq) seq_brk = 1'b1;   // one sequential access per Icyc (pass 24: flag, was a loop-index break)
                    end
    end endtask
    reg ff_dec, ff_exit; reg [15:0] ff_next, cy_fnp1;
    task finish_cycle; reg [23:0] v; begin
        rwmask = 8'h00; shift = 1'b0; rpt = 1'b0; mv_go = 1'b0; lc_wr_ard0 = 1'b0; lc_wr_other = 1'b0; lc_from_rt = 1'b0; lc_pre_adst = lc;   // BLI-103: mv_go = MOVEM early commit pending this edge
        fnx_p1 = cy_fnp1;   // pass 28: cy_fnext + 1, formed at icyc_pre (fdecide)
        ff_next = cy_fnext; ff_dec = cy_fdec; ff_exit = cy_fexit;   // pass 28: locals (the cy_* registers are written at icyc_pre only)
        if (cy_fetch) fw = cy_fext ? pa_rdata : fw_pre;
        if (cy_fetch) fw2 = cy_fext ? op2w(pa_rdata) : fsel ? op2w(fb) : op2w(fq);   // pass 41 B2 (fw_pre = fsel ? fb : fq)
`ifndef DSP56_SYN
        if (cy_fetch && !cy_fext && fw_pre !== ((omr[1:0] == 2'b01 && cy_faddr < 16'd32) ? bootrom(cy_faddr[4:0]) : pram[cy_faddr[8:0]][23:0])) begin dbg_ill_t0 = 1'b1; $display("PRE-READ MISMATCH fetch"); end
`endif
        // internal accesses (also the internal-P MOVEM access, done in its last dead Icyc: pass 6)
        if (cy_int) begin
                seq_brk = 1'b0;
                int_acc(1'b0);
                int_acc(1'b1);
                c_intdone = 1'b1;
            end
        // BLI-103 FIX (MOVEM internal P -> Rn/Nn/Mn): the register is committed at the end of the dead Icyc that did the
        // internal P read (as MOVEP commits its peripheral read before its last Icyc), so the next instruction's AGU sees
        // the new value. Hmmm (Falcon) relies on 'movem p:$015b,r0 / lua (r0)+,r1'; Hatari agrees. complete skips it.
        if (cy_int && cy_dead && c_k == K_MOV && c_op[23:16] == 8'h07 && c_op[7] && c_av[0] && !c_aext[0] && !c_awr[0] && c_done[0]
            && (c_adst[0][5:3] == 3'b010 || c_adst[0][5:3] == 3'b011 || c_adst[0][5:3] == 3'b100)) begin
            // BLI-103 (area/timing): the write itself is done at the END of this T0 edge (mv_* below, after plan_cycle /
            // pre_sel / the HI block), not here. Here it fed the new Rn/Nn/Mn (BSRAM pre-read -> r/n/m/mk/mq) into every
            // later reader of the same edge (plan_cycle AGU, take), +1.7k LUTs and the yrom -> lc / dram -> cy_cmp paths.
            // The register still changes on this edge (seen from the next icyc_pre on), and rwmask is set here as wr24 did,
            // so take's AGU post-update of the same Rn still loses to the move (line 'move to Rn wins').
            mv_go = 1'b1; mv_dst = c_adst[0]; mv_val = c_ard[0][15:0];
            if (c_adst[0][5:3] == 3'b010) rwmask[c_adst[0][2:0]] = 1'b1;
            c_mvme = 1'b1; end
        if (cy_dead) c_dead = c_dead - 2'd1;
        else begin
            if (cy_pa) begin
                if (!c_awr[cy_pa_idx]) begin c_ard[cy_pa_idx] = pa_rdata; if (cy_pa_idx == 1'b0) begin ard0_b = |(pa_rdata & jm); ard0_e1 = (pa_rdata[15:0] == 16'd1); ard0_e2 = (pa_rdata[15:0] == 16'd2); ard0_m1 = m1pa; end end
                c_done[cy_pa_idx] = 1'b1;
            end
            if (c_k == K_TW && c_jb && c_done[0]) begin jb_val = c_ard[0]; jb_b = ard0_b; end
            if (cy_cmp) begin
                if (c_k != K_TW && c_k != K_BUB) complete;
                // DO: first push (LA, LC) at the end of the opcode Icyc, second push (PC, SR) at completion, so the
                // stack has one write per edge (UM DO: SP+1, LA->SSH, LC->SSL, SP+1, PC->SSH, SR->SSL; internal timing)
                else if (c_k == K_TW && c_op[23:16] == 8'h06 && isdo(c_op))
                    push(la, lc);
                // pass 48 (timing): the repeat decision is the one registered at the previous T0 edge (p_rpt = pre_sel q_rpt
                // = c_rep && LC != 1 after that edge), i.e. it is taken before this pass's own LC write. Identical unless the
                // REPeated instruction writes LC (MOVEC/MOVEM/MOVEP to LC, BCHG/BCLR/BSET LC; UM A-185 neither allows nor
                // forbids it). DOCUMENTED CHOICE: the decision for the next pass is taken when this pass starts (decode),
                // the written value counts from the decision after it (Hatari: written value tested at once). Before, that
                // sequence hit PREDECODE MISMATCH (-> ILL). Sim: P48 RPT (any other difference -> ILL).
`ifndef DSP56_SYN
                if (reset_n === 1'b1 && p_rpt !== (c_rep && !lcq(1'b0)) && !(c_rep && lcw)) begin dbg_ill_t0 = 1'b1; $display("P48 RPT MISMATCH t=%0t", $time); end
                if (reset_n === 1'b1 && p_rpt !== (c_rep && !lcq(1'b0)) && c_rep && lcw) $display("P48 REP LC-WRITE (documented choice) t=%0t", $time);
`endif
                if (p_rpt) begin
`ifndef DSP56_SYN
                    if (reset_n === 1'b1 && (lc_wr_ard0 ? ard0_m1 : (lc_wr_other ? (lc_pre_adst - 16'd1) : lc_m1_pre)) !== (lc - 16'd1)) begin dbg_ill_t0 = 1'b1; $display("LC_DEC_RPT MISMATCH t=%0t", $time); end
`endif
                    lc = lc_wr_ard0 ? ard0_m1 : (lc_wr_other ? (lc_pre_adst - 16'd1) : lc_m1_pre); lc_s = lc_s + 2'd1; rpt = 1'b1;
                end else begin
                    if (c_rep) begin lc = rep_tmp; lc_b = rt_b; lq = lqv(rt_b); lc_s = rt_s; c_rep = 1'b0; lc_from_rt = 1'b1; end
                    shift = 1'b1;
                end
            end
        end
        // pass 13 FIX: DO X:/Y:/(Rn) memory count with LA = DO+2 (one-word body): the word at LA is fetched in the DO's
        // completing Icyc, i.e. in the same Icyc as the count read, so the plan could not know LC (it used a stale
        // pre-read word -> count 1 ran 65537 times). The fetch slot/address of this Icyc is unchanged; the exit decision
        // (= the NEXT fetch address and fl_last) is taken here at the end of the Icyc from the count actually read
        // (lc was loaded by complete above). No clock changes for any form.
        if (cy_fdo) begin
`ifndef DSP56_SYN
            if (ard0_e1 !== lcq(1'b0) || ard0_e1 !== (c_ard[0][15:0] == 16'd1)) begin dbg_ill_t0 = 1'b1; $display("P38 FDO MISMATCH t=%0t", $time); end
`endif
            // pass 38 step 2: ard0_e1 (was lcq: K_DO complete just loaded LC from c_ard[0])
            if (ard0_e1) begin ff_dec = 1'b0; ff_exit = 1'b1; ff_next = cy_faddr + 16'd1; fnx_p1 = cy_faddr + 16'd2; end
            else begin ff_dec = 1'b1; ff_exit = 1'b0; ff_next = c_pc + 16'd2; fnx_p1 = c_pc + 16'd3; end
        end
`ifndef DSP56_SYN
        if (cy_fdo && ff_dec && (rep_arm || c_rep || lc !== c_ard[0][15:0] || ard0_m1 !== c_ard[0][15:0] - 16'd1)) begin dbg_ill_t0 = 1'b1; $display("P50 M1 MISMATCH t=%0t", $time); end
`endif
        if (ff_dec) begin
            if (rep_arm || c_rep) begin rep_tmp = rep_tmp - 16'd1; rt_s = rt_s + 2'd1; end
            else begin
`ifndef DSP56_SYN
                if (reset_n === 1'b1 && ((cy_fdo || lc_wr_ard0) ? ard0_m1 : (lc_from_rt ? rt_m1_pre : (lc_wr_other ? (lc_pre_adst - 16'd1) : lc_m1_pre))) !== (cy_fdo ? ard0_m1 : lc - 16'd1)) begin dbg_ill_t0 = 1'b1; $display("LC_DEC_FF MISMATCH t=%0t", $time); end
`endif
                lc = (cy_fdo || lc_wr_ard0) ? ard0_m1 : (lc_from_rt ? rt_m1_pre : (lc_wr_other ? (lc_pre_adst - 16'd1) : lc_m1_pre));
                lc_s = lc_s + 2'd1;
            end
        end   // loop count, decided at fetch of LA (the DO LC is in TEMP while a REP runs)
        if (ff_exit) loop_pop;                           // loop exit, decided at fetch of LA with LC=1
        // pipeline movement
        if (shift) begin
            // pass 20: a vector word (ii1) fetched in the slot after a redirecting instruction is not discarded by the
            // redirect: the interrupt words replace the fetches after the jump (UM 8.2.6) and return to the jump target
            // (iv_ret = ires = c_tgt at the ii2 fetch). Before, ii1 was flushed and only ii2 ran (JCLR #n,X:pp,* poll
            // loop, 1 phase in 3: host command ISR lost its first word; tests iajc*).
            if (c_redir && c_k != K_TW && fl_v && fl_iw) begin el_v = 1'b1; el_w = fl_w; el_2w = fl_2w; el_a = fl_a; el_last = 1'b0; el_ext = 1'b0; el_iw = 1'b1; fl_v = 1'b0; end
            else if (c_redir && c_k != K_TW) begin el_v = 1'b0; el_ext = 1'b0; el_last = 1'b0; el_iw = 1'b0; fl_v = 1'b0; end
            else begin el_v = fl_v; el_w = fl_w; el_2w = fl_2w; el_a = fl_a; el_last = fl_last; el_ext = (c_k == K_TW); el_iw = fl_iw; fl_v = 1'b0; end
        end
        if (cy_fetch) begin fl_v = 1'b1; fl_w = fw; fl_2w = fw2; fl_a = cy_faddr; fl_last = ff_exit; fl_iw = cy_fiv; end
        fpc = ff_next; fpc_p1 = fnx_p1;
    end endtask

    // ================================================================== predecode (pass 3, timing closure)
    // Runs at the last T2/TW rising edge of an Icyc (icyc_pre). Everything it reads (FL/EL words, Rn/Nn/Mn, the
    // current context, LC, the cy_* plan) only changes on T0 edges, so it sees exactly what the old decode at
    // the T0 edge saw (the old decode used the pre-finish Rn/Nn/Mn snapshot: UM p. 8-2 pipeline effect).
    // Items that depend on the finishing instruction (register sources of moves, CCR conditions, Jbit value,
    // SSH for RTS/RTI, DO/REP S count, AGU write-back vs a move to Rn) are resolved in late_fix at T0.
    // pass 8: SSI time-slot processing (UM 11.3), word level. Network mode (CRB MOD): TX/RX start at the first frame
    // sync after TE/RE (UM 11.3.2.2.11/12); TX: at the start of each slot TX -> shift register and TDE=1 (TSR written:
    // STD tri-stated for the slot); TDE still set = underrun: TUE=1 and the old TX is sent again. RX: at the end of each
    // slot the word goes to RX and RDF=1, or ROE=1 if RDF is still set (RX kept). TFS/RFS = frame flag of the slot (normal
    // mode: every slot is a frame-sync slot, flags read 1). Individual reset (PCC 3-8 = 0) or STOP: status reset, TDE=1.
    assign ssi_cra = cra; assign ssi_crb = crb; assign ssi_pcc = pcc; assign ssi_rst_o = ssi_rst; assign ssi_tde = s_tde;
    assign ssi_tsr = s_tsr; assign ssi_txrun = s_txrun; assign ssi_txw = wfmt(s_tx, cra[14:13], crb[6]);
    task ssi_slots; begin
        if (ssi_rst) begin
            s_rdf = 0; s_tde = 1; s_roe = 0; s_tue = 0; s_rfs = 0; s_tfs = 0; s_tsr = 0; s_txrun = 0; s_rxrun = 0;
            s_srtue = 0; s_srroe = 0; ssi_tx_drv = 0; sp_tx = 0; sp_rx = 0; s_if0 = 0; s_if1 = 0;
        end else begin
            if (!crb[12]) s_txrun = 1'b0;   // pass 15: STD is released at the next slot start, not here (UM 11.3.2.2.12:
                                            // "disabled after completing transmission of data currently in the shift register")
            if (!crb[13]) s_rxrun = 1'b0;
            if (sp_tx) begin
                sp_tx = 1'b0; s_tfs = crb[11] ? sp_txf : 1'b1;
                if (crb[12] && (s_txrun || sp_txf || !crb[11])) begin
                    s_txrun = 1'b1;
                    if (!s_tde) begin s_sh = s_tx; ssi_tx_drv = !s_tsr; s_tde = 1'b1; end
                    else begin s_tue = 1'b1; s_sh = s_tx; ssi_tx_drv = 1'b1; end
                    ssi_txd = wfmt(s_sh, cra[14:13], crb[6]) >> 8;
                end else ssi_tx_drv = 1'b0;   // TE off, or network mode waiting for the next frame sync: three-stated slot
            end
            if (sp_rx) begin
                sp_rx = 1'b0;
                if (crb[13] && (s_rxrun || sp_rxf || !crb[11])) begin
                    s_rxrun = 1'b1;
                    if (s_rdf) s_roe = 1'b1;
                    else begin s_rx = wfmt(sp_rxd, cra[14:13], crb[6]); s_rdf = 1'b1; s_rfs = crb[11] ? sp_rxf : 1'b1; s_if0 = sp_if0; s_if1 = sp_if1; end
                end
            end
        end
    end endtask
    reg pd_ext, pd_dec; reg [23:0] pd_op, pd_x; reg [15:0] pd_pc; reg [1:0] pd_len;
    // pass 27 (timing): the repeat/take decision, the EL/FL word select and the decode operand select (pd_*) are
    // REGISTERED at the T0 edge (pre_sel, end of the icyc_last branch, from the same post-plan values the icyc_pre
    // edge reads; they only change on T0 edges). predecode at icyc_pre starts from these registers (the lc != 1
    // compare, the fan-out of p_shift and the word muxes leave the decode -> AGU path). Sim: the old function is
    // recomputed at icyc_pre and compared (P27 PRESEL MISMATCH -> ILL).
    reg p27_bad = 1'b0;
    reg q_rpt, q_shift, q_elv, q_elext, q_ellast, q_eliw, q_pdext, q_pddec; reg [23:0] q_elw, q_pdop, q_pdx; reg [15:0] q_ela, q_pdpc; reg [1:0] q_pdlen;
    // pass 99 (timing, same cycle): pre_sel built as late selects. The LC == 1 repeat term (rr, the deep one: memory data ->
    // REP/MOVE count -> lq) is the LAST select of the decode operand muxes, the K_TW select uses pz_tw (no fl_free), and
    // cy_cmp/cy_dead (plan_cycle) are not in the q_pd* cone at all: q_pd* are only read when p_take (q_rpt | q_shift), where
    // the old function gives exactly these values. q_rpt/q_shift/q_el* are unchanged functions. Sim: P27 (old function) and
    // P99 PZ (shadows) -> ILL.
    reg pz_tw, pz_cmp, pz_flv, pz_ab1, pz_ab2;
    task pre_sel; reg rr, tk, rd; begin
        rr = crep_lc(1'b0);                 // repeat again (LC != 1); pass 130
        tk = !cy_dead && pz_cmp;            // = !cy_dead && cy_cmp
        rd = c_redir && !pz_tw;             // redirect flushes FL (except an interrupt word)
`ifndef DSP56_SYN
        if (pz_tw !== (c_k == K_TW) || pz_cmp !== cy_cmp || (tk && !rr && pz_flv !== fl_v)) begin
            p27_bad = 1'b1; $display("P99 PZ MISMATCH t=%0t", $time); end
`endif
        q_rpt = tk && rr; q_shift = tk && !rr;
        if (q_shift) begin
            q_elv = pz_flv && (fl_iw || !rd); q_elext = pz_tw; q_ellast = !rd && fl_last; q_eliw = fl_iw && (pz_flv || !rd);
            q_elw = fl_w; q_ela = fl_a; q_el2w = fl_2w;
        end else begin q_elv = el_v; q_elw = el_w; q_ela = el_a; q_ellast = el_last; q_elext = el_ext; q_eliw = el_iw; q_el2w = el_2w; end
`ifndef DSP56_SYN
        if (q_elv && q_el2w !== op2w(q_elw)) begin p27_bad = 1'b1; $display("P41 OP2W MISMATCH t=%0t", $time); end
`endif
        // decode operand select (valid when q_rpt | q_shift): rr last
        q_pdext = pz_tw && !rr;
        q_pddec = rr ? el_v : (pz_flv && (fl_iw || !rd) && (pz_tw || !fl_2w));   // pass 41 B2: op2w carried with the word
        q_pdop  = rr ? el_w : (pz_tw ? c_op : fl_w);
        q_pdx   = (pz_tw && !rr) ? fl_w : 24'h0;
        q_pdpc  = rr ? el_a : (pz_tw ? c_pc : fl_a);
        q_pdlen = (pz_tw && !rr) ? 2'd2 : 2'd1;
    end endtask
    task predecode; begin
        p_rpt = q_rpt; p_shift = q_shift;
        p_elv = q_elv; p_elw = q_elw; p_ela = q_ela; p_ellast = q_ellast; p_elext = q_elext; p_eliw = q_eliw;
        p_take = p_shift | p_rpt;
`ifndef DSP56_SYN
        begin : p27chk reg o_rpt, o_shift, o_elv, o_elext, o_ellast, o_eliw; reg [23:0] o_elw; reg [15:0] o_ela;
            o_rpt = 1'b0; o_shift = 1'b0;
            if (!cy_dead && cy_cmp) begin if (c_rep && lc != 16'd1) o_rpt = 1'b1; else o_shift = 1'b1; end
            if (o_shift) begin
                if (c_redir && c_k != K_TW && fl_v && fl_iw) begin o_elv = 1'b1; o_elext = 1'b0; o_ellast = 1'b0; o_elw = fl_w; o_ela = fl_a; o_eliw = 1'b1; end
                else if (c_redir && c_k != K_TW) begin o_elv = 1'b0; o_elext = 1'b0; o_ellast = 1'b0; o_elw = fl_w; o_ela = fl_a; o_eliw = 1'b0; end
                else begin o_elv = fl_v; o_elw = fl_w; o_ela = fl_a; o_ellast = fl_last; o_elext = (c_k == K_TW); o_eliw = fl_iw; end
            end else begin o_elv = el_v; o_elw = el_w; o_ela = el_a; o_ellast = el_last; o_elext = el_ext; o_eliw = el_iw; end
            if ({o_rpt, o_shift, o_elv, o_elext, o_ellast, o_eliw, o_elw, o_ela} !== {q_rpt, q_shift, q_elv, q_elext, q_ellast, q_eliw, q_elw, q_ela}
                || ((o_rpt | o_shift) && q_pdext !== (o_elext && !o_rpt))
                || ((o_rpt | o_shift) && q_pddec !== (o_elv && ((o_elext && !o_rpt) || o_rpt || !op2w(o_elw))))
                || ((o_rpt | o_shift) && (o_elext && !o_rpt) && {q_pdop, q_pdx, q_pdpc} !== {c_op, o_elw, c_pc})
                || ((o_rpt | o_shift) && !(o_elext && !o_rpt) && {q_pdop, q_pdx, q_pdpc} !== {o_elw, 24'h0, o_ela})) begin
                p27_bad = 1'b1; $display("P27 PRESEL MISMATCH t=%0t", $time); end
        end
`endif
        ag_pre = 16'h0; ag_pre_h = 4'h0;   // pass 35: no latch on the AGU slot temp
        d_istart = 1'b0;
        if (p_take) begin
            d_twr = 1'b0;
            // pass 22: ONE decode instance (was two inlined copies): extension word of a 2-word instruction, or a
            // 1-word instruction / REP repeat. The K_TW opcode Icyc of a 2-word instruction does not decode.
            pd_ext = q_pdext; pd_dec = q_pddec;   // pass 27: registered at T0
            if (!p_elv) begin acc_clear; d_k = K_BUB; end
            else if (!pd_dec) begin
                acc_clear; d_k = K_TW; d_op = p_elw; d_pc = p_ela; d_len = 2'd2; d_twr = isredir2(p_elw);
                if ((p_elw[23:17] == 7'b0000101) && p_elw[15:14] != 2'b11 && p_elw[7]) begin   // Jbit memory operand
                    d_jb = 1;
                    if (p_elw[15:14] == 2'b01) begin ag_pre = agu_m(p_elw[13:8]); ag_pre_h = agu_mh(p_elw[13:8]); ea_calc(p_elw[13:8], 16'h0); ea_commit; if (ea_extra) d_dead = 1; end   // pass 13: A-11 Jbit 6+ea
                    else begin ea_addr = (p_elw[15:14] == 2'b00) ? {10'h0, p_elw[13:8]} : {10'h3FF, p_elw[13:8]}; ea_hf = hflags(ea_addr); end
                    acc_seth(0, p_elw[6] ? 2'd2 : 2'd1, ea_addr, ea_hf, 1'b1, 6'h00);
                end
                d_istart = 1'b1; d_dbgpc = p_ela; d_dbgop = p_elw;
            end
            if (pd_dec) begin
                pd_op = q_pdop; pd_x = q_pdx; pd_pc = q_pdpc; pd_len = q_pdlen;   // pass 27: registered at T0
                decode(pd_op, pd_x, pd_pc, pd_len);
                if (!pd_ext && !p_rpt) begin d_istart = 1'b1; d_dbgpc = p_ela; d_dbgop = p_elw; end
            end
        end
        d_iw = p_take & p_elv & p_eliw;
    end endtask
    task take; integer k; begin
        c_k = d_k; c_twr = d_twr; c_op = d_op; c_ext = d_ext; c_pc = d_pc; c_len = d_len; c_cond = d_cond; c_dead = d_dead; c_seq = d_seq; c_pmv = d_pmv;
        for (k = 0; k < 2; k = k + 1) begin
            c_av[k] = d_av[k]; c_aext[k] = d_aext[k]; c_awr[k] = d_awr[k]; c_done[k] = 1'b0; c_asp[k] = d_asp[k];
            c_aa[k] = d_aa[k]; c_awd[k] = d_awd[k]; c_ard[k] = 24'h0; c_adst[k] = d_adst[k];
            c_mvme = 1'b0;   // BLI-103 MOVEM early commit: cleared for every new instruction
            if (k == 0) begin ard0_e1 = 1'b0; ard0_e2 = 1'b0; ard0_m1 = 16'hFFFF; end   // pass 38: tracks c_ard[0] == 1
            c_asrcv[k] = d_asrcv[k]; c_asrc[k] = d_asrc[k];
        end
        c_rs0 = d_rs0; c_p1x = 1'b0;
        c_intdone = 1'b0; c_lmove = d_lmove; c_lcode = d_lcode; c_lset = d_lset; c_imm = d_imm; c_immdst = d_immdst;
        c_immv = d_immv; c_immv1 = (d_immv[15:0] == 16'd1); c_immv2 = (d_immv[15:0] == 16'd2); c_rr = d_rr; c_rrsrc = d_rrsrc; c_rrdst = d_rrdst; c_redir = d_redir; c_tgt = d_tgt;
        c_alu = d_alu; c_cnt = d_cnt; c_cnt_e1 = (d_cnt == 16'd1); c_lua = d_lua; c_bit = d_bit; c_bop = d_bop; c_bno = d_bno; c_jb = d_jb;
        c_ccv = d_ccv; c_cc = d_cc; c_jt = d_jt; c_jbv = d_jbv; c_iw = d_iw;
        // pass 26: +1 / fall-through formed here from the d_* registers (in parallel with the condition logic; at the
        // icyc_pre edge they lengthened the decode -> AGU path by a 16-LUT ripple)
        c_tgt_p1 = d_tgt + 16'd1; c_jt_p1 = d_jt + 16'd1; c_pcl = d_pc + {14'h0, d_len}; c_pcl_p1 = d_pc + {14'h0, d_len} + 16'd1; c_tsel = 2'd0;
    end endtask
    // T0 edge, after finish_cycle: the parts of decode that need the finishing instruction's results
    // pass 35 (area): ONE register read port for move slot 0 and the c_op[13:8] forms (Jbit register, DO/REP S):
    // they never occur together (sim check P35 RS0 -> ILL). c_rs0 = select registered with the decode.
    task late_fix; reg [23:0] v, v_op, v0; reg l, l_op, l0; integer k; begin
        c_tgtT = c_tgt; c_tgtN = c_tgt;   // pass 33: no condition -> both candidates = c_tgt from take
        c_tp1T = c_tgt_p1; c_tp1N = c_tgt_p1; c_tselT = c_tsel; c_tselN = c_tsel;
        for (k = 0; k < 2; k = k + 1) if (d_pv[k] && !rwmask[d_prn[k]]) r[d_prn[k]] = d_pr[k];   // move to Rn wins
        c_awd0[0] = c_awd[0]; c_awd0[1] = c_awd[1]; c_lfr = 1'b1; c_popL = 1'b0; c_repS = 1'b0;   // pass 45, 46
        rd24(c_rs0, v0, l0); v_op = v0; l_op = l0;   // pass 35: shared with slot 0 (was rd24(c_op[13:8]) + rd24(c_asrc[0]))
`ifndef DSP56_SYN
        begin : p35chk reg [23:0] tv; reg tl;
            rd24(c_op[13:8], tv, tl);
            if (((c_jbv && c_op[15:14] == 2'b11) || ((c_k == K_DO || c_k == K_REP) && c_op[19:16] == 4'h6 && c_op[15:14] == 2'b11 && !c_op[7]))
                && (c_asrcv[0] || {tv, tl} !== {v0, l0})) begin dbg_ill_t0 = 1'b1; $display("P35 RS0 MISMATCH op t=%0t", $time); end
            rd24(c_asrc[0], tv, tl);
            if (c_asrcv[0] && !(c_lmove && c_awr[0]) && {tv, tl} !== {v0, l0}) begin dbg_ill_t0 = 1'b1; $display("P35 RS0 MISMATCH src t=%0t", $time); end
        end
`endif
`ifndef DSP56_SYN
        // pass 41 D: data read of SSH/SSL right after a MOVE-type / bit-op write to SP (UM 8.1.2: illegal) -> ILL
        if (spd !== sp && ((((c_rs0 == 6'h3C || c_rs0 == 6'h3D) && ((c_asrcv[0] && !(c_lmove && c_awr[0])) || (c_jbv && c_op[15:14] == 2'b11)
              || ((c_k == K_DO || c_k == K_REP) && c_op[19:16] == 4'h6 && c_op[15:14] == 2'b11 && !c_op[7]))))
            || ((c_asrc[1] == 6'h3C || c_asrc[1] == 6'h3D) && c_asrcv[1] && !(c_lmove && c_awr[0])))) begin
            dbg_ill_t0 = 1'b1; $display("P41 SPD MISMATCH t=%0t", $time); end
`endif
        // pass 42 FIX (UM A-152 MOVEC, A-159 MOVEM, A-165 MOVEP, A-186 REP): SSH as the source of a memory move or of
        // REP S is read, then SP is post-decremented (the register-to-register form pops through rrq_*). Runs again for
        // every REP repetition of a MOVE from SSH. (Hatari: MOVEC/M/P pop; REP SSH does not = Hatari bug HQ13.)
        if (c_rs0 == 6'h3C && ((c_asrcv[0] && !(c_lmove && c_awr[0]))
            || (c_k == K_REP && c_op[19:16] == 4'h6 && c_op[15:14] == 2'b11 && !c_op[7]))) begin sp = sp - 4'd1; spd = spd - 4'd1; c_popL = 1'b1; end
        if (c_lmove && c_awr[0]) begin
            lim_flag = 0;
            case (c_lcode)
            3'd0: begin h24 = a[47:24]; l24 = a[23:0]; end
            3'd1: begin h24 = b[47:24]; l24 = b[23:0]; end
            3'd2: begin h24 = x1; l24 = x0; end
            3'd3: begin h24 = y1; l24 = y0; end
            3'd4: begin {h24, l24} = lim48(a); lim_flag = ext_used(a); end
            3'd5: begin {h24, l24} = lim48(b); lim_flag = ext_used(b); end
            3'd6: begin h24 = lim24(a); l24 = lim24(b); lim_flag = ext_used(a) | ext_used(b); end
            default: begin h24 = lim24(b); l24 = lim24(a); lim_flag = ext_used(a) | ext_used(b); end
            endcase
            c_awd0[0] = h24; c_awd0[1] = l24; c_lset = lim_flag;
        end else begin
            c_lset = 1'b0;
            if (c_asrcv[0]) begin c_awd0[0] = v0; c_lset = c_lset | l0; end   // pass 35: shared port
            if (c_asrcv[1]) begin rd24(c_asrc[1], v, l); c_awd0[1] = v; c_lset = c_lset | l; end
        end
        if (c_ccv) c_cond = cond(c_cc, sr[7:0]);
        if (c_jbv) begin
            if (c_op[15:14] == 2'b11) jb_val = v_op;
`ifndef DSP56_SYN
            if (jm !== (24'h1 << c_op[4:0]) || (c_op[15:14] != 2'b11 && jb_b !== jb_val[c_op[4:0]])) begin
                dbg_ill_t0 = 1'b1; $display("P32 JBIT MISMATCH t=%0t", $time); end
`endif
`ifndef DSP56_SYN
            if (c_op[15:14] == 2'b11 && (!jbr_tw || (cy_fexit ? jbr_x : cy_fdec ? jbr_d : jbr_n) !== |(v_op & jm) || cy_fdo)) begin
                dbg_ill_t0 = 1'b1; $display("P36 JBR MISMATCH t=%0t", $time); end
`endif
            jb_b = (c_op[15:14] == 2'b11) ? (cy_fexit ? jbr_x : cy_fdec ? jbr_d : jbr_n) : jb_b;   // pass 36 (was |(v_op & jm), pass 32)
            c_cond = c_op[5] ? jb_b : !jb_b;
            // pass 14 FIX: no CCR change (UM JCLR/JSET/JSCLR/JSSET: "The condition codes are not affected")
        end
        // pass 26: candidates precomputed (c_pcl = c_pc + len, +1 forms) -> only a mux after the condition
        // BLI-103 FIX: a 2-word conditional flow instruction (JScc/JSCLR/JSSET; UM p.8-6 allows them at LA-1) whose
        // extension word is AT LA and which is NOT taken. The LA fetch was the loop end (LC-1, refetch from SSH), so
        // the sequential successor is the loop start (SSH), not LA+1 (before: execution fell out of the loop with LF
        // still set and the DO entries left on the stack, so a later RTS returned to a stale address). On the final
        // pass the loop exited at that fetch (cy_fexit, LF/LA from the outer level) and LA+1 stays. The condition and
        // SSH are registered at the K_TW opcode Icyc's icyc_pre (timing, like pass 67 jlr); sim check B103 LSN -> ILL.
        c_lsn = 1'b0;
        if ((c_ccv || c_jbv) && c_len == 2'd2 && lsn_r && !cy_fexit) begin c_lsn = 1'b1; c_pcl = lsn_s; c_pcl_p1 = lsn_s1; end
`ifndef DSP56_SYN
        if ((c_ccv || c_jbv) && (c_lsn !== (c_len == 2'd2 && sr[15] && la == c_pc + 16'd1) || (c_lsn && lsn_s !== SSHC(splt)))) begin
            dbg_ill_t0 = 1'b1; $display("B103 LSN MISMATCH t=%0t", $time); end
`endif
`ifndef ELN_NO_LSN1
        // BLI-ELN 2: a ONE-word conditional flow instruction (Jcc/JScc) AT LA that is not taken. Its LA fetch was the loop
        // end (LC-1, next fetch = SSH), but a not-taken Jcc/JScc refills at LA+1 and would leave the loop: its sequential
        // successor is the loop start (SSH), as for the BLI-103 2-word case. On the final pass the loop exited at that fetch
        // (cy_fexit; LF/LA from the outer level) and LA+1 stays. Timing: the LA compare is registered at the icyc_pre edge
        // before the take (lsn1_r, from the pass 27 q_pdpc/q_pdlen registers) and SSH is the BLI-103 lsn_s/lsn_s1 register (SSHC(spl) at
        // the same edge), so only a 1-bit AND reaches c_pcl here. Sim check ELN LSN1 -> ILL.
        if (c_ccv && c_len == 2'd1 && lsn1_r && !cy_fexit) begin c_lsn = 1'b1; c_pcl = lsn_s; c_pcl_p1 = lsn_s1; end
`ifndef DSP56_SYN
        if (c_ccv && c_len == 2'd1 && !cy_fexit && ^{sr[15], la, c_pc} !== 1'bx && ((lsn1_r === 1'b1) !== (sr[15] && la == c_pc) || (lsn1_r === 1'b1 && lsn_s !== SSHC(splt)))) begin
            dbg_ill_t0 = 1'b1; $display("ELN LSN1 MISMATCH c_pc %h la %h sr15 %b r %b ssh %h lsn_s %h", c_pc, la, sr[15], lsn1_r, SSHC(splt), lsn_s); end
`endif
`endif
        if (c_ccv || c_jbv) begin c_tgt = c_cond ? c_jt : c_pcl; c_tgt_p1 = c_cond ? c_jt_p1 : c_pcl_p1; c_tsel = c_cond ? 2'd1 : 2'd2;
            c_tgtT = c_jt; c_tgtN = c_pcl; c_tp1T = c_jt_p1; c_tp1N = c_pcl_p1; c_tselT = 2'd1; c_tselN = 2'd2; end
        // pass 38 step 3 (timing): the +1 of the RTS/RTI target is formed in fdecide (m_fa + 1 when nf_p1x) instead of a
        // 16-bit ripple after the forwarded SSH read here. Synthesis leaves c_tgt_p1/c_tp1* stale for RTS/RTI (only read
        // through fa1T/N -> nf_fa1T/N, which fdecide ignores when nf_p1x); simulation keeps the old values for the checks
        // and compares fdecide's m_fa + 1 with them (P38 P1X MISMATCH -> ILL).
        if (c_k == K_RTS || c_k == K_RTI) begin stk_chk(spl);
`ifndef DSP56_SYN
            if (splt !== spl) begin dbg_ill_t0 = 1'b1; $display("P41 FDOT MISMATCH t=%0t", $time); end
`endif
            c_tgt = SSHC(splt); c_tsel = 2'd0; c_tgtT = SSHC(splt); c_tgtN = SSHC(splt);   // pass 41 C, E (splt)
            c_tselT = 2'd0; c_tselN = 2'd0; c_p1x = 1'b1;
`ifndef DSP56_SYN
            c_tgt_p1 = SSH(sp) + 16'd1; c_tp1T = SSH(sp) + 16'd1; c_tp1N = SSH(sp) + 16'd1;
`endif
        end
        if ((c_k == K_DO || c_k == K_REP) && c_op[19:16] == 4'h6 && c_op[15:14] == 2'b11 && !c_op[7]) begin   // register form only (pass 8 fix: DO/REP #n with n[7:6]=11 was read as DO S)
            // pass 38 step 4 (timing): DO S (2-word, taken after its K_TW opcode Icyc, which completes nothing) uses the
            // count registered at that Icyc's icyc_pre with the three loop-end candidates (like the pass-36 Jbit test);
            // REP S (1 word) keeps the read port. Sim check P38 DOS MISMATCH -> ILL.
            if (c_k == K_DO) begin
`ifndef DSP56_SYN
                if (!jbr_tw || cy_fdo || (cy_fexit ? dor_x : cy_fdec ? dor_d : dor_n) !== v_op[15:0]
                    || (cy_fexit ? dor_ex : cy_fdec ? dor_ed : dor_en) !== (v_op[15:0] == 16'd1)) begin
                    dbg_ill_t0 = 1'b1; $display("P38 DOS MISMATCH t=%0t", $time); end
`endif
                c_cnt = cy_fexit ? dor_x : cy_fdec ? dor_d : dor_n; c_cnt_e1 = cy_fexit ? dor_ex : cy_fdec ? dor_ed : dor_en;
            end else begin   // REP S: c_cnt_e1 not updated (only read for K_DO, eLC1)
                // pass 46 (timing): the count is read from the settled register file at the T2 edge (c_cntL, p45t2);
                // it is only used by complete at the Icyc's end. The T0 read stays in simulation as the reference.
                c_repS = 1'b1;
`ifndef DSP56_SYN
                c_cnt = v_op[15:0];
`endif
            end
        end
    end endtask

    // pass 28: next-fetch decision at the icyc_pre edge (inputs registered at the T0 edge, see plan_cycle)
    reg nf_rti, nf_rlf, nf_nd;   // pass 111: RTI flag + stacked LF (raw) + !f_doom for the loop-end test (fdecide)
    reg nf_fiv, nf_lf, nf_lc1, nf_do, nf_rsel, nf_cond, nf_fetchT, nf_fetchN; reg [1:0] nf_tselT, nf_tselN;
    reg [15:0] nf_sshx;   // pass 41 C (sim only)
    // pass 112 (timing): nf_ssh = loop start for the next fetch without the DO memory-count exit pop (cy_fdo), nf_sshp =
    // the same after that pop, nf_shp = the pop happened; fdecide selects (see plan_cycle)
    reg [15:0] nf_sshp; reg nf_shp; reg fdo_pop; reg [3:0] p112_a; reg [15:0] fd_ss;
    // pass 127 (timing): the loop start is read from the stack array at the icyc_pre edge instead of at the T0 edge.
    // T0 registers only the two read addresses (nf_sa = p112_a, nf_sap = p112_a - 2), the DO flag and c_pc + 2.
    reg [3:0] nf_sa, nf_sap; reg nf_sdo; reg [15:0] nf_sdv;
    reg icl_t0 /* synthesis syn_preserve = 1 */;   // pass 112: registered copies of icyc_last (see the T0 block)
    reg icl_t2 /* synthesis syn_preserve = 1 */;
    reg dbg_ill_p112 = 1'b0;
    reg [15:0] nf_ssh, nf_jt, nf_pcl, nf_fpc, nf_la, nf_iresT, nf_iresN, nf_faT, nf_faN, nf_fa1T, nf_fa1N, nf_tgtT, nf_tgtN;
    reg m_fetch; reg [1:0] m_tsel; reg [15:0] m_ires, m_fa, m_fa1, m_tgt;   // fdecide locals (selected by nf_cond)
    reg of_fdec, of_fexit, of_fdo; reg [15:0] of_fnext;
    // pass 28b: own always block (reads only the nf_* FLOP outputs; in the T0 block a same-edge blocking read made
    // synthesis build T0 cone -> cy_f* paths). icyc_pre is never a T0 edge, so no same-edge race in simulation.
    reg dbg_ill_p28; reg fd_eq, fd_lf; reg [15:0] fd_nx;
    always @(posedge clk) begin
        if (!reset_x_n) begin
            cy_fdec <= 1'b0; cy_fexit <= 1'b0; cy_fdo <= 1'b0; cy_fnext <= RESET_PC; cy_fnp1 <= RESET_PC + 16'd1; dbg_ill_p28 <= 1'b0;
        end else begin
`ifndef DSP56_SYN
          if (!t2_edge && (ard_pre0 !== memsel(rs0, ra0, pq0, xq0, yq0, xr0, yr0, oq0) || ard_pre1 !== memsel(rs1, ra1, pq1, xq1, yq1, xr1, yr1, oq1))
              && $time > 0 && qs0 !== 6'bx) begin
                dbg_ill_p28 <= 1'b1; $display("P28 MEMSEL MISMATCH t=%0t", $time); end
          if (!t2_edge && $time > 0 && qs0 !== 6'bx && (^ard_pre0[15:0] !== 1'bx) &&
              (e1p0 !== (ard_pre0[15:0] == 16'd1) || e2p0 !== (ard_pre0[15:0] == 16'd2))) begin
                dbg_ill_p28 <= 1'b1; $display("E12P0 MISMATCH t=%0t e1p0=%b e2p0=%b ard0=%h", $time, e1p0, e2p0, ard_pre0); end
`endif
          if (icyc_pre) begin
            m_fetch = nf_cond ? nf_fetchT : nf_fetchN; m_tsel = nf_cond ? nf_tselT : nf_tselN; m_ires = nf_cond ? nf_iresT : nf_iresN;
            m_fa = nf_cond ? nf_faT : nf_faN; m_fa1 = nf_p1x ? m_fa + 16'd1 : nf_cond ? nf_fa1T : nf_fa1N; m_tgt = nf_cond ? nf_tgtT : nf_tgtN;
`ifndef DSP56_SYN
            if (nf_p1x && m_fetch && !nf_fiv && m_fa1 !== (nf_cond ? nf_fa1T : nf_fa1N)) begin dbg_ill_p28 <= 1'b1; $display("P38 P1X MISMATCH t=%0t", $time); end   // (m_fa1 only used then)
`endif
            fd_lf = nf_rti ? (nf_rlf && nf_nd) : nf_lf;   // pass 111: flops only, one mux
            fd_eq = nf_rsel ? (m_tsel == 2'd1 ? (nf_jt == nf_la) : m_tsel == 2'd2 ? (nf_pcl == nf_la) : (m_tgt == nf_la)) : (nf_fpc == nf_la);
            // pass 127 (timing): ssh[] is written only on T0 edges (nonblocking, the T0 block) and icyc_pre is never a T0
            // edge, so ssh[] here already holds every write of the T0 edge that ran plan_cycle. The pass 112 value
            // (nf_ssh/nf_sshp, SSHC at T0: the control-port bypass) is kept in simulation only and checked below.
            fd_ss = nf_sdo ? nf_sdv : ssh[nf_shp ? nf_sap : nf_sa];
            fd_nx = !m_fetch ? m_fa : nf_fiv ? m_ires : (fd_lf && fd_eq && !nf_lc1) ? fd_ss : m_fa1;
`ifndef DSP56_SYN
            if (m_fetch && !nf_fiv && fd_lf && fd_eq && !nf_lc1 && fd_ss !== nf_sshx) begin dbg_ill_p28 <= 1'b1; $display("P41 STK MISMATCH essh t=%0t", $time); end
`endif
`ifndef DSP56_SYN
            if (m_fetch && !nf_fiv && fd_lf && fd_eq && !nf_lc1 && fd_ss !== (nf_shp ? nf_sshp : nf_ssh)) begin
                dbg_ill_p28 <= 1'b1; $display("P127 FDSS MISMATCH t=%0t", $time); end
            if (fd_nx !== (!m_fetch ? m_fa : nf_fiv ? m_ires : (fd_lf && fd_eq && !nf_lc1) ? (nf_shp ? nf_sshp : nf_ssh) : m_fa1)) begin
                dbg_ill_p28 <= 1'b1; $display("P127 FDNX MISMATCH t=%0t", $time); end
`endif
            cy_fnext <= fd_nx; cy_fnp1 <= fd_nx + 16'd1;
            cy_fdec  <= m_fetch && !nf_fiv && fd_lf && fd_eq && !nf_lc1;
            cy_fexit <= m_fetch && !nf_fiv && fd_lf && fd_eq && nf_lc1;
            cy_fdo   <= m_fetch && !nf_fiv && fd_lf && fd_eq && nf_do;   // memory count: decided at the end of the Icyc
`ifndef DSP56_SYN
            if ({fd_nx, m_fetch && !nf_fiv && fd_lf && fd_eq && !nf_lc1, m_fetch && !nf_fiv && fd_lf && fd_eq && nf_lc1,
                 m_fetch && !nf_fiv && fd_lf && fd_eq && nf_do} !== {of_fnext, of_fdec, of_fexit, of_fdo}) begin
                dbg_ill_p28 <= 1'b1; $display("P28 FNEXT MISMATCH t=%0t", $time); end
`endif
          end
        end
    end

    task plan_cycle; reg [3:0] npend; reg first_int; begin
        // ---- executing instruction for the next Icyc (decoded at the previous T2/TW edge)
        dbg_istart = 1'b0;
`ifndef DSP56_SYN
        if (p_take !== (shift | rpt) || (p_take && p_rpt !== rpt)) begin dbg_ill_t0 = 1'b1; $display("PREDECODE MISMATCH"); end
`endif
        if (shift || rpt) begin
            take; late_fix;
            dbg_istart = d_istart; if (d_istart) begin dbg_pc = d_dbgpc; dbg_op = d_dbgop; end
            if (!el_v) c_last = 1'b0; else if (el_ext && !rpt) c_last = c_last | el_last; else c_last = el_last;
            if (el_v && rep_arm && c_k != K_TW && c_k != K_BUB) begin c_rep = 1'b1; rep_arm = 1'b0; end
        end
        // ---- bus slots for the executing instruction
        cy_dead = 0; cy_int = 0; cy_cmp = 0; cy_pa = 0; cy_pa_idx = 0; pdata_int = 0; cy_hold = 0;
        // pass 7 WAIT (UM 8.4, Fig 8-15): core clocks stop until an unmasked interrupt is accepted (the interrupt
        // controller keeps running); then WAIT completes and ii1 takes the slot of the aborted n4 (return = WAIT+1).
        // No extra wake-up delay modelled (faster end; Fig 8-16 draws 5 Icyc when the interrupt was already pending).
        if (c_k == K_WAIT && ic_cnt == 2'd0 && ic_vf == 2'd0) cy_hold = 1'b1;
        // pass 7 STOP (UM 8.5, 6.4.3.3): entering clears IRQA/IRQB/NMI pending; oscillator off until IRQA is low
        // (or RESET); then the SD delay: OMR[6]=0 -> 65536 clocks (131072 T), OMR[6]=1 -> 6 clocks (Table A note 1
        // "six clock cycles"; p.6-13 says 16 T = 8 clocks: faster end taken) = 3 Icyc; then STOP completes.
        else if (c_k == K_STOP) begin
            if (stop_st == 2'd0) begin stop_st = 2'd1; edge_a = 1'b0; edge_b = 1'b0; pend_nmi = 1'b0; end
            if (stop_st == 2'd1 && !irqa_q) begin stop_st = 2'd2; stop_cnt = omr[6] ? 16'd3 : 16'd32768; end
            if (stop_st == 2'd2) begin stop_cnt = stop_cnt - 16'd1; if (stop_cnt == 16'd0) stop_st = 2'd3; end
            if (stop_st != 2'd3) cy_hold = 1'b1; else stop_st = 2'd0;
        end
        if (cy_hold) ;
        else if (c_dead != 2'd0) begin
            cy_dead = 1'b1;
            // pass 6: MOVEM to/from INTERNAL P does its P access in the last dead Icyc. FL is full then (no fetch is
            // lost), so the completing Icyc fetches normally and the next instruction has no 2-clock bubble.
            if (c_dead == 2'd1 && c_k == K_MOV && c_op[23:16] == 8'h07 && c_op[7] && c_av[0] && !c_aext[0] && !c_intdone) begin
                cy_int = 1'b1; pdata_int = 1'b1; end
        end
        else if (c_k == K_TW) begin
            cy_cmp = fl_v;
            if (c_jb && !c_done[0]) begin
                if (c_aext[0]) begin cy_pa = 1; cy_pa_idx = 0; end else cy_int = 1;
            end
        end
        else if (c_seq) begin
            if (!c_done[0]) begin
                if (c_aext[0]) begin cy_pa = 1; cy_pa_idx = 0; end else begin cy_int = 1; pdata_int = (c_asp[0] == 2'd0); end
            end else if (!c_done[1]) begin
                if (c_aext[1]) begin cy_pa = 1; cy_pa_idx = 1; end else begin cy_int = 1; pdata_int = (c_asp[1] == 2'd0); end
                cy_cmp = !c_pmv;
            end else cy_cmp = 1'b1;   // pass 14: P MOVEP completing Icyc (no access, normal fetch)
        end else begin
            npend = 0;
            // pass 24: unrolled (was a descending for loop); slot 0 last so it wins cy_pa_idx
            if (c_av[1] && c_aext[1] && !c_done[1]) begin npend = npend + 1; cy_pa = 1; cy_pa_idx = 1; end
            if (c_av[0] && c_aext[0] && !c_done[0]) begin npend = npend + 1; cy_pa = 1; cy_pa_idx = 0; end
            if (!c_intdone) begin
                cy_int = 1;
                for (i = 0; i < 2; i = i + 1) if (c_av[i] && !c_aext[i] && c_asp[i] == 2'd0) pdata_int = 1;
            end
            cy_cmp = (npend <= 1);
        end
        // pass 135 (timing): the plan above is kept for the WAIT/STOP side effects (cy_hold) and, in simulation, as the
        // reference; the values used are the take plan from the d_* registers (take copies them into c_*; late_fix writes
        // none of these fields) or the no-take plan registered at icyc_pre, selected last by the registered p_take
        // (= shift | rpt, PREDECODE check). Synthesis drops the old cone (all its outputs are overwritten here).
        if (!cy_hold) begin : p135sel reg [6:0] pf;
            pf = p_take ? p135_plan(d_k, d_op, d_dead, d_seq, d_pmv, d_jb, 1'b0, d_av[0], d_av[1], d_aext[0], d_aext[1],
                                    1'b0, 1'b0, d_asp[0], d_asp[1]) : pl_nt;
`ifndef DSP56_SYN
            if (reset_n === 1'b1 && {pf[6], pf[5], pf[3] ? fl_v : pf[4], pf[2], pf[1], pf[0]} !== {cy_dead, cy_int, cy_cmp, cy_pa, cy_pa_idx, pdata_int}) begin
                dbg_ill_t0 = 1'b1; $display("P135 PLAN MISMATCH t=%0t take=%b", $time, p_take); end
`endif
            cy_dead = pf[6]; cy_int = pf[5]; cy_cmp = pf[3] ? fl_v : pf[4]; cy_pa = pf[2]; cy_pa_idx = pf[1]; pdata_int = pf[0];
        end
        // ---- instruction fetch
        fl_free = !fl_v || (cy_cmp && !crep_lc(1'b0));   // pass 130
        rsel = cy_cmp && c_redir && c_k != K_TW;
        faddr = rsel ? c_tgt : fpc;
        faddr_p1 = rsel ? c_tgt_p1 : fpc_p1;   // pass 26: precomputed +1
        fa1T = rsel ? c_tp1T : fpc_p1; fa1N = rsel ? c_tp1N : fpc_p1;   // pass 33 step 2
`ifndef DSP56_SYN
        if (faddr_p1 !== faddr + 16'd1 || (lc_b - {14'h0, lc_s}) !== lc || (rt_b - {14'h0, rt_s}) !== rep_tmp) begin
            dbg_ill_t0 = 1'b1; $display("P25 TRACK MISMATCH"); end
`endif
        fint = (faddr < 16'd512);
        // pass 33: both candidates (fl_free, pdata_int, cy_pa do not depend on c_cond)
        faddrT = rsel ? c_tgtT : fpc; faddrN = rsel ? c_tgtN : fpc;
        // pass 141 (timing): RTS/RTI target (SSHC(splt)) internal-P flag from sshi (written with ssh) instead of a 16-bit
        // compare after the stack read mux; cur_w / cy_fetch / Port A see one 16:1 bit mux. Sim check P141 FINT -> ILL.
        p141_rts = rsel && (c_k == K_RTS || c_k == K_RTI);
        p141_ri = SSHCI(splt);
        fintT = p141_rts ? p141_ri : (faddrT < 16'd512); fintN = p141_rts ? p141_ri : (faddrN < 16'd512);
`ifndef DSP56_SYN
        if (reset_n === 1'b1 && (fintT !== (faddrT < 16'd512) || fintN !== (faddrN < 16'd512)) && ^{faddrT, faddrN} !== 1'bx) begin
            dbg_ill_t0 = 1'b1; $display("P141 FINT MISMATCH t=%0t", $time); end
`endif
        p134_fiT = fintT; p134_fiN = fintN;   // pass 134: pre-vector-override values
        fetchT = fl_free && (fintT ? !pdata_int : !cy_pa); fetchN = fl_free && (fintN ? !pdata_int : !cy_pa);
        iresT = faddrT; iresN = faddrN;
`ifndef DSP56_SYN
        if ((c_cond ? fetchT : fetchN) !== (fl_free && (fint ? !pdata_int : !cy_pa))) begin
            dbg_ill_t0 = 1'b1; $display("P33 FETCH MISMATCH t=%0t", $time); end
`endif
        cy_fetch = c_cond ? fetchT : fetchN;   // pass 33 step 2: = fl_free && (fint ? !pdata_int : !cy_pa)
        // ---- interrupt controller: 2 control cycles, then V and V+1 replace the next two fetches (UM Fig. 8-6);
        //      the fetch PC is not advanced while they are fetched (UM 8.2.6)
        cy_fiv = 1'b0; ires = faddr; as_ok = 1'b0;
        // pass 99 (timing): pre_sel inputs without the fl_free (LC == 1) term. Abort rule 1 (K_TW, FL empty) has fl_free = 1
        // by construction (!fl_v); abort rule 2 (FL word refetched) is only read by pre_sel on a shift, where fl_free = 1 too.
        pz_tw = (c_k == K_TW); pz_cmp = cy_cmp; pz_flv = fl_v; pz_ab1 = 1'b0; pz_ab2 = 1'b0;
`ifndef DSP56_SYN
        o_av = 1'b0; o_avec = 0; o_alvl = 0; o_asrc = 0;
`endif
        if (ic_cnt != 2'd0) begin ic_cnt = ic_cnt - 2'd1; if (ic_cnt == 2'd0) ic_vf = 2'd2; end
        else if (ic_vf == 2'd0) begin
            // interrupt words still in the pipe block arbitration. Pass 6: REP / the repeated instruction no longer block
            // ARBITRATION (and the 2 control cycles); only the vector fetch waits for them (below). UM 8.2.3 rule 2 (p.8-19):
            // a REP combination counts as two instructions whatever the repeat count - faster end, see PROGRESS.md.
            // pass 41 step A: snapshot only; ic_cnt = 2 / iv_* are applied at the start of the next T0 edge (ar_*)
            as_ok = !fl_iw && !el_iw && !c_iw;
            as_pa = ipr[2] ? edge_a : !irqa_q; as_pb = ipr[5] ? edge_b : !irqb_q; as_swi = pend_swi; as_nmi = pend_nmi;
            as_sitim = q_sitim; as_siidle = q_siidle; as_sitx = q_sitx; as_sirx = q_sirx; as_sirxe = q_sirxe;
            as_scirst = sci_rst; as_ssirst = ssi_rst; as_te = crb[14]; as_re = crb[15];
            as_tde = s_tde; as_tue = s_tue; as_rdf = s_rdf; as_roe = s_roe;
            as_hcr = hcr_v[2:0]; as_htde = htde; as_hrdf = hrdf_v; as_hcp = hcp; as_hv = hi_hv; as_ipr = ipr; as_msk = sr[9:8];
`ifndef DSP56_SYN
            arb;
            if (w_v && as_ok) begin o_av = 1'b1; o_avec = w_vec; o_alvl = w_lvl; o_asrc = w_src; end
`endif
        end
        // pass 134: early vector terms for the factored Port A enable (registers only, plus c_k before the abort rules)
        p134_vf = (ic_vf != 2'd0); p134_rep = (ic_vf == 2'd2 && c_k == K_REP);
        p134_vint = ((iv_vec + {15'h0, ic_vf == 2'd1}) < 16'd512);
        if (ic_vf != 2'd0) begin
            vaddr = iv_vec + {15'h0, ic_vf == 2'd1}; vint = (vaddr < 16'd512);
            pz_ab1 = (ic_vf == 2'd2) && pz_tw && !fl_v && (vint ? !pdata_int : !cy_pa);
            pz_ab2 = (ic_vf == 2'd2) && !pz_tw && c_k != K_REP && fl_v && !rep_arm && !rsel && (fl_2w || isflow1(fl_w)) && (vint ? !pdata_int : !cy_pa);
            // ii1 may not take the fetch slot of a repeated instruction: REP is executing (or its repeat runs), so
            // the vector fetch waits and the normal fetch goes ahead (UM 8.2.3: REP + repeated instruction not interruptable)
            // pass 7: the block is only while REP itself executes (its 2nd Icyc refetches the repeated word, iab072;
            // its 1st Icyc's word is flushed by that redirect). During the repeats there is no free fetch slot anyway;
            // on the final repeat the slot is free and ii1 may take it. So the vector fetch counts FETCH SLOTS (REP and
            // the repeated word = two slots = "two instructions", UM 8.2.3 rule 2) wherever the REP sits (b2b1_15..18).
            if (ic_vf == 2'd2 && c_k == K_REP) ;
            else if (fl_free && (vint ? !pdata_int : !cy_pa)) begin
                if (ic_vf == 2'd2) begin   // abort rules (UM 8.2.3): the word that would execute before ii1
                    if (c_k == K_TW && !fl_v) begin            // 2-word instruction whose 2nd word ii1 replaces
                        c_k = K_BUB; c_redir = 1'b0; c_av[0] = 1'b0; c_jb = 1'b0; cy_cmp = 1'b1; ires = c_pc; iresT = c_pc; iresN = c_pc;
                    end else if (fl_v && !rep_arm && c_k != K_TW && !rsel && (fl_2w || isflow1(fl_w))) begin   // pass 41 B2: fl_2w = op2w(fl_w)
`ifndef DSP56_SYN
                        if (fl_2w !== op2w(fl_w)) begin dbg_ill_t0 = 1'b1; $display("P41 FL2W MISMATCH t=%0t", $time); end
`endif   // never the repeated word
                        fl_v = 1'b0; ires = fl_a; iresT = fl_a; iresN = fl_a;   // refetched after the interrupt
                    end
                end
                iv_ret = c_cond ? iresT : iresN;   // pass 33: = ires
                cy_fetch = 1'b1; faddr = vaddr; fint = vint; cy_fiv = 1'b1;
                fetchT = 1'b1; fetchN = 1'b1; faddrT = vaddr; faddrN = vaddr; fintT = vint; fintN = vint;
                ic_vf = ic_vf - 2'd1;
                if (ic_vf == 2'd0) case (iv_src)   // pending flag cleared when the 2nd vector word is fetched
                    3'd0: pend_nmi = 1'b0; 3'd1: pend_swi = 1'b0; 3'd2: edge_a = 1'b0; 3'd3: edge_b = 1'b0;
                    3'd4: hc_ack_v = 1'b1; 4'd8: sci_iack_t = !sci_iack_t; 4'd9: sci_tack_t = !sci_tack_t; default: ; endcase
            end else begin cy_fetch = 1'b0; fetchT = 1'b0; fetchN = 1'b0; end
        end
        pz_tw = pz_tw && !pz_ab1; pz_cmp = pz_cmp || pz_ab1; pz_flv = pz_flv && !pz_ab2;   // pass 99
        // zero-overhead DO loop: decided when the word at LA is fetched (UM Sec. 7, open issue on LC timing)
`ifndef DSP56_SYN
        if (ard0_e1 !== (c_ard[0][15:0] == 16'd1) || ard0_e2 !== (c_ard[0][15:0] == 16'd2) || (c_k == K_DO && c_cnt_e1 !== (c_cnt == 16'd1))) begin dbg_ill_t0 = 1'b1; $display("P38 E1 MISMATCH t=%0t", $time); end
`endif
        // pass 38 step 2: eLC1 = (cnt_now(1) == 1) from the per-source compares (c_cnt / ard0_e1 / e1p0)
        if (cy_cmp && c_k == K_DO) begin eLF = 1'b1; eLA = c_ext[15:0]; eLC = cnt_now(1);
            eLC1 = (!c_av[0] || c_k == K_TW) ? c_cnt_e1 : c_done[0] ? ard0_e1 : e1p0; eSSH = c_pc + 16'd2; end
        // pass 109/110: RTI fetches its target in the Icyc that pops PC:SR, before SR is restored. If the target is
        // LA, the loop-end decision must use the LF of the SR being restored (stacked SSL), not the ISR's SR (LF=0 after the
        // long-interrupt JSR). Before: LA ran once without the loop test, the next RTS popped the DO's PC:SR -> PC $0000.
        // pass 111 (timing): eLF/nf_lf stay sr[15] as before P110; the stacked LF goes to its own flop nf_rlf (from
        // SSLC(splt), splt == spl for RTI, sim check P41 FDOT) with the flag nf_rti, and fdecide picks between the two flops.
        // Same value as P110 (sim check P111 RTILF -> ILL, P28 FNEXT against the P110 reference eLFr).
        else begin eLF = sr[15]; eLA = la;
`ifndef DSP56_SYN
                   p109_ssl = SSLC(spl);
`endif
                   eLC = (rep_arm || c_rep) ? rep_tmp : lc; eLC1 = (rep_arm || c_rep) ? lceq1(rt_b, rt_s) : lcq(1'b0);
            // pass 54: RTS/RTI fetch their target in the Icyc that pops the stack; if the target is LA, the loop start is the
            // entry under the return address (before: the return address itself -> LA ran twice, LC counted twice)
            eSSH = (c_k == K_RTS || c_k == K_RTI) ? SSHC(spl - 4'd1) : SSHC(spl); end   // pass 41 C: eSSH from the control view
`ifndef DSP56_SYN
        if (eLC1 !== (eLC == 16'd1)) begin dbg_ill_t0 = 1'b1; $display("P25 ELC MISMATCH"); end
`endif
        // pass 26: loop-end address compare per candidate (parallel to the condition), then a mux
        fa_eq = rsel ? (c_tsel == 2'd1 ? (c_jt == eLA) : c_tsel == 2'd2 ? (c_pcl == eLA) : (c_tgt == eLA)) : (fpc == eLA);
`ifndef DSP56_SYN
        if (cy_fetch && !cy_fiv && fa_eq !== (faddr == eLA)) begin dbg_ill_t0 = 1'b1; $display("P26 FAEQ MISMATCH"); end
        if (rsel && (c_tgt_p1 !== c_tgt + 16'd1 || (c_tsel == 2'd1 && c_tgt !== c_jt) || (c_tsel == 2'd2 && c_tgt !== (c_lsn ? lsn_s : c_pc + {14'h0, c_len})))) begin
            dbg_ill_t0 = 1'b1; $display("P26 TGT MISMATCH"); end
`endif
        // pass 28 (timing): the next-fetch decision (cy_fnext/cy_fdec/cy_fexit/cy_fdo) is only read by finish_cycle at the
        // NEXT T0 edge, so it is taken at the icyc_pre edge (fdecide) from inputs snapshotted here (nf_*). The loop-end
        // compares (fa_eq) move with it. icyc_pre comes exactly once per Icyc (rcnt == cur_w) and never on a T0 edge.
        // pass 31 (timing): cy_faddr loaded every T0 edge (all readers - fl_a, the DO-exit ff_next, fw_pre - only use it when
        // cy_fetch was set), so the fetch-enable cone (fl_free/fl_v/LC compare/memory data) leaves the cy_faddr D input.
        cy_faddr = c_cond ? faddrT : faddrN;   // pass 33: = faddr
        cy_fext = c_cond ? (fetchT && !fintT) : (fetchN && !fintN);   // = cy_fetch && !fint
        // pass 54 FIX (TOS Dsp_LoadProg stage-1 loader hang): a word fetched in the shadow of a pipeline refill (the
        // refilling instruction is in its K_TW opcode Icyc, still executing, or is the next 1-word instruction in FL) is
        // flushed before it executes. If that word is at LA it must not count as the loop end (LC-1 / exit / refetch
        // from SSH): only the LA word that executes does (UM 7.5.4; Hatari decrements when LA executes). Before, every
        // poll of JCLR #0,X:HSR,* at LA-2 ate one LC count (DO R1 with 152 words exited after ~10), and JSR / JMP / REP
        // at LA-1 counted LA twice. The flushed fetch continues sequentially (its successor is flushed as well).
        // BLI-103 FIX 2: in the K_TW opcode Icyc the fetch is normally the word after the extension (flushed by the refill),
        // but when the extension fetch itself slipped into this Icyc (port A busy one Icyc earlier, e.g. an external
        // parallel-move write just before), the fetch IS the instruction's own extension word: it executes and must count
        // as the loop end when it is at LA (2-word JScc/JSR/JSCLR/JSSET at LA-1). Before, that LA fetch was treated as
        // flushed, LC was never decremented and the BLI-103 loop-start redirect looped for ever (Hmmm edge stepper).
        // BLI-103 fix 2d (timing): "the fetch is the instruction's own extension word" (fpc == c_pc + 1) is the same as
        // "no word waiting in FL" (!fl_v) in the K_TW opcode Icyc (the ext word was not fetched ahead): one flop-level bit
        // instead of a 16-bit adder + compare in the f_doom -> nf_lf -> LC cone (fix 2 as a compare: clk32_core -6.96 ns).
`ifndef DSP56_SYN
        if (c_k == K_TW && c_twr && reset_n && $time > 0 && (fpc == c_pc + 16'd1) !== !fl_v) begin dbg_ill_t0 = 1'b1; $display("F2D OWNEXT MISMATCH t=%0t fpc=%h cpc=%h flv=%b", $time, fpc, c_pc, fl_v); end
`endif
        f_doom = (c_k == K_TW) ? (c_twr && fl_v) : c_redir ? !cy_cmp : (fl_v && !fl_2w && isflow1(fl_w));
        nf_fiv = cy_fiv; nf_lf = eLF && !f_doom; nf_lc1 = eLC1; nf_cond = c_cond;
        // pass 112 (timing): eSSH took SSHC at spl, and spl includes the DO memory-count exit pop decided from the word just
        // read (cy_fdo: pa_rdata -> ard0_e1 -> loop_pop -> spl -> 16:1 stack read -> nf_ssh, the worst clk32 path). splt is
        // spl without that pop (pass 41 E), so spl = splt - 2 * fdo_pop. Both candidates are read at splt-based addresses
        // (no memory data in the address) and registered with the 1-bit pop flag; fdecide selects. Same value as eSSH on
        // every T0 edge (sim check P112 ESSH -> ILL), same edge, no clock change.
        p112_a = splt - ((c_k == K_RTS || c_k == K_RTI) ? 4'd1 : 4'd0);
        // pass 127 (timing): only the addresses and the DO value are registered here; fdecide reads ssh[] (see there).
        nf_sa = p112_a; nf_sap = p112_a - 4'd2; nf_sdo = (cy_cmp && c_k == K_DO); nf_sdv = c_pc + 16'd2;
        nf_shp = fdo_pop;
`ifndef DSP56_SYN
        nf_ssh = (cy_cmp && c_k == K_DO) ? c_pc + 16'd2 : SSHC(p112_a);          // pass 112 values, sim only (P127 check)
        nf_sshp = (cy_cmp && c_k == K_DO) ? c_pc + 16'd2 : SSHC(p112_a - 4'd2);
        if ((nf_shp ? nf_sshp : nf_ssh) !== eSSH || spl !== splt - (fdo_pop ? 4'd2 : 4'd0)) begin
            dbg_ill_t0 = 1'b1; $display("P112 ESSH MISMATCH t=%0t", $time); end
`endif
        nf_rti = (c_k == K_RTI); p111_ssl = SSLC(splt); nf_rlf = p111_ssl[15]; nf_nd = !f_doom;   // pass 111 (P111b: f_doom in its own flop)
`ifndef DSP56_SYN
        eLFr = (c_k == K_RTI) ? p109_ssl[15] : eLF;   // pass 111: the P110 eLF
        if (c_k == K_RTI && (splt !== spl || p111_ssl[15] !== p109_ssl[15])) begin dbg_ill_t0 = 1'b1; $display("P111 RTILF MISMATCH t=%0t", $time); end
        if ((nf_rti ? (nf_rlf && nf_nd) : nf_lf) !== (eLFr && !f_doom)) begin dbg_ill_t0 = 1'b1; $display("P111 NFLF MISMATCH t=%0t", $time); end
`endif
`ifndef DSP56_SYN
        nf_sshx = (cy_cmp && c_k == K_DO) ? eSSH : (c_k == K_RTS || c_k == K_RTI) ? SSH(sp - 4'd1) : SSH(sp);   // pass 41 C: exact view, checked in fdecide when used
`endif
        nf_fetchT = fetchT; nf_fetchN = fetchN; nf_iresT = iresT; nf_iresN = iresN;
        nf_faT = faddrT; nf_faN = faddrN; nf_fa1T = fa1T; nf_fa1N = fa1N; nf_do = cy_cmp && c_k == K_DO && c_av[0] && c_k != K_TW;
        nf_rsel = rsel; nf_p1x = rsel && c_p1x; nf_tselT = c_tselT; nf_tselN = c_tselN; nf_jt = c_jt; nf_pcl = c_pcl; nf_tgtT = c_tgtT; nf_tgtN = c_tgtN;
        nf_fpc = fpc; nf_la = eLA;
`ifdef FTRACE
        if (reset_n) $display("FT t=%0t k=%0d cpc=%h cmp=%b redir=%b rsel=%b fetch=%b fa=%h fiv=%b flv=%b fla=%h flw=%h LF=%b LA=%h lc=%h faeq=%b doom=%b", $time, c_k, c_pc, cy_cmp, c_redir, rsel, cy_fetch, faddr, cy_fiv, fl_v, fl_a, fl_w, eLFr, eLA, lc, fa_eq, f_doom);
`endif
`ifndef DSP56_SYN
        if ((c_cond ? {fetchT, iresT, faddrT, fa1T, c_tselT, c_tgtT, c_tp1T} : {fetchN, iresN, faddrN, fa1N, c_tselN, c_tgtN, c_tp1N})
            !== {cy_fetch, ires, faddr, faddr_p1, c_tsel, c_tgt, c_tgt_p1}) begin
            dbg_ill_t0 = 1'b1; $display("P33 NFPAIR MISMATCH t=%0t", $time); end
`endif
`ifndef DSP56_SYN
        // old T0 decision, kept for the sim check in fdecide (P28 FNEXT MISMATCH -> ILL)
        of_fdec = 0; of_fexit = 0; of_fdo = 0;
        if (cy_fetch) begin
            if (cy_fiv) of_fnext = ires;
            else if (eLFr && !f_doom && fa_eq) begin   // pass 111: P110 reference
                of_fdo = cy_cmp && c_k == K_DO && c_av[0] && c_k != K_TW;
                if (!eLC1) begin of_fnext = eSSH; of_fdec = 1; end
                else begin of_fnext = faddr_p1; of_fexit = 1; end
            end else of_fnext = faddr_p1;
        end else of_fnext = faddr;
`endif
        // ---- Port A for this Icyc (registered at the T0 edge = pin timing of T0)
        // pass 33: Port A built for both fetch candidates, c_cond selects last
        if (cy_pa) acc_wd0 = (c_seq && cy_pa_idx == 1) ? (c_bit ? bitmod(c_ard[0], c_bop, c_bno) : c_ard[0]) : c_awd0[cy_pa_idx];   // pass 45: T0 reference (sim)
        paT = pa_sel(fetchT, fintT, faddrT); paN = pa_sel(fetchN, fintN, faddrN);
`ifndef DSP56_SYN
        if ((c_cond ? paT : paN) !== pa_sel(cy_fetch, fint, faddr) || cy_faddr !== faddr || cy_fext !== (cy_fetch && !fint)
            || (cy_fiv && iv_ret !== ires) || (c_cond ? c_tgtT : c_tgtN) !== c_tgt
            || (c_cond ? fetchT : fetchN) !== cy_fetch) begin
            dbg_ill_t0 = 1'b1; $display("P33 PARTGT MISMATCH t=%0t", $time); end
`endif
`ifndef DSP56_SYN
        // pass 134 check: the old acc_wr (hold when no access) equals the new one whenever there is an access
        p134_wr = cy_pa ? c_awr[cy_pa_idx] : (cy_fetch && !fint) ? 1'b0 : acc_wr;
`endif
        // pass 134 (timing): the held Port A fields (acc_sp, pa_a, pa_xy; acc_v) take their enable from a factored form of
        // "external fetch, no data slot" instead of the per-candidate fetch/fint after the vector override (the abort-rule
        // and override muxes left that cone). With !cy_pa: no vector word pending -> fl_free && !fint (selected by c_cond,
        // last); vector word pending -> taken && !vint = fl_free && !vint && !(REP blocks ii1) (taken with !vint and !cy_pa
        // needs only fl_free; a not-taken vint case is internal anyway). Same tuple (sim check P134 PA -> ILL).
        p134_x = fl_free && (p134_vf ? (!p134_vint && !p134_rep) : !(c_cond ? p134_fiT : p134_fiN));
        p134_old = {acc_v, acc_sp, pa_a, acc_wr, pa_xy, pa_ps_n, pa_ds_n, cur_w};
        {acc_v, acc_sp, pa_a, acc_wr, pa_xy, pa_ps_n, pa_ds_n, cur_w} = c_cond ? paT : paN;
`ifndef DSP56_SYN
        if (acc_v && acc_wr !== p134_wr) begin dbg_ill_t0 = 1'b1; $display("P134 ACCWR MISMATCH t=%0t", $time); end
        if ({acc_v, acc_sp, pa_a, pa_xy} !== {cy_pa || p134_x,
                cy_pa ? c_asp[cy_pa_idx] : p134_x ? 2'd0 : p134_old[25:24],
                cy_pa ? c_aa[cy_pa_idx] : p134_x ? (c_cond ? faddrT : faddrN) : p134_old[23:8],
                cy_pa ? (c_asp[cy_pa_idx] != 2'd2) : p134_x ? 1'b1 : p134_old[6]}) begin
            dbg_ill_t0 = 1'b1; $display("P134 PA MISMATCH t=%0t", $time); end
`endif
        acc_v  = cy_pa || p134_x;
        acc_sp = cy_pa ? c_asp[cy_pa_idx] : p134_x ? 2'd0 : p134_old[25:24];
        pa_a   = cy_pa ? c_aa[cy_pa_idx] : p134_x ? (c_cond ? faddrT : faddrN) : p134_old[23:8];
        pa_xy  = cy_pa ? (c_asp[cy_pa_idx] != 2'd2) : p134_x ? 1'b1 : p134_old[6];
        // pass 50 (timing): cur_w formed apart from the tuple: the Port A slot wait count (plan registers) and the
        // P-fetch wait count are ready early; only "external fetch" (fetch && !fint per candidate) and c_cond arrive late,
        // so they feed the last two levels (was: late fetch -> v -> sp mux -> bcr field mux -> c_cond). Same value
        // (sim check P50 CURW -> ILL).
        begin : p50w reg [1:0] s50; reg [3:0] w50;
            s50 = c_asp[cy_pa_idx];
            w50 = (s50 == 2'd0) ? bcr[7:4] : (s50 == 2'd1) ? bcr[15:12] : bcr[11:8];
`ifndef DSP56_SYN
            if (cur_w !== (cy_pa ? w50 : ((c_cond ? (fetchT && !fintT) : (fetchN && !fintN)) ? bcr[7:4] : 4'd0))) begin
                dbg_ill_t0 = 1'b1; $display("P50 CURW MISMATCH t=%0t", $time); end
`endif
            cur_w = cy_pa ? w50 : ((c_cond ? (fetchT && !fintT) : (fetchN && !fintN)) ? bcr[7:4] : 4'd0);
        end
    end endtask

    // pass 23: data ALU / MAC (synthesis step 5)
    // pass 25 (timing): the ALU/MAC result is REGISTERED at the icyc_pre edge (last T2/TW rising edge). All its inputs
    // (c_alu, A, B, X0..Y1, SR) only change on T0 edges, so the registered result equals the old combinational one at the
    // T0 edge; complete() now reads a register (the 56-bit add/round/limit leaves the T0 cone). The product is formed
    // combinationally from X0..Y1 for this (T0 -> icyc_pre = at least one full clock: multiplier + ALU).
    // pass 26: operand muxes, then ONE multiplier (8 products in the case gave 4 MULT27X36)
    reg signed [23:0] mc1, mc2; wire signed [47:0] mp_c = mc1 * mc2;
    always @* case (c_alu[6:4])
        3'd0: begin mc1 = x0; mc2 = x0; end 3'd1: begin mc1 = y0; mc2 = y0; end
        3'd2: begin mc1 = x1; mc2 = x0; end 3'd3: begin mc1 = y1; mc2 = y0; end
        3'd4: begin mc1 = x0; mc2 = y1; end 3'd5: begin mc1 = y0; mc2 = x0; end
        3'd6: begin mc1 = x1; mc2 = y0; end default: begin mc1 = y1; mc2 = x1; end
    endcase
    wire [55:0] u_alu_rc; wire u_alu_wec, u_alu_illc; wire [7:0] u_alu_ccrc;
    dsp56_alu u_alu (.op(c_alu), .a(a), .b(b), .x0(x0), .x1(x1), .y0(y0), .y1(y1), .sr(sr), .mp_r(mp_c),
                     .alu_r(u_alu_rc), .alu_we(u_alu_wec), .ccr(u_alu_ccrc), .ill(u_alu_illc));
    reg [55:0] u_alu_r; reg u_alu_we, u_alu_ill; reg [7:0] u_alu_ccr;
    // pass 27: register-to-register move source (rd24 as a function of the T0-stable state), registered at icyc_pre
    function [24:0] rd24f; input [5:0] c; begin
        rd24f = 25'h0;
        case (c)
        6'h04: rd24f[23:0] = x0; 6'h05: rd24f[23:0] = x1; 6'h06: rd24f[23:0] = y0; 6'h07: rd24f[23:0] = y1;
        6'h08: rd24f[23:0] = a[23:0]; 6'h09: rd24f[23:0] = b[23:0];
        6'h0A: rd24f[23:0] = {{16{a[55]}}, a[55:48]}; 6'h0B: rd24f[23:0] = {{16{b[55]}}, b[55:48]};
        6'h0C: rd24f[23:0] = a[47:24]; 6'h0D: rd24f[23:0] = b[47:24];
        6'h0E: rd24f = {ext_used(a), lim24(a)};
        6'h0F: rd24f = {ext_used(b), lim24(b)};
        6'h39: rd24f[23:0] = {8'h0, sr}; 6'h3A: rd24f[23:0] = {16'h0, omr}; 6'h3B: rd24f[23:0] = {20'h0, sp};
        6'h3C: rd24f[23:0] = {8'h0, SSH(sp)}; 6'h3D: rd24f[23:0] = {8'h0, SSL(sp)}; 6'h3E: rd24f[23:0] = {8'h0, la}; 6'h3F: rd24f[23:0] = {8'h0, lc};
        default: begin
            if (c[5:3] == 3'b010) rd24f[23:0] = {8'h0, r[c[2:0]]};
            else if (c[5:3] == 3'b011) rd24f[23:0] = {8'h0, n[c[2:0]]};
            else if (c[5:3] == 3'b100) rd24f[23:0] = {8'h0, m[c[2:0]]};
        end
        endcase end endfunction
    reg [23:0] rr_v; reg rr_l;
    // pass 38 step 6: stack effect of the register-to-register move, precomputed at icyc_pre (see complete)
    reg rrq_stk, rrq_shw, rrq_slw, rrq_spw; reg [3:0] rrq_sp;
    // pass 135 (timing): plan of the NEXT T0 for the no-take case (p_take = 0: the instruction keeps executing; then
    // finish_cycle only does c_dead - 1 (cy_dead), c_done[] (int_acc under cy_int, then cy_pa), c_intdone = 1 (cy_int); no
    // take/late_fix/complete). All inputs only change on T0 edges and icyc_pre is never a T0 edge, so this equals the plan
    // the T0 edge would form from c_* (sim check P135 PLAN at T0).
    reg [6:0] pl_nt;
    always @(posedge clk) if (icyc_pre) begin : p135pre reg dn0, dn1, brk;
        // finish_cycle order: int_acc(0), int_acc(1) (cy_int; one sequential access per Icyc), then the Port A slot (cy_pa)
        dn0 = c_done[0]; dn1 = c_done[1]; brk = 1'b0;
        if (cy_int) begin
            if (c_av[0] && !c_aext[0] && !dn0) begin dn0 = 1'b1; brk = c_seq; end
            if (c_av[1] && !c_aext[1] && !dn1 && !brk && (!c_seq || dn0)) dn1 = 1'b1;
        end
        if (!cy_dead && cy_pa) begin if (cy_pa_idx) dn1 = 1'b1; else dn0 = 1'b1; end
        pl_nt <= p135_plan(c_k, c_op, cy_dead ? c_dead - 2'd1 : c_dead, c_seq, c_pmv, c_jb, c_intdone || cy_int,
                           c_av[0], c_av[1], c_aext[0], c_aext[1], dn0, dn1, c_asp[0], c_asp[1]);
    end
    always @(posedge clk) if (icyc_pre) begin : rrpre
        reg [3:0] t; reg [24:0] f; f = rd24f(c_rrsrc);
        t = sp; if (c_rrsrc == 6'h3C) t = t - 4'd1;
        rrq_spd <= (c_rrdst == 6'h3C) ? t + 4'd1 : t;   // pass 41 D: without the SP write
        if (c_rrdst == 6'h3B) t = f[3:0]; else if (c_rrdst == 6'h3C) t = t + 4'd1;
        rrq_sp <= t; rrq_stk <= (c_rrsrc == 6'h3C || c_rrdst == 6'h3B || c_rrdst == 6'h3C || c_rrdst == 6'h3D);
        rrq_shw <= (c_rrdst == 6'h3C); rrq_slw <= (c_rrdst == 6'h3D); rrq_spw <= (c_rrdst == 6'h3B);
    end
    always @(posedge clk) if (icyc_pre) begin : rrv48 reg [24:0] f; f = rd24f(c_rrsrc); {rr_l, rr_v} <= f; rr_v1 <= (f[15:0] == 16'd1); rr_v2 <= (f[15:0] == 16'd2); end   // pass 48
    reg [23:0] rr_bm; reg [24:0] rr_f;   // (not a continuous assign: iverilog would only re-evaluate rd24f on c_rrsrc changes)
    always @(posedge clk) if (icyc_pre) begin rr_f = rd24f(c_rrsrc); begin : bm48 reg [23:0] bm; bm = bitmod(rr_f[23:0], c_bop, c_bno); rr_bm <= bm; rr_bm1 <= (bm[15:0] == 16'd1); rr_bm2 <= (bm[15:0] == 16'd2); end rr_cb <= rr_f[c_bno]; end   // pass 29 step 2a, pass 41 B1
    // pass 36 (timing): register-form Jbit (JCLR/JSET/JSCLR/JSSET #n,S,xxxx) bit test registered at icyc_pre of the
    // instruction's K_TW opcode Icyc (a 2-word instruction always has one; it never completes anything, so the only
    // register changes on the edge that takes the decoded Jbit are the DO-loop end actions decided at icyc_pre:
    // cy_fdec (LC-1) and cy_fexit (loop_pop: SR LF, SP-2, LA, LC). The three candidate bits are formed here and
    // late_fix selects with cy_fdec/cy_fexit (cy_fdo is 0 after a K_TW plan). The complete() write -> register read ->
    // bit test -> c_cond chain leaves the T0 cone. Sim check P36 JBR MISMATCH -> ILL.
    // pass 67 (timing): JSR-long-at-LA-1 return select, registered at icyc_pre of the JSR's executing Icyc (sr, la,
    // c_pc, c_len and the stack only change on T0 edges). Sim check P67 JLR MISMATCH -> ILL.
`ifndef ELN_NO_JLR1
    // BLI-ELN (Electric Night): a 1-word JSR/JScc AT LA (DO X:$10,p:$BC with JSR p:$EE at LA; DO A,p:$C4 with JSR p:$C6).
    // The LA fetch was the loop end (LC-1, PC := SSH), so the stacked return address is the loop start, as in the pass 67
    // 2-word case; on the final pass the loop exited at that fetch (LF/LA from the outer level) and LA+1 stays. Before,
    // the JSR stacked LA+1: the loop ran one pass and fell out with LF set and its DO entries left on the stack.
    always @(posedge clk) if (icyc_pre) begin jlr_v <= sr[15] && (c_len == 2'd2 ? la == c_pc + 16'd1 : la == c_pc); jlr_s <= SSHC(spl); end
`else
    always @(posedge clk) if (icyc_pre) begin jlr_v <= sr[15] && c_len == 2'd2 && la == c_pc + 16'd1; jlr_s <= SSHC(spl); end
`endif
`ifndef ELN_NO_LSN1
    always @(posedge clk) if (icyc_pre) lsn1_r <= sr[15] && !q_pdext && q_pdlen == 2'd1 && la == q_pdpc;   // BLI-ELN 2 (pass 27 operand of the next take)
`endif
    always @(posedge clk) if (icyc_pre) begin lsn_r <= sr[15] && c_len == 2'd2 && la == c_pc + 16'd1; lsn_s <= SSHC(spl); lsn_s1 <= SSHC(spl) + 16'd1; end   // BLI-103
    reg jbr_n, jbr_d, jbr_x, jbr_tw; reg [15:0] dor_n, dor_d, dor_x; reg dor_en, dor_ed, dor_ex;
    always @(posedge clk) if (icyc_pre) begin : jbpre
        reg [24:0] f; reg [23:0] vn, vd, vx, mk; reg [15:0] t1, t2, t3; reg [3:0] s1, s2;
        mk = 24'h1 << c_op[4:0];
        f = rd24f(c_op[13:8]); vn = f[23:0];
        s1 = sp - 4'd1; s2 = sp - 4'd2; t1 = SSL(sp); t2 = SSH(s1); t3 = SSL(s1);
        vd = (c_op[13:8] == 6'h3F && !(rep_arm || c_rep)) ? {8'h0, lc - 16'd1} : vn;
        case (c_op[13:8])
        6'h39: vx = {8'h0, t1[15], sr[14:0]};
        6'h3B: vx = {20'h0, s2};
        6'h3C: vx = {8'h0, SSH(s2)};
        6'h3D: vx = {8'h0, SSL(s2)};
        6'h3E: vx = {8'h0, t2};
        6'h3F: vx = (rep_arm || c_rep) ? vn : {8'h0, t3};
        default: vx = vn;
        endcase
        jbr_n <= |(vn & mk); jbr_d <= |(vd & mk); jbr_x <= |(vx & mk);
        dor_n <= vn[15:0]; dor_d <= vd[15:0]; dor_x <= vx[15:0];   // pass 38 step 4: DO S count candidates
        dor_en <= (vn[15:0] == 16'd1); dor_ed <= (vd[15:0] == 16'd1); dor_ex <= (vx[15:0] == 16'd1);
        jbr_tw <= (c_k == K_TW);
    end
    // pass 32 step 1: DIV step result registered at icyc_pre (was a 56-bit carry chain in the T0 cone)
    reg [55:0] dv_r, dv_t; reg dv_v; reg [23:0] dv_s;
    always @(posedge clk) if (icyc_pre) begin
        case (c_op[5:4]) 2'd0: dv_s = x0; 2'd1: dv_s = y0; 2'd2: dv_s = x1; default: dv_s = y1; endcase
        dv_t = c_op[3] ? b : a;
        dv_v <= dv_t[55] ^ dv_t[54];
        dv_r <= (dv_t[55] ^ dv_s[23]) ? {dv_t[54:0], sr[0]} + sx24(dv_s) : {dv_t[54:0], sr[0]} - sx24(dv_s);
    end
    always @(posedge clk) if (icyc_pre) begin u_alu_r <= u_alu_rc; u_alu_we <= u_alu_wec; u_alu_ccr <= u_alu_ccrc; u_alu_ill <= u_alu_illc; end
`ifndef DSP56_SYN
    // sim check: the registered result equals the old ALU on the T2-registered product at every T0 edge
    // (pass 43: u_alu_chk = dsp56_alu_ref, the pre-restructure ALU; alu_r compared only when alu_we, as the core uses it)
    wire [55:0] chk_r; wire chk_we, chk_ill; wire [7:0] chk_ccr;
    dsp56_alu_ref u_alu_chk (.op(c_alu), .a(a), .b(b), .x0(x0), .x1(x1), .y0(y0), .y1(y1), .sr(sr), .mp_r(mp_r),
                     .alu_r(chk_r), .alu_we(chk_we), .ccr(chk_ccr), .ill(chk_ill));
    // (checked in complete(): mismatch -> $display + ILL, so the fuzz reports it)
`endif
    // ================================================================== multiplier (pass 2, timing closure)
    // x0..y1 and c_alu only change on the T0 edge, so the operands are already final at the T2 edge (the first
    // rising edge after T0, present in every Icyc). The 24x24 product is registered there (Gowin MULT 27x36 style,
    // one clock T2 -> T0 for the 56-bit add/round in complete()). Behaviour is identical to the old combinational
    // multiply at the T0 edge; no clock count changes.
    always @(posedge clk) begin
        t2_edge <= reset_x_n & icl_t2;                // next rising edge is the T2 edge (pass 112: icl_t2 = icyc_last)
        if (!reset_x_n) ar_v <= 1'b0;
        else if (t2_edge) begin arb_s; ar_v <= as_ok & aw_v; ar_vec <= aw_vec; ar_lvl <= aw_lvl; ar_src <= aw_src; end   // pass 41 step A
        if (t2_edge) begin
            case (c_alu[6:4])
            3'd0: begin ms1 = x0; ms2 = x0; end 3'd1: begin ms1 = y0; ms2 = y0; end
            3'd2: begin ms1 = x1; ms2 = x0; end 3'd3: begin ms1 = y1; ms2 = y0; end
            3'd4: begin ms1 = x0; ms2 = y1; end 3'd5: begin ms1 = y0; ms2 = x0; end
            3'd6: begin ms1 = x1; ms2 = y0; end default: begin ms1 = y1; ms2 = x1; end
            endcase
            mp_r <= ms1 * ms2;
            jm <= 24'h1 << c_op[4:0];   // pass 32 step 2
            // internal memory reads of this Icyc, synchronous at the T2 edge (BSRAM style: address registered at
            // T0, data out at T2). Memory and the planned addresses only change on the T0 edge, so these equal
            // what the old combinational read saw at the next T0 edge (checked in simulation below).
            fsel <= (omr[1:0] == 2'b01 && cy_faddr < 16'd32); fb <= bootrom(cy_faddr[4:0]); fq <= pram[cy_faddr[8:0]][23:0];   // mode 1: boot ROM at P:$0000
            rs0 <= c_asp[0]; ra0 <= c_aa[0]; rs1 <= c_asp[1]; ra1 <= c_aa[1];
            qs0 <= msel1h(c_asp[0], c_aa[0]); qs1 <= msel1h(c_asp[1], c_aa[1]);   // pass 28 step 3
            pq0_r <= pram[c_aa[0][8:0]]; xq0_r <= xram[c_aa[0][7:0]]; yq0_r <= yram[c_aa[0][7:0]]; xr0 <= xrom[c_aa[0][7:0]]; yr0 <= yrom[c_aa[0][7:0]];
            pq1 <= pram[c_aa[1][8:0]][23:0]; xq1 <= xram[c_aa[1][7:0]][23:0]; yq1 <= yram[c_aa[1][7:0]][23:0]; xr1 <= xrom[c_aa[1][7:0]]; yr1 <= yrom[c_aa[1][7:0]];
            memrd_io(c_aa[0], mtmp); oq0 <= mtmp; oq0_e1 <= (mtmp[15:0] == 16'd1); oq0_e2 <= (mtmp[15:0] == 16'd2);   // pass 43: DO-exit cut
            memrd_io(c_aa[1], mtmp); oq1 <= mtmp;
        end
    end
    // ================================================================== decode block (pass 22, synthesis)
    // predecode/decode moved out of the T0 process into their own block: d_*/p_*/pd_*/ea_* are now driven only here.
    // Everything predecode reads changes only on T0 edges (see predecode), so the combinational result just before the
    // T0 edge equals what the old registered predecode computed at the last T2/TW edge. take uses d_* only when
    // shift|rpt (= p_take, checked in plan_cycle), so the defaults for p_take = 0 are don't-care. Synthesis: always @*.
    // Simulation: evaluated at every falling clk edge (state changes on rising edges only; an Icyc has >= 1 falling edge
    // before its T0), which avoids relying on @* sensitivity through tasks.
    // pass 25 (timing): decode is REGISTERED at the icyc_pre edge (last T2/TW rising edge of the Icyc) - the pass-3
    // scheme in its own block. Its inputs only change on T0 (icyc_last) edges and icyc_pre is never an icyc_last edge,
    // so d_*/p_* at the T0 edge equal the old combinational value; decode leaves the T0 timing cone (full clock to T0).
    reg dbg_ill_t0, dec_ill; reg dbg_ill_p45; assign dbg_illegal = dbg_ill_t0 | dec_ill | dbg_ill_p28 | dbg_ill_p45 | dbg_ill_p112;
    // pass 45 (timing): memory-move write data (c_awdL, used by the internal write at the Icyc's end) and the Port A write
    // data (acc_wd) are formed at the FIRST rising edge after T0 (the T2 edge, t2e) from the register file, which only
    // changes on T0 edges (complete + late_fix already applied). Before, late_fix read the source at the T0 edge itself, so
    // the whole complete -> register write -> 24:1 read mux chain sat in one clock (acc_wd / c_awd[0] 27-28 levels).
    // SSH as a memory-move source has been popped by late_fix -> read at spd + 1. Port A: acc_wd now changes at the T2
    // edge of a write Icyc only (held to the next write), dsp56_porta drives pa_d_out from it directly (data out from T2;
    // Falcon ext RAM writes at the next T0 edge). The T0 values (c_awd0 / acc_wd0) are kept for the sim check below.
    function [23:0] rd24L; input [5:0] c; input [3:0] spx; reg [24:0] f; begin
        f = rd24f(c);
        if (c == 6'h3C) rd24L = {8'h0, SSH(spx)}; else if (c == 6'h3D) rd24L = {8'h0, SSL(spx)}; else rd24L = f[23:0];
    end endfunction
    always @(posedge clk) begin : p45t2 reg [23:0] h, l; reg [3:0] sx;
        if (!reset_x_n) begin acc_wd <= 24'h0; dbg_ill_p45 <= 1'b0; c_awdL[0] <= 24'h0; c_awdL[1] <= 24'h0; c_cntL <= 16'h0; end
        else if (t2e) begin
            sx = spd + {3'b0, c_popL};
            if (c_lfr) begin
                if (c_lmove && c_awr[0]) begin
                    case (c_lcode)
                    3'd0: begin h = a[47:24]; l = a[23:0]; end
                    3'd1: begin h = b[47:24]; l = b[23:0]; end
                    3'd2: begin h = x1; l = x0; end
                    3'd3: begin h = y1; l = y0; end
                    3'd4: {h, l} = lim48(a);
                    3'd5: {h, l} = lim48(b);
                    3'd6: begin h = lim24(a); l = lim24(b); end
                    default: begin h = lim24(b); l = lim24(a); end
                    endcase
                end else begin
                    h = c_asrcv[0] ? rd24L(c_rs0, sx) : c_awd[0];
                    l = c_asrcv[1] ? rd24L(c_asrc[1], sx) : c_awd[1];
                end
            end else begin h = c_awdL[0]; l = c_awdL[1]; end
            c_awdL[0] <= h; c_awdL[1] <= l;
            if (c_lfr && c_repS) begin : p46c reg [23:0] cv; cv = rd24L(c_rs0, sx); c_cntL <= cv[15:0]; end   // pass 46: REP S count (SSH: pre-pop, spd + c_popL)
            if (cy_pa && acc_v && acc_wr) acc_wd <= (c_seq && cy_pa_idx == 1) ? (c_bit ? bitmod(c_ard[0], c_bop, c_bno) : c_ard[0])
                                                  : (cy_pa_idx ? l : h);
`ifndef DSP56_SYN
            if (c_lfr && c_repS && (rd24L(c_rs0, sx) & 24'h00FFFF) !== {8'h0, c_cnt}) begin
                dbg_ill_p45 <= 1'b1; $display("P46 CNT MISMATCH t=%0t", $time); end
            if (c_lfr && ({h, l} !== {c_awd0[0], c_awd0[1]})) begin
                dbg_ill_p45 <= 1'b1; $display("P45 AWD MISMATCH t=%0t %h %h / %h %h", $time, h, l, c_awd0[0], c_awd0[1]); end
            if (cy_pa && acc_v && acc_wr && (((c_seq && cy_pa_idx == 1) ? (c_bit ? bitmod(c_ard[0], c_bop, c_bno) : c_ard[0]) : (cy_pa_idx ? l : h)) !== acc_wd0)) begin
                dbg_ill_p45 <= 1'b1; $display("P45 ACCWD MISMATCH t=%0t", $time); end
`endif
        end
    end

    always @(posedge clk) if (!reset_x_n) dec_ill <= 1'b0; else if (icyc_pre) begin
        acc_clear; d_k = K_BUB; d_op = 24'h0; d_ext = 24'h0; d_pc = 16'h0; d_len = 2'd0; d_last = 1'b0; d_rep = 1'b0;
        d_istart = 1'b0; d_dbgpc = 16'h0; d_dbgop = 24'h0; d_iw = 1'b0; d_twr = 1'b0;   // pass 54 (Gowin EX2000: d_twr only in the decode block)
        p_take = 1'b0; p_rpt = 1'b0; p_shift = 1'b0; pd_ext = 1'b0; pd_dec = 1'b0; pd_op = 24'h0; pd_x = 24'h0; pd_pc = 16'h0; pd_len = 2'd0;
        p_elv = 1'b0; p_elext = 1'b0; p_ellast = 1'b0; p_elw = 24'h0; p_ela = 16'h0; p_eliw = 1'b0;
        ea_addr = 16'h0; ea_hf = 4'h0; ag_pre_h = 4'h0; ea_newr = 16'h0; ea_rn = 3'd0; ea_upd = 1'b0; ea_abs = 1'b0; ea_imm = 1'b0; ea_extra = 1'b0; ea_bad = 1'b0;
        predecode;
        d_rs0 = d_asrcv[0] ? d_asrc[0] : d_op[13:8];   // pass 35: shared register read port select
        if (p_take && pd_dec && d_k == K_ILL) dec_ill <= 1'b1;
`ifndef DSP56_SYN
        if (p27_bad || p31_bad || agu_bad) dec_ill <= 1'b1;
`endif   // was checked in the T0 block at the icyc_pre edge
    end
    // ================================================================== clocked process (T0 edge)
    // pass 112 (timing, fan-out): icyc_last (rcnt == cur_w + 1, a compare driving ~800 loads) as registered copies.
    // cur_w only changes on T0 edges and in reset, and rcnt then restarts at 0, so icyc_last is 0 on the edge after a
    // T0 edge or a reset edge; otherwise rcnt + 1 == cur_w + 1 <=> rcnt == cur_w (= icyc_pre). Hence
    // icyc_last(next edge) = reset_n && icyc_pre (icyc_pre and icyc_last never coincide). Sim check P112 ICL -> ILL.
    always @(posedge clk) begin icl_t0 <= reset_t0_n & icyc_pre; icl_t2 <= reset_x_n & icyc_pre; end
`ifndef DSP56_SYN
    always @(posedge clk) if (reset_n === 1'b1 && (icyc_last === 1'b0 || icyc_last === 1'b1)) begin
        if (icl_t0 !== icyc_last || icl_t2 !== icyc_last) begin dbg_ill_p112 <= 1'b1; $display("P112 ICL MISMATCH t=%0t", $time); end
        if (reset_t0_n !== reset_n || reset_x_n !== reset_n) begin dbg_ill_p112 <= 1'b1; $display("P112 RST MISMATCH t=%0t", $time); end
    end
`endif
    always @(posedge clk) begin
        t2e <= 1'b0;   // pass 45: 1 on the edge after a T0 edge (set in the icyc_last branch)
        if (!reset_t0_n) pbc0_seen <= 1'b0;
        if (!reset_t0_n) begin
            x0 = 0; x1 = 0; y0 = 0; y1 = 0; a = 0; b = 0;
            for (i = 0; i < 8; i = i + 1) begin r[i] = 0; n[i] = 0; m[i] = 16'hFFFF; mk[i] = 16'hFFFF; mq[i] = 16'h0000; ml[i] = 1'b1; mr[i] = 1'b0; end
            hcr_v = 0; hrdf_v = 0; htde = 1; hcp = 0; hsf0 = 0; hsf1 = 0; hrx = 0; htx = 0; hi_rx_d_v = 0;
            hi_tx_take_v = 0; hi_rx_load_v = 0; hi_init_ack_v = 0; swrst_v = 0; hi_swrst = 0;
            cra = 0; crb = 0; pcc = 0; pcddr = 0; pcd = 0; s_rdf = 0; s_tde = 1; s_roe = 0; s_tue = 0; s_rfs = 0; s_tfs = 0;
            s_tsr = 0; s_txrun = 0; s_rxrun = 0; s_srtue = 0; s_srroe = 0; pc4p_v = 0; s_rx = 0; s_tx = 0; s_sh = 0;
            sci_scr = 0; sci_sccr = 0; sci_stx_t = 0; sci_stx_a = 0; sci_ssr_t = 0; sci_srx_t = 0; sci_iack_t = 0; sci_tack_t = 0; sci_stx_d = 0;
            q_sssr = 8'h03; q_ssrx = 0; q_sirx = 0; q_sirxe = 0; q_sitx = 0; q_siidle = 0; q_sitim = 0; q_rwuc = 0; sci_srxr = 0; sci_stxw = 0;
            sp_tx = 0; sp_txf = 0; sp_rx = 0; sp_rxf = 0; sp_rxd = 0; sp_if0 = 0; sp_if1 = 0; s_if0 = 0; s_if1 = 0; sp_pin = 0; w_txhit = 0; ssi_txd = 0; ssi_tx_drv = 0; ssi_pc5 = 0; ssi_pc4p = 0; hi_ireset = 0;
            sh_we = 0; sl_we = 0; shc_we = 0; slc_we = 0; shc_wa = 0; slc_wa = 0; shc_wd = 0; slc_wd = 0; spl = 0; splt = 0; spd = 0; pio_we = 0; pio_pbc = 0; pio_pbddr = 0; pio_pcc = 0; pio_pcddr = 0; pio_pcd = 0;
            pio_cra = 0; pio_crb = 0; pio_scr = 0; pio_sccr = 0; fl_iw = 0; el_iw = 0; c_iw = 0; c_tsel = 0; c_tgt_p1 = 0; c_jt_p1 = 0; c_pcl = 0; c_pcl_p1 = 0; hc_ack_v = 0; cy_fiv = 0;
            irqa_q = irqa_n; irqb_q = irqb_n; nmi_q = nmi_n; edge_a = 0;   // no edge from mode pins held low through reset
            edge_b = 0; pend_nmi = 0; pend_swi = 0;
            as_ok = 0;
`ifndef DSP56_SYN
            o_av = 0;
`endif
            ic_cnt = 0; ic_vf = 0; iv_vec = 0; iv_ret = 0; iv_lvl = 0; iv_src = 0; sh_wa = 0; sl_wa = 0; sh_wd = 0; sl_wd = 0;
            sr = 16'h0300; omr = {6'h0, modb, moda}; sp = 0; la = 0; lc = 0; bcr = 16'hFFFF; ipr = 0;   // OMR MB:MA = mode pins while in reset (UM 3.2.4)
            el_v = 0; el_ext = 0; el_last = 0; fl_v = 0; fl_last = 0; fl_2w = 0; el_2w = 0; c_twr = 0; fpc = RESET_PC; rep_arm = 0; rep_tmp = 0; stop_st = 0; stop_cnt = 0;
            take; c_repS = 0; c_tgtT = c_tgt; c_tgtN = c_tgt; c_rep = 0; c_last = 0; rwmask = 0;   // pass 22: d_* = K_BUB bubble from the decode block while reset
            cy_dead = 0; cy_int = 0; cy_cmp = 1; cy_pa = 0; cy_pa_idx = 0; cy_fetch = 0; cy_fext = 0;
            cy_faddr = 0;   // pass 28b: cy_fnext/cy_fnp1/cy_fdec/cy_fexit/cy_fdo reset in their own block
            nf_fetchT = 0; nf_fetchN = 0; nf_p1x = 0; nf_fiv = 0; nf_lf = 0; nf_rti = 0; nf_rlf = 0; nf_nd = 0; nf_lc1 = 0; nf_do = 0; nf_rsel = 0; nf_tselT = 0; nf_tselN = 0;   // pass 28: fdecide -> same as above
            nf_faT = RESET_PC; nf_faN = RESET_PC; nf_cond = 0;
            nf_iresT = 0; nf_iresN = 0; nf_ssh = 0; nf_sshp = 0; nf_shp = 0; nf_sa = 0; nf_sap = 0; nf_sdo = 0; nf_sdv = 0; fdo_pop = 0; p112_a = 0; nf_fa1T = 0; nf_fa1N = 0; nf_jt = 0; nf_pcl = 0; nf_tgtT = 0; nf_tgtN = 0; nf_fpc = 0; nf_la = 0;
            c_tgtT = c_tgt; c_tgtN = c_tgt; c_tp1T = c_tgt_p1; c_tp1N = c_tgt_p1; c_tselT = c_tsel; c_tselN = c_tsel;
`ifndef DSP56_SYN
            of_fdec = 0; of_fexit = 0; of_fdo = 0; of_fnext = RESET_PC;
`endif
            acc_v = 0; acc_sp = 0; acc_wr = 0; acc_wd0 = 0; pa_a = 0; pa_ps_n = 1; pa_ds_n = 1; pa_xy = 1;
            cur_w = 0; dbg_istart = 0; dbg_pc = 0; dbg_op = 0; dbg_ill_t0 = 0;
            pz_tw = (c_k == K_TW); pz_cmp = cy_cmp; pz_flv = fl_v;   // pass 99
            pre_sel;   // pass 27: decode operand select for the first Icyc after reset
        end else begin
            // external interrupt pins, sampled on every rising edge (UM: synchronised in "up to three T cycles";
            // fast end: one sample stage, falling edge seen at the next edge)
            if (irqa_q && !irqa_n) edge_a = 1'b1;
            if (irqb_q && !irqb_n) edge_b = 1'b1;
            if (nmi_q && !nmi_n) pend_nmi = 1'b1;
            irqa_q = irqa_n; irqb_q = irqb_n; nmi_q = nmi_n;
            hc_ack_v = 1'b0; swrst_v = 1'b0; hi_tx_take_v = 1'b0; hi_rx_load_v = 1'b0; hi_init_ack_v = 1'b0; pc4p_v = 1'b0;
            if (ssi_tx_ev) begin sp_tx = 1'b1; sp_txf = ssi_tx_fr; end            // slot events, applied at the next T0
            if (ssi_rx_ev) begin sp_rx = 1'b1; sp_rxf = ssi_rx_fr; sp_rxd = {ssi_rx_d, 8'h0}; sp_if0 = 0; sp_if1 = 0; end
            // pass 16: pin-engine events are applied at once, before this edge's Icyc accesses (the engine loaded its shift
            // register from the same pre-edge state), so a TX write on this edge counts for the next slot
            // Status/RX side applied at the Icyc's T0 edge like the slot link (internal reads are sampled at the T2 edge,
            // so applying mid-Icyc would split a read). The pin engine has already loaded its shift register from the
            // state at the event; a TX/TSR write on the applying edge is re-ordered after the slot start below.
            if (ssi_ptx_ev) begin sp_tx = 1'b1; sp_txf = ssi_ptx_fr; sp_pin = 1'b1; end
            if (ssi_prx_ev) begin sp_rx = 1'b1; sp_rxf = ssi_prx_fr; sp_rxd = ssi_prx_d; sp_if0 = ssi_pif0; sp_if1 = ssi_pif1; end
        if (icl_t0) begin   // pass 112: registered copy of icyc_last
            sh_we = 1'b0; sl_we = 1'b0; shc_we = 1'b0; slc_we = 1'b0; spl = sp; splt = sp; spd = sp; fdo_pop = 1'b0;   // pass 41 C, D, E, 112
            c_lfr = 1'b0; t2e <= 1'b1;   // pass 45 (set here, not from icyc_last in p45t2: cur_w -> icyc_last same-edge race in sim)
            q_tde = s_tde; q_tsr = s_tsr; q_tx = s_tx; q_tue = s_tue; q_srtue = s_srtue; w_txhit = 1'b0;
            pw_e = 1'b0; xw_e = 1'b0; yw_e = 1'b0; mw_dup = 1'b0; pio_we = 1'b0;
            lc_b = lc; lq = lqv(lc); lq_np = lqv(lc); lc_s = 2'd0; rt_b = rep_tmp; rt_s = 2'd0; lcw = 1'b0; lc_wr_ard0 = 1'b0; lc_wr_other = 1'b0; lc_from_rt = 1'b0; lc_pre_adst = lc;   // pass 25: count trackers (see lceq1)
            // pass 41 step A: arbitration result of the previous T0 edge (as the old code left it in ic_cnt/iv_*)
`ifndef DSP56_SYN
            if (ar_v !== o_av || (ar_v && {ar_vec, ar_lvl, ar_src} !== {o_avec, o_alvl, o_asrc})) begin
                dbg_ill_t0 = 1'b1; $display("P41 ARB MISMATCH t=%0t", $time); end
`endif
            if (ar_v) begin ic_cnt = 2'd2; iv_vec = ar_vec; iv_lvl = ar_lvl; iv_src = ar_src; end
            finish_cycle;
            // pass 17: SCI state for the next Icyc, sampled after this Icyc's accesses (the T2 pre-read must see the same
            // value as the access). An SRX read / STX write in this Icyc is reflected at once (the SCI module sees the toggle
            // one clk later), so a polling loop or an interrupt cannot act on the stale flag.
            q_sssr = sci_ssr; q_ssrx = sci_srx; q_sirx = sci_irx; q_sirxe = sci_irxe; q_sitx = sci_itx; q_siidle = sci_iidle; q_sitim = sci_itim;
            if (sci_srxr) begin q_sssr[2] = 1'b0; q_sirx = 1'b0; q_sirxe = 1'b0; end
            if (sci_stxw) begin q_sssr[1:0] = 2'b00; q_sitx = 1'b0; end
            sci_srxr = 1'b0; sci_stxw = 1'b0;
            if (sci_rwuc_t != q_rwuc) begin q_rwuc = sci_rwuc_t; sci_scr[6] = 1'b0; end   // SCI wakeup clears RWU
            if (sp_pin && sp_tx && w_txhit) begin   // pass 16: the engine loaded the pre-write TX: slot start first, then the write
                s_tde = q_tde; s_tsr = q_tsr; s_tx = q_tx; s_tue = q_tue; s_srtue = q_srtue;
                ssi_slots;
                if (w_txa0) s_tx = w_txv; s_tsr = !w_txa0; s_tde = 1'b0; if (s_srtue) begin s_tue = 1'b0; s_srtue = 1'b0; end
            end else
            ssi_slots;          // after this Icyc's DSP accesses, before arbitration (fast end)
            sp_pin = 1'b0;
            plan_cycle;
            pre_sel;   // pass 27
            if (stop_st != 2'd0 || hi_ir) begin hrdf_v = 1'b0; htde = 1'b1; end   // pass 19: HI individual reset = STOP (UM 8.5) or PBC bit 0 = 0 (UM 10.2.2.5 IR, Table 10-1)
            // host interface transfers at the T0 edge (after this Icyc's DSP accesses)
            hcp = hi_hc & !hc_ack_v & (stop_st == 2'd0) & !hi_ir; hsf0 = hi_hf0; hsf1 = hi_hf1;
            if (hi_init_tx | hi_init_rx) begin if (hi_init_tx) hrdf_v = 1'b0; if (hi_init_rx) htde = 1'b1; hi_init_ack_v = 1'b1; end
            else if (stop_st == 2'd0 && !swrst_v && !hi_ir) begin   // pass 18: no HI transfer in the RESET Icyc (host side resets next clk)
                if (hi_txf && !hrdf_v) begin hrx = hi_txd; hrdf_v = 1'b1; hi_tx_take_v = 1'b1; end
                if (!htde && hi_rxe) begin hi_rx_d_v = htx; htde = 1'b1; hi_rx_load_v = 1'b1; end
            end
            if (mv_go) case (mv_dst[5:3])   // BLI-103 MOVEM internal-P early commit (see finish_cycle); same writes as wr24
            3'b010: r[mv_dst[2:0]] = mv_val;
            3'b011: n[mv_dst[2:0]] = mv_val;
            default: begin m[mv_dst[2:0]] = mv_val; mk[mv_dst[2:0]] = smear(mv_val); mq[mv_dst[2:0]] = mv_val + 16'd1;
                ml[mv_dst[2:0]] = (mv_val == 16'hFFFF) || mv_val[15]; mr[mv_dst[2:0]] = (mv_val == 16'h0000); end
            endcase
            if (sh_we) begin ssh[sh_wa] <= sh_wd; sshi[sh_wa] <= (sh_wd < 16'd512); end      // the stack's single write port (pass 41 C: move or control, never both)
            else if (shc_we) begin ssh[shc_wa] <= shc_wd; sshi[shc_wa] <= (shc_wd < 16'd512); end   // pass 141: sshi written with ssh
            if (pw_e) pram[pw_a] <= {pw_d[15:0] == 16'd2, pw_d[15:0] == 16'd1, pw_d};        // pass 22 + timing cleanup pass 2
            if (xw_e) xram[xw_a] <= {xw_d[15:0] == 16'd2, xw_d[15:0] == 16'd1, xw_d};
            if (yw_e) yram[yw_a] <= {yw_d[15:0] == 16'd2, yw_d[15:0] == 16'd1, yw_d};
            if (pio_we) pio[pio_wa] <= pio_wd;
`ifndef DSP56_SYN
            if (mw_dup) begin dbg_ill_t0 = 1'b1; $display("TWO WRITES TO ONE INTERNAL RAM IN ONE EDGE"); end
`endif
            if (sl_we) begin ssl[sl_wa] <= sl_wd; sslq[sl_wa] <= lqv(sl_wd); end   // pass 129: sslq written with ssl
            else if (slc_we) begin ssl[slc_wa] <= slc_wd; sslq[slc_wa] <= lqv(slc_wd); end
        end   // pass 25: K_ILL flag now set in the decode block (dec_ill), same edge
        // pass 28b: next-fetch decision at icyc_pre in its own always block (see fdecide block)   // pass 22: decode is combinational (below); flag as before at the last T2/TW edge
        end
        hi_tx_take <= hi_tx_take_v; hi_rx_load <= hi_rx_load_v; hi_init_ack <= hi_init_ack_v; hi_rx_d <= hi_rx_d_v;
        hcr <= hcr_v; hrdf <= hrdf_v; hc_ack <= hc_ack_v;
        hi_swrst <= swrst_v; hi_ireset <= reset_t0_n && (stop_st != 2'd0 || hi_ir); if (pio_pbc[0] === 1'b1) pbc0_seen <= 1'b1; ssi_pc5 <= !pcc[5] && pcddr[5] && pcd[5]; ssi_pc4p <= pc4p_v;
    end
endmodule
`default_nettype wire
