// pass 43 (timing): data ALU restructured around ONE shared 56-bit adder (X + Y + cin) plus one rounding incrementer,
// both explicit carry chains (generate chains of Gowin ALU primitives in synthesis, '+' in simulation; inline, not a submodule, so
// the chains stay inside dsp56_alu). Was (pass 23..42, now
// rtl/dsp56_alu_ref.v, still simulated as u_alu_chk and compared every T0): one adder per case, the convergent rounding
// increment and the CMPM/ABS negations synthesised by Gowin as ~16-LUT ripple chains (ccr cone 29-32 levels).
//   subtract       d - s - c  = d + ~s + !c        (C = borrow = !cout)
//   MPY/MAC        d + (frac ^ {56{neg}}) + neg    (d = 0 for MPY)
//   ABS            (d ^ {56{sd}}) + sd
//   NEG            0 + ~d + 1
//   CMPM |d|-|m| = (d^Sd) + (m^~Sm) + sd + !sm: the extra sd at bit 0 goes through one carry-save layer
//                  (S = Xd ^ Ym ^ Z, C = maj << 1, Z = {55'b0, sd}), the adder adds S + C + !sm; true 57-bit carry =
//                  cout ^ maj[55] (the CSA carry shifted out), borrow = !(cout ^ maj[55]).
//   round          t[55:22] = r[55:22] + (2^k >> 22), k = 22/23/24 per scaling mode; tie fix and low clear in parallel.
// Same results/flags as the reference for every op (alu_r only matters when alu_we; the core ignores it otherwise and
// the T0 check compares it only then). Scaling modes, E/U/L as UM 6.4.2 (see dsp56_alu_ref.v comments).
`default_nettype none
`ifdef SYNTHESIS
`define DSP56_ALU_PRIM
`elsif __ICARUS__
`else
`define DSP56_ALU_PRIM
`endif
module dsp56_alu (
    input  wire [7:0]  op,
    input  wire [55:0] a, b,
    input  wire [23:0] x0, x1, y0, y1,
    input  wire [15:0] sr,
    input  wire signed [47:0] mp_r,
    output reg  [55:0] alu_r,
    output reg         alu_we,
    output reg  [7:0]  ccr,
    output reg         ill
);
    genvar gi;
    localparam [55:0] MIN56 = 56'h80000000000000;
    wire [1:0] sm = sr[11:10];
    wire m01 = (sm == 2'b01), m10 = (sm == 2'b10), m00 = !m01 && !m10;   // 11 = reserved, as 00
    function ext_used;     input [55:0] v; begin
        ext_used = m01 ? !((v[55:48] == 8'h00) || (v[55:48] == 8'hFF)) :
                   m10 ? !((v[55:46] == 10'h000) || (v[55:46] == 10'h3FF)) :
                         !((v[55:47] == 9'h000) || (v[55:47] == 9'h1FF)); end endfunction
    function unorm; input [55:0] v; begin
        unorm = m01 ? !(v[48] ^ v[47]) : m10 ? !(v[46] ^ v[45]) : !(v[47] ^ v[46]); end endfunction

    // ---------------------------------------------------------------- operands (op-only decode is static)
    wire [55:0] d = op[3] ? b : a;
    wire [55:0] o = op[3] ? a : b;
    wire [1:0]  q = op[5:4];
    wire [23:0] lg = (q == 2'd0) ? x0 : (q == 2'd1) ? y0 : (q == 2'd2) ? x1 : y1;
    wire [55:0] s24 = {{8{lg[23]}}, lg, 24'h0};
    wire [55:0] s48 = op[4] ? {{8{y1[23]}}, y1, y0} : {{8{x1[23]}}, x1, x0};
    wire [55:0] frac = {{7{mp_r[47]}}, mp_r, 1'b0};
    wire mac = op[7];
    wire [2:0] g = op[6:4], f = op[2:0];
    wire g0 = !mac && g == 3'd0, g1 = !mac && g == 3'd1, gxy = !mac && g[2:1] == 2'b01, gr = !mac && g[2];
    // adder op classes
    wire o_addo  = (g1 && f == 3'd0);                          // ADD B,A
    wire o_subo  = (g0 && f == 3'd5) || (g1 && f == 3'd4);     // CMP B,A / SUB B,A
    wire o_addr  = (g0 && f == 3'd2), o_subr = (g0 && f == 3'd6);
    wire o_addl  = (g1 && f == 3'd2), o_subl = (g1 && f == 3'd6);
    wire o_rnd   = (g1 && f == 3'd1);
    wire o_adds  = ((gxy || gr) && f == 3'd0) || (gxy && f == 3'd1);                // ADD S / ADC
    wire o_subs  = ((gxy || gr) && f == 3'd4) || (gxy && f == 3'd5) || (gr && f == 3'd5);   // SUB S / SBC / CMP S
    wire o_neg   = (gxy && f == 3'd6 && op[4]), o_abs = (gxy && f == 3'd6 && !op[4]);
    wire o_cmpm  = (g0 && f == 3'd7) || (gr && f == 3'd7);
    wire o_carry = gxy && (f == 3'd1 || f == 3'd5);            // ADC / SBC use C
    wire [55:0] m = g0 ? o : s24;                              // CMPM source
    wire sd = d[55], smm = m[55];
    // CMPM carry-save layer
    wire [55:0] xd = d ^ {56{sd}}, ym = m ^ {56{!smm}};
    wire [55:0] csa_s = xd ^ ym ^ {55'h0, sd};
    wire [55:0] csa_c = (xd & ym) | (xd & {55'h0, sd}) | (ym & {55'h0, sd});
    reg  [55:0] X, Y; reg cin;
    always @* begin
        X = d; Y = 56'h0; cin = 1'b0;
        if (mac)                 begin X = op[1] ? d : 56'h0; Y = frac ^ {56{op[2]}}; cin = op[2]; end
        else if (o_addo)         begin Y = o; end
        else if (o_subo)         begin Y = ~o; cin = 1'b1; end
        else if (o_addr)         begin X = {d[55], d[55:1]}; Y = o; end
        else if (o_subr)         begin X = {d[55], d[55:1]}; Y = ~o; cin = 1'b1; end
        else if (o_addl)         begin X = {d[54:0], 1'b0}; Y = o; end
        else if (o_subl)         begin X = {d[54:0], 1'b0}; Y = ~o; cin = 1'b1; end
        else if (o_adds)         begin Y = gr ? s24 : s48; cin = o_carry & sr[0]; end
        else if (o_subs)         begin Y = ~(gr ? s24 : s48); cin = !(o_carry & sr[0]); end
        else if (o_neg)          begin X = 56'h0; Y = ~d; cin = 1'b1; end
        else if (o_abs)          begin X = xd; cin = sd; end
        else if (o_cmpm)         begin X = csa_s; Y = {csa_c[54:0], 1'b0}; cin = !smm; end
        // o_rnd and the rest: X = d, Y = 0, cin = 0 (sum = d)
    end
    wire [55:0] sum; wire cout;
`ifdef DSP56_ALU_PRIM
    // explicit carry chain: a bottom cell turns the carry-in into the chain carry (I0 = I1 = carry-in -> COUT), then
    // one ADD cell per bit (SUM = I0 ^ I1 ^ CIN, COUT = I0 ^ I1 ? CIN : I0)
    wire [56:0] ad_c; wire ad_c0u;
    ALU #(.ALU_MODE(0)) ad_b0 (.I0(cin), .I1(cin), .I3(1'b0), .CIN(1'b0), .SUM(ad_c0u), .COUT(ad_c[0]));
    generate for (gi = 0; gi < 56; gi = gi + 1) begin : ad_g
        ALU #(.ALU_MODE(0)) u_b (.I0(X[gi]), .I1(Y[gi]), .I3(1'b0), .CIN(ad_c[gi]), .SUM(sum[gi]), .COUT(ad_c[gi+1]));
    end endgenerate
    assign cout = ad_c[56];
`else
    assign {cout, sum} = {1'b0, X} + {1'b0, Y} + {{56{1'b0}}, cin};
`endif
    wire ovf = (X[55] == Y[55]) && (sum[55] != X[55]);

    // ---------------------------------------------------------------- convergent rounding of sum (MACR/MPYR/RND)
    wire [33:0] inc; wire inc_co;
    wire [33:0] rnd_x = sum[55:22], rnd_y = {31'h0, m01, m00, m10};
`ifdef DSP56_ALU_PRIM
    // explicit carry chain: a bottom cell turns the carry-in into the chain carry (I0 = I1 = carry-in -> COUT), then
    // one ADD cell per bit (SUM = I0 ^ I1 ^ CIN, COUT = I0 ^ I1 ? CIN : I0)
    wire [34:0] rn_c; wire rn_c0u;
    ALU #(.ALU_MODE(0)) rn_b0 (.I0(1'b0), .I1(1'b0), .I3(1'b0), .CIN(1'b0), .SUM(rn_c0u), .COUT(rn_c[0]));
    generate for (gi = 0; gi < 34; gi = gi + 1) begin : rn_g
        ALU #(.ALU_MODE(0)) u_b (.I0(rnd_x[gi]), .I1(rnd_y[gi]), .I3(1'b0), .CIN(rn_c[gi]), .SUM(inc[gi]), .COUT(rn_c[gi+1]));
    end endgenerate
    assign inc_co = rn_c[34];
`else
    assign {inc_co, inc} = {1'b0, rnd_x} + {1'b0, rnd_y} + {{34{1'b0}}, 1'b0};
`endif
    wire z21 = (sum[21:0] == 22'h0);
    wire tie = m01 ? (sum[24] && !sum[23] && !sum[22] && z21) : m10 ? (sum[22] && z21) : (sum[23] && !sum[22] && z21);
    wire [55:0] t = {inc[33:4], inc[3] & !(m01 && tie), inc[2] & !m01 & !(m00 && tie), inc[1] & m10 & !tie, 23'h0};
    wire rnd_v = inc[33] && !sum[55];                          // (r55 != t55) && !r55
    wire do_rnd = (mac && op[0]) || o_rnd;
    wire [55:0] rar = do_rnd ? t : sum;

    // ---------------------------------------------------------------- results and flags
    wire dm = (d == MIN56), mmin = g0 && (o == MIN56);
    reg c_ar, v_ar;
    always @* begin
        // carry / overflow of the arithmetic class
        c_ar = sr[0]; v_ar = 1'b0;
        if (mac)                          begin v_ar = op[1] & ovf; end
        else if (o_addo || o_addr || o_addl || o_adds) begin c_ar = cout; v_ar = ovf; end
        else if (o_subo || o_subr || o_subl || o_subs) begin c_ar = !cout; v_ar = ovf; end
        else if (o_neg)                   begin v_ar = ovf; end
        else if (o_abs)                   begin v_ar = dm; end
        else if (o_cmpm)                  begin c_ar = !(cout ^ csa_c[55]); v_ar = (dm != mmin) && (sum[55] != dm); end
        if (o_addl || o_subl) v_ar = v_ar | (d[55] ^ d[54]);
        if (do_rnd) v_ar = v_ar | rnd_v;
    end
    wire arith = mac || o_addo || o_subo || o_addr || o_subr || o_addl || o_subl || o_rnd || o_adds || o_subs || o_neg || o_abs || o_cmpm;
    task flags56; input [55:0] rr; input cflag; input vflag; begin
        ccr[0] = cflag; ccr[1] = vflag; ccr[2] = (rr == 56'h0); ccr[3] = rr[55];
        ccr[4] = unorm(rr); ccr[5] = ext_used(rr); ccr[6] = sr[6] | vflag;
    end endtask
    task logic_flags; input [23:0] v; begin ccr[3] = v[23]; ccr[2] = (v == 24'h0); ccr[1] = 1'b0; end endtask
    reg [23:0] lr;
    always @* begin
        ill = 1'b0; alu_we = 1'b1; ccr = sr[7:0]; alu_r = d; lr = d[47:24];
        if (arith) begin
            alu_r = rar; flags56(rar, c_ar, v_ar);
            if ((g0 && (f == 3'd5 || f == 3'd7)) || (gr && (f == 3'd5 || f == 3'd7))) alu_we = 1'b0;   // CMP / CMPM
        end else case (g)
            3'd0: case (f)
                3'd0: alu_we = 1'b0;                                                       // MOVE
                3'd1: alu_r = o;                                                           // TFR B,A
                3'd3: begin alu_we = 1'b0; flags56(d, sr[0], 1'b0); end                    // TST
                default: begin alu_we = 1'b0; ill = 1'b1; end                              // 4
                endcase
            3'd1: case (f)
                3'd3: begin alu_r = 56'h0; ccr[1] = 0; ccr[2] = 1; ccr[3] = 0; ccr[4] = 1; ccr[5] = 0; end // CLR
                3'd7: begin lr = ~d[47:24]; alu_r[47:24] = lr; logic_flags(lr); end           // NOT
                default: begin alu_we = 1'b0; ill = 1'b1; end                              // 5
                endcase
            3'd2, 3'd3: case (f)
                3'd2: if (op[4]) begin alu_r = {d[54:0], 1'b0}; flags56({d[54:0], 1'b0}, d[55], d[55] ^ d[54]); end // ASL
                      else begin alu_r = {d[55], d[55:1]}; flags56({d[55], d[55:1]}, d[0], 1'b0); end             // ASR
                3'd3: begin lr = op[4] ? {d[46:24], 1'b0} : {1'b0, d[47:25]}; alu_r[47:24] = lr;               // LSL/LSR
                      ccr[0] = op[4] ? d[47] : d[24]; logic_flags(lr); end
                default: begin lr = op[4] ? {d[46:24], sr[0]} : {sr[0], d[47:25]}; alu_r[47:24] = lr;          // ROL/ROR
                      ccr[0] = op[4] ? d[47] : d[24]; logic_flags(lr); end
                endcase
            default: case (f)                                                              // 1xx (gr)
                3'd1: alu_r = s24;                                                         // TFR S,D
                3'd2: begin lr = d[47:24] | lg; alu_r[47:24] = lr; logic_flags(lr); end
                3'd3: begin lr = d[47:24] ^ lg; alu_r[47:24] = lr; logic_flags(lr); end
                default: begin lr = d[47:24] & lg; alu_r[47:24] = lr; logic_flags(lr); end // 6
                endcase
        endcase
    end
endmodule
`default_nettype wire
