`timescale 1ns/1ps
// fpu68882_core.v - MC68882 execution core: microcoded sequencer + shared 67-bit datapath
//
// FalconFPGA fpu68882 (first-go MC68882 model). SPDX-License-Identifier: GPL-3.0-or-later
//
// Structure
//   * microcode ROM (fpu68882_urom, BSRAM, 512 x 36) + next-address logic. Microword:
//       [35:30] uop [29:26] cond [25:23] arg [22:20] treg [19:12] konst [11:10] spare [9:0] target
//     (tools/ucasm.py is the source).  Pass 2: 6-deep call stack, Horner loop counter,
//     temporaries T0-T7 at full internal precision, constant ROM pointer kp, integer kint
//     the uop's datapath step happens in the cycle it is in ui; the next address is
//     combinational from the *registered* state (so a branch tests the previous uop's result)
//   * X (accumulator / destination) and Y (source) unpacked operands:
//       sign, 18-bit two's complement unbiased exponent, 67-bit significand {j, f63, G, R, S},
//       inf / nan / snan flags (zero = significand 0)
//   * one right shifter with sticky (ALIGN, DENORM), one leading-zero normaliser (NORM, NORMY),
//     one rounder (ROUND), a hard-DSP 64x64 multiplier (fpu68882_mul), and a radix-2
//     restoring divide / square-root step (one 70-bit subtract per clock, exact remainder)
//   * FP0-FP7 in an 8 x 80 RAM (BSRAM / SSRAM) with per-register valid bits: a reset or a
//     null FRESTORE just clears the valid bits and every register then reads as the 68882's
//     reset value, a non-signalling NaN
// Everything is one clock domain (clk).  Integration may run it on clk_cpu (16 MHz) or on
// clk_32 with a handshake (see README.md).
`default_nettype none
module fpu68882_core (
    input  wire        clk,
    input  wire        reset,
    // command interface from the BIU (fpu68882_cir)
    input  wire        start,
    input  wire [1:0]  kind,        // 0 FPm->FPn, 1 <ea>->FPn, 2 FMOVECR, 3 FMOVE FPm,<ea>
    input  wire [15:0] cmd,         // coprocessor command word
    input  wire [95:0] opin,        // operand CIR longs, MSB aligned: {L0, L1, L2}
    output reg         busy,
    output reg         done,        // one-clock pulse at the end of an instruction
    output reg  [95:0] opout,       // FMOVE FPm,<ea> result {L0, L1, L2}
    // programmer's model control registers
    output reg  [31:0] fpcr,
    output reg  [31:0] fpsr,
    output reg  [31:0] fpiar,
    input  wire        fpcr_we,
    input  wire        fpsr_we,
    input  wire        fpiar_we,
    input  wire [31:0] creg_wdata,
    input  wire        bsun_set,    // conditional predicate saw NAN with a signalling predicate
    input  wire        null_reset,  // FRESTORE of a null frame (= hardware reset of the model)
    // register file port for FMOVEM (only while !busy)
    input  wire [2:0]  biu_raddr,
    output wire [79:0] rf_rdata,    // registered read of biu_raddr (one clock latency)
    input  wire        biu_we,
    input  wire [2:0]  biu_waddr,
    input  wire [79:0] biu_wdata,
    output reg  [79:0] exc_op       // last result (FSAVE exceptional operand image)
);
`include "fpu68882_udefs.vh"
`include "fpu68882_udisp.vh"

    localparam [1:0] K_GENR = 2'd0, K_GENM = 2'd1, K_CR = 2'd2, K_ST = 2'd3;
    localparam [6:0] OPM_MOVE = 7'h00, OPM_INT = 7'h01, OPM_INTRZ = 7'h03, OPM_SQRT = 7'h04,
                     OPM_ABS = 7'h18, OPM_NEG = 7'h1A, OPM_DIV = 7'h20, OPM_ADD = 7'h22,
                     OPM_MUL = 7'h23, OPM_SUB = 7'h28, OPM_CMP = 7'h38, OPM_TST = 7'h3A,
                     OPM_SINH = 7'h02, OPM_LOGNP1 = 7'h06, OPM_ETOXM1 = 7'h08, OPM_TANH = 7'h09,
                     OPM_ATAN = 7'h0A, OPM_ASIN = 7'h0C, OPM_ATANH = 7'h0D, OPM_SIN = 7'h0E,
                     OPM_TAN = 7'h0F, OPM_ETOX = 7'h10, OPM_TWOTOX = 7'h11, OPM_TENTOX = 7'h12,
                     OPM_LOGN = 7'h14, OPM_LOG10 = 7'h15, OPM_LOG2 = 7'h16, OPM_COSH = 7'h19,
                     OPM_ACOS = 7'h1C, OPM_COS = 7'h1D, OPM_GETEXP = 7'h1E, OPM_GETMAN = 7'h1F,
                     OPM_MOD = 7'h21, OPM_SGLDIV = 7'h24, OPM_REM = 7'h25, OPM_SCALE = 7'h26,
                     OPM_SGLMUL = 7'h27;
    // source / destination format field (command word bits 12..10)
    localparam [2:0] F_L = 3'd0, F_S = 3'd1, F_X = 3'd2, F_W = 3'd4, F_D = 3'd5, F_B = 3'd6;
    localparam [79:0] DEFNAN80 = {1'b0, 15'h7FFF, 64'hFFFF_FFFF_FFFF_FFFF};

    // ---------------- latched command ----------------
    reg [1:0]  k_kind;
    reg [15:0] k_cmd;
    wire [6:0] opm = k_cmd[6:0];
    wire [2:0] rx  = k_cmd[12:10];          // source register / format
    wire [2:0] ry  = k_cmd[9:7];            // destination register (store: source register)
    wire [2:0] fmt = k_cmd[12:10];
    wire       is_cmp  = (k_kind != K_CR) && (opm == OPM_CMP);
    wire       is_nowb = (k_kind != K_CR) && (opm == OPM_CMP || opm == OPM_TST);
    wire       is_sincos = (k_kind != K_CR) && (opm[6:3] == 4'b0110);
    wire       op_mul  = (opm == OPM_MUL) || (opm == OPM_SGLMUL);
    wire       op_div  = (opm == OPM_DIV) || (opm == OPM_SGLDIV);
    wire       op_rem  = (opm == OPM_MOD) || (opm == OPM_REM);
    wire       dyadic  = (opm == OPM_ADD) || (opm == OPM_SUB) || op_mul || op_div ||
                         (opm == OPM_CMP) || op_rem || (opm == OPM_SCALE);
    wire       is_log  = (opm == OPM_LOGN) || (opm == OPM_LOG2) || (opm == OPM_LOG10);
    wire       is_exp  = (opm == OPM_ETOX) || (opm == OPM_TWOTOX) || (opm == OPM_TENTOX);
    // monadic transcendental / FGETEXP / FGETMAN group (special cases from the UM operation tables)
    wire       is_trans = is_sincos || (opm == OPM_SINH) || (opm == OPM_LOGNP1) || (opm == OPM_ETOXM1) ||
                         (opm == OPM_TANH) || (opm == OPM_ATAN) || (opm == OPM_ASIN) || (opm == OPM_ATANH) ||
                         (opm == OPM_SIN) || (opm == OPM_TAN) || is_exp || is_log || (opm == OPM_COSH) ||
                         (opm == OPM_ACOS) || (opm == OPM_COS) || (opm == OPM_GETEXP) || (opm == OPM_GETMAN);
    wire       fmt_int = (fmt == F_L) || (fmt == F_W) || (fmt == F_B);
    wire [1:0] rmode   = fpcr[5:4];
    wire [1:0] prec_ps = (fpcr[7:6] == 2'b01) ? 2'd1 : (fpcr[7:6] == 2'b10) ? 2'd2 : 2'd0;
    wire [1:0] fmt_ps  = (fmt == F_S) ? 2'd1 : (fmt == F_D) ? 2'd2 : 2'd0;

    // ---------------- operands (declared first: the sequencer tests them) ----------------
    reg               xs, xinf, xnan, xsnan, xc;
    reg               xi, yi;       // pass 2: internal value already inexact (folded into INEX2 at ROUND)
    reg signed [17:0] xe;
    reg        [66:0] xm;
    reg               ys, yinf, ynan, ysnan;
    reg signed [17:0] ye;
    reg        [66:0] ym;
    wire x_zero = !xinf && !xnan && (xm == 67'd0);
    wire y_zero = !yinf && !ynan && (ym == 67'd0);

    // ---------------- microsequencer ----------------
    reg  [9:0]  upc;
    reg         uv;                 // ui holds a live microinstruction
    wire [35:0] ui;
    wire [5:0]  u_op   = uv ? ui[35:30] : U_NOP;
    wire [3:0]  u_cond = ui[29:26];
    wire [2:0]  u_arg  = ui[25:23];
    wire [2:0]  u_tr   = ui[22:20];
    wire [7:0]  u_k    = ui[19:12];
    wire [9:0]  u_tgt  = ui[9:0];
    reg  [15:0] cnt;                // DIV/SQRT step count, FMOD/FREM quotient bit count
    reg         spec_done, spec_rs;
    wire        mul_busy;
    reg  [9:0]  na;
    reg  [9:0]  rstk [0:5];         // microcode call stack
    reg  [2:0]  rsp;
    reg  [4:0]  hcnt;               // Horner iterations
    wire [9:0]  upc1 = upc + 10'd1;
    wire        xe_ge = !x_zero && (xe >= $signed({{10{u_k[7]}}, u_k}));
    // slim U2: monadic ops (SPEC never looks at the destination) skip RDA/LDA/NORM
    wire [6:0]  c_opm   = cmd[6:0];
    wire        c_dyad  = (c_opm == OPM_ADD) || (c_opm == OPM_SUB) || (c_opm == OPM_MUL) || (c_opm == OPM_SGLMUL) ||
                          (c_opm == OPM_DIV) || (c_opm == OPM_SGLDIV) || (c_opm == OPM_CMP) ||
                          (c_opm == OPM_MOD) || (c_opm == OPM_REM) || (c_opm == OPM_SCALE);
    wire [9:0]  entry = (kind == K_CR) ? UC_ENTRY_CR : (kind == K_ST) ? UC_ENTRY_ST : c_dyad ? UC_ENTRY_GEN : UC_ENTRY_MONO;
    reg  [1:0]  kq;                 // quadrant / low quotient bits
    wire [9:0]  rtop = rstk[rsp - 3'd1];
    reg         kwait;              // KLDK: first clock addresses the constant ROM
    wire        kstall = (u_op == U_KLDK) && !kwait;
    wire        nstall;             // slim S2 normaliser stall (assigned below)
    always @(*) begin
        if (start) na = entry;
        else if (!uv || kstall || nstall) na = upc;
        else case (u_cond)
            C_NEXT:  na = upc1;
            C_JMP:   na = u_tgt;
            C_SPECD: na = spec_done ? (spec_rs ? UC_RSEQ : u_tgt) : upc1;
            C_LOOP:  na = (cnt > 16'd1) ? upc : upc1;
            C_DISP:  na = spec_done ? (spec_rs ? UC_RSEQ : UC_SWB) : uc_disp(opm);   // slim U1
            C_ISINT: na = fmt_int ? u_tgt : upc1;
            C_MULB:  na = mul_busy ? upc : upc1;
            C_CALL:  na = u_tgt;
            C_RET:   na = rtop;
            C_XNEG:  na = (xs && !x_zero) ? u_tgt : upc1;
            C_XZERO: na = x_zero ? u_tgt : upc1;
            C_KQ0:   na = kq[0] ? u_tgt : upc1;
            C_KQ1:   na = kq[1] ? u_tgt : upc1;
            C_DJNZ:  na = (hcnt != 5'd1) ? u_tgt : upc1;
            C_XEGE:  na = xe_ge ? u_tgt : upc1;
            default: na = upc;      // C_END
        endcase
    end
    fpu68882_urom urom (.clk(clk), .addr(na), .q(ui));

    // ---------------- pass-2 state ----------------
    reg signed [17:0] kint;         // integer: quadrant k, binary exponent, FSCALE count, N of 2^N
    reg               tsg, dsg, qsg, rskip;
    reg        [7:0]  kp;           // constant ROM pointer
    reg        [2:0]  kstr;         // KLDY stride code
    reg        [68:0] quo;
    // temporaries T0-T7: {s, e18, m67, inf, nan} (distributed RAM, asynchronous read)
    // FPU882: scratch registers stay in distributed RAM (GW5AST-138C maps this async-read array to
    // RAM16 shadow SRAM, no flip-flops and no BSRAM); BLI-111 measured a BSRAM version, which only
    // moved 23 RAM16 into 3 BSRAM and cost a TLDX/TLDY stall clock.
    (* syn_ramstyle = "distributed_ram" *) reg [88:0] tmp [0:7];
    wire [88:0] t_q = tmp[u_tr];

    // exception flags of the current instruction
    reg f_snan, f_operr, f_ovfl, f_unfl, f_dz, f_inex2, tiny;

    // ---------------- register file ----------------
    (* syn_ramstyle = "block_ram" *) reg [79:0] rf [0:7];
    reg  [79:0] rf_q;
    reg  [7:0]  rf_valid;
    reg         rf_qv;
    wire [2:0]  core_raddr = (u_op == U_RDA || k_kind == K_ST) ? ry : rx;
    wire [2:0]  rf_raddr   = busy ? core_raddr : biu_raddr;
    always @(posedge clk) rf_q <= rf[rf_raddr];
    wire [79:0] rf_val = rf_qv ? rf_q : DEFNAN80;
    assign rf_rdata = rf_val;

    // X packed back to extended (register write-back image)
    wire signed [17:0] xe_b = xe + 18'sd16383;
    wire [79:0] x_pack = xnan ? {xs, 15'h7FFF, xm[66:3]} :
                         xinf ? {xs, 15'h7FFF, 64'd0} :
                         x_zero ? {xs, 79'd0} : {xs, xe_b[14:0], xm[66:3]};
    wire [7:0] exc_now   = {1'b0, f_snan, f_operr, f_ovfl, f_unfl, f_dz, f_inex2, 1'b0};
    wire       wb_block  = |(exc_now & fpcr[15:8] & 8'b0110_0100);   // SNAN, OPERR, DZ traps
    wire       core_wb   = (u_op == U_WB) && !is_nowb && !wb_block;
    wire       core_wc   = (u_op == U_WBC) && is_sincos && !wb_block;     // FSINCOS: cosine -> FPc
    wire       core_we   = core_wb || core_wc;
    wire       rf_we     = core_we || (biu_we && !busy);
    wire [2:0] rf_waddr  = core_wc ? k_cmd[2:0] : core_we ? ry : biu_waddr;
    wire [79:0] rf_wdata = core_we ? x_pack : biu_wdata;
    always @(posedge clk) if (rf_we) rf[rf_waddr] <= rf_wdata;

    // ---------------- constant ROM ----------------
    wire [83:0] crom_q;
    fpu68882_crom crom (.clk(clk), .addr((u_op == U_KLDK) ? u_k : kp), .q(crom_q));
    wire signed [17:0] k_e = $signed({3'b000, crom_q[81:67]}) - 18'sd16383;

    // ---------------- source unpacker (LDA / LDB) ----------------
    reg               u_s, u_inf, u_nan, u_snan;
    reg signed [17:0] u_e;
    reg        [66:0] u_m;
    reg        [79:0] ext80;
    reg               use_ext;
    reg        [31:0] iv;
    reg        [31:0] imag;
    always @(*) begin
        u_s = 1'b0; u_inf = 1'b0; u_nan = 1'b0; u_snan = 1'b0; u_e = 18'sd0; u_m = 67'd0;
        ext80 = rf_val; use_ext = 1'b0; iv = 32'd0; imag = 32'd0;
        if (u_op == U_LDA || k_kind == K_GENR || k_kind == K_ST) begin
            use_ext = 1'b1;
        end else if (k_kind == K_CR) begin
            use_ext = 1'b0;
        end else begin
            case (fmt)
                F_X: begin ext80 = {opin[95:80], opin[63:0]}; use_ext = 1'b1; end
                F_S: begin
                    u_s = opin[95];
                    if (opin[94:87] == 8'hFF) begin
                        u_inf = (opin[86:64] == 23'd0); u_nan = !u_inf; u_snan = u_nan && !opin[86];
                        u_m = u_nan ? {1'b1, opin[86:64], 43'd0} : 67'd0;
                    end else if (opin[94:87] == 8'h00) begin
                        u_e = -18'sd126; u_m = {1'b0, opin[86:64], 43'd0};
                    end else begin
                        u_e = $signed({10'd0, opin[94:87]}) - 18'sd127; u_m = {1'b1, opin[86:64], 43'd0};
                    end
                end
                F_D: begin
                    u_s = opin[95];
                    if (opin[94:84] == 11'h7FF) begin
                        u_inf = ({opin[83:64], opin[63:32]} == 52'd0); u_nan = !u_inf; u_snan = u_nan && !opin[83];
                        u_m = u_nan ? {1'b1, opin[83:64], opin[63:32], 14'd0} : 67'd0;
                    end else if (opin[94:84] == 11'h000) begin
                        u_e = -18'sd1022; u_m = {1'b0, opin[83:64], opin[63:32], 14'd0};
                    end else begin
                        u_e = $signed({7'd0, opin[94:84]}) - 18'sd1023;
                        u_m = {1'b1, opin[83:64], opin[63:32], 14'd0};
                    end
                end
                default: begin  // integer B / W / L (two's complement, MSB aligned)
                    iv = (fmt == F_B) ? {{24{opin[95]}}, opin[95:88]} :
                         (fmt == F_W) ? {{16{opin[95]}}, opin[95:80]} : opin[95:64];
                    u_s  = iv[31];
                    imag = iv[31] ? (32'd0 - iv) : iv;
                    if (fmt == F_B)      begin u_e = 18'sd7;  u_m = {imag[7:0],  59'd0}; end
                    else if (fmt == F_W) begin u_e = 18'sd15; u_m = {imag[15:0], 51'd0}; end
                    else                 begin u_e = 18'sd31; u_m = {imag,       35'd0}; end
                end
            endcase
        end
        if (use_ext) begin
            u_s = ext80[79];
            if (ext80[78:64] == 15'h7FFF) begin
                u_inf = (ext80[62:0] == 63'd0); u_nan = !u_inf; u_snan = u_nan && !ext80[62];
                u_m = u_nan ? {ext80[63:0], 3'd0} : 67'd0;
            end else begin
                u_e = $signed({3'b000, ext80[78:64]}) - 18'sd16383;
                u_m = {ext80[63:0], 3'd0};
            end
        end
    end

    // ---------------- shared right shifter (ALIGN / DENORM) ----------------
    wire               al_swap  = !y_zero && (x_zero || (ye > xe));
    wire signed [17:0] al_diff  = al_swap ? (ye - xe) : (xe - ye);
    wire [6:0]         al_sh    = (x_zero || y_zero || al_diff > 18'sd127) ? 7'd127 : al_diff[6:0];
    reg  signed [17:0] dn_emin;
    always @(*) begin
        case (u_arg)
            A_PREC:  dn_emin = (prec_ps == 2'd1) ? -18'sd126 : (prec_ps == 2'd2) ? -18'sd1022 : -18'sd16383;
            A_FMT:   dn_emin = (fmt_ps == 2'd1)  ? -18'sd126 : (fmt_ps == 2'd2)  ? -18'sd1022 : -18'sd16383;
            A_SGL:   dn_emin = -18'sd16383;  // FSGLMUL/FSGLDIV: extended underflow threshold
            default: dn_emin = 18'sd63;      // integer: quantum 2^0
        endcase
    end
    wire signed [17:0] dn_diff = dn_emin - xe;
    wire [6:0]         dn_sh   = (dn_diff > 18'sd127) ? 7'd127 : dn_diff[6:0];
    wire               dn_go   = !xinf && !xnan && !x_zero && (xe < dn_emin);
    wire [66:0] rsh_in  = (u_op == U_ALIGN) ? (al_swap ? xm : ym) : xm;
    wire [6:0]  rsh_amt = (u_op == U_ALIGN) ? al_sh : dn_sh;
    wire [66:0] rsh_out;
    wire        rsh_lost;
    fpu68882_rsh rsh (.din(rsh_in), .sh(rsh_amt), .dout(rsh_out), .lost(rsh_lost));

    // ---------------- shared normaliser (NORM / NORMY / NORMSD) ----------------
    // slim S2: iterative normaliser. The NORM step stalls while the top two bits are 0,
    // shifting left 16/4/2 per clock; the final (non-stall) clock shifts 0 or 1.
    wire [66:0] lzn_in  = (u_op == U_NORMY) ? ym : xm;
    wire        n_act   = uv && !start &&
                          (((u_op == U_NORMY) && !yinf && !ynan && ym != 67'd0) ||
                           (((u_op == U_NORM) || (u_op == U_NORMSD && prec_ps != 2'd0)) &&
                            !xinf && !xnan && !xc && xm != 67'd0));
    assign      nstall  = n_act && (lzn_in[66:65] == 2'b00);
    wire [4:0]  n_step  = (lzn_in[66:51] == 16'd0) ? 5'd16 : (lzn_in[66:63] == 4'd0) ? 5'd4 : 5'd2;
    wire [66:0] n_shm   = (lzn_in[66:51] == 16'd0) ? {lzn_in[50:0], 16'd0} :
                          (lzn_in[66:63] == 4'd0)  ? {lzn_in[62:0], 4'd0}  : {lzn_in[64:0], 2'd0};
    wire [66:0] lzn_out = lzn_in[66] ? lzn_in : {lzn_in[65:0], 1'b0};
    wire [6:0]  lzn_cnt = {6'd0, ~lzn_in[66]};

    // ---------------- rounder ----------------
    reg [1:0] r_ps;
    always @(*) begin
        case (u_arg)
            A_PREC:  r_ps = prec_ps;
            A_FMT:   r_ps = fmt_ps;
            A_SGL:   r_ps = 2'd1;
            default: r_ps = 2'd3;
        endcase
    end
    wire        r_quiet = (u_arg == A_INTRZQ) || (u_arg == A_INTRNQ);       // internal: no flags
    wire        r_fltp  = (u_arg == A_PREC) || (u_arg == A_FMT) || (u_arg == A_SGL);
    wire [1:0]  r_mode = (u_arg == A_INTRZ || u_arg == A_INTRZQ) ? 2'd1 : (u_arg == A_INTRNQ) ? 2'd0 : rmode;
    wire [66:0] r_mo, r_keep;
    wire        r_carry, r_inex;
    fpu68882_rnd rnd (.m(xm), .s(xs), .ps(r_ps), .mode(r_mode), .mo(r_mo), .carry(r_carry),
                      .inexact(r_inex), .keep(r_keep));
    wire signed [17:0] r_e    = r_carry ? (xe + 18'sd1) : xe;
    wire signed [17:0] r_emax = (u_arg == A_SGL) ? 18'sd16383 : (r_ps == 2'd1) ? 18'sd127 :
                                (r_ps == 2'd2) ? 18'sd1023 : 18'sd16383;
    wire               r_ovf  = (r_ps != 2'd3) && !xinf && !xnan && (r_mo != 67'd0) && (r_e > r_emax);
    wire               r_big  = (rmode == 2'd0) || (rmode == 2'd2 && xs) || (rmode == 2'd3 && !xs);

    // ---------------- add / subtract ----------------
    wire        add_sub  = xs ^ ys;
    wire [67:0] add_sum  = {1'b0, xm} + {1'b0, ym};
    wire [67:0] add_dif  = {1'b0, xm} - {1'b0, ym};
    wire [66:0] add_ndif = ym - xm;

    // ---------------- divide / square root step ----------------
    reg  [71:0] rem;
    reg  [65:0] sq_s;
    wire [71:0] dv_ext   = {5'd0, ym};
    wire [71:0] sq_r2    = {rem[69:0], sq_s[65:64]};
    wire [71:0] sq_trial = {2'b00, quo[67:0], 2'b01};
    wire        x_odd    = xe[0];
    wire signed [17:0] sq_e = (xe - (x_odd ? 18'sd1 : 18'sd0)) >>> 1;

    // ---------------- multiplier ----------------
    wire         mul_start = (u_op == U_MULI);   // multiplier latches X/Y at the end of MULI
    wire [135:0] mul_p;
    fpu68882_mul mul (.clk(clk), .reset(reset), .start(mul_start), .a({xm, 1'b0}), .b({ym, 1'b0}),
                      .busy(mul_busy), .p(mul_p));

    // ---------------- store packing ----------------
    wire signed [17:0] xe_s = xe + 18'sd127;
    wire signed [17:0] xe_d = xe + 18'sd1023;
    wire [31:0] pk_s = xnan ? {xs, 8'hFF, xm[65:43]} : xinf ? {xs, 8'hFF, 23'd0} :
                       x_zero ? {xs, 31'd0} : {xs, (xm[66] ? xe_s[7:0] : 8'h00), xm[65:43]};
    wire [63:0] pk_d = xnan ? {xs, 11'h7FF, xm[65:14]} : xinf ? {xs, 11'h7FF, 52'd0} :
                       x_zero ? {xs, 63'd0} : {xs, (xm[66] ? xe_d[10:0] : 11'h000), xm[65:14]};
    wire [79:0] pk_x = x_pack;
    // integer store: after DENORM(INT)/ROUND(INT) a finite value has xe == 63, xm[66:3] = |int|
    wire [63:0] i_mag = xm[66:3];
    wire        i_big = (xe > 18'sd63);
    wire        i_ovl = i_big || (xs ? (i_mag > 64'h8000_0000) : (i_mag > 64'h7FFF_FFFF));
    wire        i_ovw = i_big || (xs ? (i_mag > 64'h8000)      : (i_mag > 64'h7FFF));
    wire        i_ovb = i_big || (xs ? (i_mag > 64'h80)        : (i_mag > 64'h7F));
    wire        i_ov  = (fmt == F_B) ? i_ovb : (fmt == F_W) ? i_ovw : i_ovl;
    wire [31:0] i_val = xs ? (32'd0 - i_mag[31:0]) : i_mag[31:0];
    reg  [31:0] pk_i;
    reg         pk_operr;
    always @(*) begin
        pk_operr = 1'b0;
        if (xnan) begin
            pk_i = xm[66:35]; pk_operr = 1'b1;                    // top bits of the NaN significand
        end else if (xinf || (!x_zero && i_ov)) begin
            pk_operr = 1'b1;
            pk_i = (fmt == F_B) ? (xs ? 32'h8000_0000 : 32'h7F00_0000) :
                   (fmt == F_W) ? (xs ? 32'h8000_0000 : 32'h7FFF_0000) :
                                  (xs ? 32'h8000_0000 : 32'h7FFF_FFFF);
        end else if (x_zero) begin
            pk_i = 32'd0;
        end else begin
            pk_i = (fmt == F_B) ? {i_val[7:0], 24'd0} : (fmt == F_W) ? {i_val[15:0], 16'd0} : i_val;
        end
        if (xnan) pk_i = (fmt == F_B) ? {xm[66:59], 24'd0} : (fmt == F_W) ? {xm[66:51], 16'd0} : xm[66:35];
    end

    // ---------------- pass-2 helpers ----------------
    // KCAP: X holds an integer (after DENORM/ROUND INT*: xe = 63, xm[66:3] = |n|) -> kint, kq
    wire        kc_big = (xe != 18'sd63) || (xm[66:19] != 48'd0);
    wire [16:0] kc_mag = x_zero ? 17'd0 : kc_big ? 17'd65535 : {1'b0, xm[18:3]};
    wire signed [17:0] kc_val = xs ? -$signed({1'b0, kc_mag}) : $signed({1'b0, kc_mag});
    wire [17:0] kint_abs = kint[17] ? (18'd0 - kint) : kint;
    reg  [2:0]  kst_n;
    always @(*) case (kstr)
        3'd1: kst_n = 3'd1; 3'd2: kst_n = 3'd2; 3'd3: kst_n = 3'd7; 3'd4: kst_n = 3'd6; default: kst_n = 3'd0;
    endcase
    // REMS step (exact remainder, one quotient bit per clock)
    // BLI-111: one subtractor per restoring step; its borrow is the compare (DIV and FMOD/FREM share it)
    wire [72:0] rm_sub = {1'b0, rem} - {1'b0, dv_ext};
    wire        rm_ge  = !rm_sub[72];
    wire [71:0] rm_d   = rm_ge ? rm_sub[71:0] : rem;
    wire [72:0] sq_sub = {1'b0, sq_r2} - {1'b0, sq_trial};
    wire        sq_ge  = !sq_sub[72];
    wire signed [17:0] rm_d18 = xe - ye + 18'sd1;
    // constant ROM word unpacked
    wire        kz = (crom_q[81:67] == 15'd0) && (crom_q[66:0] == 67'd0);
    // SPEC helpers: |Y| vs 1.0
    wire        y_eq1 = !yinf && !ynan && (ye == 18'sd0) && (ym == {1'b1, 66'd0});
    wire        y_gt1 = !yinf && !ynan && !y_zero && ((ye > 18'sd0) || (ye == 18'sd0 && ym != {1'b1, 66'd0}));

    // accrued exceptions from an exception byte
    function [4:0] aexc_of;
        input [7:0] e;
        begin
            aexc_of = {e[7] | e[6] | e[5], e[4], e[3] & e[1], e[2], e[1] | e[0] | e[4]};
        end
    endfunction

    // ---------------- main sequential process ----------------
    wire [7:0] exc_pk = {1'b0, f_snan, f_operr | (fmt_int & pk_operr), f_ovfl, f_unfl, f_dz,
                         f_inex2 & !(fmt_int & pk_operr), 1'b0};
    always @(posedge clk) begin
        done      <= 1'b0;
        if (reset) begin
            busy <= 1'b0; uv <= 1'b0; upc <= 10'd0;
            fpcr <= 32'd0; fpsr <= 32'd0; fpiar <= 32'd0;
            rf_valid <= 8'd0; rf_qv <= 1'b0;
            k_kind <= 2'd0; k_cmd <= 16'd0; opout <= 96'd0; exc_op <= DEFNAN80;
            xs <= 1'b0; xe <= 18'sd0; xm <= 67'd0; xinf <= 1'b0; xnan <= 1'b0; xsnan <= 1'b0; xc <= 1'b0;
            ys <= 1'b0; ye <= 18'sd0; ym <= 67'd0; yinf <= 1'b0; ynan <= 1'b0; ysnan <= 1'b0;
            f_snan <= 1'b0; f_operr <= 1'b0; f_ovfl <= 1'b0; f_unfl <= 1'b0; f_dz <= 1'b0; f_inex2 <= 1'b0;
            tiny <= 1'b0; spec_done <= 1'b0; spec_rs <= 1'b0; cnt <= 16'd0;
            rem <= 72'd0; quo <= 69'd0; sq_s <= 66'd0;
            rsp <= 3'd0; hcnt <= 5'd0; kwait <= 1'b0; kint <= 18'sd0; kq <= 2'd0; kp <= 8'd0; kstr <= 3'd0;
            tsg <= 1'b0; dsg <= 1'b0; qsg <= 1'b0; rskip <= 1'b0; xi <= 1'b0; yi <= 1'b0;
        end else begin
            upc   <= na;
            rf_qv <= rf_valid[rf_raddr];
            // ---- BIU side (only while idle) ----
            if (fpcr_we)  fpcr  <= creg_wdata & 32'h0000_FFF0;
            if (fpsr_we)  fpsr  <= creg_wdata & 32'h0FFF_FFF8;
            if (fpiar_we) fpiar <= creg_wdata;
            if (bsun_set) begin fpsr[15] <= 1'b1; fpsr[7] <= 1'b1; end
            if (biu_we && !busy) rf_valid[biu_waddr] <= 1'b1;
            if (core_we) rf_valid[rf_waddr] <= 1'b1;   // BLI-110: an instruction result also makes FPn non-NaN (UM: reset -> NaN)
            if (null_reset) begin
                rf_valid <= 8'd0; fpcr <= 32'd0; fpsr <= 32'd0; fpiar <= 32'd0; exc_op <= DEFNAN80;
            end
            if (start) begin
                busy <= 1'b1; uv <= 1'b1; k_kind <= kind; k_cmd <= cmd;
                fpsr[15:8] <= 8'd0;                       // exception byte: this instruction only
                f_snan <= 1'b0; f_operr <= 1'b0; f_ovfl <= 1'b0; f_unfl <= 1'b0; f_dz <= 1'b0;
                f_inex2 <= 1'b0; tiny <= 1'b0; spec_done <= 1'b0; spec_rs <= 1'b0; xc <= 1'b0;
                rsp <= 3'd0; kq <= 2'd0; kint <= 18'sd0; xi <= 1'b0; yi <= 1'b0;
            end else if (uv && u_cond == C_END) begin
                uv <= 1'b0;
            end
            kwait <= kstall;
            if (uv && !start && !kstall && !nstall) begin
                if (u_cond == C_CALL) begin rstk[rsp] <= upc1; rsp <= rsp + 3'd1; end
                if (u_cond == C_RET) rsp <= rsp - 3'd1;
                if (u_cond == C_DJNZ && hcnt != 5'd1) hcnt <= hcnt - 5'd1;
            end
            // ---- microinstruction datapath step ----
            case (u_op)
                U_LDA: begin
                    xs <= u_s; xe <= u_e; xm <= u_m; xinf <= u_inf; xnan <= u_nan; xsnan <= u_snan; xc <= 1'b0;
                end
                U_LDB: begin
                    ys <= u_s; ye <= u_e; ym <= u_m; yinf <= u_inf; ynan <= u_nan; ysnan <= u_snan;
                end
                U_NORMY: if (nstall) begin
                    ym <= n_shm; ye <= ye - $signed({13'd0, n_step});
                end else if (!yinf && !ynan && ym != 67'd0) begin
                    ym <= lzn_out; ye <= ye - $signed({11'd0, lzn_cnt});
                end
                U_NORM, U_NORMSD: if (nstall) begin
                    xm <= n_shm; xe <= xe - $signed({13'd0, n_step});
                end else if (!xinf && !xnan && (u_op == U_NORM || prec_ps != 2'd0)) begin
                    if (xc) begin
                        xm <= {1'b1, xm[66:2], xm[1] | xm[0]}; xe <= xe + 18'sd1; xc <= 1'b0;
                        if (xm[0]) xi <= 1'b1;
                    end else if (xm != 67'd0) begin
                        xm <= lzn_out; xe <= xe - $signed({11'd0, lzn_cnt});
                    end
                end
                U_MOVYX: begin
                    xi <= yi; xs <= ys; xe <= ye; xm <= ym; xinf <= yinf; xnan <= ynan; xsnan <= ysnan; xc <= 1'b0;
                end
                U_NEGX: xs <= ~xs;
                U_ABSX: xs <= 1'b0;
                U_NEGY: ys <= ~ys;
                U_SPEC: begin
                    spec_done <= 1'b0;
                    if (dyadic) begin
                        if (xnan || ynan) begin
                            spec_done <= 1'b1;
                            if ((xnan && xsnan) || (ynan && ysnan)) f_snan <= 1'b1;
                            if (xnan) xm[65] <= 1'b1;                       // destination NaN wins
                            else begin
                                xs <= ys; xm <= ym | (67'd1 << 65); xnan <= 1'b1; xinf <= 1'b0;
                            end
                        end else case (opm)
                            OPM_ADD, OPM_SUB: begin
                                if (xinf && yinf) begin
                                    spec_done <= 1'b1;
                                    if (xs != (ys ^ (opm == OPM_SUB))) begin
                                        f_operr <= 1'b1; xs <= 1'b0; xinf <= 1'b0; xnan <= 1'b1; xm <= {67{1'b1}};
                                    end
                                end else if (xinf) begin
                                    spec_done <= 1'b1;
                                end else if (yinf) begin
                                    spec_done <= 1'b1; xinf <= 1'b1; xm <= 67'd0; xs <= ys ^ (opm == OPM_SUB);
                                end else if (x_zero && y_zero) begin
                                    spec_done <= 1'b1;
                                    if (xs != (ys ^ (opm == OPM_SUB))) xs <= (rmode == 2'd2);
                                end
                            end
                            OPM_MUL, OPM_SGLMUL: begin
                                if ((xinf && y_zero) || (yinf && x_zero)) begin
                                    spec_done <= 1'b1; f_operr <= 1'b1;
                                    xs <= 1'b0; xinf <= 1'b0; xnan <= 1'b1; xm <= {67{1'b1}};
                                end else if (xinf || yinf) begin
                                    spec_done <= 1'b1; xs <= xs ^ ys; xinf <= 1'b1; xm <= 67'd0;
                                end else if (x_zero || y_zero) begin
                                    spec_done <= 1'b1; xs <= xs ^ ys; xm <= 67'd0;
                                end
                            end
                            OPM_DIV, OPM_SGLDIV: begin
                                if ((x_zero && y_zero) || (xinf && yinf)) begin
                                    spec_done <= 1'b1; f_operr <= 1'b1;
                                    xs <= 1'b0; xinf <= 1'b0; xnan <= 1'b1; xm <= {67{1'b1}};
                                end else if (y_zero) begin
                                    spec_done <= 1'b1; f_dz <= 1'b1; xs <= xs ^ ys; xinf <= 1'b1; xm <= 67'd0;
                                end else if (xinf) begin
                                    spec_done <= 1'b1; xs <= xs ^ ys;
                                end else if (x_zero || yinf) begin
                                    spec_done <= 1'b1; xs <= xs ^ ys; xinf <= 1'b0; xm <= 67'd0;
                                end
                            end
                            OPM_MOD, OPM_REM: begin  // UM FMOD/FREM tables
                                if (xinf || y_zero) begin
                                    spec_done <= 1'b1; f_operr <= 1'b1;
                                    xs <= 1'b0; xinf <= 1'b0; xnan <= 1'b1; xm <= {67{1'b1}};
                                end else if (x_zero || yinf) begin
                                    spec_done <= 1'b1; spec_rs <= 1'b1;        // FPn unchanged, then rounded
                                    fpsr[23:16] <= {xs ^ ys, 7'd0};
                                end
                            end
                            OPM_SCALE: begin  // UM FSCALE table
                                if (yinf) begin
                                    spec_done <= 1'b1; f_operr <= 1'b1;
                                    xs <= 1'b0; xinf <= 1'b0; xnan <= 1'b1; xm <= {67{1'b1}};
                                end else if (xinf || x_zero) begin
                                    spec_done <= 1'b1;
                                end else if (y_zero) begin
                                    spec_done <= 1'b1; spec_rs <= 1'b1;
                                end
                            end
                            default: begin  // OPM_CMP: condition codes only (UM FCMP table)
                                if (xinf && yinf) begin
                                    spec_done <= 1'b1;
                                    if (xs == ys) begin xinf <= 1'b0; xm <= 67'd0; end   // Z (+N)
                                end else if (xinf) begin
                                    spec_done <= 1'b1;
                                end else if (yinf) begin
                                    spec_done <= 1'b1; xs <= ~ys; xinf <= 1'b1; xm <= 67'd0;
                                end else if (x_zero && y_zero) begin
                                    spec_done <= 1'b1;
                                end
                            end
                        endcase
                    end else if (is_trans) begin
                        // monadic transcendental / FGETEXP / FGETMAN special cases (operand is Y)
                        xinf <= 1'b0; xnan <= 1'b0;
                        if (ynan) begin
                            spec_done <= 1'b1;
                            if (ysnan) f_snan <= 1'b1;
                            xs <= ys; xe <= ye; xm <= ym | (67'd1 << 65); xnan <= 1'b1;
                        end else if (y_zero) begin
                            if ((opm == OPM_COS) || (opm == OPM_COSH) || is_exp) begin
                                spec_done <= 1'b1; xs <= 1'b0; xe <= 18'sd0; xm <= {1'b1, 66'd0};   // +1, exact
                            end else if (is_log) begin
                                spec_done <= 1'b1; f_dz <= 1'b1; xs <= 1'b1; xinf <= 1'b1; xm <= 67'd0;
                            end else if ((opm != OPM_ACOS) && !is_sincos) begin
                                spec_done <= 1'b1; xs <= ys; xm <= 67'd0;                          // +-0
                            end
                        end else if (yinf) begin
                            if ((opm == OPM_SIN) || (opm == OPM_COS) || (opm == OPM_TAN) || is_sincos ||
                                (opm == OPM_ASIN) || (opm == OPM_ACOS) || (opm == OPM_ATANH) ||
                                (opm == OPM_GETEXP) || (opm == OPM_GETMAN) ||
                                (ys && (is_log || opm == OPM_LOGNP1))) begin
                                spec_done <= 1'b1; f_operr <= 1'b1; xs <= 1'b0; xnan <= 1'b1; xm <= {67{1'b1}};
                            end else if (opm == OPM_ATAN) begin
                                ye <= 18'sd20000; ym <= {1'b1, 66'd0}; yinf <= 1'b0;   // atan(+-inf) = +-pi/2 (rounded)
                            end else if (opm == OPM_TANH) begin
                                spec_done <= 1'b1; xs <= ys; xe <= 18'sd0; xm <= {1'b1, 66'd0};
                            end else if (ys && is_exp) begin
                                spec_done <= 1'b1; xs <= 1'b0; xm <= 67'd0;
                            end else if (ys && opm == OPM_ETOXM1) begin
                                spec_done <= 1'b1; xs <= 1'b1; xe <= 18'sd0; xm <= {1'b1, 66'd0};
                            end else begin                       // +inf for exp/log/cosh, +-inf sinh
                                spec_done <= 1'b1; xs <= (opm == OPM_COSH) ? 1'b0 : ys; xinf <= 1'b1; xm <= 67'd0;
                            end
                        end else if ((is_log && ys) || (opm == OPM_LOGNP1 && ys && y_gt1) ||
                                     ((opm == OPM_ATANH || opm == OPM_ASIN || opm == OPM_ACOS) && y_gt1)) begin
                            spec_done <= 1'b1; f_operr <= 1'b1; xs <= 1'b0; xnan <= 1'b1; xm <= {67{1'b1}};
                        end else if ((opm == OPM_LOGNP1 && ys && y_eq1) || (opm == OPM_ATANH && y_eq1)) begin
                            spec_done <= 1'b1; f_dz <= 1'b1; xs <= ys; xinf <= 1'b1; xm <= 67'd0;
                        end else if ((is_log || opm == OPM_ACOS) && y_eq1 && !ys) begin
                            spec_done <= 1'b1; xs <= 1'b0; xm <= 67'd0;                              // log(1) = acos(1) = +0
                        end
                    end else begin
                        // monadic: MOVE, INT, INTRZ, SQRT, ABS, NEG, TST (operand is Y)
                        if (ynan) begin
                            spec_done <= 1'b1;
                            if (ysnan) f_snan <= 1'b1;
                            xs <= ys; xe <= ye; xm <= ym | (67'd1 << 65); xnan <= 1'b1; xinf <= 1'b0;
                        end else if (yinf || y_zero) begin
                            spec_done <= 1'b1;
                            xe <= ye; xm <= ym; xinf <= yinf; xnan <= 1'b0;
                            if (opm == OPM_SQRT && yinf && ys) begin
                                f_operr <= 1'b1; xs <= 1'b0; xinf <= 1'b0; xnan <= 1'b1; xm <= {67{1'b1}};
                            end else if (opm == OPM_NEG) xs <= ~ys;
                            else if (opm == OPM_ABS) xs <= 1'b0;
                            else xs <= ys;
                        end else if (opm == OPM_SQRT && ys) begin
                            spec_done <= 1'b1; f_operr <= 1'b1;
                            xs <= 1'b0; xinf <= 1'b0; xnan <= 1'b1; xm <= {67{1'b1}};
                        end
                    end
                end
                U_SPECST: begin
                    spec_done <= 1'b0;
                    if (ynan || yinf || y_zero) begin
                        spec_done <= 1'b1;
                        if (ynan && ysnan) f_snan <= 1'b1;
                        xs <= ys; xe <= ye; xm <= ynan ? (ym | (67'd1 << 65)) : ym;
                        xinf <= yinf; xnan <= ynan; xc <= 1'b0;
                    end
                end
                U_ALIGN: begin
                    xi <= xi | yi | rsh_lost;
                    if (al_swap) begin
                        xs <= ys; xe <= ye; xm <= ym; ys <= xs;
                    end
                    ym <= rsh_out;
                end
                U_ADDM: begin
                    if (!add_sub) begin
                        xc <= add_sum[67]; xm <= add_sum[66:0];
                    end else begin
                        xc <= 1'b0;
                        if (add_dif[67]) begin xm <= add_ndif; xs <= ys; end
                        else begin
                            xm <= add_dif[66:0];
                            if (add_dif[66:0] == 67'd0) xs <= (rmode == 2'd2);
                        end
                    end
                end
                U_MULI: begin
                    xs <= xs ^ ys; xe <= xe + ye + 18'sd1;
                    xi <= xi | yi;   // slim P1: Y may be reloaded before MULF
                end
                U_MULF: begin
                    // slim D3: inline 1-bit normalise (product of normalised significands)
                    if (mul_p[135]) xm <= {mul_p[135:70], |mul_p[69:0]};
                    else begin xm <= {mul_p[134:69], |mul_p[68:0]}; if (mul_p != 136'd0) xe <= xe - 18'sd1; end
                    xc <= 1'b0;
                    xi <= (xi | yi | (|mul_p[69:0])) && (mul_p != 136'd0);
                end
                U_DIVI: begin
                    xs <= xs ^ ys; xe <= xe - ye;
                    rem <= {5'd0, xm}; quo <= 69'd0; cnt <= (u_arg == A_SGL) ? 16'd28 : 16'd69;
                end
                U_DIVS: begin
                    cnt <= cnt - 16'd1;
                    rem <= rm_d << 1; quo <= {quo[67:0], rm_ge};
                end
                U_DIVF: begin
                    if (u_arg == A_SGL) begin   // slim D1: 28-bit quotient, exact sticky
                        xm <= {quo[27:0], 38'd0, rem != 72'd0}; xc <= 1'b0;
                        xi <= (xi | yi | (rem != 72'd0)) && !x_zero;
                    end else begin
                    xm <= {quo[68:3], (|quo[2:0]) | (rem != 72'd0)}; xc <= 1'b0;
                    xi <= (xi | yi | (|quo[1:0]) | (rem != 72'd0)) && !x_zero;
                    end
                end
                U_SQRTI: begin
                    xe <= sq_e; xs <= 1'b0;
                    sq_s <= x_odd ? {xm[66:3], 2'b00} : {1'b0, xm[66:3], 1'b0};
                    rem <= 72'd0; quo <= 69'd0; cnt <= 16'd68;
                end
                U_SQRTS: begin
                    cnt  <= cnt - 16'd1;
                    sq_s <= {sq_s[63:0], 2'b00};
                    rem <= sq_ge ? sq_sub[71:0] : sq_r2; quo <= {1'b0, quo[66:0], sq_ge};
                end
                U_SQRTF: begin
                    xm <= {quo[67:2], (|quo[1:0]) | (rem != 72'd0)}; xc <= 1'b0;
                    xi <= (xi | quo[0] | (rem != 72'd0)) && (quo != 69'd0);
                end
                U_DENORM: if (dn_go) begin
                    xm <= rsh_out; xe <= dn_emin;
                    if (r_fltp) tiny <= 1'b1;
                end
                U_ROUND: if (!xinf && !xnan && !x_zero) begin
                    if ((r_inex || xi) && !r_quiet) f_inex2 <= 1'b1;
                    if (r_quiet) xi <= 1'b0;        // an integer chosen by rounding is exact by definition
                    if (r_fltp && tiny) f_unfl <= 1'b1;
                    if (r_ovf) begin
                        f_ovfl <= 1'b1; f_inex2 <= 1'b1;
                        if (r_big) begin xinf <= 1'b1; xm <= 67'd0; end
                        else begin xe <= r_emax; xm <= r_keep; end
                    end else begin
                        xm <= r_mo; xe <= r_e;
                    end
                end
                U_WB: begin
                    fpsr[27:24] <= {xs, x_zero, xinf && !is_cmp, xnan};
                    fpsr[15:8]  <= exc_now;
                    fpsr[7:3]   <= fpsr[7:3] | aexc_of(exc_now);
                    exc_op <= x_pack;
                    busy <= 1'b0; done <= 1'b1;
                end
                U_PACK: begin
                    case (fmt)
                        F_S:     opout <= {pk_s, 64'd0};
                        F_D:     opout <= {pk_d, 32'd0};
                        F_X:     opout <= {pk_x[79:64], 16'd0, pk_x[63:0]};
                        default: opout <= {pk_i, 64'd0};
                    endcase
                    fpsr[15:8] <= exc_pk;
                    fpsr[7:3]  <= fpsr[7:3] | aexc_of(exc_pk);
                    exc_op <= x_pack;
                    busy <= 1'b0; done <= 1'b1;
                end
                // ---------------- pass 2 ----------------
                U_TLDX: begin
                    {xs, xe, xm, xinf, xnan, xi} <= t_q; xsnan <= 1'b0; xc <= 1'b0;
                end
                U_TLDY: begin
                    {ys, ye, ym, yinf, ynan, yi} <= t_q; ysnan <= 1'b0;
                end
                U_KSET: begin kp <= u_k; kstr <= u_arg; end
                U_KCR:  kp <= k_cmd[6] ? 8'h01 : {2'b00, k_cmd[5:0]};   // $40-$7F read as +0 (ROM $01 is 0)
                U_KIDX: kp <= u_k + kint[7:0];
                U_KLDK: if (kwait) begin
                    ys <= crom_q[82]; ye <= kz ? 18'sd0 : k_e; ym <= crom_q[66:0];
                    yinf <= 1'b0; ynan <= 1'b0; ysnan <= 1'b0; yi <= crom_q[83];
                end
                U_KLDY: begin
                    ys <= crom_q[82]; ye <= kz ? 18'sd0 : k_e; ym <= crom_q[66:0];
                    yinf <= 1'b0; ynan <= 1'b0; ysnan <= 1'b0; yi <= crom_q[83];
                    kp <= kp + {{5{kst_n[2]}}, kst_n};
                end
                U_HSET: hcnt <= u_k[4:0];
                U_KCAP: begin kint <= kc_val; kq <= xs ? (2'd0 - xm[4:3]) : xm[4:3]; end   // kq from the unclamped integer
                U_XEADJ: begin
                    case (u_arg[1:0])
                        2'd1:    xe <= xe + kint;
                        2'd2:    xe <= xe - kint;
                        default: xe <= xe + $signed({{10{u_k[7]}}, u_k});
                    endcase
                end
                U_KTOX: begin
                    xi <= 1'b0; xs <= kint[17]; xe <= 18'sd17; xm <= {kint_abs, 49'd0}; xinf <= 1'b0; xnan <= 1'b0; xc <= 1'b0;
                end
                U_EXTR: begin kint <= xe; xe <= 18'sd0; end
                U_KINC: kint <= kint + 18'sd1;
                U_SWAP: begin
                    xs <= ys; xe <= ye; xm <= ym; xinf <= yinf; xnan <= ynan; xsnan <= ysnan; xc <= 1'b0;
                    ys <= xs; ye <= xe; ym <= xm; yinf <= xinf; ynan <= xnan; ysnan <= xsnan;
                    xi <= yi; yi <= xi;
                end
                U_SAVS:  tsg <= xs;
                U_APPS:  xs <= xs ^ tsg;
                U_DAPPS: xs <= xs ^ dsg;
                U_XHUGE: begin
                    xs <= 1'b0; xm <= {1'b1, 66'd0}; xinf <= 1'b0; xnan <= 1'b0; xc <= 1'b0; xi <= 1'b1;
                    xe <= u_arg[0] ? -18'sd32000 : 18'sd32000;
                end
                U_REMI: begin
                    dsg <= xs; qsg <= xs ^ ys; xs <= 1'b0; ys <= 1'b0;
                    rskip <= (xe < ye);
                    cnt <= (xe < ye) ? 16'd0 : rm_d18[15:0];
                    rem <= {5'd0, xm}; quo <= 69'd0;
                end
                U_REMS: if (cnt != 16'd0) begin
                    cnt <= cnt - 16'd1;
                    quo <= {quo[67:0], rm_ge};
                    rem <= (cnt == 16'd1) ? rm_d : (rm_d << 1);
                end
                U_REMF: begin
                    kq <= quo[1:0];
                    if (!rskip) begin xm <= rem[66:0]; xe <= ye; xc <= 1'b0; end
                end
                U_QSET: fpsr[23:16] <= {qsg, quo[6:0]};
                U_QINC: begin quo <= quo + 69'd1; kq <= kq + 2'd1; end
                U_TRUNC24: begin
                    xm <= xm & {{24{1'b1}}, 43'd0}; ym <= ym & {{24{1'b1}}, 43'd0};
                end
                U_KQINC: kq <= u_arg[0] ? (kq - 2'd1) : (kq + 2'd1);
                default: ;
            endcase
        end
    end
    wire        t_we = (u_op == U_TSTX) || (u_op == U_TSTY);
    wire [88:0] t_wd = (u_op == U_TSTY) ? {ys, ye, ym, yinf, ynan, yi} : {xs, xe, xm, xinf, xnan, xi};
    always @(posedge clk) if (t_we) tmp[u_tr] <= t_wd;
    // deliberately partial views of wider words (lint)
    wire unused_ok = &{1'b0, ui[11:10], k_cmd[15:13], xe_b[17:15], xe_s[17:8], xe_d[17:11], kint_abs[17:16],
                       rm_d18[17:16], kst_n};
endmodule
`default_nettype wire
