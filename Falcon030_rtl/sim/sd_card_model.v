// BLI-76: behavioural native SD-bus card model (4-bit) for sd_rw.v tests.
// Commands: CMD0/2/3/7/8/12/16/17/24/25/55, ACMD6/41. CRC7 of commands and
// CRC16 of every data line are checked. Writes: start bit, 1024 nibbles,
// CRC16 x4, end bit, CRC status (010 / 101) on DAT0, busy on DAT0.
// CMD12 is R1b (busy). Illegal commands (e.g. CMD17/24/25 while receiving)
// get no response and are counted. Every committed block is logged.
`timescale 1ns/1ps
module sd_card_model #(
    parameter CCS        = 1,     // 1 SDHC (block address), 0 SDv2 (byte address)
    parameter NBLK       = 8192,
    parameter BUSY_SINGLE= 300,   // sd clocks of busy after a CMD24 block
    parameter BUSY_MULTI = 40,    // after a CMD25 block
    parameter BUSY_STOP  = 200,   // R1b busy after CMD12
    parameter FIXED_LAT  = 0      // margin-clean: >0 = fixed CMD17 read latency (sd clocks) instead of $random
) (
    input  wire       sdclk,
    inout  wire       cmd,
    inout  wire [3:0] dat
);
    reg cmd_oe = 0, cmd_o = 1;
    reg [3:0] dat_oe = 0, dat_o = 4'hf;
    assign cmd = cmd_oe ? cmd_o : 1'bz;
    assign dat[0] = dat_oe[0] ? dat_o[0] : 1'bz;
    assign dat[1] = dat_oe[1] ? dat_o[1] : 1'bz;
    assign dat[2] = dat_oe[2] ? dat_o[2] : 1'bz;
    assign dat[3] = dat_oe[3] ? dat_o[3] : 1'bz;

    reg [7:0] mem [0:NBLK*512-1];

    // states
    localparam S_IDLE=0, S_READY=1, S_IDENT=2, S_STBY=3, S_TRAN=4, S_DATA=5, S_RCV=6, S_PRG=7;
    integer state = S_IDLE;
    reg app = 0;
    reg [15:0] rca = 16'h1234;
    integer acmd41_n = 0;

    // statistics / log, read by the testbench
    integer n_illegal = 0, n_crc7_err = 0, n_dcrc_err = 0, n_stray = 0, n_busy_viol = 0;
    integer n_cmd12 = 0, n_cmd24 = 0, n_cmd25 = 0, n_cmd17 = 0, n_cmd0 = 0, n_blocks = 0;
    integer log_n = 0;
    reg [31:0] log_blk [0:65535];   // committed block number
    reg [7:0]  log_kind [0:65535];  // 'S' single, 'M' multi
    // command trace: (cmd, arg)
    integer tr_n = 0;
    reg [5:0]  tr_cmd [0:65535];
    reg [31:0] tr_arg [0:65535];

    // test hooks
    integer inject_crc_err_at = -1;   // reject the n-th received block (n_blocks index) with CRC status 101
    integer drop_cmd12 = 0;           // number of CMD12s to ignore (no response)
    reg rcv_err = 0;                  // a block was rejected; card waits for CMD12/CMD0

    integer cur_blk;  // current write/read block
    reg     multi;

    function [6:0] crc7(input [6:0] c, input b);
        crc7 = {c[5:0], c[6]^b} ^ {3'b0, c[6]^b, 3'b0};
    endfunction
    function [15:0] crc16(input [15:0] c, input b);
        crc16 = {c[14:0], c[15]^b} ^ {3'b0, c[15]^b, 6'b0, c[15]^b, 5'b0};
    endfunction

    // ---------- response transmitter (driven on falling edge) ----------
    reg [135:0] rsp; integer rsp_len = 0, rsp_i = 0, rsp_delay = 0; reg rsp_go = 0;
    integer busy_after_rsp = 0;    // R1b busy clocks
    reg [47:0] r48;
    task send_r48(input [5:0] c, input [31:0] a, input r3);
        integer k; reg [6:0] cc; reg [47:0] f;
        begin
            f = {2'b00, c, a, 7'h00, 1'b1};
            cc = 0;
            for (k = 47; k >= 8; k = k - 1) cc = crc7(cc, f[k]);
            f[7:1] = r3 ? 7'h7f : cc;
            rsp = {f, 88'hffffffffffffffffffffff};
            rsp_len = 48; rsp_i = 0; rsp_delay = 2; rsp_go = 1;
        end
    endtask
    task send_r2;
        begin
            rsp = {2'b00, 6'h3f, 120'h0123456789abcdef0123456789abcd, 7'h55, 1'b1};
            rsp_len = 136; rsp_i = 0; rsp_delay = 2; rsp_go = 1;
        end
    endtask

    // ---------- command receiver (sampled on rising edge) ----------
    reg [47:0] csr; integer cbits = 0; reg crx = 0;
    // data rx/tx machines
    integer drx = 0;          // 0 idle, 1 data, 2 crc, 3 end
    integer dcnt;
    reg [15:0] dcrc [0:3]; reg [15:0] rcrc [0:3];
    reg [7:0] blkbuf [0:511];
    reg [3:0] nib_hi;
    integer dtx = 0;          // read tx: 0 idle, 1 wait NAC, 2 start, 3 data, 4 crc, 5 end
    integer dtx_cnt;
    integer st_tx = 0;        // CRC status tx: 0 idle, 1.. bits, then busy
    reg [4:0] st_bits;
    integer busy_cnt = 0;
    integer i, k2;

    task do_cmd(input [5:0] c, input [31:0] a);
        begin
            tr_cmd[tr_n] = c; tr_arg[tr_n] = a; tr_n = tr_n + 1;
            if (c == 0) begin
                n_cmd0 = n_cmd0 + 1;
                state = S_IDLE; app = 0; rcv_err = 0; drx = 0; dtx = 0; st_tx = 0; busy_cnt = 0;
                dat_oe = 0; acmd41_n = 0;
            end else if (app) begin
                app = 0;
                if (c == 41) begin
                    acmd41_n = acmd41_n + 1;
                    if (acmd41_n >= 2) begin state = S_READY; send_r48(6'h3f, {1'b1, CCS[0], 6'b0, 24'hff8000}, 1); end
                    else send_r48(6'h3f, {1'b0, 1'b0, 6'b0, 24'hff8000}, 1);
                end else if (c == 6 && state == S_TRAN) send_r48(6, 32'h00000920, 0);
                else n_illegal = n_illegal + 1;
            end else case (c)
                8:  if (state == S_IDLE) send_r48(8, {20'h0, a[11:0]}, 0); else n_illegal = n_illegal + 1;
                55: if (state != S_RCV && state != S_PRG && state != S_DATA) begin app = 1; send_r48(55, 32'h00000120, 0); end
                    else n_illegal = n_illegal + 1;
                2:  if (state == S_READY) begin state = S_IDENT; send_r2; end else n_illegal = n_illegal + 1;
                3:  if (state == S_IDENT || state == S_STBY) begin state = S_STBY; send_r48(3, {rca, 16'h0500}, 0); end
                    else n_illegal = n_illegal + 1;
                7:  if (state == S_STBY && a[31:16] == rca) begin state = S_TRAN; send_r48(7, 32'h00000700, 0); busy_after_rsp = 10; end
                    else n_illegal = n_illegal + 1;
                16: if (state == S_TRAN) send_r48(16, 32'h00000900, 0); else n_illegal = n_illegal + 1;
                17: if (state == S_TRAN) begin
                        n_cmd17 = n_cmd17 + 1;
                        cur_blk = CCS ? a : (a >> 9);
                        if (!CCS && a[8:0] != 0) n_illegal = n_illegal + 1;
                        send_r48(17, 32'h00000900, 0);
                        state = S_DATA; dtx = 1;
                        if (FIXED_LAT > 0) dtx_cnt = FIXED_LAT; else dtx_cnt = 40 + ($random & 63);
                    end else n_illegal = n_illegal + 1;
                24, 25: if (state == S_TRAN) begin
                        if (c == 24) n_cmd24 = n_cmd24 + 1; else n_cmd25 = n_cmd25 + 1;
                        cur_blk = CCS ? a : (a >> 9);
                        if (!CCS && a[8:0] != 0) n_illegal = n_illegal + 1;
                        multi = (c == 25); rcv_err = 0;
                        send_r48(c, 32'h00000900, 0);
                        state = S_RCV;
                    end else n_illegal = n_illegal + 1;
                12: if (state == S_RCV && drx == 0 && st_tx == 0) begin
                        if (drop_cmd12 > 0) drop_cmd12 = drop_cmd12 - 1;
                        else begin
                            n_cmd12 = n_cmd12 + 1;
                            send_r48(12, 32'h00000d00, 0); busy_after_rsp = BUSY_STOP; state = S_PRG;
                        end
                    end else n_illegal = n_illegal + 1;
                default: n_illegal = n_illegal + 1;
            endcase
        end
    endtask

    // rising edge: sample host lines
    always @(posedge sdclk) begin
        // command line
        if (!crx) begin
            if (cmd === 1'b0 && !cmd_oe) begin crx = 1; cbits = 1; csr = 48'h0; end
        end else begin
            csr = {csr[46:0], cmd};
            cbits = cbits + 1;
            if (cbits == 48) begin : cmd_done
                reg [6:0] cc; integer k;
                crx = 0;
                cc = 0;
                for (k = 47; k >= 8; k = k - 1) cc = crc7(cc, csr[k]);
                if (csr[46] !== 1'b1 || csr[0] !== 1'b1 || cc !== csr[7:1]) n_crc7_err = n_crc7_err + 1;
                else do_cmd(csr[45:40], csr[39:8]);
            end
        end
        // data from host
        if (drx == 0) begin
            if (dat_oe == 0 && dat === 4'b0000) begin
                if (state != S_RCV || st_tx != 0 || busy_cnt != 0) begin
                    n_stray = n_stray + 1;
                    if (busy_cnt != 0) n_busy_viol = n_busy_viol + 1;
                end
                drx = 1; dcnt = 0;
                for (i = 0; i < 4; i = i + 1) dcrc[i] = 0;
            end
        end else if (drx == 1) begin
            for (i = 0; i < 4; i = i + 1) dcrc[i] = crc16(dcrc[i], dat[i]);
            if (dcnt[0] == 0) nib_hi = dat; else blkbuf[dcnt >> 1] = {nib_hi, dat};
            dcnt = dcnt + 1;
            if (dcnt == 1024) begin drx = 2; dcnt = 0; end
        end else if (drx == 2) begin
            for (i = 0; i < 4; i = i + 1) rcrc[i][15 - dcnt] = dat[i];
            dcnt = dcnt + 1;
            if (dcnt == 16) drx = 3;
        end else if (drx == 3) begin : blk_end
            reg ok;
            drx = 0;
            ok = (dat === 4'hf);
            for (i = 0; i < 4; i = i + 1) if (rcrc[i] !== dcrc[i]) ok = 0;
            if (!ok) n_dcrc_err = n_dcrc_err + 1;
            if (n_blocks == inject_crc_err_at) ok = 0;
            n_blocks = n_blocks + 1;
            if (state == S_RCV && !rcv_err && ok) begin
                for (i = 0; i < 512; i = i + 1) mem[cur_blk * 512 + i] = blkbuf[i];
                log_blk[log_n] = cur_blk; log_kind[log_n] = multi ? "M" : "S"; log_n = log_n + 1;
                st_bits = 5'b00101;   // start 0, 010, end 1 (sent LSB first below: 0,0,1,0,1)
                st_tx = 1;
                busy_cnt = multi ? BUSY_MULTI : BUSY_SINGLE;
                cur_blk = cur_blk + 1;
            end else begin
                if (state == S_RCV) rcv_err = 1;
                st_bits = 5'b01011;   // 0, 101, 1 -> CRC error
                st_tx = 1; busy_cnt = 0;
            end
        end
    end

    // falling edge: drive card outputs
    reg [4:0] stseq;
    always @(negedge sdclk) begin
        #2;
        // response
        if (rsp_go) begin
            if (rsp_delay > 0) rsp_delay = rsp_delay - 1;
            else begin
                cmd_oe = 1; cmd_o = rsp[135 - rsp_i]; rsp_i = rsp_i + 1;
                if (rsp_i > rsp_len) begin cmd_oe = 0; cmd_o = 1; rsp_go = 0;
                    if (busy_after_rsp > 0) begin dat_oe[0] = 1; dat_o[0] = 0; busy_cnt = busy_after_rsp; busy_after_rsp = 0; end
                end
            end
        end else if (state == S_PRG && busy_cnt == 0 && st_tx == 0) state = S_TRAN;
        // CRC status, then busy
        if (st_tx > 0) begin
            if (st_tx <= 2) begin dat_oe[0] = 0; st_tx = st_tx + 1; end         // 2 clocks gap
            else if (st_tx <= 7) begin
                dat_oe[0] = 1;
                case (st_tx) 3: dat_o[0] = 0; 4: dat_o[0] = st_bits[3]; 5: dat_o[0] = st_bits[2]; 6: dat_o[0] = st_bits[1]; 7: dat_o[0] = 1; endcase
                st_tx = st_tx + 1;
            end else begin
                st_tx = 0;
                if (busy_cnt > 0) dat_o[0] = 0; else begin dat_oe[0] = 0; dat_o[0] = 1;
                    if (!multi && state == S_RCV && !rcv_err) state = S_TRAN; end
            end
        end else if (busy_cnt > 0) begin
            dat_oe[0] = 1; dat_o[0] = 0; busy_cnt = busy_cnt - 1;
            if (busy_cnt == 0) begin dat_oe[0] = 0; dat_o[0] = 1;
                if (!multi && state == S_RCV) state = S_TRAN; end
        end
        // read data transmit
        if (dtx == 1) begin
            if (!rsp_go) begin dtx_cnt = dtx_cnt - 1; if (dtx_cnt <= 0) dtx = 2; end
        end else if (dtx == 2) begin
            dat_oe = 4'hf; dat_o = 4'h0; dtx = 3; dcnt = 0;
            for (i = 0; i < 4; i = i + 1) dcrc[i] = 0;
        end else if (dtx == 3) begin : txd
            reg [7:0] b; reg [3:0] n;
            b = mem[cur_blk * 512 + (dcnt >> 1)];
            n = dcnt[0] ? b[3:0] : b[7:4];
            dat_o = n;
            for (i = 0; i < 4; i = i + 1) dcrc[i] = crc16(dcrc[i], n[i]);
            dcnt = dcnt + 1;
            if (dcnt == 1024) begin dtx = 4; dcnt = 0; end
        end else if (dtx == 4) begin
            for (i = 0; i < 4; i = i + 1) dat_o[i] = dcrc[i][15 - dcnt];
            dcnt = dcnt + 1;
            if (dcnt == 16) dtx = 5;
        end else if (dtx == 5) begin
            dat_o = 4'hf; dtx = 6;
        end else if (dtx == 6) begin
            dat_oe = 4'h0; dtx = 0; state = S_TRAN;
        end
    end
endmodule
