// falcon_ide.v - IDE1: Falcon030 IDE interface at $FFF00000-$FFF0003F (24-bit: $F00000), two ATA
//                devices (master/slave) backed by hard-disk image files on the SD card.
//
// FalconFPGA, Falcon030_rtl. Copyright (C) 2026 FalconFPGA project (dave-1024).
// SPDX-License-Identifier: GPL-3.0-or-later
//
// Blueprint: the Hybrid030 device model reference/Hybrid030/hybrid_musashi/falcon_ide.c (David Dunne,
// FalconFPGA Hybrid030, M11q-M12g), which ran TOS 4.04, EmuTOS, AHDI/HDX and HDDRIVER. Register map and
// bus behaviour cross-checked against Hatari src/ide.c (Falcon decode, after Aranym) and EmuTOS
// bios/ide.c (struct IDE). Design notes: Falcon030_rtl/docs/IDE_PLAN.md.
//
// Bus (offsets from $F00000; 16-bit port, byte registers on the odd (D7:0) lane, 4 bytes apart):
//   +$00/+$02 data, word access only (a long is two word cycles, both hit the data register)
//   +$05 error/features  +$09 sector count  +$0D sector number  +$11 cyl low  +$15 cyl high
//   +$19 device/head     +$1D status/command +$39 alternate status/device control
//   Byte access only for the task-file registers (as Hatari); everything else in the window reads
//   $FF/$FFFF, writes ignored. Outside the 64-byte window falcon_bus bus-errors (one interface).
// Absent selected device: every register reads $00 (never $FF = BSY), writes are not retained.
// Data byte order: swap=0 -> the data word is {img[2n], img[2n+1]}, i.e. the image holds the bytes in
// the order the 68030 sees them in memory (Hatari images, Linux mkfs.fat images). swap=1 -> a raw
// dump of a real Falcon disk (PC byte order). IDENTIFY is never swapped (ATA word = 68k word).
// INTRQ (irq, active high, already gated by nIEN) is wired-OR with the FDC/ACSI IRQ on MFP GPIP5.
// Set: read block ready, write block taken (more to come), command completion, abort. Cleared: status
// read (+$1D, not +$39), command write, reset.
// Clock: clk_32 only. Register port = io_ext cycle like falcon_dmasnd (wait 4 clocks, do it once,
// done held until sel drops). SD: sd_card slots 2 (unit 0) and 3 (unit 1), the MiSTeryNano hard-disk
// slots, same 4-phase rd/wr + ack(busy) handshake as fdc1772.
module falcon_ide #(
    parameter integer LAT = 3200              // command latency in clk_32 (100 us, Hybrid030 IDE_LAT)
) (
    input  wire        clk,
    input  wire        reset,
    // register port
    input  wire        sel,
    input  wire [5:1]  a,
    input  wire        rw,
    input  wire        uds, lds,
    input  wire [15:0] wdata,                 // clk_32 copy of io_wdata
    output reg  [15:0] rdata,
    output reg         done,
    output wire        irq,
    // identity strings from the helper (sysctrl cmd 11): addr = {unit, idx}, idx 0-39 model,
    // 40-59 serial, 60-67 firmware revision; cfg_swap per unit
    input  wire        id_we,
    input  wire [7:0]  id_addr,
    input  wire [7:0]  id_d,
    input  wire [1:0]  id_set,                // a string set has been received for that unit
    input  wire [1:0]  cfg_swap,
    // SD image slots
    input  wire [1:0]  img_mounted,           // pulses (sd_card image_mounted[3:2])
    input  wire [39:0] img_size,              // valid with the pulse (bytes)
    output wire [31:0] sd_lba,
    output reg  [1:0]  sd_rd,
    output reg  [1:0]  sd_wr,
    input  wire        sd_ack,                // sd_card rbusy while we own the card
    input  wire        sd_err,
    input  wire [8:0]  sd_buff_addr,
    input  wire [7:0]  sd_dout,
    output wire [7:0]  sd_din,
    input  wire        sd_dout_strobe,
    output wire [15:0] dbg
);
    // ---------------- status / error bits ----------------
    localparam [7:0] ST_BSY = 8'h80, ST_DRDY = 8'h40, ST_DSC = 8'h10, ST_DRQ = 8'h08, ST_ERR = 8'h01;
    localparam [7:0] ST_RDY = ST_DRDY | ST_DSC;
    localparam [7:0] ER_UNC = 8'h40, ER_IDNF = 8'h10, ER_ABRT = 8'h04;

    // ---------------- per-device state ----------------
    reg [1:0]  present = 2'b00;                 // survives the Falcon reset (the image stays mounted)
    reg [27:0] sectors0 = 28'd0, sectors1 = 28'd0;
    reg [15:0] dcyl0 = 16'd1, dcyl1 = 16'd1;                  // default geometry cylinders (16 heads, 63 spt)
    reg [15:0] ccyl0, ccyl1;                  // current (INITIALIZE DEVICE PARAMETERS) geometry
    reg [4:0]  chd0, chd1;
    reg [7:0]  cspt0, cspt1;
    reg [7:0]  stat0, stat1, err0, err1;

    // shared task file (both devices latch every write, as on a real ATA cable)
    reg [7:0] feat, scnt, snum, clo, chi, head;
    reg       nien, srst;
    reg       intrq;
    wire      dev = head[4];
    assign    irq = intrq && !nien;

    wire [27:0] d_sect = dev ? sectors1 : sectors0;
    wire [7:0]  d_stat = dev ? stat1 : stat0;
    wire [7:0]  d_err  = dev ? err1  : err0;
    wire        d_pres = present[dev];

    // ---------------- sector buffer: two byte lanes, single port each ----------------
    reg [7:0] ram_e [0:255];
    reg [7:0] ram_o [0:255];
    reg [7:0] q_e, q_o;
    reg [7:0] widx;                            // host word index
    reg       sd_phase;                        // SD transfer owns the buffer address
    reg       cw_e, cw_o;                      // host/IDENTIFY write strobes
    reg [7:0] cd_e, cd_o;
    wire [7:0] b_addr = sd_phase ? sd_buff_addr[8:1] : widx;
    wire       sw_e = sd_phase && sd_dout_strobe && sd_ack && !sd_buff_addr[0];
    wire       sw_o = sd_phase && sd_dout_strobe && sd_ack &&  sd_buff_addr[0];
    // Write-first (WRITE_MODE 01) single-port BSRAM: Gowin PnR rejects the read-before-write
    // form (PA2122). Nothing reads the old byte in the cycle it is overwritten.
    wire we_e = sw_e || (!sd_phase && cw_e);
    wire we_o = sw_o || (!sd_phase && cw_o);
    wire [7:0] wd_e = sd_phase ? sd_dout : cd_e;
    wire [7:0] wd_o = sd_phase ? sd_dout : cd_o;
    always @(posedge clk) begin
        if (we_e) begin ram_e[b_addr] <= wd_e; q_e <= wd_e; end
        else q_e <= ram_e[b_addr];
    end
    always @(posedge clk) begin
        if (we_o) begin ram_o[b_addr] <= wd_o; q_o <= wd_o; end
        else q_o <= ram_o[b_addr];
    end
    reg a0_d;
    always @(posedge clk) a0_d <= sd_buff_addr[0];
    assign sd_din = a0_d ? q_o : q_e;

    // ---------------- identity strings ----------------
    reg [7:0] idram [0:255];
    reg  [7:0] id_ra;
    wire [7:0] id_q = idram[id_ra];             // asynchronous read (LUT RAM)
    integer k;
    initial for (k = 0; k < 256; k = k + 1) idram[k] = 8'h20;
    always @(posedge clk) begin
        if (id_we) idram[id_addr] <= id_d;
    end
    // built-in strings if the helper sent none (idx 0-39 model, 40-59 serial, 60-67 firmware)
    function [7:0] dflt_char(input u, input [6:0] i);
        reg [8*40-1:0] m; reg [8*20-1:0] s; reg [8*8-1:0] f;
        begin
            m = "FalconFPGA IDE disk                     ";
            s = u ? "FPGA-IDE-1          " : "FPGA-IDE-0          ";
            f = "IDE1    ";
            if (i < 7'd40)      dflt_char = m[8*(39 - i) +: 8];
            else if (i < 7'd60) dflt_char = s[8*(59 - i) +: 8];
            else if (i < 7'd68) dflt_char = f[8*(67 - i) +: 8];
            else                dflt_char = 8'h20;
        end
    endfunction

    // ---------------- transfer / command engine ----------------
    localparam [3:0] S_IDLE = 4'd0, S_CMD = 4'd1, S_CHS = 4'd2, S_DISP = 4'd3, S_LAT = 4'd4,
                     S_FETCH = 4'd5, S_DRQ = 4'd6, S_FLUSH = 4'd7, S_IDG = 4'd8, S_DIV = 4'd9,
                     S_RST = 4'd10, S_DIVD = 4'd11, S_RST2 = 4'd12;
    reg [3:0]  st;
    reg [7:0]  cmd;
    reg        xu;                             // unit being served
    reg [27:0] xlba;
    reg [8:0]  xleft;
    reg        xwr, xfmt, xraw;
    reg        acked;
    reg [11:0] lat;
    reg [7:0]  fin_stat;
    reg        fin_irq;
    reg [3:0]  fin_st;
    reg        blk_end;                        // host moved the last word of the block
    reg        cmd_go, rst_pend;
    reg [1:0]  mnt_pend = 2'b00;
    reg [27:0] mnt_sec0, mnt_sec1;
    // CHS -> LBA
    reg [20:0] chs_t;
    // divider (restoring), sectors / (heads*spt)
    reg [27:0] dv_rem, dv_q;
    reg [11:0] dv_den;
    reg [4:0]  dv_n;
    reg [1:0]  dv_kind;                        // 0 default geom unit 0, 1 default unit 1, 2 current (xu)
    // IDENTIFY generator
    reg [8:0]  ig_n;                           // {word, half}
    reg [7:0]  ig_c0;

    assign sd_lba = {4'd0, xlba};
    assign dbg = {st, cmd[7:0], present, intrq, nien};

    wire [15:0] x_dcyl = xu ? dcyl1 : dcyl0;
    wire [15:0] x_ccyl = xu ? ccyl1 : ccyl0;
    wire [4:0]  x_chd  = xu ? chd1 : chd0;
    wire [7:0]  x_cspt = xu ? cspt1 : cspt0;
    wire [27:0] x_sect = xu ? sectors1 : sectors0;
    wire [31:0] x_chs  = x_ccyl * x_chd * x_cspt;

    // IDENTIFY word w (string words come from id_q / dflt_char, assembled in S_IDG)
    function [15:0] id_word(input [7:0] w, input [15:0] dc, input [15:0] cc, input [4:0] ch,
                            input [7:0] cs, input [31:0] chs, input [27:0] sec);
        begin
            case (w)
                8'd0:   id_word = 16'h0040;            // fixed device
                8'd1:   id_word = dc;                  // default cylinders
                8'd3:   id_word = 16'd16;              // default heads
                8'd6:   id_word = 16'd63;              // default sectors/track
                8'd47:  id_word = 16'h0001;            // 1 sector per READ/WRITE MULTIPLE block
                8'd49:  id_word = 16'h0200;            // LBA supported
                8'd53:  id_word = 16'h0001;            // words 54-58 valid
                8'd54:  id_word = cc;
                8'd55:  id_word = {11'd0, ch};
                8'd56:  id_word = {8'd0, cs};
                8'd57:  id_word = chs[15:0];
                8'd58:  id_word = chs[31:16];
                8'd60:  id_word = sec[15:0];           // LBA28 total sectors
                8'd61:  id_word = {4'd0, sec[27:16]};
                8'd130: id_word = dc;                  // vendor words read by Atari HDX (Conner CP layout)
                8'd131: id_word = {8'd16, 8'd63};
                default: id_word = 16'h0000;
            endcase
        end
    endfunction
    // string index for word w (bit 7 = not a string word)
    function [7:0] id_sidx(input [7:0] w);
        begin
            if (w >= 8'd10 && w <= 8'd19)      id_sidx = 8'd40 + {w - 8'd10, 1'b0};
            else if (w >= 8'd23 && w <= 8'd26) id_sidx = 8'd60 + {w - 8'd23, 1'b0};
            else if (w >= 8'd27 && w <= 8'd46) id_sidx = {w - 8'd27, 1'b0};
            else                               id_sidx = 8'h80;
        end
    endfunction

    wire [7:0] ig_s  = id_sidx(ig_n[8:1]);
    wire [7:0] ig_s1 = id_sidx(ig_n[8:1] + 8'd1);

    // ---------------- register port ----------------
    localparam R_IDLE = 2'd0, R_WAIT = 2'd1, R_DO = 2'd2;
    reg [1:0] r_st;
    reg [2:0] r_cnt;
    wire [3:0] rg = a[5:2];
    wire       is_data = (rg == 4'd0) && uds && lds;
    wire       is_reg  = lds && !uds && a[1] == 1'b0 && ((rg >= 4'd1 && rg <= 4'd7) || rg == 4'd14);
    wire       bsy     = d_stat[7];
    wire [15:0] host_w = cfg_swap[xu] && !xraw ? {q_o, q_e} : {q_e, q_o};

    task set_stat(input u, input [7:0] v);
        begin if (u) stat1 <= v; else stat0 <= v; end
    endtask
    task set_err(input u, input [7:0] v);
        begin if (u) err1 <= v; else err0 <= v; end
    endtask
    task signature;
        begin
            scnt <= 8'd1; snum <= 8'd1; clo <= 8'd0; chi <= 8'd0; head <= 8'd0;
            err0 <= 8'h01; err1 <= 8'h01;
            stat0 <= present[0] ? ST_RDY : 8'h00;
            stat1 <= present[1] ? ST_RDY : 8'h00;
            intrq <= 1'b0;
        end
    endtask
    task finish(input [11:0] l, input [7:0] s, input i, input [3:0] nx);
        begin lat <= l; fin_stat <= s; fin_irq <= i; fin_st <= nx; st <= S_LAT; end
    endtask
    task abort(input [7:0] e);
        begin set_err(xu, e); sd_rd <= 2'b00; sd_wr <= 2'b00; sd_phase <= 1'b0;
              finish(LAT[11:0], ST_RDY | ST_ERR, 1'b1, S_IDLE); end
    endtask

    always @(posedge clk) begin
        cw_e <= 1'b0; cw_o <= 1'b0;
        blk_end <= 1'b0;
        cmd_go <= 1'b0;
        if (img_mounted[0]) begin mnt_pend[0] <= 1'b1; mnt_sec0 <= |img_size[39:37] ? 28'hFFFFFFF : img_size[36:9]; end
        if (img_mounted[1]) begin mnt_pend[1] <= 1'b1; mnt_sec1 <= |img_size[39:37] ? 28'hFFFFFFF : img_size[36:9]; end
        if (reset) begin
            r_st <= R_IDLE; done <= 1'b0; rdata <= 16'hFFFF;
            st <= S_IDLE; sd_rd <= 2'b00; sd_wr <= 2'b00; sd_phase <= 1'b0;
            feat <= 8'd0; nien <= 1'b0; srst <= 1'b0; rst_pend <= 1'b0;
            widx <= 8'd0; xraw <= 1'b0; xu <= 1'b0;
            ccyl0 <= dcyl0; chd0 <= 5'd16; cspt0 <= 8'd63;
            ccyl1 <= dcyl1; chd1 <= 5'd16; cspt1 <= 8'd63;
            signature;
        end else begin
            // ---- host register cycle ----
            case (r_st)
                R_IDLE: if (sel && !done) begin r_cnt <= 3'd0; r_st <= R_WAIT; end
                        else if (!sel) done <= 1'b0;
                R_WAIT: if (!sel) r_st <= R_IDLE;
                        else begin r_cnt <= r_cnt + 3'd1; if (r_cnt == 3'd3) r_st <= R_DO; end
                R_DO: begin
                    done <= 1'b1; r_st <= R_IDLE;
                    rdata <= 16'hFFFF;
                    if (is_data) begin
                        if (st == S_DRQ && xu == dev && d_pres) begin
                            if (rw && !xwr) begin
                                rdata <= host_w;
                                widx <= widx + 8'd1;
                                if (widx == 8'd255) blk_end <= 1'b1;
                            end else if (!rw && xwr) begin
                                {cd_e, cd_o} <= cfg_swap[xu] ? {wdata[7:0], wdata[15:8]} : wdata;
                                cw_e <= 1'b1; cw_o <= 1'b1;   // written at widx next clock, then widx moves
                            end
                        end
                    end else if (is_reg) begin
                        if (rw) begin
                            if (!d_pres) rdata <= 16'hFF00;
                            else if (bsy && rg != 4'd14) rdata <= {8'hFF, d_stat};
                            else case (rg)
                                4'd1: rdata <= {8'hFF, d_err};
                                4'd2: rdata <= {8'hFF, scnt};
                                4'd3: rdata <= {8'hFF, snum};
                                4'd4: rdata <= {8'hFF, clo};
                                4'd5: rdata <= {8'hFF, chi};
                                4'd6: rdata <= {8'hFF, head | 8'hA0};
                                4'd7: begin rdata <= {8'hFF, d_stat}; intrq <= 1'b0; end
                                default: rdata <= {8'hFF, d_stat};   // +$39 alternate status
                            endcase
                        end else begin
                            case (rg)
                                4'd1: feat <= wdata[7:0];
                                4'd2: scnt <= wdata[7:0];
                                4'd3: snum <= wdata[7:0];
                                4'd4: clo  <= wdata[7:0];
                                4'd5: chi  <= wdata[7:0];
                                4'd6: head <= wdata[7:0];
                                4'd7: if (d_pres && (!bsy || wdata[7:0] == 8'h08)) begin
                                          cmd <= wdata[7:0]; cmd_go <= 1'b1; intrq <= 1'b0;
                                      end
                                default: begin nien <= wdata[1]; srst <= wdata[2]; end
                            endcase
                        end
                    end
                end
                default: r_st <= R_IDLE;
            endcase
            // host data write lands one clock after R_DO
            if (cw_e) begin widx <= widx + 8'd1; if (widx == 8'd255) blk_end <= 1'b1; end

            // ---- engine ----
            if (srst && st != S_RST && st != S_RST2 && st != S_FETCH && st != S_FLUSH) begin
                st <= S_RST; sd_rd <= 2'b00; sd_wr <= 2'b00; sd_phase <= 1'b0;
                if (present[0]) stat0 <= ST_BSY;
                if (present[1]) stat1 <= ST_BSY;
                intrq <= 1'b0;
            end else if (cmd_go && st != S_FETCH && st != S_FLUSH) begin
                st <= S_CMD; xu <= dev;
            end else case (st)
                S_IDLE: begin
                    if (mnt_pend[0]) begin
                        mnt_pend[0] <= 1'b0; present[0] <= mnt_sec0 != 28'd0; sectors0 <= mnt_sec0;
                        dv_rem <= mnt_sec0; dv_den <= 12'd1008; dv_q <= 28'd0; dv_n <= 5'd27; dv_kind <= 2'd0;
                        st <= S_DIV;
                    end else if (mnt_pend[1]) begin
                        mnt_pend[1] <= 1'b0; present[1] <= mnt_sec1 != 28'd0; sectors1 <= mnt_sec1;
                        dv_rem <= mnt_sec1; dv_den <= 12'd1008; dv_q <= 28'd0; dv_n <= 5'd27; dv_kind <= 2'd1;
                        st <= S_DIV;
                    end
                end
                S_CMD: begin
                    set_stat(xu, ST_BSY); set_err(xu, 8'h00);
                    xleft <= (scnt == 8'd0) ? 9'd256 : {1'b0, scnt};
                    xwr <= 1'b0; xfmt <= 1'b0; xraw <= 1'b0;
                    chs_t <= {chi, clo} * x_chd + head[3:0];
                    st <= S_CHS;
                end
                S_CHS: begin
                    if (head[6]) xlba <= {head[3:0], chi, clo, snum};
                    else         xlba <= chs_t * x_cspt + snum - 28'd1;
                    st <= S_DISP;
                end
                S_DISP: begin
                    casez (cmd)
                        8'h20, 8'h21, 8'hC4: begin                    // READ SECTOR(S) / MULTIPLE
                            if (xlba >= x_sect || (!head[6] && snum == 8'd0)) abort(ER_IDNF);
                            else begin st <= S_FETCH; acked <= 1'b0; sd_phase <= 1'b1; end
                        end
                        8'h30, 8'h31, 8'hC5: begin                    // WRITE SECTOR(S) / MULTIPLE
                            if (xlba >= x_sect || (!head[6] && snum == 8'd0)) abort(ER_IDNF);
                            else begin xwr <= 1'b1; widx <= 8'd0; finish(12'd32, ST_RDY | ST_DRQ, 1'b0, S_DRQ); end
                        end
                        8'h50: begin                                  // FORMAT TRACK: take one block, discard
                            xwr <= 1'b1; xfmt <= 1'b1; xleft <= 9'd1; widx <= 8'd0;
                            finish(12'd32, ST_RDY | ST_DRQ, 1'b0, S_DRQ);
                        end
                        8'h40, 8'h41: begin                           // READ VERIFY
                            if (xlba >= x_sect) abort(ER_IDNF); else finish(LAT[11:0], ST_RDY, 1'b1, S_IDLE);
                        end
                        8'b0001_????, 8'b0111_????,                   // RECALIBRATE, SEEK
                        8'hE0, 8'hE1, 8'hE2, 8'hE3, 8'hE6, 8'h94, 8'h95, 8'h96, 8'h97,   // power management
                        8'hE7, 8'hEF:                                 // FLUSH CACHE, SET FEATURES
                            finish(LAT[11:0], ST_RDY, 1'b1, S_IDLE);
                        8'hE5, 8'h98: begin                           // CHECK POWER MODE: active
                            scnt <= 8'hFF; finish(LAT[11:0], ST_RDY, 1'b1, S_IDLE);
                        end
                        8'hC6: begin                                  // SET MULTIPLE MODE: block size 1 only
                            if (scnt > 8'd1) abort(ER_ABRT); else finish(LAT[11:0], ST_RDY, 1'b1, S_IDLE);
                        end
                        8'h90: begin                                  // EXECUTE DEVICE DIAGNOSTIC
                            signature; finish(LAT[11:0], ST_RDY, 1'b1, S_IDLE);
                        end
                        8'h08: begin                                  // DEVICE RESET (Hybrid030: signature, no INTRQ)
                            signature; finish(LAT[11:0], ST_RDY, 1'b0, S_IDLE);
                        end
                        8'h91: begin                                  // INITIALIZE DEVICE PARAMETERS
                            if (xu) begin chd1 <= head[3:0] + 5'd1; cspt1 <= (scnt == 8'd0) ? 8'd63 : scnt; end
                            else    begin chd0 <= head[3:0] + 5'd1; cspt0 <= (scnt == 8'd0) ? 8'd63 : scnt; end
                            dv_rem <= x_sect; dv_q <= 28'd0; dv_n <= 5'd27; dv_kind <= 2'd2;
                            dv_den <= (head[3:0] + 12'd1) * ((scnt == 8'd0) ? 12'd63 : {4'd0, scnt});
                            st <= S_DIV;
                        end
                        8'hEC: begin                                  // IDENTIFY DEVICE
                            xraw <= 1'b1; ig_n <= 9'd0; widx <= 8'd0; st <= S_IDG;
                            id_ra <= {xu, 7'd0};
                        end
                        default: abort(ER_ABRT);
                    endcase
                end
                S_LAT: begin
                    if (lat != 12'd0) lat <= lat - 12'd1;
                    else begin
                        set_stat(xu, fin_stat);
                        if (fin_irq) intrq <= 1'b1;
                        st <= fin_st;
                    end
                end
                S_FETCH: begin                                        // read xlba into the buffer
                    if (!acked) begin
                        if (sd_ack) begin acked <= 1'b1; sd_rd <= 2'b00; end
                        else sd_rd <= xu ? 2'b10 : 2'b01;
                    end else if (!sd_ack) begin
                        sd_phase <= 1'b0; acked <= 1'b0;
                        if (sd_err) abort(ER_UNC);
                        else begin
                            widx <= 8'd0; set_stat(xu, ST_RDY | ST_DRQ); intrq <= 1'b1; st <= S_DRQ;
                        end
                    end
                end
                S_DRQ: if (blk_end) begin
                    widx <= 8'd0;
                    if (xraw) begin                                   // IDENTIFY drained
                        xraw <= 1'b0; set_stat(xu, ST_RDY); st <= S_IDLE;
                    end else if (!xwr) begin                          // read block done
                        if (xleft == 9'd1) begin set_stat(xu, ST_RDY); st <= S_IDLE; end
                        else if (xlba + 28'd1 >= x_sect) begin xleft <= 9'd0; abort(ER_IDNF); end
                        else begin
                            xleft <= xleft - 9'd1; xlba <= xlba + 28'd1;
                            set_stat(xu, ST_BSY); st <= S_FETCH; acked <= 1'b0; sd_phase <= 1'b1;
                        end
                    end else if (xfmt) begin                          // FORMAT TRACK buffer discarded
                        set_stat(xu, ST_BSY); finish(LAT[11:0], ST_RDY, 1'b1, S_IDLE);
                    end else begin                                    // write block full: flush it
                        set_stat(xu, ST_BSY); st <= S_FLUSH; acked <= 1'b0; sd_phase <= 1'b1;
                    end
                end
                S_FLUSH: begin
                    if (!acked) begin
                        if (sd_ack) begin acked <= 1'b1; sd_wr <= 2'b00; end
                        else sd_wr <= xu ? 2'b10 : 2'b01;
                    end else if (!sd_ack) begin
                        sd_phase <= 1'b0; acked <= 1'b0;
                        if (sd_err) abort(ER_UNC);
                        else if (xleft == 9'd1) begin set_stat(xu, ST_RDY); intrq <= 1'b1; xwr <= 1'b0; st <= S_IDLE; end
                        else if (xlba + 28'd1 >= x_sect) abort(ER_IDNF);
                        else begin
                            xleft <= xleft - 9'd1; xlba <= xlba + 28'd1; widx <= 8'd0;
                            set_stat(xu, ST_RDY | ST_DRQ); intrq <= 1'b1; st <= S_DRQ;
                        end
                    end
                end
                S_IDG: begin                                          // 2 clocks per word: char 0, char 1
                    // id_ra was set for this half one clock ago; id_q valid now
                    if (!ig_n[0]) begin
                        ig_c0 <= (id_set[xu] ? id_q : dflt_char(xu, id_ra[6:0]));
                        id_ra <= {xu, ig_s[6:0] + 7'd1};
                        ig_n[0] <= 1'b1;
                    end else begin
                        if (ig_s[7]) {cd_e, cd_o} <= id_word(ig_n[8:1], x_dcyl, x_ccyl, x_chd, x_cspt, x_chs, x_sect);
                        else begin
                            cd_e <= (ig_c0 == 8'h00) ? 8'h20 : ig_c0;
                            cd_o <= (id_set[xu] ? (id_q == 8'h00 ? 8'h20 : id_q) : dflt_char(xu, id_ra[6:0]));
                        end
                        cw_e <= 1'b1; cw_o <= 1'b1;
                        ig_n <= ig_n + 9'd1;
                        id_ra <= {xu, ig_s1[6:0]};
                        if (ig_n[8:1] == 8'd255) begin
                            // last word written next clock (cw_e also steps widx back to 0)
                            finish(LAT[11:0], ST_RDY | ST_DRQ, 1'b1, S_DRQ);
                        end
                    end
                end
                S_DIV: begin                                          // restoring division, 28 steps
                    if ({dv_rem >> dv_n} >= {16'd0, dv_den}) begin
                        dv_rem <= dv_rem - ({16'd0, dv_den} << dv_n);
                        dv_q[dv_n] <= 1'b1;
                    end
                    if (dv_n != 5'd0) dv_n <= dv_n - 5'd1;
                    else st <= S_DIVD;
                end
                S_DIVD: begin
                    case (dv_kind)
                        2'd0: begin dcyl0 <= (dv_q > 28'd16383) ? 16'd16383 : (dv_q == 28'd0 ? 16'd1 : dv_q[15:0]);
                                    ccyl0 <= (dv_q > 28'd16383) ? 16'd16383 : (dv_q == 28'd0 ? 16'd1 : dv_q[15:0]);
                                    chd0 <= 5'd16; cspt0 <= 8'd63; stat0 <= present[0] ? ST_RDY : 8'h00; st <= S_IDLE; end
                        2'd1: begin dcyl1 <= (dv_q > 28'd16383) ? 16'd16383 : (dv_q == 28'd0 ? 16'd1 : dv_q[15:0]);
                                    ccyl1 <= (dv_q > 28'd16383) ? 16'd16383 : (dv_q == 28'd0 ? 16'd1 : dv_q[15:0]);
                                    chd1 <= 5'd16; cspt1 <= 8'd63; stat1 <= present[1] ? ST_RDY : 8'h00; st <= S_IDLE; end
                        default: begin
                            if (xu) ccyl1 <= (dv_q > 28'd65535) ? 16'd65535 : (dv_q == 28'd0 ? 16'd1 : dv_q[15:0]);
                            else    ccyl0 <= (dv_q > 28'd65535) ? 16'd65535 : (dv_q == 28'd0 ? 16'd1 : dv_q[15:0]);
                            finish(LAT[11:0], ST_RDY, 1'b1, S_IDLE);
                        end
                    endcase
                end
                S_RST: begin
                    if (!srst) begin lat <= LAT[11:0]; st <= S_RST2; end
                end
                S_RST2: begin                                         // BSY after SRST, then the signature
                    if (srst) st <= S_RST;
                    else if (lat != 12'd0) lat <= lat - 12'd1;
                    else begin signature; st <= S_IDLE; end
                end
                default: st <= S_IDLE;
            endcase
        end
    end
endmodule
