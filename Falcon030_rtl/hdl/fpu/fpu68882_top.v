`timescale 1ns/1ps
// fpu68882_top.v - MC68882 FPU on the FalconFPGA 030 bus (CPU-space coprocessor cycles)
//
// FalconFPGA fpu68882 (first-go MC68882 model). SPDX-License-Identifier: GPL-3.0-or-later
//
// Port names follow hdl/bus/falcon_bus.v (clk_cpu domain, WF68K30L signals).  The FPU
// answers CPU-space cycles FC=7, A19:16 = %0010 (coprocessor), A15:13 = CPID (1 = FPU),
// A4:0 = CIR offset, as a 32-bit port (DSACK1/0 both asserted, like a 68882 on the 030
// bus).  fpu_sel is combinational from the address phase so falcon_bus can route the
// cycle here instead of its IACK path (falcon_bus today sends EVERY FC=7 cycle to S_IACK;
// see README.md "Integration").  cp_space flags any coprocessor cycle: falcon_bus should
// BERR the ones with another CPID (the 68030 turns that BERR into an F-line trap).
// Timing: AS seen -> one clock for DS / write data -> access -> DSACK; DSACK is held until
// AS negates (asynchronous-bus style, as falcon_bus does for its own ports).
`default_nettype none
module fpu68882_top #(
    parameter [2:0] CPID = 3'b001
) (
    input  wire        clk,
    input  wire        reset,
    input  wire [31:0] cpu_a,
    input  wire [31:0] cpu_dout,
    output reg  [31:0] cpu_din,
    input  wire        cpu_as_n,
    input  wire        cpu_ds_n,
    input  wire        cpu_rw,
    input  wire [1:0]  cpu_siz,
    input  wire [2:0]  cpu_fc,
    output wire        cp_space,      // any coprocessor CPU-space cycle (A19:16 = 2)
    output wire        fpu_sel,       // ... addressed to this FPU's CPID
    output reg  [1:0]  fpu_dsack_n,
    output wire        fpu_ack,       // BUS-A: fpu_dsack_n goes to 00 on this edge (combinational, = acc)
    output wire        fpu_berr_n,
    output wire        fpu_null_state // debug: FPU in reset / null state
);
    assign cp_space   = (cpu_fc == 3'b111) && (cpu_a[19:16] == 4'b0010);
    assign fpu_sel    = cp_space && (cpu_a[15:13] == CPID);
    assign fpu_berr_n = 1'b1;

    localparam [1:0] T_IDLE = 2'd0, T_WAIT = 2'd1, T_ACC = 2'd2, T_END = 2'd3;
    reg [1:0] ts;
    // slim T1: an access whose AS and DS are both seen in T_IDLE is answered at once (one clock
    // sooner); a write whose DS comes later still goes through T_WAIT/T_ACC.
    wire hit0 = (ts == T_IDLE) && !cpu_as_n && fpu_sel && !cpu_ds_n;
    wire acc = (ts == T_ACC) || hit0;
    assign fpu_ack = acc;
    wire [31:0] rdata;

    always @(posedge clk) begin
        if (reset) begin
            ts <= T_IDLE; fpu_dsack_n <= 2'b11; cpu_din <= 32'hFFFF_FFFF;
        end else case (ts)
            T_IDLE: if (hit0) begin cpu_din <= rdata; fpu_dsack_n <= 2'b00; ts <= T_END; end
                    else if (!cpu_as_n && fpu_sel) ts <= T_WAIT;
            T_WAIT: if (cpu_as_n) ts <= T_IDLE; else if (!cpu_ds_n) ts <= T_ACC;
            T_ACC:  begin cpu_din <= rdata; fpu_dsack_n <= 2'b00; ts <= T_END; end
            default: if (cpu_as_n) begin fpu_dsack_n <= 2'b11; ts <= T_IDLE; end
        endcase
    end

    wire        core_start, core_busy, core_done;
    wire [1:0]  core_kind;
    wire [15:0] core_cmd;
    wire [95:0] core_opin, core_opout;
    wire [31:0] fpcr, fpsr, fpiar, creg_wdata;
    wire        fpcr_we, fpsr_we, fpiar_we, bsun_set, null_reset;
    wire [2:0]  biu_raddr, biu_waddr;
    wire [79:0] rf_rdata, biu_wdata, exc_op;
    wire        biu_we;

    fpu68882_cir biu (
        .clk(clk), .reset(reset),
        .acc(acc), .acc_rd(cpu_rw), .acc_off(cpu_a[4:0]), .acc_wd(cpu_dout), .acc_rdata(rdata),
        .core_start(core_start), .core_kind(core_kind), .core_cmd(core_cmd), .core_opin(core_opin),
        .core_busy(core_busy), .core_done(core_done), .core_opout(core_opout),
        .fpcr(fpcr), .fpsr(fpsr), .fpiar(fpiar),
        .fpcr_we(fpcr_we), .fpsr_we(fpsr_we), .fpiar_we(fpiar_we), .creg_wdata(creg_wdata),
        .bsun_set(bsun_set), .null_reset(null_reset),
        .biu_raddr(biu_raddr), .rf_rdata(rf_rdata), .biu_we(biu_we), .biu_waddr(biu_waddr),
        .biu_wdata(biu_wdata), .exc_op(exc_op), .null_state(fpu_null_state));

    fpu68882_core core (
        .clk(clk), .reset(reset),
        .start(core_start), .kind(core_kind), .cmd(core_cmd), .opin(core_opin),
        .busy(core_busy), .done(core_done), .opout(core_opout),
        .fpcr(fpcr), .fpsr(fpsr), .fpiar(fpiar),
        .fpcr_we(fpcr_we), .fpsr_we(fpsr_we), .fpiar_we(fpiar_we), .creg_wdata(creg_wdata),
        .bsun_set(bsun_set), .null_reset(null_reset),
        .biu_raddr(biu_raddr), .rf_rdata(rf_rdata), .biu_we(biu_we), .biu_waddr(biu_waddr),
        .biu_wdata(biu_wdata), .exc_op(exc_op));

    wire unused_ok = &{1'b0, cpu_siz, cpu_a[31:20], cpu_a[12:5]};
endmodule
`default_nettype wire
