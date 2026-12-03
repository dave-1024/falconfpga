// fdc1772_stub.v - idle WD1772 for tb_scsi (simulation only; the real fdc1772.v does not elaborate in iverilog)
module fdc1772 #(parameter FD_NUM = 1, parameter W = FD_NUM - 1) (
    input clkcpu, input clk8m_en, input [W:0] floppy_drive, input floppy_side, input floppy_reset,
    output floppy_step, input floppy_motor, output floppy_ready, output reg irq = 1'b0, output reg drq = 1'b0,
    input [1:0] cpu_addr, input cpu_sel, input cpu_rw, input [7:0] cpu_din, output reg [7:0] cpu_dout = 8'h00,
    input [2:0] img_type, input [W:0] img_mounted, input [W:0] img_wp, input img_ds, input [31:0] img_size,
    output reg [31:0] sd_lba = 0, output reg [W:0] sd_rd = 0, output reg [W:0] sd_wr = 0, input sd_ack, input sd_err,
    input [8:0] sd_buff_addr, input [7:0] sd_dout, output [7:0] sd_din, input sd_dout_strobe);
    assign floppy_step = 1'b0; assign floppy_ready = 1'b0; assign sd_din = 8'h00;
endmodule
