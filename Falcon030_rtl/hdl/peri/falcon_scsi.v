// falcon_scsi.v - SCSI1: Falcon030 SCSI-2 port: an NCR 5380 register model plus up to seven SCSI disk
//                 targets backed by raw-sector image files on the SD card.
//
// FalconFPGA, Falcon030_rtl. Copyright (C) 2026 FalconFPGA project (dave-1024).
// SPDX-License-Identifier: GPL-3.0-or-later
//
// How the real Falcon does it (EmuTOS bios/scsi.c + dma.h, Hatari src/ncr5380.c + fdc.c):
//   * The 5380 has no address of its own on the Falcon. It hangs off the DMA chip like the ST's ACSI
//     port did: write $FF8606 with bit 3 set (DMA_CS_ACSI) and bits 2:0 = 5380 register, then read or
//     write the register through $FF8604 (EmuTOS fscsi_get/fscsi_put: $88-$8F). Bit 4 still selects
//     the DMA sector count. dma.v decodes this and drives reg_a/reg_wr/reg_rd here.
//   * Data phases use the same DMA chip: $FF8606 bit 7 = 0 routes the HDC DRQ (this module's drq) to
//     the DMA FIFO instead of the floppy's; bit 8 = direction. The 5380 runs in DMA mode (mode bit 1),
//     started by a write to register 5 (send) or 7 (initiator receive), and does the REQ/ACK handshake
//     itself for every DMA byte (dack).
//   * The 5380 IRQ (phase mismatch in DMA mode = target moved on to STATUS, bus reset, busy loss) is
//     wired with the FDC IRQ onto MFP GPIP5 (active low at the MFP); reading register 7 clears it.
//   * $FFFF8700 (TT SCSI DMA) must bus-error so EmuTOS picks the Falcon path; falcon_bus does that.
// Targets (SCSI1b, 3 Dec 2026: seven units, one per SCSI ID 0..6 like a full SCSI bus): a small SCSI-2 direct-access device per mounted image, block level only (no filesystem
// knowledge). Selection (with or without ATN), MESSAGE OUT (IDENTIFY), COMMAND, DATA IN/OUT, STATUS,
// MESSAGE IN (COMMAND COMPLETE), bus free. Arbitration is modelled only as far as a lone initiator
// needs it (AIP sets at once, never lost); no reselection, no disconnect, no parity.
// Commands: TEST UNIT READY, REZERO, REQUEST SENSE, FORMAT UNIT, READ(6)/(10), WRITE(6)/(10),
// WRITE AND VERIFY(10), SEEK(6)/(10), INQUIRY, MODE SELECT(6)/(10), MODE SENSE(6)/(10) pages 1/3/4/3F,
// START STOP UNIT, PREVENT ALLOW, SEND DIAGNOSTIC, READ CAPACITY(10), VERIFY(10), SYNCHRONIZE CACHE.
// Anything else: CHECK CONDITION, ILLEGAL REQUEST / INVALID COMMAND OPERATION CODE.
// Image byte order: LBA n = bytes n*512..n*512+511 of the file, sent on the bus in file order (the
// 68030 sees file order in memory, as Hatari SCSI images and Linux mkfs.fat images).
// Units: unit 0..6 = sd_card slots 5, 6, 7, 1, 8, 9, 10 (helper drives); each unit has a SCSI ID (default = unit
// number) and INQUIRY strings from the helper (sysctrl command 12).
// Clock: clk_32 only.
module falcon_scsi #(
    parameter integer SEL_DLY = 32            // clocks from SEL to the target's BSY (1 us)
) (
    input  wire        clk,
    input  wire        reset,
    // 5380 register port (through dma.v: $FF8606 bit 3 = 1, bit 4 = 0, $FF8604)
    input  wire [2:0]  reg_a,
    input  wire        reg_wr,                // one-clock strobes
    input  wire        reg_rd,
    input  wire [7:0]  reg_wdata,
    output reg  [7:0]  reg_rdata,             // combinational, for reg_a
    // DMA byte channel (dma.v: $FF8606 bit 7 = 0)
    output wire        drq,
    input  wire        dack,                  // one-clock strobe: byte moved
    input  wire [7:0]  dack_wdata,            // DMA -> 5380 (data out)
    output wire [7:0]  dack_rdata,            // 5380 -> DMA (data in)
    input  wire        dma_busy,              // DMA FIFO still holds data for RAM
    output reg         irq,                   // active high, wired-OR onto GPIP5 by the caller
    // helper configuration (sysctrl command 12)
    input  wire        cfg_we,
    input  wire [7:0]  cfg_addr,              // {unit[2:0], idx}: idx 0-7 vendor, 8-23 product, 24-27 revision
    input  wire [7:0]  cfg_d,
    input  wire        cfg_id_we,
    input  wire [2:0]  cfg_unit,
    input  wire [2:0]  cfg_id,
    input  wire        cfg_wp,                // write protect for cfg_unit (with cfg_id_we)
    // SD image slots (unit 0..6 = sd_card slots 5, 6, 7, 1, 8, 9, 10)
    input  wire [6:0]  img_mounted,           // pulses
    input  wire [39:0] img_size,              // valid with the pulse (bytes)
    output wire [31:0] sd_lba,
    output reg  [6:0]  sd_rd,
    output reg  [6:0]  sd_wr,
    input  wire        sd_ack,
    input  wire        sd_err,
    input  wire [8:0]  sd_buff_addr,
    input  wire [7:0]  sd_dout,
    output wire [7:0]  sd_din,
    input  wire        sd_dout_strobe,
    output wire [15:0] dbg
);
    // ---------------- units ----------------
    localparam integer NU = 7;                // units = SCSI IDs 0..6 (the Falcon is ID 7)
    reg  [6:0]  present = 7'b0000000;         // survives the Falcon reset
    reg  [31:0] usect [0:6];                  // sectors per unit
    reg  [2:0]  uid   [0:6];
    reg  [6:0]  uwp   = 7'b0000000;
    reg  [6:0]  id_set = 7'b0000000;          // strings received for that unit
    reg  [6:0]  mnt_pend = 7'b0000000;
    reg  [31:0] mnt_sec [0:6];
    integer k, ks, km;
    initial begin
        for (k = 0; k < NU; k = k + 1) begin usect[k] = 32'd0; uid[k] = k[2:0]; mnt_sec[k] = 32'd0; end
    end
    // INQUIRY strings (LUT RAM, asynchronous read)
    reg  [7:0]  idram [0:255];
    reg  [7:0]  id_ra;
    wire [7:0]  id_q = idram[id_ra];
    initial for (k = 0; k < 256; k = k + 1) idram[k] = 8'h20;
    always @(posedge clk) if (cfg_we) idram[cfg_addr] <= cfg_d;

    // ---------------- 5380 registers ----------------
    reg  [7:0] odr;                           // output data register
    reg  [7:0] icr;                           // bits 7 (RST) and 4:0 stored
    reg  [7:0] mode;
    reg  [3:0] tcr;
    reg        aip;
    reg        dma_act, dma_in;
    reg        auto_ack;
    reg        busy_err;
    // ---------------- target bus side ----------------
    reg        t_bsy, t_req;
    reg  [2:0] ph;                            // {MSG, C/D, I/O}
    reg  [7:0] t_data;
    wire       ack_eff = icr[4] | auto_ack;
    wire       pm      = (ph == tcr[2:0]);
    wire [7:0] bus     = (t_bsy && ph[0]) ? t_data : (icr[0] ? odr : 8'h00);
    assign drq        = dma_act && mode[1] && t_req && pm && !auto_ack && (dma_in == ph[0]);
    assign dack_rdata = t_data;

    always @(*) begin
        case (reg_a)
            3'd0: reg_rdata = bus;
            3'd1: reg_rdata = {icr[7], aip, 1'b0, icr[4:0]};
            3'd2: reg_rdata = mode;
            3'd3: reg_rdata = {4'd0, tcr};
            3'd4: reg_rdata = {icr[7], t_bsy | icr[3], t_req, ph, icr[2], 1'b0};
            3'd5: reg_rdata = {1'b0, drq, 1'b0, irq, pm, busy_err, icr[1], ack_eff};
            3'd6: reg_rdata = t_data;
            default: reg_rdata = 8'h00;
        endcase
    end

    // ---------------- sector buffer (512 x 8, single port, write-first) ----------------
    reg  [7:0] sbuf [0:511];
    reg  [7:0] sq;
    reg  [8:0] bidx;
    reg        sd_phase;
    reg        b_we;
    reg  [7:0] b_wd;
    wire [8:0] b_addr = sd_phase ? sd_buff_addr : bidx;
    wire       s_we   = sd_phase ? (sd_dout_strobe && sd_ack) : b_we;
    wire [7:0] s_wd   = sd_phase ? sd_dout : b_wd;
    always @(posedge clk) begin
        if (s_we) begin sbuf[b_addr] <= s_wd; sq <= s_wd; end
        else sq <= sbuf[b_addr];
    end
    assign sd_din = sq;

    // ---------------- target engine ----------------
    localparam [4:0] T_FREE = 5'd0, T_SELD = 5'd1, T_SELW = 5'd2, T_REQ = 5'd3, T_ACKW = 5'd4,
                     T_MSGO = 5'd5, T_CMD = 5'd6, T_EXEC = 5'd7, T_GEN = 5'd8, T_GEN1 = 5'd9,
                     T_FETCH = 5'd10, T_RDB = 5'd11, T_RDB1 = 5'd12, T_RDB2 = 5'd13, T_WRB = 5'd14,
                     T_WRB1 = 5'd15, T_FLUSH = 5'd16, T_SINK = 5'd17, T_SINK1 = 5'd18, T_STAT = 5'd19,
                     T_STAT1 = 5'd20, T_MSGI = 5'd21, T_MSGI1 = 5'd22, T_END = 5'd23, T_CMD1 = 5'd24,
                     T_MSGO1 = 5'd25, T_DWAIT = 5'd26, T_RDB0 = 5'd27;
    localparam [2:0] P_DOUT = 3'd0, P_DIN = 3'd1, P_CMD = 3'd2, P_STAT = 3'd3, P_MOUT = 3'd6, P_MIN = 3'd7;
    reg  [4:0]  st, ret;
    reg  [7:0]  rx;                           // last byte received from the initiator
    reg  [2:0]  cu;                           // current unit
    reg  [2:0]  lun;
    reg         lun_msg;                      // LUN came from an IDENTIFY message
    reg  [7:0]  cdb [0:9];
    reg  [3:0]  cidx, clen;
    reg  [31:0] xlba;
    reg  [16:0] xleft;                        // sectors left
    reg  [15:0] gidx, glen;                   // generated data-in index / length; sink count
    reg  [2:0]  gkind;
    reg  [7:0]  status;
    reg  [3:0]  skey [0:6];
    reg  [7:0]  sasc [0:6];
    reg  [5:0]  sel_cnt;
    reg  [2:0]  sel_u;
    reg         sel_hit;
    reg  [15:0] dw_cnt;
    reg         acked;
    reg         m_d;                          // previous phase-mismatch condition
    reg         bsy_d;
    // mode sense layout
    reg         ms10, dbd;
    reg         pg1, pg3, pg4;
    localparam [2:0] G_INQ = 3'd0, G_SENSE = 3'd1, G_CAP = 3'd2, G_MS = 3'd3;

    assign sd_lba = xlba;
    assign dbg = {st, ph, t_bsy, t_req, irq, dma_act, present};

    wire [31:0] c_sect = usect[cu];
    wire [31:0] c_last = c_sect - 32'd1;
    wire [23:0] c_bd   = |c_sect[31:24] ? 24'hFFFFFF : c_sect[23:0];   // mode sense block count
    wire [23:0] c_cyl  = (c_sect[31:11] == 21'd0) ? 24'd1 : (|c_sect[31:27] ? 24'hFFFFFF : {3'd0, c_sect[31:11]});
    wire [7:0]  hlen   = ms10 ? 8'd8 : 8'd4;
    wire [7:0]  blen   = dbd ? 8'd0 : 8'd8;
    wire [7:0]  ms_tot = hlen + blen + (pg1 ? 8'd12 : 8'd0) + (pg3 ? 8'd24 : 8'd0) + (pg4 ? 8'd24 : 8'd0);

    // selection: SEL with the initiator's BSY off and our ID bit on the bus
    always @(*) begin
        sel_hit = 1'b0; sel_u = 3'd0;
        for (ks = NU - 1; ks >= 0; ks = ks - 1)
            if (present[ks] && bus[uid[ks]]) begin sel_hit = 1'b1; sel_u = ks[2:0]; end
    end
    wire sel_cond = icr[2] && !icr[3] && !icr[7] && sel_hit;

    // generated data-in byte
    function [7:0] gen_byte(input [2:0] kind, input [15:0] i, input [7:0] q, input set, input [2:0] u);
        reg [7:0] j, m; reg [8*28-1:0] d;
        begin
            d = {"FALCON  ", "FPGA SCSI DISK  ", "SCS1"};
            gen_byte = 8'h00;
            case (kind)
                G_INQ: begin
                    case (i)
                        16'd0: gen_byte = (lun != 3'd0) ? 8'h7F : 8'h00;     // direct access / LUN not present
                        16'd2: gen_byte = 8'h02;                             // SCSI-2
                        16'd3: gen_byte = 8'h02;                             // response data format 2
                        16'd4: gen_byte = 8'd31;                             // additional length
                        default: if (i >= 16'd8 && i < 16'd36)
                                     gen_byte = set ? ((q < 8'h20) ? 8'h20 : q) : d[8*(35 - i[5:0]) +: 8];
                    endcase
                end
                G_SENSE: begin
                    case (i)
                        16'd0:  gen_byte = 8'h70;
                        16'd2:  gen_byte = (lun != 3'd0) ? 8'h05 : {4'd0, skey[u]};
                        16'd7:  gen_byte = 8'h0A;
                        16'd12: gen_byte = (lun != 3'd0) ? 8'h25 : sasc[u];
                        default: gen_byte = 8'h00;
                    endcase
                end
                G_CAP: begin
                    case (i)
                        16'd0: gen_byte = c_last[31:24];
                        16'd1: gen_byte = c_last[23:16];
                        16'd2: gen_byte = c_last[15:8];
                        16'd3: gen_byte = c_last[7:0];
                        16'd6: gen_byte = 8'h02;                             // 512-byte blocks
                        default: gen_byte = 8'h00;
                    endcase
                end
                default: begin                                           // MODE SENSE
                    if (i < {8'd0, hlen}) begin
                        if (ms10) case (i[2:0])
                            3'd1: gen_byte = ms_tot - 8'd2;
                            3'd3: gen_byte = uwp[u] ? 8'h80 : 8'h00;
                            3'd7: gen_byte = blen;
                            default: gen_byte = 8'h00;
                        endcase else case (i[1:0])
                            2'd0: gen_byte = ms_tot - 8'd1;
                            2'd2: gen_byte = uwp[u] ? 8'h80 : 8'h00;
                            2'd3: gen_byte = blen;
                            default: gen_byte = 8'h00;
                        endcase
                    end else begin
                        j = i[7:0] - hlen;
                        if (j < blen) begin
                            case (j[2:0])
                                3'd1: gen_byte = c_bd[23:16];
                                3'd2: gen_byte = c_bd[15:8];
                                3'd3: gen_byte = c_bd[7:0];
                                3'd6: gen_byte = 8'h02;
                                default: gen_byte = 8'h00;
                            endcase
                        end else begin
                            m = j - blen;
                            if (pg1 && m < 8'd12) begin                  // read-write error recovery
                                case (m)
                                    8'd0: gen_byte = 8'h01;
                                    8'd1: gen_byte = 8'h0A;
                                    default: gen_byte = 8'h00;
                                endcase
                            end else begin
                                if (pg1) m = m - 8'd12;
                                if (pg3 && m < 8'd24) begin              // format device
                                    case (m)
                                        8'd0:  gen_byte = 8'h03;
                                        8'd1:  gen_byte = 8'h16;
                                        8'd11: gen_byte = 8'd32;         // sectors per track
                                        8'd12: gen_byte = 8'h02;         // bytes per sector 512
                                        8'd15: gen_byte = 8'h01;         // interleave 1
                                        8'd20: gen_byte = 8'h40;         // HSEC
                                        default: gen_byte = 8'h00;
                                    endcase
                                end else begin
                                    if (pg3) m = m - 8'd24;
                                    case (m)                             // rigid disk geometry
                                        8'd0:  gen_byte = 8'h04;
                                        8'd1:  gen_byte = 8'h16;
                                        8'd2:  gen_byte = c_cyl[23:16];
                                        8'd3:  gen_byte = c_cyl[15:8];
                                        8'd4:  gen_byte = c_cyl[7:0];
                                        8'd5:  gen_byte = 8'd64;         // heads
                                        8'd20: gen_byte = 8'h0E;         // 3600 rpm
                                        8'd21: gen_byte = 8'h10;
                                        default: gen_byte = 8'h00;
                                    endcase
                                end
                            end
                        end
                    end
                end
            endcase
        end
    endfunction

    task check_cond(input [3:0] key, input [7:0] asc);
        begin skey[cu] <= key; sasc[cu] <= asc; status <= 8'h02; st <= T_STAT; end
    endtask
    task good; begin status <= 8'h00; st <= T_STAT; end endtask
    task bus_reset;
        begin
            st <= T_FREE; t_bsy <= 1'b0; t_req <= 1'b0; ph <= 3'd0;
            sd_rd <= 7'd0; sd_wr <= 7'd0; sd_phase <= 1'b0;
        end
    endtask
    // byte handshakes: T_REQ asserts REQ (t_data already valid for an input phase), waits for ACK,
    // takes the bus byte (output phases), drops REQ; T_ACKW waits for ACK low, then goes to ret.
    task xfer(input [4:0] nx); begin t_req <= 1'b1; ret <= nx; st <= T_REQ; end endtask

    wire [15:0] alloc6  = (cdb[4] == 8'd0) ? 16'd0 : {8'd0, cdb[4]};
    wire [15:0] alloc10 = {cdb[7], cdb[8]};
    wire [2:0]  cdb_lun = cdb[1][7:5];

    always @(posedge clk) begin
        b_we <= 1'b0;
        // ---- mount pulses (also while in reset) ----
        for (km = 0; km < NU; km = km + 1)
            if (img_mounted[km]) begin
                mnt_pend[km] <= 1'b1;
                mnt_sec[km] <= {1'b0, img_size[39:9]};
            end
        if (cfg_id_we) begin uid[cfg_unit] <= cfg_id; uwp[cfg_unit] <= cfg_wp; end
        if (cfg_we && cfg_addr[4:0] == 5'd27) id_set[cfg_addr[7:5]] <= 1'b1;   // all 28 string bytes received
        if (reset) begin
            odr <= 8'd0; icr <= 8'd0; mode <= 8'd0; tcr <= 4'd0; aip <= 1'b0;
            dma_act <= 1'b0; dma_in <= 1'b0; auto_ack <= 1'b0; busy_err <= 1'b0; irq <= 1'b0;
            m_d <= 1'b0; bsy_d <= 1'b0;
            bus_reset;
            for (km = 0; km < NU; km = km + 1) begin skey[km] <= 4'd0; sasc[km] <= 8'd0; end
        end else begin
            // ---- 5380 register writes / reads ----
            if (reg_wr) case (reg_a)
                3'd0: odr <= reg_wdata;
                3'd1: begin
                    icr <= {reg_wdata[7], 2'b00, reg_wdata[4:0]};
                    if (reg_wdata[7]) begin                       // assert RST: chip + bus reset
                        mode <= 8'd0; tcr <= 4'd0; dma_act <= 1'b0; aip <= 1'b0; auto_ack <= 1'b0;
                        irq <= 1'b1;
                        bus_reset;
                    end
                end
                3'd2: begin
                    mode <= reg_wdata;
                    if (!reg_wdata[1]) begin dma_act <= 1'b0; auto_ack <= 1'b0; end
                    if (!reg_wdata[0]) aip <= 1'b0;
                end
                3'd3: tcr <= reg_wdata[3:0];
                3'd5: if (mode[1]) begin dma_act <= 1'b1; dma_in <= 1'b0; end
                3'd7: if (mode[1]) begin dma_act <= 1'b1; dma_in <= 1'b1; end
                default: ;
            endcase
            if (reg_rd && reg_a == 3'd7) begin irq <= 1'b0; busy_err <= 1'b0; end
            // arbitration: a lone initiator always wins once the bus is free
            if (mode[0] && !t_bsy && !aip && !(reg_wr && reg_a == 3'd2)) aip <= 1'b1;
            // phase mismatch in DMA mode -> IRQ (target has moved on, e.g. to STATUS)
            m_d <= mode[1] && t_req && !pm;
            if (mode[1] && t_req && !pm && !m_d) irq <= 1'b1;
            // busy monitoring
            bsy_d <= t_bsy;
            if (mode[2] && bsy_d && !t_bsy) begin irq <= 1'b1; busy_err <= 1'b1; end
            // DMA byte: 5380 latches it and does the ACK itself
            if (dack) begin
                if (!ph[0]) odr <= dack_wdata;
                auto_ack <= 1'b1;
            end else if (auto_ack && !t_req) auto_ack <= 1'b0;

            // ---- target engine ----
            if (!(reg_wr && reg_a == 3'd1 && reg_wdata[7])) case (st)
                T_FREE: begin
                    t_bsy <= 1'b0; t_req <= 1'b0; ph <= 3'd0;
                    if (mnt_pend != 7'd0) begin
                        for (km = 0; km < NU; km = km + 1)
                            if (mnt_pend[km]) begin
                                // no UNIT ATTENTION is reported (as Hatari): old drivers do not expect one
                                mnt_pend[km] <= 1'b0; usect[km] <= mnt_sec[km]; present[km] <= mnt_sec[km] != 32'd0;
                                skey[km] <= 4'h0; sasc[km] <= 8'h00;
                            end
                    end else if (sel_cond) begin
                        sel_cnt <= 6'd0; cu <= sel_u; st <= T_SELD;
                    end
                end
                T_SELD: begin
                    if (!sel_cond || sel_u != cu) st <= T_FREE;
                    else if (sel_cnt == SEL_DLY[5:0]) begin t_bsy <= 1'b1; st <= T_SELW; end
                    else sel_cnt <= sel_cnt + 6'd1;
                end
                T_SELW: begin                                         // wait for SEL to drop
                    if (icr[7]) bus_reset;
                    else if (!icr[2]) begin
                        lun <= 3'd0; lun_msg <= 1'b0; cidx <= 4'd0;
                        if (icr[1]) begin ph <= P_MOUT; xfer(T_MSGO); end
                        else begin ph <= P_CMD; xfer(T_CMD); end
                    end
                end
                T_REQ: begin
                    if (ack_eff) begin rx <= odr; t_req <= 1'b0; st <= T_ACKW; end
                end
                T_ACKW: if (!ack_eff) st <= ret;
                T_MSGO: begin                                         // message byte in rx
                    if (rx[7]) begin lun <= rx[2:0]; lun_msg <= 1'b1; end
                    if (rx == 8'h06 || rx == 8'h0C) st <= T_END;      // ABORT / BUS DEVICE RESET
                    else st <= T_MSGO1;
                end
                T_MSGO1: begin
                    if (icr[1]) xfer(T_MSGO);                         // ATN still on: another message byte
                    else begin ph <= P_CMD; cidx <= 4'd0; xfer(T_CMD); end
                end
                T_CMD: begin
                    cdb[cidx] <= rx;
                    if (cidx == 4'd0) clen <= (rx[7:5] == 3'd0) ? 4'd6 : (rx[7:5] == 3'd1 || rx[7:5] == 3'd2) ? 4'd10 : 4'd6;
                    cidx <= cidx + 4'd1;
                    st <= T_CMD1;
                end
                T_CMD1: begin
                    if (cidx == clen) st <= T_EXEC;
                    else xfer(T_CMD);
                end
                T_EXEC: begin
                    if (!lun_msg) lun <= cdb_lun;
                    st <= T_DWAIT; dw_cnt <= 16'd0;                   // one clock for lun, then decode
                    ret <= T_EXEC;
                end
                T_DWAIT: begin
                    if (ret == T_EXEC) begin                           // ---- decode ----
                        gidx <= 16'd0; id_ra <= {cu, 5'd0};
                        if (lun != 3'd0 && cdb[0] != 8'h12 && cdb[0] != 8'h03) check_cond(4'h5, 8'h25);
                        else case (cdb[0])
                            8'h00, 8'h01, 8'h0B, 8'h2B, 8'h1B, 8'h1E, 8'h1D, 8'h35: begin
                                good;
                            end
                            8'h03: begin                                       // REQUEST SENSE
                                gkind <= G_SENSE; glen <= (cdb[4] == 8'd0) ? 16'd4 : (cdb[4] > 8'd18 ? 16'd18 : {8'd0, cdb[4]});
                                status <= 8'h00; ph <= P_DIN; st <= T_GEN;
                            end
                            8'h12: begin                                       // INQUIRY
                                if (cdb[1][0]) check_cond(4'h5, 8'h24);
                                else begin
                                    gkind <= G_INQ; glen <= (alloc6 > 16'd36) ? 16'd36 : alloc6;
                                    status <= 8'h00; ph <= P_DIN; st <= (alloc6 == 16'd0) ? T_STAT : T_GEN;
                                end
                            end
                            8'h25: begin                                       // READ CAPACITY(10)
                                gkind <= G_CAP; glen <= 16'd8; status <= 8'h00; ph <= P_DIN; st <= T_GEN;
                            end
                            8'h1A, 8'h5A: begin                                // MODE SENSE(6)/(10)
                                ms10 <= cdb[0] == 8'h5A; dbd <= cdb[1][3];
                                pg1 <= cdb[2][5:0] == 6'h01 || cdb[2][5:0] == 6'h3F;
                                pg3 <= cdb[2][5:0] == 6'h03 || cdb[2][5:0] == 6'h3F;
                                pg4 <= cdb[2][5:0] == 6'h04 || cdb[2][5:0] == 6'h3F;
                                gkind <= G_MS; status <= 8'h00;
                                if (!(cdb[2][5:0] == 6'h00 || cdb[2][5:0] == 6'h01 || cdb[2][5:0] == 6'h03 ||
                                      cdb[2][5:0] == 6'h04 || cdb[2][5:0] == 6'h3F) || cdb[2][7:6] == 2'b11)
                                    check_cond(4'h5, 8'h24);
                                else begin ret <= T_GEN; st <= T_DWAIT; end   // ms_tot settles first
                            end
                            8'h15, 8'h55: begin                                // MODE SELECT: take and ignore
                                glen <= (cdb[0] == 8'h15) ? alloc6 : alloc10;
                                ph <= P_DOUT; status <= 8'h00;
                                st <= ((cdb[0] == 8'h15) ? alloc6 : alloc10) == 16'd0 ? T_STAT : T_SINK;
                            end
                            8'h04: begin                                       // FORMAT UNIT (defect header only)
                                if (cdb[1][4]) begin glen <= 16'd4; ph <= P_DOUT; status <= 8'h00; st <= T_SINK; end
                                else good;
                            end
                            8'h2F: begin                                       // VERIFY(10)
                                if (cdb[1][1] && alloc10 != 16'd0) begin
                                    glen <= 16'd0; xleft <= {1'b0, alloc10}; ph <= P_DOUT; status <= 8'h00;
                                    bidx <= 9'd0; st <= T_SINK;
                                end else good;
                            end
                            8'h08, 8'h0A: begin                                // READ(6) / WRITE(6)
                                xlba <= {11'd0, cdb[1][4:0], cdb[2], cdb[3]};
                                xleft <= (cdb[4] == 8'd0) ? 17'd256 : {9'd0, cdb[4]};
                                ret <= (cdb[0] == 8'h08) ? T_FETCH : T_WRB; st <= T_RDB0;
                            end
                            8'h28, 8'h2A, 8'h2E: begin                         // READ(10) / WRITE(10) / WRITE AND VERIFY
                                xlba <= {cdb[2], cdb[3], cdb[4], cdb[5]};
                                xleft <= {1'b0, alloc10};
                                if (alloc10 == 16'd0) good;
                                else begin ret <= (cdb[0] == 8'h28) ? T_FETCH : T_WRB; st <= T_RDB0; end
                            end
                            default: check_cond(4'h5, 8'h20);
                        endcase
                    end else if (ret == T_GEN) begin
                        glen <= ((ms10 ? alloc10 : alloc6) > {8'd0, ms_tot}) ? {8'd0, ms_tot} : (ms10 ? alloc10 : alloc6);
                        ph <= P_DIN;
                        st <= ((ms10 ? alloc10 : alloc6) == 16'd0) ? T_STAT : T_GEN;
                    end
                end
                T_RDB0: begin                                         // range check for READ/WRITE
                    if (xlba >= c_sect || ({15'd0, xleft} + {1'b0, xlba}) > {1'b0, c_sect}) check_cond(4'h5, 8'h21);
                    else if (ret == T_WRB && uwp[cu]) check_cond(4'h7, 8'h27);
                    else begin
                        status <= 8'h00; bidx <= 9'd0; acked <= 1'b0;
                        if (ret == T_FETCH) begin sd_phase <= 1'b1; st <= T_FETCH; end
                        else begin ph <= P_DOUT; xfer(T_WRB); end
                    end
                end
                // ---- generated data in ----
                T_GEN: begin                                          // id_ra was set one step ago
                    t_data <= gen_byte(gkind, gidx, id_q, id_set[cu], cu);
                    xfer(T_GEN1);
                end
                T_GEN1: begin
                    gidx <= gidx + 16'd1;
                    id_ra <= {cu, gidx[4:0] - 5'd7};                  // string index for the next byte (gidx+1-8)
                    if (gidx + 16'd1 == glen) begin
                        if (gkind == G_SENSE && lun == 3'd0) begin skey[cu] <= 4'd0; sasc[cu] <= 8'd0; end
                        st <= T_STAT;
                    end else st <= T_GEN;
                end
                // ---- READ: card -> buffer -> bus ----
                T_FETCH: begin
                    if (!acked) begin
                        if (sd_ack) begin acked <= 1'b1; sd_rd <= 7'd0; end
                        else sd_rd <= 7'd1 << cu;
                    end else if (!sd_ack) begin
                        sd_phase <= 1'b0; acked <= 1'b0;
                        if (sd_err) check_cond(4'h3, 8'h11);
                        else begin bidx <= 9'd0; ph <= P_DIN; st <= T_RDB; end
                    end
                end
                T_RDB:  st <= T_RDB1;                                 // buffer read latency
                T_RDB1: begin t_data <= sq; xfer(T_RDB2); end
                T_RDB2: begin
                    bidx <= bidx + 9'd1;
                    if (bidx == 9'd511) begin
                        xleft <= xleft - 17'd1; xlba <= xlba + 32'd1;
                        if (xleft == 17'd1) st <= T_STAT;
                        else begin sd_phase <= 1'b1; acked <= 1'b0; st <= T_FETCH; end
                    end else st <= T_RDB;
                end
                // ---- WRITE: bus -> buffer -> card ----
                T_WRB: begin                                          // rx = byte just taken
                    b_wd <= rx; b_we <= 1'b1;
                    st <= T_WRB1;
                end
                T_WRB1: begin                                         // written at bidx this clock
                    bidx <= bidx + 9'd1;
                    if (bidx == 9'd511) begin sd_phase <= 1'b1; acked <= 1'b0; st <= T_FLUSH; end
                    else xfer(T_WRB);
                end
                T_FLUSH: begin
                    if (!acked) begin
                        if (sd_ack) begin acked <= 1'b1; sd_wr <= 7'd0; end
                        else sd_wr <= 7'd1 << cu;
                    end else if (!sd_ack) begin
                        sd_phase <= 1'b0; acked <= 1'b0;
                        if (sd_err) check_cond(4'h3, 8'h0C);
                        else begin
                            xleft <= xleft - 17'd1; xlba <= xlba + 32'd1; bidx <= 9'd0;
                            if (xleft == 17'd1) st <= T_STAT;
                            else xfer(T_WRB);
                        end
                    end
                end
                // ---- data out, discarded (MODE SELECT, FORMAT header, VERIFY with BYTCHK) ----
                T_SINK: xfer(T_SINK1);
                T_SINK1: begin
                    if (glen != 16'd0) begin                          // byte count
                        glen <= glen - 16'd1;
                        st <= (glen == 16'd1) ? T_STAT : T_SINK;
                    end else begin                                    // sector count (VERIFY)
                        bidx <= bidx + 9'd1;
                        if (bidx == 9'd511) begin
                            xleft <= xleft - 17'd1;
                            st <= (xleft == 17'd1) ? T_STAT : T_SINK;
                        end else st <= T_SINK;
                    end
                end
                // ---- STATUS, MESSAGE IN, bus free ----
                T_STAT: begin
                    // a DMA read: let the DMA FIFO reach RAM before the STATUS REQ (the IRQ) shows
                    if (dma_act && dma_in && dma_busy && dw_cnt != 16'hFFFF) dw_cnt <= dw_cnt + 16'd1;
                    else begin ph <= P_STAT; st <= T_STAT1; end
                end
                T_STAT1: begin t_data <= status; xfer(T_MSGI); end
                T_MSGI:  begin ph <= P_MIN; st <= T_MSGI1; end
                T_MSGI1: begin t_data <= 8'h00; xfer(T_END); end      // COMMAND COMPLETE
                T_END: begin
                    if (icr[1]) begin ph <= P_MOUT; xfer(T_MSGO); end // initiator wants to send a message
                    else begin t_bsy <= 1'b0; t_req <= 1'b0; ph <= 3'd0; st <= T_FREE; end
                end
                default: st <= T_FREE;
            endcase
            // after an ABORT message T_MSGO goes to T_END with ATN off -> bus free
        end
    end
endmodule
