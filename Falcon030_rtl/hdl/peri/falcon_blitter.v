// falcon_blitter.v - FAL_01: Falcon blitter at $FF8A00-$FF8A3F (replaces the instant-complete stub)
//
// FalconFPGA, Falcon030_rtl. Copyright (C) 2026 FalconFPGA project (dave-1024).
// SPDX-License-Identifier: GPL-3.0-or-later  (this wrapper only; stBlitter.sv keeps its own header)
//
// Reuses the proven FX ST/STE blitter (hdl/atarist/stBlitter.sv, Jorge Cwik,
// local copy, unchanged; board-tested on the ST core with BLTTEST/BLTMASK). It is a 68000-bus
// part, so this block gives it a small private 68000-style bus on clk_32 (enPhi1/enPhi2 alternate
// every clk_32 = 16 MHz bus, like atarist.v with cpu_16mhz_enable):
//   - CPU register cycles: falcon_core routes $FF8A00-$FF8A3F as a clk_32 ("io_ext") cycle. While
//     sel is high and done is low we start AS on enPhi2, keep it low through the next enPhi1
//     (where stBlitter latches writes) and sample the combinational read data on the following
//     enPhi2, then raise done until sel drops.
//   - Bus arbitration: stBlitter's BR (oBRn) / BGACK (busOwned) become br_want (level to clk_cpu).
//     falcon_bus grants (bus_grant, clk_cpu) only between CPU cycles and then starts no new cycle
//     until br_want drops: the same effect as BR/BG/BGACK on the 030, without touching WF68K30L.
//     bus_grant (synchronised) drives BGIn. iBGACKn/iBRn are 1 (no other masters).
//   - Shared (non-HOG) mode: stBlitter counts AS edges of all bus masters (64 blitter / 64 CPU).
//     falcon_bus toggles cpu_cyc_tog on every CPU cycle start; each toggle puts a 2-clock AS pulse
//     (A=0, not selected) on the private bus so the count includes CPU cycles.
//   - Master cycles: when the blitter owns the bus and AS+DS are low, one request to the SDRAM
//     arbiter CPU port (falcon_soc muxes it with bus_grant), 4-phase (req until ack, no new req
//     while ack is high). DTACK low until AS rises. Writes at or above $E00000 (ROM copy / IO) are
//     dropped and acknowledged, like falcon_bus ROM writes; reads go to SDRAM (ROM reads: M11g).
//   - INTn (low = done) goes to MFP GPIP3 like the ST/Falcon.
`ifndef PH_POL
`define PH_POL ~
`endif
module falcon_blitter (
    input  wire        clk_32,
    input  wire        reset,          // por | user_reset (sync, clk_32)
    input  wire        pwr_up,         // por
    // CPU register port (levels from falcon_core, clk_cpu registered, held for the IO cycle)
    input  wire        sel,
    input  wire [5:1]  a,
    input  wire        rw,             // 1 = read
    input  wire        uds, lds,
    input  wire [15:0] wdata,
    output reg  [15:0] rdata,
    output reg         done,
    // arbitration with falcon_bus (clk_cpu)
    output wire        br_want,        // blitter wants / owns the bus
    input  wire        bus_grant,      // falcon_bus: CPU is parked
    input  wire        cpu_cyc_tog,    // toggles on each CPU bus cycle start
    // SDRAM arbiter port (clk_32), used only while grant_32 is high
    output wire        grant_32,
    output reg         m_tgl,          // P160: toggles per request (falcon_blt_port.v takes it, acc_tgl follows)
    output reg  [23:1] m_a,
    output reg         m_we,
    output reg  [15:0] m_wdata,
    input  wire        acc_tgl,
    input  wire        g_busy,         // a request is at the controller
    input  wire        m_eack,         // early ack of a read in flight (clk_cpu flop)
    input  wire        m_ack,          // controller ack (clk_cpu flop)
    input  wire [15:0] m_rdata,
    input  wire        cpu_ph,         // free-running clk_cpu toggle: 16 MHz bus phase reference
    // BLI-46: blitter bus-master port to the IDE window $F00000-$F0003F (falcon_ide.v, clk_32, same sel/done port as the CPU)
    output reg         ide_sel = 1'b0, // one IDE register cycle per blitter bus cycle, low again once AS/DS rise
    output reg  [5:1]  ide_a = 5'd0,
    output reg         ide_rw = 1'b1,
    output wire        ide_uds, ide_lds,   // = ide_sel: the blitter drives one DSn for both strobes (word cycles)
    output reg  [15:0] ide_wdata = 16'h0000,
    input  wire [15:0] ide_rdata,
    input  wire        ide_done,
    output wire        irq_n,
    output wire [127:0] dbg,         // HUD: 4 x 32-bit live slots (clk_32, no handshake)
    output wire [255:0] dbg_snap     // HUD: frozen 8-entry blit-start ring (dialog debug)
);
    // 16 MHz bus phases
    // P160: phase locked to clk_cpu (cpu_ph toggles every clk_cpu edge, i.e. every other clk_32 edge); the bus phase used to
    // start wherever the clk_32 reset release happened to fall, which moved every request by one clk_32 from boot to boot.
    reg ph = 1'b0, cph_q = 1'b0;
    always @(posedge clk_32) begin cph_q <= cpu_ph; ph <= `PH_POL(cpu_ph ^ cph_q); end
    wire enPhi1 = ~ph, enPhi2 = ph;

    reg [1:0] g_s = 2'b00;
    always @(posedge clk_32) g_s <= {g_s[0], bus_grant};
    assign grant_32 = g_s[1];

    reg [2:0] tog_s = 3'b000;
    always @(posedge clk_32) tog_s <= {tog_s[1:0], cpu_cyc_tog};
    wire cpu_cyc = tog_s[2] ^ tog_s[1];

    // stBlitter outputs
    wire b_ctrlOe, b_dataOe, b_oASn, b_oDSn, b_oRWn, b_oDTACKn, b_sel, b_oBRn, b_oBGACKn, b_INTn, b_BGOn;
    wire [23:1] b_oA;
    wire [15:0] b_oD;

    // private bus, CPU side
    reg        c_as_n = 1'b1;
    reg        c_uds_n = 1'b1, c_lds_n = 1'b1, c_rw = 1'b1;
    reg [23:1] c_a = 23'd0;
    reg [1:0]  c_cnt;
    reg [1:0]  p_cnt = 2'd0;          // pseudo AS for CPU cycles
    // stBlitter latches register writes on enPhi1 while AS/UDS/LDS are already
    // low (wrWordSel / ctrlWr). A fixed 2-clock AS window that can start on
    // enPhi1 raises AS on the same edge as the latch, so half of all writes
    // (including $FF8A3C start and TAS) are dropped. Start AS on enPhi2 so the
    // next enPhi1 definitely sees a settled cycle, then sample the
    // combinational read data on the following enPhi2.
    localparam C_IDLE = 2'd0, C_AS = 2'd1, C_FIN = 2'd2, C_ARM = 2'd3;
    reg [1:0]  c_st = C_IDLE;
    always @(posedge clk_32) begin
        if (reset) begin
            c_st <= C_IDLE; c_as_n <= 1'b1; c_uds_n <= 1'b1; c_lds_n <= 1'b1; c_rw <= 1'b1;
            done <= 1'b0; p_cnt <= 2'd0; c_cnt <= 2'd0;
        end else begin
            if (cpu_cyc) p_cnt <= 2'd2;
            else if (p_cnt != 2'd0) p_cnt <= p_cnt - 2'd1;
            case (c_st)
                C_IDLE: begin
                    if (sel && !done && !b_ctrlOe) begin
                        c_a <= {18'h3FE28, a};            // $FF8A00 + a
                        c_rw <= rw; c_uds_n <= !uds; c_lds_n <= !lds;
                        c_cnt <= 2'd0;
                        if (enPhi2) begin
                            c_as_n <= 1'b0; c_st <= C_AS;
                        end else begin
                            c_st <= C_ARM;
                        end
                    end else if (!sel) done <= 1'b0;
                end
                C_ARM: begin
                    if (!sel) begin
                        c_st <= C_IDLE; done <= 1'b0;
                    end else if (enPhi2) begin
                        c_as_n <= 1'b0; c_st <= C_AS;
                    end
                end
                C_AS: begin
                    if (enPhi1) c_cnt <= 2'd1;
                    if (c_cnt == 2'd1 && enPhi2) begin
                        rdata <= b_oD;
                        c_as_n <= 1'b1; c_uds_n <= 1'b1; c_lds_n <= 1'b1; c_rw <= 1'b1;
                        c_st <= C_FIN;
                    end
                end
                C_FIN: begin done <= 1'b1; c_st <= C_IDLE; end
                default: c_st <= C_IDLE;
            endcase
        end
    end
    wire p_as_n = (p_cnt == 2'd0);

    // mux: blitter master or CPU register / pseudo cycles
    wire        bus_as_n  = b_ctrlOe ? b_oASn : (c_as_n & p_as_n);
    wire        bus_rw    = b_ctrlOe ? b_oRWn : (c_as_n ? 1'b1 : c_rw);
    wire        bus_uds_n = b_ctrlOe ? b_oDSn : c_uds_n;
    wire        bus_lds_n = b_ctrlOe ? b_oDSn : c_lds_n;
    wire [23:1] bus_a     = b_ctrlOe ? b_oA   : (c_as_n ? 23'd0 : c_a);
    wire [2:0]  bus_fc    = b_ctrlOe ? 3'b101 : (c_as_n ? 3'b000 : 3'b101);

    // master cycles -> SDRAM arbiter (P160). A request is a toggle of m_tgl with m_a / m_we / m_wdata loaded on the same
    // edge; falcon_blt_port.v takes it (acc_tgl follows) and runs the 4-phase handshake with the controller in clk_cpu.
    //   write: posted. DTACK as soon as the request register is free (rq_free), so the cycle is 4 clocks; the data is in
    //          m_wdata from the first clk_32 after DS and the cycle cannot end before it (S4 -> S6 needs DTACK sampled).
    //   read:  DTACK from the early ack (m_eack, one clk_cpu before the data; the data is in m_rdata exactly one clk_cpu
    //          after it, and stBlitter latches dmaInput two clk_32 after it samples DTACK).
    //   write >= $E00000 (ROM copy / IO): dropped and acknowledged at once, like falcon_bus ROM writes.
    //   BLI-46: the IDE window $F00000-$F0003F is the exception. The blitter is a 24-bit bus master and Atari's
    //   AHDI/HDX IDE.S moves 256-word blocks to/from the IDE data register with it (Falcon IDE has no DMA). Such a
    //   cycle goes to falcon_ide instead: ide_sel rises on the first clk_32 of the cycle (AS and DS low, bus owned),
    //   stays high until the blitter ends the cycle (AS or DS high, or bus released), falcon_ide raises ide_done and
    //   holds it while ide_sel is high; DTACK follows ide_done. ide_sel low lets falcon_ide clear done before the next
    //   cycle, so every word is one sel pulse and moves the data-register word index exactly once. No SDRAM request
    //   (m_tgl unchanged) and no dropped write for these cycles.
    reg        m_busy = 1'b0;          // this AS' request has been loaded
    wire       rq_free = (m_tgl == acc_tgl);
    wire       cyc_m  = b_ctrlOe && grant_32 && !b_oASn && !b_oDSn;
    wire       ide_win = b_oA[23:6] == 18'h3C000;           // BLI-46: $F00000-$F0003F (24-bit blitter address)
    wire       ide_m   = cyc_m && ide_win;                  // this blitter bus cycle goes to the IDE
    wire       drop_w = !b_oRWn && b_oA[23:21] == 3'b111 && !ide_win;
    wire       m_fire = cyc_m && !ide_win && !m_busy && rq_free;
    wire       d_w    = cyc_m && !ide_win && !b_oRWn && (drop_w || m_busy || rq_free);
    wire       d_r    = cyc_m && !ide_win &&  b_oRWn && m_busy && rq_free && (m_eack || m_ack);
    wire       d_i    = ide_m && ide_sel && ide_done;
    wire       m_dtack_n = !(d_w || d_r || d_i);
    assign ide_uds = ide_sel;
    assign ide_lds = ide_sel;
    always @(posedge clk_32) begin
        if (reset) ide_sel <= 1'b0;
        else if (!b_ctrlOe || b_oASn || b_oDSn) ide_sel <= 1'b0;   // cycle ended: falcon_ide clears done
        else if (ide_m && !ide_sel && !ide_done) begin            // !ide_done: never start on a stale done
            ide_sel   <= 1'b1;
            ide_a     <= b_oA[5:1];
            ide_rw    <= b_oRWn;
            ide_wdata <= b_oD;
        end
    end
    wire       m_req  = (m_tgl != acc_tgl);       // (debug) a request is waiting for the port
    always @(posedge clk_32) begin
        if (reset) begin
            m_tgl <= acc_tgl; m_busy <= 1'b0; m_we <= 1'b0;
        end else begin
            if (!b_ctrlOe || b_oASn) m_busy <= 1'b0;
            if (m_fire) begin
                m_busy <= 1'b1;
                m_a <= b_oA; m_we <= !b_oRWn; m_wdata <= b_oD;
                if (!drop_w) m_tgl <= ~m_tgl;
            end
        end
    end
    // BLI-46: IDE read data while the IDE cycle runs. ide_sel is still high on the negIas edge (AS rises on that same
    // edge), and falcon_ide holds rdata until its next register cycle, so the value is stable when stBlitter latches it.
    reg        ide_rd_r = 1'b0;
    always @(posedge clk_32) ide_rd_r <= ide_sel && ide_rw;
    wire [15:0] m_q = ide_rd_r ? ide_rdata : m_rdata;   // stBlitter latches it at negIas: valid, see above
    // the bus stays owned until the last posted write has been taken by the controller (the arbiter mux must not switch
    // to the CPU while a blitter request is still on the port)
    reg  drain_r = 1'b0;
    always @(posedge clk_32) drain_r <= (m_tgl != acc_tgl) || g_busy;
    reg  m_ev = 1'b0, m_evd = 1'b0;               // (debug) request loaded one clk_32 ago, registers valid
    always @(posedge clk_32) begin m_ev <= m_fire && !drop_w; m_evd <= m_fire && drop_w; end

    assign br_want = !b_oBRn || !b_oBGACKn || drain_r;
    assign irq_n   = b_INTn;

    // ---- HUD debug (FAL_01): live, free-running, clk_32 ----
    // slot0 {busy, br_want, bus_grant, grant_32, m_req, m_ack, m_we, ctrlOe, last master byte addr}
    // slot1 {last master WRITE byte addr A23:8, last write data}
    // slot2 {blits started, blits completed}  (busy rising / falling)
    // slot3 {master writes acked (incl. dropped >= $E00000), master reads acked}
    reg [23:1] d_wa = 23'd0;
    reg [15:0] d_wd = 16'd0, d_st = 16'd0, d_dn = 16'd0, d_wc = 16'd0, d_rc = 16'd0;
    reg        d_busy_q = 1'b0;
    always @(posedge clk_32) begin
        d_busy_q <= b_INTn;                       // stBlitter INTn = busy (high while busy)
        if (b_INTn && !d_busy_q) d_st <= d_st + 16'd1;
        if (!b_INTn && d_busy_q) d_dn <= d_dn + 16'd1;
        if (m_ev) begin
            if (m_we) begin d_wc <= d_wc + 16'd1; d_wa <= m_a; d_wd <= m_wdata; end
            else d_rc <= d_rc + 16'd1;
        end
        if (m_evd) d_wc <= d_wc + 16'd1;
    end
    // Dialog debug 3 (BLI-9). Replica of stBlitter's own OP/HOP latch, fed from the private bus exactly as
    // stBlitter sees it (enPhi1, FC=101, AS, A23:6=$FF8A00>>6, RW, LDS/UDS, iDBUS=wdata), so r_op/r_hop equal
    // stBlitter's OP/HOP without hierarchical references. s_* are the CPU-side shadows (end of the C_AS window).
    wire       r_sel = (bus_fc == 3'b101) && !bus_as_n && (bus_a[23:6] == 18'h3FE28);
    wire       r_wr  = r_sel && !bus_rw && bus_a[5];
    reg [3:0]  r_op = 4'd0;
    reg [1:0]  r_hop = 2'd0;
    reg [1:0]  s_hop = 2'd0;
    reg [3:0]  s_op = 4'd0;
    reg [2:1]  s_dlo = 2'd0;
    reg [15:0] w1 = 16'd0;
    reg        r_seen = 1'b0, f_dchg = 1'b0, f_lost = 1'b0;
    reg [15:0] n_anom = 16'd0, n_dchg = 16'd0, n_fills = 16'd0;
    reg [7:0]  n_lost = 8'd0, n_own = 8'd0;
    reg [31:0] s_cur = 32'd0, d_first = 32'd0;     // d_first: first data change {a5:1,3'b0, w1[7:0], wdata[15:0]}
    reg        s_needw = 1'b0, s_frozen = 1'b0;
    reg [255:0] s_ring = 256'd0, s_snap = 256'd0;
    wire       c_end = c_st == C_AS && c_cnt == 2'd1 && enPhi2;
    wire       s_go  = c_end && !c_rw && c_a[5:1] == 5'h1E && !c_uds_n && !c_lds_n && wdata[15];
    // entry {shadow OP4, real OP4 at first write, real HOP2, dst A2:1, D=data changed in C_AS, L=lost latch,
    //        Z=some write was $0000, F=some write was $FFFF, writes8 (sat), first write data 15:8}
    wire [255:0] s_ring_n = {s_cur, s_ring[255:32]};
    // dialog fill trigger: the four newest entries are planes 0-3 (dA 0,1,2,3) with HOP 1 and the OPs of
    // VDI pen hw 7 (3,3,3,0) or hw 8 (0,0,0,3); freeze four starts later
    wire [3:0] o0 = s_ring_n[159:156], o1 = s_ring_n[191:188], o2 = s_ring_n[223:220], o3 = s_ring_n[255:252];
    wire       g_pl = s_ring_n[149:148] == 2'd0 && s_ring_n[181:180] == 2'd1 &&
                      s_ring_n[213:212] == 2'd2 && s_ring_n[245:244] == 2'd3 &&
                      s_ring_n[151:150] == 2'd1 && s_ring_n[247:246] == 2'd1;
    wire       g_mix = g_pl && ((o0 == 4'h3 && o1 == 4'h3 && o2 == 4'h3 && o3 == 4'h0) ||
                                (o0 == 4'h0 && o1 == 4'h0 && o2 == 4'h0 && o3 == 4'h3));
    reg  [2:0] s_cd3 = 3'd0;
    always @(posedge clk_32) begin
        // replica of the stBlitter OP/HOP latch
        if (enPhi1 && r_wr && bus_a[4:1] == 4'hD) begin
            if (!bus_uds_n) r_hop <= wdata[9:8];
            if (!bus_lds_n) r_op  <= wdata[3:0];
        end
        // CPU register cycle checks: data stable across the C_AS window, latch seen on the private bus,
        // address/counter writes while the blitter holds BGACK (stBlitter drops those)
        if (c_st == C_AS && c_cnt == 2'd0 && enPhi1) begin
            w1 <= wdata; r_seen <= r_sel && !bus_rw;
            if (r_wr && !bus_uds_n && !bus_lds_n && !b_oBGACKn &&
                (bus_a[4:1] == 4'h9 || bus_a[4:1] == 4'hA || bus_a[4:1] == 4'hB || bus_a[4:1] == 4'hC) &&
                n_own != 8'hFF) n_own <= n_own + 8'd1;
        end
        if (c_end && !c_rw) begin
            if (wdata != w1) begin
                f_dchg <= 1'b1;
                if (n_dchg == 16'd0) d_first <= {c_a[5:1], 3'b000, w1[7:0], wdata};
                if (n_dchg != 16'hFFFF) n_dchg <= n_dchg + 16'd1;
            end
            if (!r_seen) begin f_lost <= 1'b1; if (n_lost != 8'hFF) n_lost <= n_lost + 8'd1; end
            if (c_a[5:1] == 5'h1D) begin
                if (!c_uds_n) s_hop <= wdata[9:8];
                if (!c_lds_n) s_op  <= wdata[3:0];
            end
            if (c_a[5:1] == 5'h1A && !c_lds_n) s_dlo <= wdata[2:1];
        end
        if (s_go) begin
            s_ring   <= s_ring_n;
            s_cur    <= {s_op, 4'h0, 2'b00, s_dlo, f_dchg, f_lost, 2'b00, 8'h00, 8'h00};
            f_dchg   <= 1'b0; f_lost <= 1'b0;
            s_needw  <= 1'b1;
            n_fills  <= n_fills + 16'd1;
            if (g_mix && n_anom != 16'hFFFF) n_anom <= n_anom + 16'd1;
            if (!s_frozen) begin
                if (s_cd3 == 3'd1) begin s_snap <= s_ring_n; s_frozen <= 1'b1; end
                if (s_cd3 != 3'd0) s_cd3 <= s_cd3 - 3'd1;
                else if (g_mix) s_cd3 <= 3'd4;
            end
        end else if (m_ev && m_we) begin
            if (s_needw) begin
                s_cur[27:22] <= {r_op, r_hop};
                s_cur[7:0]   <= m_wdata[15:8];
                s_needw <= 1'b0;
            end
            if (m_wdata == 16'h0000) s_cur[17] <= 1'b1;
            if (m_wdata == 16'hFFFF) s_cur[16] <= 1'b1;
            if (s_cur[15:8] != 8'hFF) s_cur[15:8] <= s_cur[15:8] + 8'd1;
        end
    end
    assign dbg_snap = s_snap;
    // slot4 flags/last master addr, slot5 {hw7/hw8 dialog fills seen, data changes}, slot6 {lost latches8, BGACK addr writes8,
    // frozen, fills15}, slot7 = first data change {A5:1,000, w1 7:0, final wdata}
    assign dbg = {d_first, {n_lost, n_own, s_frozen, n_fills[14:0]}, {n_anom, n_dchg},
                  {b_INTn, br_want, bus_grant, grant_32, m_req, m_ack, m_we, b_ctrlOe, m_a, 1'b0}};

    stBlitter blt (
        .clk(clk_32), .aRESETn(!reset), .pwrUp(pwr_up),
        .enPhi1(enPhi1), .enPhi2(enPhi2),
        .ASn(bus_as_n), .RWn(bus_rw), .LDSn(bus_lds_n), .UDSn(bus_uds_n),
        .FC0(bus_fc[0]), .FC1(bus_fc[1]), .FC2(bus_fc[2]),
        .BERRn(1'b1), .iDTACKn(m_dtack_n),
        .ctrlOe(b_ctrlOe), .dataOe(b_dataOe), .oASn(b_oASn), .oDSn(b_oDSn), .oRWn(b_oRWn),
        .oDTACKn(b_oDTACKn), .selected(b_sel),
        .iBRn(1'b1), .BGIn(!grant_32), .iBGACKn(1'b1),
        .oBRn(b_oBRn), .oBGACKn(b_oBGACKn), .INTn(b_INTn), .BGOn(b_BGOn),
        .dmaInput(m_q),
        .iABUS(bus_a), .oABUS(b_oA),
        .iDBUS(wdata), .oDBUS(b_oD)
    );
endmodule
