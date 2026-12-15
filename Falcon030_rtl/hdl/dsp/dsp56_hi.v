// dsp56_hi.v - DSP56001 host interface, 68030 (host) side.
// From the Motorola DSP56000/DSP56001 UM ch. 10. Host registers (HA2-HA0 = 030 A2-A0, 8-bit port on Falcon DATA15-8):
//   0 ICR  1 CVR  2 ISR  3 IVR  4 (reads 0)  5 RXH/TXH  6 RXM/TXM  7 RXL/TXL
// The DSP-side registers (HCR, HSR, HRX, HTX) live in dsp56_core; transfers between the two sides happen at the
// DSP's T0 edges (core pulses tx_take / rx_load), which is the HI's internal synchronisation (UM leaves the delay
// open; fastest end taken: the next T0 edge). Host writes are latched when HEN (here: cs) ends, as in UM Fig. 10-15;
// read side effects (RXL read clears RXDF) also happen at the end of the access.
// DMA mode (ICR HM1:HM0 != 0): bits stored and shown in ISR.DMA / HSR.DMA; HACK-strobed DMA transfers are not
// modelled (the Falcon does not use HI DMA as far as known). In DMA mode HREQ is held off.
`default_nettype none
module dsp56_hi (
    input  wire        clk, reset_n,
    input  wire        swreset,       // pass 18: RESET instruction (UM Table 10-5 SW column): ICR=0, HC=0, HV=$12,
                                      // IVR=$0F, TXDE=1/TRDY=1, RXDF=0; RX/TX data kept
    input  wire        ireset,        // pass 8/19: individual reset (STOP or PBC0=0, UM Table 10-5 IR/ST): TXDE=1, RXDF=0, ICR=0, HC=0, HV=$12; IVR kept
    input  wire        cs,            // HEN active (U44 XDSP_CS)
    input  wire        hack,          // HACK active (U44 XHACK): IVR read during the level-6 IACK
    input  wire        rw,            // 1 = host read
    input  wire [2:0]  ha,
    input  wire [7:0]  wd,
    output wire [7:0]  rd,
    output wire        hreq,
    // to/from dsp56_core
    output wire        tx_full, output wire [23:0] tx_data, input wire tx_take,
    output wire        rx_empty, input wire rx_load, input wire [23:0] rx_in,
    output wire        hc, output wire [4:0] hv, input wire hc_ack,
    output wire        hf0, hf1, output wire dma, input wire hf2, hf3, input wire hrdf,
    output reg         init_tx, init_rx, input wire init_ack
);
    reg [6:0] icr;  reg hcb; reg [4:0] hvr; reg [7:0] ivr;
    reg [7:0] txh, txm, txl, rxh, rxm, rxl; reg txde, rxdf;
    reg cs_q; reg [2:0] ha_l; reg rw_l; reg [7:0] wd_l;
    wire trdy = txde & ~hrdf;
    assign dma = (icr[6:5] != 2'b00);
    assign hreq = ~dma & ((icr[0] & rxdf) | (icr[1] & txde));
    wire [7:0] isr = {hreq, dma, 1'b0, hf3, hf2, trdy, txde, rxdf};
    assign rd = hack ? ivr :
                (ha == 3'd0) ? {1'b0, icr} : (ha == 3'd1) ? {hcb, 2'b00, hvr} : (ha == 3'd2) ? isr :
                (ha == 3'd3) ? ivr : (ha == 3'd4) ? 8'h00 : (ha == 3'd5) ? rxh : (ha == 3'd6) ? rxm : rxl;
    // BLI-103: no DSP-side transfer may land on the edge that ends a host RXL read / TXL write. The core decides a
    // transfer from tx_full / rx_empty one edge before the HI applies it, so both are held off while that access is
    // open (cs_q, latched HA/RW: registers only). Without this, an RXL read ending as rx_load lands cleared RXDF over
    // the new word (word lost), and a TXL write ending as tx_take lands left the new word pending after the core had
    // taken {TXH,TXM,old TXL} (mixed word, then the new word again). Only reachable when the host reads RX while
    // RXDF=0 / writes TX while TXDE=0 (no flag poll, or the falcon_bus BLI-67 wait timed out); the transfer just
    // happens on the first edge after the access, as if it came a few clocks later.
    wire h_rxl_rd = cs_q & rw_l & (ha_l == 3'd7);
    wire h_txl_wr = cs_q & ~rw_l & (ha_l == 3'd7);
    assign tx_full = ~txde & ~h_txl_wr; assign tx_data = {txh, txm, txl}; assign rx_empty = ~rxdf & ~h_rxl_rd;
    assign hc = hcb; assign hv = hvr; assign hf0 = icr[3]; assign hf1 = icr[4];
    always @(posedge clk) begin
        if (!reset_n) begin
            icr <= 0; hcb <= 0; hvr <= 5'h12; ivr <= 8'h0F; txh <= 0; txm <= 0; txl <= 0; rxh <= 0; rxm <= 0; rxl <= 0;
            txde <= 1'b1; rxdf <= 1'b0; cs_q <= 0; ha_l <= 0; rw_l <= 1; wd_l <= 0; init_tx <= 0; init_rx <= 0;
        end else begin
            cs_q <= cs;
            if (cs) begin ha_l <= ha; rw_l <= rw; wd_l <= wd; end
            if (tx_take) txde <= 1'b1;
            if (rx_load) begin {rxh, rxm, rxl} <= rx_in; rxdf <= 1'b1; end
            if (hc_ack) hcb <= 1'b0;
            if (init_ack) begin init_tx <= 1'b0; init_rx <= 1'b0; end
            if (cs_q && !cs) begin                       // end of a host access (HEN rising)
                if (rw_l) begin
                    if (ha_l == 3'd7 && !rx_load) rxdf <= 1'b0;   // reading RXL empties the receive registers (BLI-103: a load on this edge wins)
                end else case (ha_l)
                    3'd0: begin icr <= wd_l[6:0];
                          if (wd_l[7] && wd_l[1]) begin txde <= 1'b1; init_tx <= 1'b1; end   // INIT (non-DMA)
                          if (wd_l[7] && wd_l[0]) begin rxdf <= 1'b0; init_rx <= 1'b1; end end
                    3'd1: begin hvr <= wd_l[4:0]; if (wd_l[7]) hcb <= 1'b1; end            // HC set by host only
                    3'd3: ivr <= wd_l;
                    3'd5: txh <= wd_l;
                    3'd6: txm <= wd_l;
                    3'd7: begin txl <= wd_l; txde <= 1'b0; end                             // TXL write = word ready
                    default: ;
                endcase
            end
            if (ireset) begin txde <= 1'b1; rxdf <= 1'b0; hcb <= 1'b0; icr <= 7'd0; hvr <= 5'h12; init_tx <= 1'b0; init_rx <= 1'b0; end   // pass 19: UM Table 10-5 IR/ST columns: ICR=0, CVR HC=0 HV=$12; HF3-2 (HCR) and IVR kept
            if (swreset) begin icr <= 0; hcb <= 1'b0; hvr <= 5'h12; ivr <= 8'h0F; txde <= 1'b1; rxdf <= 1'b0;
                               init_tx <= 1'b0; init_rx <= 1'b0; end
        end
    end
endmodule
`default_nettype wire
