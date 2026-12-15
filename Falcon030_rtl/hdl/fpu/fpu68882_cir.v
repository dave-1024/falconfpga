`timescale 1ns/1ps
// fpu68882_cir.v - MC68882 bus interface unit: CIR register map + coprocessor dialog engine
//
// FalconFPGA fpu68882 (first-go MC68882 model). SPDX-License-Identifier: GPL-3.0-or-later
//
// Implements the M68000 coprocessor interface as the MC68030 drives it (MC68881/MC68882
// UM ch. 7).  CIR map (CPU space, FC=7, A19:16=2, A15:13=CpID):
//   $00 Response (R)   $02 Control (W: bit1 XA, bit0 AB)   $04 Save (R)   $06 Restore (R/W)
//   $08 Operation word (W, ignored)   $0A Command (W)   $0E Condition (W)
//   $10 Operand (R/W, 32 bit, MSB aligned)   $14 Register select (R)
//   $18 Instruction address (W -> FPIAR)   $1C Operand address (ignored, reads all ones)
// Primitives used (UM table 7-7): null $0802 / $0900 / $4900 / $8900 / $C900 / $080x (TF),
// evaluate <ea> + transfer data $95xx/$96xx/$97xx ($Dxxx with PC) and $B1xx/$B2xx/$B3xx,
// transfer single main processor register $8C0r, transfer multiple coprocessor registers
// $810C / $A10C, take pre-instruction exception $1Cvv / $5C30 (BSUN), take mid-instruction
// exception $1Dvv.  FSAVE: $0000 null, $0100 come again, $1F38 idle (14 longs);
// FRESTORE: null and idle frames ($0200 = invalid format).
// Simplifications of this first go (all legal 68881-style dialogs, see README):
//   * operand transfers always use CA=1 (no 68882 CA=0 fast path)
//   * a pending arithmetic exception is reported with the pre-instruction primitive
//   * protocol violations are not detected (unexpected accesses are ignored)
`default_nettype none
module fpu68882_cir (
    input  wire        clk,
    input  wire        reset,
    // one CIR access per acc pulse (fpu68882_top)
    input  wire        acc,
    input  wire        acc_rd,
    input  wire [4:0]  acc_off,
    input  wire [31:0] acc_wd,
    output reg  [31:0] acc_rdata,
    // core
    output reg         core_start,
    output reg  [1:0]  core_kind,
    output reg  [15:0] core_cmd,
    output reg  [95:0] core_opin,
    input  wire        core_busy,
    input  wire        core_done,
    input  wire [95:0] core_opout,
    input  wire [31:0] fpcr,
    input  wire [31:0] fpsr,
    input  wire [31:0] fpiar,
    output reg         fpcr_we,
    output reg         fpsr_we,
    output reg         fpiar_we,
    output reg  [31:0] creg_wdata,
    output reg         bsun_set,
    output reg         null_reset,
    output wire [2:0]  biu_raddr,
    input  wire [79:0] rf_rdata,
    output reg         biu_we,
    output reg  [2:0]  biu_waddr,
    output reg  [79:0] biu_wdata,
    input  wire [79:0] exc_op,
    output reg         null_state
);
`include "fpu68882_usup.vh"
    localparam [3:0] B_IDLE = 4'd0, B_CMD = 4'd1, B_OPIN = 4'd2, B_REL = 4'd3, B_CONV = 4'd4,
                     B_OPOUT = 4'd5, B_FIN = 4'd6, B_DYN = 4'd7, B_TM = 4'd8, B_RSEL = 4'd9,
                     B_MREG = 4'd10, B_COND = 4'd11, B_SAVE = 4'd12, B_REST = 4'd13;
    localparam [1:0] K_GENR = 2'd0, K_GENM = 2'd1, K_CR = 2'd2, K_ST = 2'd3;

    reg [3:0]  bst;
    reg [15:0] cmd;
    reg [5:0]  cnd;
    reg [1:0]  ocnt, oidx;          // operand longs expected / transferred
    reg [95:0] obuf;
    reg [15:0] rel_word;
    reg [7:0]  msk;                 // FMOVEM remaining register mask
    reg [1:0]  lidx;                // long within an FMOVEM register
    reg [63:0] stg;                 // FMOVEM in staging (first two longs)
    reg [2:0]  clist;               // control registers still to transfer (FPCR, FPSR, FPIAR)
    reg [3:0]  fidx;                // FSAVE / FRESTORE frame long index
    reg [15:0] rresp;
    reg        exc_pend, pend_snap, mid_trap;
    reg [1:0]  run_kind;

    wire [2:0] opc   = cmd[15:13];
    wire [2:0] fmt   = cmd[12:10];
    wire       pcb   = |fpcr[15:8];
    wire [7:0] trapm = fpsr[15:8] & fpcr[15:8];
    wire       exc_rep = exc_pend && (trapm != 8'd0);
    wire       mid_rep = mid_trap && (trapm != 8'd0);
    wire [7:0] exc_vec = trapm[7] ? 8'd48 : trapm[6] ? 8'd54 : trapm[5] ? 8'd52 : trapm[4] ? 8'd53 :
                         trapm[3] ? 8'd51 : trapm[2] ? 8'd50 : 8'd49;
    wire       is_arith = (opc == 3'b000) || (opc == 3'b010) || (opc == 3'b011);
    wire       fmt_p    = (fmt == 3'b011) || (fmt == 3'b111);
    reg        cmd_ok;
    always @(*) begin
        case (opc)
            3'b000: cmd_ok = uc_supported(cmd[6:0]);
            3'b010: cmd_ok = (fmt == 3'b111) ? 1'b1 : (fmt == 3'b011) ? 1'b0 : uc_supported(cmd[6:0]);
            3'b011: cmd_ok = !fmt_p;
            3'b001: cmd_ok = 1'b0;
            default: cmd_ok = 1'b1;
        endcase
    end
    // operand lengths / evaluate <ea> primitives
    wire [1:0]  nl_fmt   = (fmt == 3'b101) ? 2'd2 : (fmt == 3'b010) ? 2'd3 : 2'd1;
    wire [15:0] ev_in    = (fmt == 3'b101) ? 16'h9608 : (fmt == 3'b010) ? 16'h960C :
                           (fmt == 3'b100) ? 16'h9502 : (fmt == 3'b110) ? 16'h9501 : 16'h9504;
    wire [15:0] ev_out   = (fmt == 3'b101) ? 16'hB208 : (fmt == 3'b010) ? 16'hB20C :
                           (fmt == 3'b100) ? 16'hB102 : (fmt == 3'b110) ? 16'hB101 : 16'hB104;
    wire [2:0]  clst     = (cmd[12:10] == 3'b000) ? 3'b001 : cmd[12:10];   // empty list = FPIAR
    wire [1:0]  cn       = {1'b0, clst[2]} + {1'b0, clst[1]} + {1'b0, clst[0]};
    wire [15:0] ctl_in   = (cn == 2'd3) ? 16'h960C : (cn == 2'd2) ? 16'h9608 :
                           (clst == 3'b001) ? 16'h9704 : 16'h9504;
    wire [15:0] ctl_out  = (cn == 2'd3) ? 16'hB20C : (cn == 2'd2) ? 16'hB208 :
                           (clst == 3'b001) ? 16'hB304 : 16'hB104;
    reg  [95:0] ctl_obuf;
    always @(*) begin
        case (clst)
            3'b100:  ctl_obuf = {fpcr, 64'd0};
            3'b010:  ctl_obuf = {fpsr, 64'd0};
            3'b110:  ctl_obuf = {fpcr, fpsr, 32'd0};
            3'b101:  ctl_obuf = {fpcr, fpiar, 32'd0};
            3'b011:  ctl_obuf = {fpsr, fpiar, 32'd0};
            3'b111:  ctl_obuf = {fpcr, fpsr, fpiar};
            default: ctl_obuf = {fpiar, 64'd0};
        endcase
    end
    // conditional predicate (UM 4.4)
    wire cc_n = fpsr[27], cc_z = fpsr[26], cc_nan = fpsr[24];
    reg  tf;
    always @(*) begin
        case (cnd[3:0])
            4'h0: tf = 1'b0;
            4'h1: tf = cc_z;
            4'h2: tf = !(cc_nan || cc_z || cc_n);
            4'h3: tf = cc_z || !(cc_nan || cc_n);
            4'h4: tf = cc_n && !(cc_nan || cc_z);
            4'h5: tf = cc_z || (cc_n && !cc_nan);
            4'h6: tf = !(cc_nan || cc_z);
            4'h7: tf = !cc_nan;
            4'h8: tf = cc_nan;
            4'h9: tf = cc_nan || cc_z;
            4'hA: tf = cc_nan || !(cc_n || cc_z);
            4'hB: tf = cc_nan || cc_z || !cc_n;
            4'hC: tf = cc_nan || (cc_n && !cc_z);
            4'hD: tf = cc_nan || cc_z || cc_n;
            4'hE: tf = !cc_z;
            default: tf = 1'b1;
        endcase
    end
    wire bsun_hit = cnd[4] && cc_nan;

    // FMOVEM register scan: highest remaining mask bit first
    reg [2:0] mh;
    always @(*) begin
        casez (msk)
            8'b1???????: mh = 3'd7;
            8'b01??????: mh = 3'd6;
            8'b001?????: mh = 3'd5;
            8'b0001????: mh = 3'd4;
            8'b00001???: mh = 3'd3;
            8'b000001??: mh = 3'd2;
            8'b0000001?: mh = 3'd1;
            default:     mh = 3'd0;
        endcase
    end
    wire [2:0] mreg = cmd[12] ? (3'd7 - mh) : mh;     // mode 1x: msb = FP0; mode 0x: msb = FP7
    assign biu_raddr = mreg;

    // ---------------- response CIR (decision for a read now) ----------------
    reg [15:0] rs_word;
    reg [3:0]  rs_next;
    reg        rs_start;
    reg [1:0]  rs_kind;
    always @(*) begin
        rs_word = 16'h8900; rs_next = bst; rs_start = 1'b0; rs_kind = K_GENR;
        case (bst)
            B_IDLE: rs_word = core_busy ? 16'h0900 : 16'h0802;
            B_CMD: begin
                if (core_busy) rs_word = 16'h8900;
                else if (is_arith && exc_rep) begin rs_word = {8'h1C, exc_vec}; rs_next = B_IDLE; end
                else if (!cmd_ok) begin rs_word = 16'h1C0B; rs_next = B_IDLE; end
                else case (opc)
                    3'b000: begin
                        rs_start = 1'b1; rs_kind = K_GENR; rs_next = B_IDLE;
                        rs_word = pcb ? 16'h4900 : 16'h0900;
                    end
                    3'b010: begin
                        if (fmt == 3'b111) begin
                            rs_start = 1'b1; rs_kind = K_CR; rs_next = B_IDLE;
                            rs_word = pcb ? 16'h4900 : 16'h0900;
                        end else begin
                            rs_word = ev_in | (pcb ? 16'h4000 : 16'h0000); rs_next = B_OPIN;
                        end
                    end
                    3'b011: begin
                        rs_start = 1'b1; rs_kind = K_ST; rs_next = B_CONV;
                        rs_word = pcb ? 16'hC900 : 16'h8900;
                    end
                    3'b100: begin rs_word = ctl_in;  rs_next = B_OPIN;  end
                    3'b101: begin rs_word = ctl_out; rs_next = B_OPOUT; end
                    default: begin   // FMOVEM 110 / 111
                        if (cmd[11]) begin rs_word = {13'b1000_1100_0000_0, cmd[6:4]}; rs_next = B_DYN; end
                        else begin rs_word = opc[0] ? 16'hA10C : 16'h810C; rs_next = B_RSEL; end
                    end
                endcase
            end
            B_REL:  begin rs_word = rel_word; rs_next = B_IDLE; end
            B_CONV: if (!core_busy) begin rs_word = ev_out; rs_next = B_OPOUT; end
            B_FIN:  begin rs_word = mid_rep ? {8'h1D, exc_vec} : 16'h0802; rs_next = B_IDLE; end
            B_TM:   begin rs_word = opc[0] ? 16'hA10C : 16'h810C; rs_next = B_RSEL; end
            B_COND: begin
                if (core_busy) rs_word = 16'h8900;
                else if (exc_rep) begin rs_word = {8'h1C, exc_vec}; rs_next = B_IDLE; end
                else if (cnd[5]) begin rs_word = 16'h1C0B; rs_next = B_IDLE; end
                else if (bsun_hit && fpcr[15]) begin rs_word = 16'h5C30; rs_next = B_IDLE; end
                else begin rs_word = {15'b0000_1000_0000_000, tf}; rs_next = B_IDLE; end
            end
            default: rs_word = 16'h8900;
        endcase
    end

    // ---------------- save CIR / frame ----------------
    wire [15:0] sv_word = core_busy ? 16'h0100 : null_state ? 16'h0000 :
                          (bst == B_SAVE || bst == B_REST) ? 16'h0200 : 16'h1F38;
    reg  [31:0] frame_l;
    always @(*) begin
        case (fidx)       // highest offset ($38, BIU flags) first
            4'd0:  frame_l = {4'b0111, ~pend_snap, 1'b1, 10'd0, 16'hFFFF};
            4'd1:  frame_l = core_opin[95:64];
            4'd2:  frame_l = exc_op[31:0];
            4'd3:  frame_l = exc_op[63:32];
            4'd4:  frame_l = {exc_op[79:64], 16'd0};
            4'd13: frame_l = {cmd, 10'd0, cnd};
            default: frame_l = 32'd0;
        endcase
    end
    wire [31:0] rf_long = (lidx == 2'd0) ? {rf_rdata[79:64], 16'd0} :
                          (lidx == 2'd1) ? rf_rdata[63:32] : rf_rdata[31:0];
    wire [31:0] obuf_long = (oidx == 2'd0) ? obuf[95:64] : (oidx == 2'd1) ? obuf[63:32] : obuf[31:0];
    always @(*) begin
        case (acc_off[4:1])
            4'h0: acc_rdata = {rs_word, rs_word};
            4'h2: acc_rdata = {sv_word, sv_word};
            4'h3: acc_rdata = {rresp, rresp};
            4'h8: acc_rdata = (bst == B_OPOUT) ? obuf_long :
                              (bst == B_MREG && opc[0]) ? rf_long :
                              (bst == B_SAVE) ? frame_l : 32'hFFFF_FFFF;
            4'hA: acc_rdata = {msk, 8'd0, msk, 8'd0};
            default: acc_rdata = 32'hFFFF_FFFF;
        endcase
    end

    wire [15:0] wd16 = acc_off[1] ? acc_wd[15:0] : acc_wd[31:16];
    wire        last_o = ({1'b0, oidx} + 3'd1) == {1'b0, ocnt};

    always @(posedge clk) begin
        core_start <= 1'b0; fpcr_we <= 1'b0; fpsr_we <= 1'b0; fpiar_we <= 1'b0;
        bsun_set <= 1'b0; null_reset <= 1'b0; biu_we <= 1'b0;
        if (reset) begin
            bst <= B_IDLE; cmd <= 16'd0; cnd <= 6'd0; ocnt <= 2'd0; oidx <= 2'd0; obuf <= 96'd0;
            rel_word <= 16'h0802; msk <= 8'd0; lidx <= 2'd0; stg <= 64'd0; clist <= 3'd0; fidx <= 4'd0;
            rresp <= 16'h0000; exc_pend <= 1'b0; pend_snap <= 1'b0; mid_trap <= 1'b0; run_kind <= 2'd0;
            null_state <= 1'b1; core_kind <= 2'd0; core_cmd <= 16'd0; core_opin <= 96'd0;
            creg_wdata <= 32'd0; biu_waddr <= 3'd0; biu_wdata <= 80'd0;
        end else begin
            if (core_done) begin
                if (run_kind == K_ST) mid_trap <= (trapm != 8'd0);
                else if (trapm != 8'd0) exc_pend <= 1'b1;
            end
            if (acc && acc_rd) begin
                case (acc_off[4:1])
                    4'h0: begin                                     // response
                        bst <= rs_next;
                        if (bst == B_FIN) mid_trap <= 1'b0;
                        if (rs_start) begin
                            core_start <= 1'b1; core_kind <= rs_kind; core_cmd <= cmd; run_kind <= rs_kind;
                            mid_trap <= 1'b0;
                        end
                        if (bst == B_CMD && !core_busy && !(is_arith && exc_rep) && cmd_ok) begin
                            if (opc == 3'b010 && fmt != 3'b111) begin ocnt <= nl_fmt; oidx <= 2'd0; end
                            if (opc == 3'b100) begin ocnt <= cn; oidx <= 2'd0; clist <= clst; end
                            if (opc == 3'b101) begin ocnt <= cn; oidx <= 2'd0; obuf <= ctl_obuf; mid_trap <= 1'b0; end
                            if (opc[2:1] == 2'b11) begin msk <= cmd[7:0]; lidx <= 2'd0; end
                        end
                        if (bst == B_CONV && !core_busy) begin ocnt <= nl_fmt; oidx <= 2'd0; obuf <= core_opout; end
                        if (bst == B_COND && !core_busy && !exc_rep && !cnd[5] && bsun_hit) bsun_set <= 1'b1;
                    end
                    4'h2: begin                                     // save
                        if (!core_busy && !null_state && bst != B_SAVE && bst != B_REST) begin
                            bst <= B_SAVE; fidx <= 4'd0; pend_snap <= exc_pend; exc_pend <= 1'b0;
                        end
                    end
                    4'h8: begin                                     // operand read
                        if (bst == B_OPOUT) begin
                            oidx <= oidx + 2'd1;
                            if (last_o) bst <= B_FIN;
                        end else if (bst == B_MREG && opc[0]) begin
                            lidx <= (lidx == 2'd2) ? 2'd0 : lidx + 2'd1;
                            if (lidx == 2'd2) begin
                                msk[mh] <= 1'b0;
                                if ((msk & ~(8'd1 << mh)) == 8'd0) begin bst <= B_REL; rel_word <= 16'h0802; end
                            end
                        end else if (bst == B_SAVE) begin
                            fidx <= fidx + 4'd1;
                            if (fidx == 4'd13) bst <= B_IDLE;
                        end
                    end
                    4'hA: begin                                     // register select
                        if (bst == B_RSEL) begin
                            if (msk == 8'd0) begin bst <= B_REL; rel_word <= 16'h0802; end
                            else bst <= B_MREG;
                        end
                    end
                    default: ;
                endcase
            end
            if (acc && !acc_rd) begin
                case (acc_off[4:1])
                    4'h1: if (wd16[0]) bst <= B_IDLE;               // control: AB aborts the dialog
                    4'h3: begin                                     // restore
                        if (wd16[15:8] == 8'h00) begin
                            null_reset <= 1'b1; null_state <= 1'b1; exc_pend <= 1'b0; mid_trap <= 1'b0;
                            rresp <= 16'h0000; bst <= B_IDLE;
                        end else if (wd16 == 16'h1F38) begin
                            rresp <= 16'h1F38; bst <= B_REST; fidx <= 4'd0;
                        end else begin
                            rresp <= 16'h0200; bst <= B_IDLE;
                        end
                    end
                    4'h5: begin cmd <= wd16; bst <= B_CMD; null_state <= 1'b0; end      // command
                    4'h7: begin cnd <= wd16[5:0]; bst <= B_COND; null_state <= 1'b0; end // condition
                    4'h8: begin                                     // operand write
                        if (bst == B_OPIN) begin
                            oidx <= oidx + 2'd1;
                            case (oidx)
                                2'd0: core_opin[95:64] <= acc_wd;
                                2'd1: core_opin[63:32] <= acc_wd;
                                default: core_opin[31:0] <= acc_wd;
                            endcase
                            if (opc == 3'b100) begin
                                creg_wdata <= acc_wd;
                                if (clist[2]) begin fpcr_we <= 1'b1; clist[2] <= 1'b0; end
                                else if (clist[1]) begin fpsr_we <= 1'b1; clist[1] <= 1'b0; end
                                else begin fpiar_we <= 1'b1; clist[0] <= 1'b0; end
                            end
                            if (last_o) begin
                                bst <= B_REL;
                                if (opc == 3'b010) begin
                                    rel_word <= 16'h0900;
                                    core_start <= 1'b1; core_kind <= K_GENM; core_cmd <= cmd; run_kind <= K_GENM;
                                end else rel_word <= 16'h0802;
                            end
                        end else if (bst == B_DYN) begin
                            msk <= acc_wd[7:0]; bst <= B_TM;
                        end else if (bst == B_MREG && !opc[0]) begin
                            lidx <= (lidx == 2'd2) ? 2'd0 : lidx + 2'd1;
                            if (lidx == 2'd0) stg[63:32] <= acc_wd;
                            if (lidx == 2'd1) stg[31:0]  <= acc_wd;
                            if (lidx == 2'd2) begin
                                biu_we <= 1'b1; biu_waddr <= mreg; biu_wdata <= {stg[63:48], stg[31:0], acc_wd};
                                msk[mh] <= 1'b0;
                                if ((msk & ~(8'd1 << mh)) == 8'd0) begin bst <= B_REL; rel_word <= 16'h0802; end
                            end
                        end else if (bst == B_REST) begin
                            if (fidx == 4'd0) exc_pend <= ~acc_wd[27];
                            fidx <= fidx + 4'd1;
                            if (fidx == 4'd13) begin bst <= B_IDLE; null_state <= 1'b0; end
                        end
                    end
                    4'hC: begin creg_wdata <= acc_wd; fpiar_we <= 1'b1; end  // instruction address
                    default: ;
                endcase
            end
        end
    end
    wire unused_ok = &{1'b0, stg[47:32], acc_off[0], clist[0]};
endmodule
`default_nettype wire
