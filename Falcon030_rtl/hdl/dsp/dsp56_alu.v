// pass 23 (synthesis step 5): data ALU + MAC accumulate/round as its own combinational module (was task do_alu
// inlined into the T0 process). Inputs are core state that only changes on T0 edges (mp_r: T2 edge), so the outputs
// seen inside the T0 process (before its blocking updates propagate) equal what the old do_alu computed there.
`default_nettype none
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
    reg [55:0] alu_d, alu_o, alu_s, t56, frac; reg [56:0] alu_t; reg alu_c, alu_v; reg [23:0] lg; reg [1:0] q;
    reg signed [47:0] mp;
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
    task alu_flags; input [55:0] rr; input cflag; input vflag; begin
        ccr[0] = cflag; ccr[1] = vflag; ccr[2] = (rr == 56'h0); ccr[3] = rr[55];
        ccr[4] = unorm(rr); ccr[5] = ext_used(rr); ccr[6] = ccr[6] | vflag;
    end endtask
    task alu_add; input [55:0] d; input [55:0] s; input cin; begin
        alu_t = {1'b0, d} + {1'b0, s} + {56'h0, cin}; alu_r = alu_t[55:0]; alu_c = alu_t[56];
        alu_v = (d[55] == s[55]) && (alu_r[55] != d[55]); end endtask
    task alu_sub; input [55:0] d; input [55:0] s; input cin; begin
        alu_t = {1'b0, d} - {1'b0, s} - {56'h0, cin}; alu_r = alu_t[55:0]; alu_c = alu_t[56];
        alu_v = (d[55] != s[55]) && (alu_r[55] != d[55]); end endtask
    task logic_flags; input [23:0] v; begin ccr[3] = v[23]; ccr[2] = (v == 24'h0); ccr[1] = 1'b0; end endtask
    always @* begin
        ill = 1'b0; alu_c = 1'b0; alu_v = 1'b0; alu_t = 57'h0; t56 = 56'h0; frac = 56'h0; alu_s = 56'h0; lg = 24'h0; q = 2'd0; mp = 48'sh0;
        alu_we = 1'b1; ccr = sr[7:0];
        alu_d = op[3] ? b : a; alu_o = op[3] ? a : b; alu_r = alu_d;
        if (op[7]) begin                                            // MPY/MPYR/MAC/MACR
            mp = mp_r;                                                // registered at the T2 edge (below)
            frac = {{7{mp[47]}}, mp, 1'b0};
            if (op[2]) frac = -frac;
            if (op[1]) alu_add(alu_d, frac, 1'b0); else begin alu_r = frac; alu_v = 1'b0; end
            if (op[0]) begin t56 = rnd56(alu_r); if (!alu_v) alu_v = (alu_r[55] != t56[55]) && !alu_r[55]; alu_r = t56; end
            alu_flags(alu_r, ccr[0], alu_v);                          // C not affected
        end else case (op[6:4])
            3'b000: case (op[2:0])
                3'd0: alu_we = 1'b0;                                      // MOVE
                3'd1: alu_r = alu_o;                                      // TFR B,A (no CCR change)
                3'd2: begin t56 = {alu_d[55], alu_d[55:1]}; alu_add(t56, alu_o, 1'b0); alu_flags(alu_r, alu_c, alu_v); end // ADDR
                3'd3: begin alu_we = 1'b0; alu_flags(alu_d, ccr[0], 1'b0); end // TST (C unchanged)
                3'd5: begin alu_we = 1'b0; alu_sub(alu_d, alu_o, 1'b0); alu_flags(alu_r, alu_c, alu_v); end // CMP
                3'd6: begin t56 = {alu_d[55], alu_d[55:1]}; alu_sub(t56, alu_o, 1'b0); alu_flags(alu_r, alu_c, alu_v); end // SUBR
                3'd7: begin alu_we = 1'b0;                                // CMPM
                      alu_sub(alu_d[55] ? -alu_d : alu_d, alu_o[55] ? -alu_o : alu_o, 1'b0); alu_flags(alu_r, alu_c, alu_v); end
                default: begin alu_we = 1'b0; ill = 1'b1; end
                endcase
            3'b001: case (op[2:0])
                3'd0: begin alu_add(alu_d, alu_o, 1'b0); alu_flags(alu_r, alu_c, alu_v); end     // ADD
                3'd1: begin alu_r = rnd56(alu_d); alu_v = (alu_d[55] != alu_r[55]) && !alu_d[55]; alu_flags(alu_r, ccr[0], alu_v); end // RND
                3'd2: begin alu_add({alu_d[54:0], 1'b0}, alu_o, 1'b0); alu_v = alu_v | (alu_d[55] ^ alu_d[54]); alu_flags(alu_r, alu_c, alu_v); end // ADDL
                3'd3: begin alu_r = 56'h0; ccr[1] = 0; ccr[2] = 1; ccr[3] = 0; ccr[4] = 1; ccr[5] = 0; end // CLR
                3'd4: begin alu_sub(alu_d, alu_o, 1'b0); alu_flags(alu_r, alu_c, alu_v); end     // SUB
                3'd6: begin alu_sub({alu_d[54:0], 1'b0}, alu_o, 1'b0); alu_v = alu_v | (alu_d[55] ^ alu_d[54]); alu_flags(alu_r, alu_c, alu_v); end // SUBL
                3'd7: begin alu_r[47:24] = ~alu_d[47:24]; logic_flags(alu_r[47:24]); end         // NOT
                default: begin alu_we = 1'b0; ill = 1'b1; end
                endcase
            3'b010, 3'b011: begin
                alu_s = op[4] ? sx48({y1, y0}) : sx48({x1, x0});
                case (op[2:0])
                3'd0: begin alu_add(alu_d, alu_s, 1'b0); alu_flags(alu_r, alu_c, alu_v); end     // ADD X/Y
                3'd1: begin alu_add(alu_d, alu_s, ccr[0]); alu_flags(alu_r, alu_c, alu_v); end   // ADC
                3'd2: if (op[4]) begin alu_r = {alu_d[54:0], 1'b0}; alu_flags(alu_r, alu_d[55], alu_d[55] ^ alu_d[54]); end // ASL
                      else begin alu_r = {alu_d[55], alu_d[55:1]}; alu_flags(alu_r, alu_d[0], 1'b0); end                 // ASR
                3'd3: if (op[4]) begin alu_r[47:24] = {alu_d[46:24], 1'b0}; ccr[0] = alu_d[47]; logic_flags(alu_r[47:24]); end // LSL
                      else begin alu_r[47:24] = {1'b0, alu_d[47:25]}; ccr[0] = alu_d[24]; logic_flags(alu_r[47:24]); end    // LSR
                3'd4: begin alu_sub(alu_d, alu_s, 1'b0); alu_flags(alu_r, alu_c, alu_v); end     // SUB X/Y
                3'd5: begin alu_sub(alu_d, alu_s, ccr[0]); alu_flags(alu_r, alu_c, alu_v); end   // SBC
                3'd6: if (op[4]) begin alu_sub(56'h0, alu_d, 1'b0); alu_flags(alu_r, ccr[0], alu_v); end // NEG: C not affected (UM A-174 CCR list; pass 9 FIX, Hatari diff)
                      else begin alu_r = alu_d[55] ? -alu_d : alu_d; alu_flags(alu_r, ccr[0], alu_d == 56'h80000000000000); end // ABS
                default: if (op[4]) begin alu_r[47:24] = {alu_d[46:24], ccr[0]}; ccr[0] = alu_d[47]; logic_flags(alu_r[47:24]); end // ROL
                      else begin alu_r[47:24] = {ccr[0], alu_d[47:25]}; ccr[0] = alu_d[24]; logic_flags(alu_r[47:24]); end         // ROR
                endcase
            end
            default: begin                                            // 1xx: X0 Y0 X1 Y1 sources
                q = op[5:4];
                lg = (q == 2'd0) ? x0 : (q == 2'd1) ? y0 : (q == 2'd2) ? x1 : y1;
                alu_s = sx24(lg);
                case (op[2:0])
                3'd0: begin alu_add(alu_d, alu_s, 1'b0); alu_flags(alu_r, alu_c, alu_v); end
                3'd1: alu_r = alu_s;                                      // TFR S,D
                3'd2: begin alu_r[47:24] = alu_d[47:24] | lg; logic_flags(alu_r[47:24]); end
                3'd3: begin alu_r[47:24] = alu_d[47:24] ^ lg; logic_flags(alu_r[47:24]); end
                3'd4: begin alu_sub(alu_d, alu_s, 1'b0); alu_flags(alu_r, alu_c, alu_v); end
                3'd5: begin alu_we = 1'b0; alu_sub(alu_d, alu_s, 1'b0); alu_flags(alu_r, alu_c, alu_v); end
                3'd6: begin alu_r[47:24] = alu_d[47:24] & lg; logic_flags(alu_r[47:24]); end
                default: begin alu_we = 1'b0;
                      alu_sub(alu_d[55] ? -alu_d : alu_d, alu_s[55] ? -alu_s : alu_s, 1'b0); alu_flags(alu_r, alu_c, alu_v); end
                endcase
            end
        endcase
    end
endmodule
`default_nettype wire
