`timescale 1ns/1ps
module dbg2; integer t0, nn; initial begin if (!$value$plusargs("T0=%d", t0)) t0 = 0; if (!$value$plusargs("NN=%d", nn)) nn = 200;
 #(t0); repeat (nn) begin @(tb_dsp_soc.dsp.dsp.dbg_pc); $display("D2 t=%0t pc=%h ir=%h cvr_a=%h rw=%b hen=%b wd=%h", $time, tb_dsp_soc.dsp.dsp.dbg_pc, tb_dsp_soc.dsp.dsp.dbg_ir_e, tb_dsp_soc.io_a, tb_dsp_soc.io_rw, tb_dsp_soc.dsp_hen, tb_dsp_soc.io_wdata); end $finish; end endmodule
