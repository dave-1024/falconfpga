// dma.v
//
// Atari ST DMA controller for the MIST board
// https://github.com/mist-devel/mist-board
//
// Copyright (c) 2014 Till Harbaum <till@harbaum.org>
// Copyright (c) 2019 Gyorgy Szombathelyi
// Copyright (c) 2024 Till Harbaum <till@harbaum.org>
//
// This source file is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published
// by the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.
//
// This source file is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License
// along with this program.  If not, see <http://www.gnu.org/licenses/>.
//

// This version has been modified for the MiSTeryNano. It includes a
// sector buffer for ACSI and expects the SCSI target commands to be
// implemented in the acsi.v submodule. The MCU is not directly involved,
// anymore and all IO is done directly via the SD card implementation.
// The MCU may be involved by the SD card to e.g. translate into the
// SD card file system structure. But that happens outside the DMA's
// scope.

// ##############DMA/WD1772 Disk controller                           ###########
// -------+-----+-----------------------------------------------------+----------
// $FF8600|     |Reserved                                             |
// $FF8602|     |Reserved                                             |
// $FF8604|word |FDC access/sector count                              |R/W
// $FF8606|word |DMA mode/status                             BIT 2 1 0|R
//        |     |Condition of FDC DATA REQUEST signal -----------' | ||
//        |     |0 - sector count null,1 - not null ---------------' ||
//        |     |0 - no error, 1 - DMA error ------------------------'|
// $FF8606|word |DMA mode/status                 BIT 8 7 6 . 4 3 2 1 .|W
//        |     |0 - read FDC/HDC,1 - write ---------' | | | | | | |  |
//        |     |0 - HDC access,1 - FDC access --------' | | | | | |  |
//        |     |0 - DMA on,1 - no DMA ------------------' | | | | |  |
//        |     |Reserved ---------------------------------' | | | |  |
//        |     |0 - FDC reg,1 - sector count reg -----------' | | |  |
//        |     |0 - FDC access,1 - HDC access ----------------' | |  |
//        |     |0 - pin A1 low, 1 - pin A1 high ----------------' |  |
//        |     |0 - pin A0 low, 1 - pin A0 high ------------------'  |
	 
module dma (
    // clocks and system interface
	input 			  clk, // 32 MHz
	input 			  clk_en,
	input 			  reset,
	// cpu interface
	input [15:0] 	  cpu_din,
	input 			  cpu_sel,
	input 			  cpu_a1,
	input 			  cpu_rw,
	output reg [15:0] cpu_dout,

	// SD card interface for ACSI
	input [1:0]       img_mounted,       // signaling that new ACSI image has been mounted
	input [63:0]      img_size,          // size of image mounted
	output [1:0] 	  acsi_rd_req,       // read request for two ACSI targets
	output reg [1:0]  acsi_wr_req,       // write request for two ACSI targets
	output [31:0] 	  acsi_lba,          // logical block to read or write
 	input 			  sd_busy,           // SD is busy (has accepted read or write request)
 	input 			  sd_done,           // SD is done (data has been read or written)
	input 			  sd_rd_byte_strobe, // SD has read a byte to be stored in ACSI buffer
	input [7:0] 	  sd_rd_byte,        // data byte received from SD card
	output reg [7:0]  sd_wr_byte,        // data byte to be sent to SD card
	input [8:0] 	  sd_byte_addr,      // address of data byte within 512 bytes sector

	// additional acsi control signals
	output 			  acsi_irq,

	// FDC interface
	output 			  fdc_sel,
	output [1:0] 	  fdc_addr,
	output 			  fdc_rw,
	output [7:0] 	  fdc_din,
	input [7:0] 	  fdc_dout,
	input 			  fdc_drq,

	// ram interface for dma engine
	input 			  rdy_i,
	output 			  rdy_o,
	input [15:0] 	  ram_din,

    output [1:0]      hdd_leds,

    // FalconFPGA SCSI1: Falcon NCR 5380 behind the DMA chip ($FF8606 bit 3 = 1: $FF8604 reaches
    // 5380 register bits 2:0; bit 7 = 0: the HDC/SCSI DRQ feeds the DMA FIFO). falcon_scsi.v.
    output reg        scsi_reg_wr,       // one-clock strobes
    output reg        scsi_reg_rd,
    output [2:0]      scsi_reg_a,
    output reg [7:0]  scsi_reg_wdata,
    input  [7:0]      scsi_reg_rdata,
    input             scsi_drq,
    output            scsi_dack,         // one-clock strobe: a DMA byte moved
    output [7:0]      scsi_dack_wdata,
    input  [7:0]      scsi_dack_rdata,
    output            scsi_dma_busy
);

// some games access right after writing the sector count
// then this access won't be ack'ed if the DMA already started
assign rdy_o = cpu_sel ? cpu_rdy : ram_br;

reg cpu_selD;
always @(posedge clk) if (clk_en) cpu_selD <= cpu_sel;
wire cpu_req = ~cpu_selD & cpu_sel;

reg cpu_rdy;
always @(posedge clk) begin
	if (!cpu_sel) cpu_rdy <= 1'b0;
	else if (clk_en && cpu_req ) cpu_rdy <= 1'b1;
end

// dma sector count and mode registers
// BLI-76: the Falcon DMA sector count is 14 bits (Hatari fdc.c: Falcon SectorCount &= 0x3fff;
// EmuTOS MAXSECS_PER_FSCSI_IO 16383). With 8 bits a write of 512 or 3072 sectors (low byte 0)
// never started the DMA, and other counts > 255 moved only count mod 256 sectors.
reg [13:0] dma_scnt;
reg [15:0] dma_mode;

// ============= FDC submodule ============   

// SCSI1: $FF8606 bit 7 gates the DRQ (EmuTOS dma.h DMA_DRQ_FLOPPY: 1 = floppy, 0 = ACSI/SCSI). The
// floppy byte path below serves either source; hd_dma remembers which one raised the request.
reg        hd_dma;
reg        fdc_drqD;
reg        fdc_state;
wire [3:0] fifo_fill_w;
wire       scsi_drq_g = scsi_drq && (dma_direction_out ? (fifo_fill_w != 4'd0) : (fifo_fill_w < 4'd12));
wire       drq_m = dma_mode[7] ? fdc_drq : scsi_drq_g;
assign  scsi_reg_a = dma_mode[2:0];
assign  scsi_dack = fdc_state && clk_en && hd_dma;
assign  scsi_dack_wdata = fdc_bs ? fifo_data_out[7:0] : fifo_data_out[15:8];

assign  fdc_sel = (fdc_dma_sel && !hd_dma) | (cpu_sel && !cpu_a1 && (dma_mode[4:3] == 2'b00));
assign  fdc_din = fdc_dma_sel ? (fdc_bs ? fifo_data_out[7:0] : fifo_data_out[15:8]) : cpu_din[7:0];
assign  fdc_rw  = fdc_dma_sel ? fdc_dma_rw : cpu_rw;
assign  fdc_addr = fdc_dma_sel ? 2'b11 : dma_mode[2:1];

reg [15:0] fdc_fifo_in;
reg        fdc_fifo_strobe;
reg        fdc_dma_sel;
wire       fdc_dma_rw = ~dma_direction_out;
reg        fdc_bs;
wire [7:0] dma_byte_in = hd_dma ? scsi_dack_rdata : fdc_dout;

always @(posedge clk) begin
	if (reset | fifo_reset) begin
		fdc_fifo_strobe <= 1'b0;
		fdc_state <= 1'b0;
		fdc_bs <= 1'b0;
		fdc_dma_sel <= 1'b0;
		hd_dma <= 1'b0;
	end else begin
		fdc_drqD <= drq_m;
		fdc_fifo_strobe <= 1'b0;

		case (fdc_state)
		0: if (~fdc_drqD & drq_m) begin
			fdc_dma_sel <= 1'b1;
			hd_dma <= !dma_mode[7];
			fdc_state <= 1'b1;
		   end
		1: if (clk_en) begin
			fdc_dma_sel <= 1'b0;
			fdc_bs <= ~fdc_bs;
			if (fdc_bs) begin
				fdc_fifo_in[7:0] <= dma_byte_in;
				fdc_fifo_strobe <= 1'b1;
			end else
				fdc_fifo_in[15:8] <= dma_byte_in;
			fdc_state <= 1'b0;
		   end
		endcase
	end
end

// ============= ACSI submodule ============   

// sector buffer to receive data from SD card at full
// speed and to be able to receive it via DMA at
// a reduced speed. This buffer is currently only used
// for ACSI. Floppy has it's own buffer
reg [7:0] buffer [512];

// number of blocks requested by ACSI
wire [15:0] acsi_length;

reg [2:0] acsi_io_state;   
reg [63:0] acsi_image_size[2];
wire acsi_inserted_0 = (acsi_image_size[0] != 0);
wire acsi_inserted_1 = (acsi_image_size[1] != 0);
wire [7:0] acsi_enable = { 6'b000000, acsi_inserted_1, acsi_inserted_0 };  

wire [15:0] acsi_reply_data;
wire		acsi_reply_req;
wire	    acsi_reply_ack = fifo_data_in_strobe;
  
// Check for insertion/detection of a harddisk image by the MCU. Once
// an image is inserted, the related ACSI device is enabled and will
// reply to requests.
always @(posedge clk) begin
    if(img_mounted[0]) acsi_image_size[0] <= img_size;
    if(img_mounted[1]) acsi_image_size[1] <= img_size;
end

always @(posedge clk) begin
   // waiting for SD card to deliver the sector
   if(acsi_io_state == READ_WAIT4SD && sd_rd_byte_strobe)
      buffer[sd_byte_addr] <= sd_rd_byte;

   if(acsi_io_state == WRITE_WAIT4SD)
	  sd_wr_byte <= buffer[sd_byte_addr];   	  
end
   
// select signal for the acsi controller access (write only, status comes from io controller)
wire acsi_reg_sel = cpu_sel && !cpu_a1 && (dma_mode[4:3] == 2'b01);
wire [7:0] acsi_dout;

// state machine to copy from sector buffer into fifo
reg [8:0] acsi_io_counter;
reg [15:0] acsi_read_data;   
reg acsi_read_strobe;   
reg acsi_write_strobe;   
reg acsi_dma_done;   
reg acsi_request_next;   

// internal write request. This is not directly
// wired to the external write request as the
// SD card cannot write before all data has
// arived in the buffer
wire [1:0] acsi_wr_req_int;  
   
// states of the ACSI read/write state machine
localparam [2:0] IDLE            = 3'd0,
                 READ_WAIT4SD    = 3'd1,
                 READING         = 3'd2,
                 READ_WAIT4DMA   = 3'd3,
                 READ_CHECK_NEXT = 3'd4,
                 WRITING         = 3'd5,
                 WRITE_START_SD  = 3'd6,
                 WRITE_WAIT4SD   = 3'd7;

// TODO: narrow this more
wire acsi_is_reading = acsi_io_state >= READ_WAIT4SD && acsi_io_state <= READ_CHECK_NEXT;
wire acsi_is_writing = acsi_io_state >= WRITING && acsi_io_state <= WRITE_WAIT4SD; 

wire [3:0] fifo_fill = fifo_wptr - fifo_rptr;
assign fifo_fill_w = fifo_fill;
wire fifo_is_full = (fifo_fill == 15);  

// ACSI DMA state machine, reveiving data from SD card and writing it via DMA    
always @(posedge clk) begin
   if (reset) begin
      acsi_io_state <= IDLE;      
      acsi_read_strobe <= 1'b0;
      acsi_write_strobe <= 1'b0;
      acsi_dma_done <= 1'b0;   
      acsi_request_next <= 1'b0;
	  acsi_wr_req <= 2'b00;	  
   end else begin
      acsi_read_strobe <= 1'b0;
      acsi_write_strobe <= 1'b0;
      acsi_dma_done <= 1'b0;   
      acsi_request_next <= 1'b0;	     
      
      case(acsi_io_state)
        IDLE: begin
           if(acsi_rd_req)
			 acsi_io_state <= READ_WAIT4SD;
		   
           if(acsi_wr_req_int) begin
			  acsi_io_state <= WRITING;
              acsi_io_counter <= 9'd0;
		   end
		end

        WRITING: begin
            if(!acsi_io_counter[0]) begin
			   // start a transfer of 8 bytes once at least 8 bytes are in the FIFO
			   if((!acsi_io_counter[3:0] && fifo_fill == 8) || 
				  ( acsi_io_counter[3:0] && fifo_fill)) begin
				 
				  buffer[acsi_io_counter] <= fifo_data_out[15:8];			   
				  acsi_io_counter <= acsi_io_counter + 9'd1;

				  // write strobe causes the fifo read pointer to increase.
				  // But happens in the next cycle and the FIFO read one cycle
				  // after that. So in the next cycle the current 16 bit data
				  // is still valid.
				  acsi_write_strobe <= 1'b1;
			   end
            end else begin // if (!acsi_io_counter[0])
			   // give fifo one extra cycle after the strobe to deliver data
			   if(!acsi_write_strobe) begin
			   
				  buffer[acsi_io_counter] <= fifo_data_out[7:0];
				  acsi_io_counter <= acsi_io_counter + 9'd1;
			   
				  if(acsi_io_counter == 9'd511) begin
					 acsi_io_state <= WRITE_START_SD;
					 acsi_wr_req <= acsi_wr_req_int;				  
				  end
			   end
            end
		end

        WRITE_START_SD: begin
		   // wait for SD card to ack the request by becoming
		   // busy
		   if(sd_busy) begin
			  acsi_io_state <= WRITE_WAIT4SD;
			  acsi_wr_req <= 2'b00;
		   end		   
		end		   
		
        WRITE_WAIT4SD: begin
		   if(sd_done) begin
              // check if sector counter has reached 0 or if the last
			  // requested sector has been sent
              if(dma_scnt != 0 && acsi_length > 1)
                // request next write request and increase lba
                acsi_request_next <= 1'b1;
              else
                // request acsi to raise interrupt, so core CPU knows
                // that the transfer has ended
                acsi_dma_done <= 1'b1;
			  
              // return to idle state
              acsi_io_state <= IDLE;
           end
		end
		
        READ_WAIT4SD:
             if(sd_done) begin
                // sd card has delivered data, so
                // push it into the DMA fifo
                acsi_io_state <= READING;
                acsi_io_counter <= 9'd0;
             end
		
        READING: begin
            if(!acsi_io_counter[0]) begin
                // read upper byte from sector buffer. Two bytes
                // are needed since the fifo is 16 bit
                acsi_read_data[15:8] <= buffer[acsi_io_counter];
                acsi_io_counter <= acsi_io_counter + 9'd1;
            end else begin
                // read lower byte
                acsi_read_data[7:0] <= buffer[acsi_io_counter];

                // trigger strobe and continue  if fifo is not full
                if(!fifo_is_full) begin
                    acsi_read_strobe <= 1'b1;	      
                    acsi_io_counter <= acsi_io_counter + 9'd1;

                    if(acsi_io_counter == 9'd511) acsi_io_state <= READ_WAIT4DMA;
                end
            end // else: !if(!acsi_io_counter[0])
        end // case: READING
		
        READ_WAIT4DMA:
            // all data sent into fifo, wait for last dma transfer to end
            if(sector_strobe)
                acsi_io_state <= READ_CHECK_NEXT;
		
        READ_CHECK_NEXT: begin
            // check if sector counter has reached 0 or the last requested
		    // sector has been sent
            if(dma_scnt != 0 && acsi_length > 1)
                // request next read request and increase lba
                acsi_request_next <= 1'b1;
            else
                // request acsi to raise interrupt, so core CPU knows
                // that the transfer has ended
                acsi_dma_done <= 1'b1;

            // return to idle state
            acsi_io_state <= IDLE;
        end
      endcase
   end // else: !if(reset)
end

// SCSI1 (3 Dec 2026): the Falcon has no ACSI port (David). The MiSTeryNano ACSI target that lived here
// was never enabled in the Falcon core (img_mounted tied to 0); it is now tied off so the HDC side of
// the DMA chip serves only the Falcon NCR 5380 (falcon_scsi.v).
assign acsi_irq = 1'b0;
assign acsi_rd_req = 2'b00;
assign acsi_wr_req_int = 2'b00;
assign acsi_lba = 32'd0;
assign acsi_length = 16'd0;
assign acsi_reply_data = 16'd0;
assign acsi_reply_req = 1'b0;
assign hdd_leds = 2'b00;
wire   unused_acsi = acsi_dma_done | acsi_request_next | acsi_reg_sel;

wire [15:0] ram_dout;

// ============= CPU read interface ============
always @(*) begin
   cpu_dout = ram_dout;

   if(cpu_sel && cpu_rw) begin

      // register $ff8604
      if(!cpu_a1) begin
         if(dma_mode[4] == 1'b0) begin
            // controller access register
            if(dma_mode[3] == 1'b0)
					cpu_dout = { 8'h00, fdc_dout };
				else
					cpu_dout = { 8'h00, scsi_reg_rdata };   // SCSI1: Falcon NCR 5380 register dma_mode[2:0]
         end else
           cpu_dout = { 8'h00, dma_scnt[7:0] };  // sector count register (reads back the low 8 bits, as Hatari)
      end

      // DMA status register $ff8606
      // bit 0 = 1: DMA_OK, bit 2 = state of FDC DRQ
      if(cpu_a1) cpu_dout = { 14'd0, dma_scnt != 0, 1'b1 };

   end
end

// ============= CPU write interface ============
// flags indicating the cpu is writing something. valid on rising edge
reg cpu_scnt_write_strobe;  
reg cpu_dma_mode_direction_toggle;
   
always @(posedge clk) begin
   if(reset) begin
      cpu_scnt_write_strobe <= 1'b0;      
      cpu_dma_mode_direction_toggle <= 1'b0;
      scsi_reg_wr <= 1'b0;
      scsi_reg_rd <= 1'b0;
   end else begin
		cpu_scnt_write_strobe <= 1'b0;      
		cpu_dma_mode_direction_toggle <= 1'b0;
		scsi_reg_wr <= 1'b0;
		scsi_reg_rd <= 1'b0;

		// SCSI1: 5380 register access ($FF8604 with mode bits 4:3 = 01)
		if(clk_en && cpu_req && !cpu_a1 && (dma_mode[4:3] == 2'b01)) begin
			if(cpu_rw) scsi_reg_rd <= 1'b1;
			else begin scsi_reg_wr <= 1'b1; scsi_reg_wdata <= cpu_din[7:0]; end
		end

		// cpu writes ...
		if(clk_en && cpu_req && !cpu_rw) begin

			// ... sector count register
			if(!cpu_a1 && (dma_mode[4] == 1'b1))
				cpu_scnt_write_strobe <= 1'b1;

			// ... dma mode register
			if(cpu_a1) begin
				dma_mode <= cpu_din;

				// check if cpu toggles direction bit (bit 8)
				if(dma_mode[8] != cpu_din[8])
					cpu_dma_mode_direction_toggle <= 1'b1;
			end
		end
   end
end

// =======================================================================
// ============================= DMA FIFO ================================
// =======================================================================

// 32 byte dma fifo (actually a 2x8 word fifo)
reg [15:0] fifo [15:0];
reg [3:0] fifo_wptr;         // word pointers
reg [3:0] fifo_rptr;

// Reset fifo via the dma mode direction bit toggling
wire fifo_reset = cpu_dma_mode_direction_toggle;

reg fifo_read_in_progress, fifo_write_in_progress;
wire ram_br = fifo_read_in_progress || fifo_write_in_progress;
assign scsi_dma_busy = (fifo_fill != 4'd0) || fifo_read_in_progress;

wire ram_access_strobe = ~rdy_iD & rdy_i;
reg rdy_iD;
always @(posedge clk) begin
	rdy_iD <= rdy_i;
end


// ============= FIFO WRITE ENGINE ==================
// Fill the FIFO from RAM in 8 word chunks
wire fifo_write_start = dma_in_progress && dma_direction_out && !fifo_write_in_progress &&
     (fifo_wptr - fifo_rptr < 4'd8);
wire fifo_write_stop = dma_direction_out && fifo_write_in_progress &&
     (ram_access_strobe && (fifo_wptr == 4'd7 || fifo_wptr == 4'd15));

// state machine for DMA ram read access
always @(posedge clk or posedge fifo_reset) begin
	if(fifo_reset == 1'b1) begin
		fifo_write_in_progress <= 1'b0;
	end else begin
		if(fifo_write_start) fifo_write_in_progress <= 1'b1;
		else if (fifo_write_stop) fifo_write_in_progress <= 1'b0;
	end
end

// TODO: sort 
wire [15:0] fifo_data_in = dma_direction_out?ram_din:
            fdc_fifo_strobe?fdc_fifo_in:
            acsi_is_reading?acsi_read_data:
			/* acsi_reply_req? */ acsi_reply_data;            

wire fifo_data_in_strobe = 
     dma_direction_out?ram_access_strobe:
     (fdc_fifo_strobe || acsi_read_strobe || (acsi_reply_req && fifo_fill < 8));

// write to fifo on rising edge of fifo_data_in_strobe
always @(posedge clk or posedge fifo_reset) begin
   if(fifo_reset == 1'b1)
     fifo_wptr <= 4'd0;
   else if (fifo_data_in_strobe) begin
      fifo[fifo_wptr] <= fifo_data_in;
      fifo_wptr <= fifo_wptr + 1'd1;
   end
end

// ============= FIFO READ ENGINE ==================
// start condition for fifo read
// allow to fill 8 words by the FDC/HDD, then transfer them to the CPU
wire fifo_full_8 = fifo_fill >= 8;  

wire fifo_read_start = dma_in_progress && !dma_direction_out && !fifo_read_in_progress &&
     fifo_full_8;
   
wire fifo_read_stop = !dma_direction_out && fifo_read_in_progress &&
     ram_access_strobe && (fifo_rptr == 4'd7 || fifo_rptr == 4'd15);

// state machine for DMA ram write access
always @(posedge clk or posedge fifo_reset) begin
	if(fifo_reset == 1'b1) begin
		// not reading from fifo, not writing into ram
		fifo_read_in_progress <= 1'b0;
	end else begin
		if (fifo_read_start) fifo_read_in_progress <= 1'b1;
		else if (fifo_read_stop) fifo_read_in_progress <= 1'b0;
	end
end

reg [15:0] fifo_data_out;
wire fifo_data_out_strobe = acsi_is_writing?acsi_write_strobe:
	 dma_direction_out?fdc_fifo_strobe:ram_access_strobe;

always @(posedge clk)
   fifo_data_out <= fifo[fifo_rptr];

always @(posedge clk or posedge fifo_reset) begin
   if(fifo_reset == 1'b1)         fifo_rptr <= 4'd0;
   else if (fifo_data_out_strobe) fifo_rptr <= fifo_rptr + 1'd1;
end

// use fifo output directly as ram data
assign ram_dout = fifo_data_out;

// ==========================================================================
// =============================== internal registers =======================
// ==========================================================================
  
// ================================ DMA sector count ========================
// - register is decremented by one after 512 bytes being transferred
// - cpu can write this register directly
   
// keep track of bytes to decrement sector count register
// after 512 bytes (256 words)
reg [7:0] word_out_cnt;
reg       sector_done;   
reg       sector_strobe;
reg       sector_strobe_prepare;

always @(posedge clk) begin
	if(dma_scnt_write_strobe) begin
		word_out_cnt <= 8'd0;
		sector_strobe <= 1'b0;
		sector_done <= 1'b0;
	end else begin
		sector_strobe <= 1'b0;

		// wait a little after the last word
		if(sector_done) begin
			sector_done <= 1'b0;
			// trigger scnt decrement
			sector_strobe <= 1'b1;
		end

		// and ram read or write increases the word counter by one
		if(ram_access_strobe) begin
			word_out_cnt <= word_out_cnt + 8'd1;
			if(word_out_cnt == 8'd255) begin
				sector_done <= 1'b1;
			end
		end
	end 
end

// cpu can write the scnt register and it's decremented after 512 bytes
wire dma_scnt_write_strobe = cpu_scnt_write_strobe || sector_strobe;
// sector counter doesn't count below 0
wire [13:0] dma_scnt_dec = (dma_scnt != 14'd0)?(dma_scnt-14'd1):14'd0;   
// multiplex new sector count data
wire [13:0] dma_scnt_next = cpu_scnt_write_strobe?cpu_din[13:0]:dma_scnt_dec;

// cpu set the sector count register
always @(posedge clk)
	if (dma_scnt_write_strobe) dma_scnt <= dma_scnt_next;

// DMA in progress flag:
// - cpu writing the sector count register starts the DMA engine if
//   dma enable bit 6 in mode register is clear
// - changing sector count to 0 (cpu or counter) stops DMA
// - cpu writing toggling dma direction stops dma
reg dma_in_progress;
wire dma_stop = cpu_dma_mode_direction_toggle;

// dma can be started if sector is not zero and if dma is enabled
// by a zero in bit 6 of dma mode register
wire cpu_starts_dma = cpu_scnt_write_strobe && (cpu_din[13:0] != 14'd0) && !dma_mode[6];

always @(posedge clk or posedge dma_stop) begin
   if(dma_stop) dma_in_progress <= 1'b0;
   else if (dma_scnt_write_strobe) dma_in_progress <= cpu_starts_dma || (sector_strobe && dma_scnt_next != 0);   
end

// ========================== DMA direction flag ============================
reg dma_direction_out;  // == 1 when transferring from fpga to io controller

// bit 8 == 0 -> dma read -> dma_direction_out
always @(posedge clk)
  if (cpu_dma_mode_direction_toggle) dma_direction_out <= cpu_din[8];

// ====================================================================
// ======================= Client to IO controller ====================
// ====================================================================

endmodule

// To match emacs with gw_ide default
// Local Variables:
// tab-width: 4
// End:
