// falcon_blt_port.v - P160: blitter <-> SDRAM arbiter CPU-port glue (clk_cpu), replaces the blt_*_c register glue of falcon_soc.v
//
// FalconFPGA, Falcon030_rtl. Copyright (C) 2026 FalconFPGA project (dave-1024).
// SPDX-License-Identifier: GPL-3.0-or-later
//
// Same clock-domain rules as SDR-1 S8f (falcon_soc.v): the blitter (clk_32) never touches clk_sd. Every clk_32 -> clk_cpu
// path is a flop (or one LUT) into a clk_cpu flop (31.25 ns), every clk_sd -> clk_cpu path is a clk_sd flop into a clk_cpu
// flop (12.5 ns, as falcon_bus), and every clk_cpu -> clk_32 path is a clk_cpu flop into clk_32 logic (31.25 ns).
// What changed against S8f: the 4-phase request / acknowledge loop with the controller now lives here, in one clock domain
// (clk_cpu), and the blitter sees a request TOGGLE (m_tgl) and an accept toggle (acc_tgl) instead of a level that had to be
// released across three domains before the next request. That loop was the whole write cost (7 bus clocks per cycle):
//   - a blitter write is posted: the wrapper answers DTACK as soon as the request register is free (4 clock cycle);
//   - the controller's early acknowledge (cpu_eack, 5 clk_sd = 62.5 ns before cpu_q / cpu_ack, a fixed offset) is
//     passed on as m_eack, so a read's DTACK comes one clk_cpu before the data (which is exactly one clk_cpu after eack);
//   - one request in flight at the controller, one waiting in the wrapper (2-deep write posting, back pressure otherwise).
// cpu_ph is a free-running clk_cpu toggle: falcon_blitter derives its 16 MHz bus phases from it, so the bus phase no longer
// depends on the (random) clk_32 edge parity at which the core reset was released.
module falcon_blt_port (
    input  wire        clk_cpu,
    // blitter (clk_32 flops), valid only while blt_g32
    input  wire        blt_g32,
    input  wire        m_tgl,
    input  wire [23:1] m_a,
    input  wire        m_we,
    input  wire [15:0] m_wdata,
    // to the blitter (clk_cpu flops)
    output reg         acc_tgl = 1'b0,    // = m_tgl once the request is taken into the port
    output wire        g_busy,            // a request is at the controller (until its ack has been seen)
    output reg         m_eack = 1'b0,     // early ack of the request in flight (read)
    output reg         m_ack = 1'b0,      // controller ack (clk_cpu copy of cpu_ack)
    output reg  [15:0] m_rdata = 16'h0000,
    output reg         cpu_ph = 1'b0,
    // controller CPU port (clk_sd flops in; muxed request out)
    input  wire        mem_ack,
    input  wire        mem_eack,
    input  wire [15:0] mem_rdata,
    input  wire        cpu_req,           // falcon_bus request (cpu_run & mem_req)
    input  wire [24:1] cpu_a,
    input  wire        cpu_we,
    input  wire [1:0]  cpu_be,
    input  wire [15:0] cpu_d,
    output reg         blt_g_c = 1'b0,
    output wire        a_cpu_req,
    output wire [24:1] a_cpu_a,
    output wire        a_cpu_we,
    output wire [1:0]  a_cpu_be,
    output wire [15:0] a_cpu_d
);
    reg         g_req = 1'b0;
    reg         g_rd  = 1'b0;
    reg  [23:1] g_a   = 23'd0;
    reg         g_we  = 1'b0;
    reg  [15:0] g_wd  = 16'h0000;
    assign g_busy = g_req;
    wire g_new = (m_tgl != acc_tgl);
    always @(posedge clk_cpu) begin
        cpu_ph  <= ~cpu_ph;
        blt_g_c <= blt_g32;
        m_ack   <= mem_ack;
        m_rdata <= mem_rdata;
        m_eack  <= mem_eack && g_req && g_rd;
        if (g_req) begin
            if (m_ack) g_req <= 1'b0;                       // controller has taken the request (posted write) / returned the read
        end else begin
            g_a <= m_a; g_we <= m_we; g_wd <= m_wdata;      // follow the wrapper's request registers until a request is taken
            if (g_new && blt_g_c && !m_ack) begin           // m_ack low: the controller has released its ack (4-phase)
                g_req <= 1'b1; g_rd <= !m_we; acc_tgl <= m_tgl;
            end
        end
    end
    assign a_cpu_req = blt_g_c ? g_req : cpu_req;
    assign a_cpu_a   = blt_g_c ? {1'b0, g_a} : cpu_a;
    assign a_cpu_we  = blt_g_c ? g_we : cpu_we;
    assign a_cpu_be  = blt_g_c ? 2'b11 : cpu_be;
    assign a_cpu_d   = blt_g_c ? g_wd : cpu_d;
endmodule
