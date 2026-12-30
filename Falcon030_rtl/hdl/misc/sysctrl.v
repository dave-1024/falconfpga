/*
    sysctrl.v
 
    generic system control interface from/via the MCU

    TODO: This is currently very core specific. This needs to be
    generic for all cores.
*/

module sysctrl (
  input		    clk,
  input		    reset,

  input		    data_in_strobe,
  input		    data_in_start,
  input [7:0]	    data_in,
  output reg [7:0]  data_out,

  // interrupt interface
  output	    int_out_n,
  input [7:0]	    int_in,
  output reg [7:0]  int_ack,

  input [1:0]	    buttons, // S0 and S1 buttons on Tang Nano 20k

  output reg [1:0]  leds, // two leds can be controlled from the MCU
  output reg [23:0] color, // a 24bit color to e.g. be used to drive the ws2812

  output reg	    jtagsel, // FPGA Companion requests activation of JTAG

  // IO port interface
  input [31:0]	    port_status, // status bits to report additional info about the port
  input [7:0]	    port_out_available, // number of bytes available for transmission to MCU
  output reg	    port_out_strobe,
  input [7:0]	    port_out_data,
  input [7:0]	    port_in_available, // number of unused bytes in the input buffer
  output reg	    port_in_strobe,
  output reg [7:0]  port_in_data,

  output reg [11:0] rtc, // toggle bit, 3 bit index, 8 bit data
	
  // values that can be configured by the user
  output reg [1:0]  system_chipset,
  output reg	    system_memory,
  output reg	    system_video,
  output reg [1:0]  system_reset,
  output reg [1:0]  system_scanlines,
  output reg [1:0]  system_volume,
  output reg [1:0]  system_screen,
  output reg [1:0]  system_floppy_wprot,
  output reg	    system_cubase_en,
  output reg [1:0]  system_port_mouse,
  output reg [1:0]  system_port_joy,
  output reg	    system_tos_slot,
  // BLI-70: helper option "E" (falcon.xml Floppy sound): 1 = head-step click in the HDMI sound, 0 = off (default)
  output reg	    system_fdd_snd,
  // Drive activity lights: helper option "L" (falcon.xml Drive LEDs): 1 = on (default), 0 = off
  output reg	    system_drv_led,
  // BLI-42: helper option "I" (falcon.xml Audio in L/R): 0 = 500Hz/1kHz (default), 1 = 1kHz/500Hz
  output reg	    system_aud_swap,
  // IDE1 (FalconFPGA): CMD 11, IDE identity strings from falcon.ini. Byte 0 = {6'b0, swap, unit},
  // then up to 68 bytes: model[40], serial[20], firmware[8] (IDENTIFY words 27-46, 10-19, 23-26).
  output reg        ide_id_we,
  output reg [7:0]  ide_id_addr,
  output reg [7:0]  ide_id_d,
  output reg [1:0]  ide_id_set,
  output reg [1:0]  ide_swap,
  // SCSI1 (FalconFPGA): CMD 12, one Falcon SCSI unit (0..6). Byte 0 = {wp, unit[2:0], 1'b0, id[2:0]}, then 28 bytes:
  // INQUIRY vendor[8], product[16], revision[4].
  output reg        scsi_cfg_we,
  output reg [7:0]  scsi_cfg_addr,
  output reg [7:0]  scsi_cfg_d,
  output reg        scsi_cfg_id_we,
  output reg [2:0]  scsi_cfg_unit,
  output reg [2:0]  scsi_cfg_id,
  output reg        scsi_cfg_wp,
  // BLI-112 (FalconFPGA): CMD 13, persistent Falcon NVRAM bridge
  input             nv_dirty,
  input      [7:0]  nv_rdata,
  output reg [5:0]  nv_raddr,
  output reg        nv_clr_tog,
  output reg        nv_wr_tog,
  output reg [5:0]  nv_waddr,
  output reg [7:0]  nv_wdata
);

reg [3:0] state;
reg [7:0] command;
reg [7:0] id;
   
// reverse data byte for rgb   
wire [7:0] data_in_rev = { data_in[0], data_in[1], data_in[2], data_in[3], 
                           data_in[4], data_in[5], data_in[6], data_in[7] };

// coldboot flash and system interrupt   
reg coldboot = 1'b1;   
reg sys_int = 1'b1;

// registers to report button interrupts
reg [1:0] buttonsD, buttonsD2;
reg	  buttons_irq_enable;
   
// the system cobtrol interrupt or any other interrupt (e,g sdc, hid, ...)
// activates the interrupt line to the MCU by pulling it low
assign int_out_n = (int_in != 8'h00 || sys_int)?1'b0:1'b1;
   
reg       port_out_availableD;
reg [7:0] port_cmd;   
reg [7:0] port_index;

reg [7:0] rtc_cmd;   

// IDE1: CMD 11 state
reg       ide_unit;
reg [6:0] ide_idx;
// SCSI1: CMD 12 state
reg [2:0] scsi_unit;
reg [4:0] scsi_idx;
// BLI-112: CMD 13 NVRAM state
reg [1:0] nv_sub;
reg [5:0] nv_idx;
reg       nv_active;
reg [1:0] nv_dirty_s;

// include the menu rom derived from atarist.xml
reg [11:0] menu_rom_addr;
reg [7:0]  menu_rom_data;

// generate hex e.g.:
// gzip -n atarist.xml
// xxd -c1 -p atarist.xml.gz > atarist_xml.hex
reg [7:0] atarist_xml[1024];
// Gowin has no -verilog_define; macros live in build_sel.vh (written by the
// build tcl). Include it here so `ifdef FALCON is reliable in this unit.
// ST builds write the same file without FALCON, so they still load
// atarist_xml.hex. $readmemh looks in the gw_sh cwd, not add_file's path:
// the Falcon build tcl copies falcon_xml.hex there (85ca498 hit EX3988
// "Cannot open file 'falcon_xml.hex'" and left the ROM empty).
`include "build_sel.vh"
`ifndef EFINIX
`ifdef FALCON
   initial $readmemh("falcon_xml.hex", atarist_xml);
`else
   initial $readmemh("atarist_xml.hex", atarist_xml);
`endif
`else
  // it would be great if a global define could be used for the
  // filename here. But that does not work, at least not in efinity
  initial $readmemh("atarist_t20_xml.hex", atarist_xml);
`endif
   
always @(posedge clk)
  menu_rom_data <= atarist_xml[menu_rom_addr];
   
// process mouse events
always @(posedge clk) begin
   ide_id_we <= 1'b0;
   scsi_cfg_we <= 1'b0;
   scsi_cfg_id_we <= 1'b0;
   if(reset) begin
      state <= 4'd0;      
      ide_id_set <= 2'b00;
      ide_swap <= 2'b00;
      leds <= 2'b00;        // after reset leds are off
      color <= 24'h000000;  // color black -> rgb led off

      buttons_irq_enable <= 1'b1;  // allow buttons irq
      int_ack <= 8'h00;
      coldboot = 1'b1;      // reset is actually the power-on-reset
      sys_int = 1'b1;       // coldboot interrupt
      jtagsel <= 1'b0;      
      rtc <= 12'h000;

      port_out_strobe <= 1'b0;
      port_in_strobe <= 1'b0;
      
      // OSD value defaults. These should be sane defaults, but the MCU
      // will very likely override these early
      system_chipset <= 2'd0;       // regular ST
      system_memory <= 1'b0;        // 4 MB
      system_video <= 1'b0;         // color
      system_reset <= 2'b00;        // running
      system_scanlines <= 2'b00;    // no scanlines
      system_volume <= 2'b00;       // mute
      system_screen <= 2'b00;       // normal video 
      system_floppy_wprot <= 2'b00; // floppy not write protected
      system_cubase_en <= 1'b0;     // no cubase dongle
      system_port_mouse <= 2'd0;    // mouse on usb -> db9 joystick
      system_port_joy <= 2'd0;
      system_tos_slot <= 1'b0;      // primary tos slot
      system_fdd_snd  <= 1'b0;      // BLI-70: floppy drive sound off
      system_drv_led  <= 1'b1;      // on-screen drive activity lights on by default
      system_aud_swap <= 1'b0;      // BLI-42: ADC test tone L=500Hz / R=1kHz
      nv_raddr <= 6'd0; nv_clr_tog <= 1'b0; nv_wr_tog <= 1'b0;
      nv_waddr <= 6'd0; nv_wdata <= 8'h00;
      nv_sub <= 2'd0; nv_idx <= 6'd0; nv_active <= 1'b0; nv_dirty_s <= 2'b00;
   end else begin // if (reset)
      nv_dirty_s <= {nv_dirty_s[0], nv_dirty};
      //  bring button state into local clock domain
      buttonsD <= buttons;
      buttonsD2 <= buttonsD;
      
      int_ack <= 8'h00;
      port_out_strobe <= 1'b0;
      port_in_strobe <= 1'b0;

      // iack bit 0 acknowledges the system control interrupt
      if(int_ack[0]) sys_int <= 1'b0;      
            
      // (further) data has just become available, so raise interrupt
      port_out_availableD <= (port_out_available != 8'd0);
      if(port_out_available && !port_out_availableD)
	sys_int <= 1'b1;
      
      // monitor buttons for changes and raise interrupt
      if(buttons_irq_enable) begin
        if(buttonsD2 != buttonsD) begin
            // irq_enable prevents further interrupts until
            // the button state has actually been read by the MCU
            sys_int <= 1'b1;
            buttons_irq_enable <= 1'b0;
        end
      end

      if(data_in_strobe) begin
        if(data_in_start) begin
           state <= 4'd0;
           command <= data_in;
	   menu_rom_addr <= 12'd0;
	   nv_raddr <= 6'd0;
	   nv_active <= 1'b0;
	   data_out <= 8'h00;
        end else begin
            if(state != 4'd15) state <= state + 4'd1;
	    
            // CMD 0: status data
            if(command == 8'd0) begin
                // return some pattern that would not appear randomly
	        // on e.g. an unprogrammed device
                if(state == 4'd0) data_out <= 8'h5c;
                if(state == 4'd1) data_out <= 8'h42;
                if(state == 4'd2) data_out <= 8'h00;   // core id 0 = Generic core
            end
	   
            // CMD 1: there are two MCU controlled LEDs
            if(command == 8'd1) begin
                if(state == 4'd0) leds <= data_in[1:0];
            end

            // CMD 2: a 24 color value to be mapped e.g. onto the ws2812
            if(command == 8'd2) begin
                if(state == 4'd0) color[15: 8] <= data_in_rev;
                if(state == 4'd1) color[ 7: 0] <= data_in_rev;
                if(state == 4'd2) color[23:16] <= data_in_rev;
            end

            // CMD 3: return button state
            if(command == 8'd3) begin
               data_out <= { 6'b000000, buttons };
	       // re-enable interrupt once state has been read
               buttons_irq_enable <= 1'b1;
            end

            // CMD 4: config values (e.g. set by user via OSD)
            if(command == 8'd4) begin
                // second byte can be any character which identifies the variable to set 
                if(state == 4'd0) id <= data_in;

                if(state == 4'd1) begin
                    // Value "C": chipset ST(0), MegaST(1) or STE(2)
                    if(id == "C") system_chipset <= data_in[1:0];
                    // Value "T" (Falcon, TT1 3 Dec 2026): EXPERIMENTAL 16 MB TT-RAM off(0) / on(1) -> system_memory
                    if(id == "T") system_memory <= data_in[0];
                    // Value "V": color(0) or monochrome(1)
                    if(id == "V") system_video <= data_in[0];
                    // Value "R": coldboot(3), reset(1) or run(0)
                    if(id == "R") system_reset <= data_in[1:0];
                    // Value "S": scanlines none(0), 25%(1), 50%(2) or 75%(3)
                    if(id == "S") system_scanlines <= data_in[1:0];
                    // Value "A": volume mute(0), 33%(1), 66%(2) or 100%(3)
                    if(id == "A") system_volume <= data_in[1:0];
                    // Value "W": normal (0), overscan (1) or  wide (2)
                    if(id == "W") system_screen <= data_in[1:0];
                    // Value "P": floppy write protecion None(0), A(1), B(2) both(3)
                    if(id == "P") system_floppy_wprot <= data_in[1:0];
                    // Value "Q": enable (1) or disable (0) Cubase dongle(s)
                    if(id == "Q") system_cubase_en <= data_in[0];
                    // Value "J": USB Mouse(0), DB9/Atari ST(1) or DB9/Amiga(2)
                    if(id == "J") system_port_mouse <= data_in[1:0];
                    // Value "U": Joysticks USB only(0), 1 x Atari(1), 2 x Atari(2) 
                    if(id == "U") system_port_joy <= data_in[1:0];
                    // Value "T": Primary(0) TOS slot or Secondary(1)
                    if(id == "T") system_tos_slot <= data_in[0];
                    // BLI-70: Value "E": floppy drive sound off(0) or on(1)
                    if(id == "E") system_fdd_snd <= data_in[0];
                    // Value "L": on-screen drive activity lights off(0) or on(1, default)
                    if(id == "L") system_drv_led <= data_in[0];
                    // BLI-42: Value "I": ADC test tone L/R normal(0) or swapped(1)
                    if(id == "I") system_aud_swap <= data_in[0];
                end
            end

            // CMD 5: interrupt control
            if(command == 8'd5) begin
                // second byte acknowleges the interrupts
                if(state == 4'd0) int_ack <= data_in;

	        // interrupt[0] notifies the MCU of a FPGA cold boot e.g. if
                // the FPGA has been loaded via USB
                data_out <= { int_in[7:1], sys_int };
            end
	   
            // CMD 6: read system interrupt source
            if(command == 8'd6) begin
	        // bit[0]: coldboot flag
	        // bit[1]: port data is available
	        // bit[2]: buttons state change has been detected
                data_out <= { 5'b00000, !buttons_irq_enable, (port_out_available != 8'd0), coldboot };
	        // reading the interrupt source acknowledges the coldboot notification
	        if(state == 4'd0) coldboot <= 1'b0;            
	    end

            // CMD 7: port command (e.g. rs232)
            if(command == 8'd7) begin

	       // the first two bytes of a port command always have the same meaning ...
               if(state == 4'd0) begin
		  // first byte is the subcommand
		  port_cmd <= data_in;
		  // return the number of ports implemented in this core
		  data_out <= 8'd1;
	       end else if(state == 4'd1) begin
		  // second byte is the port index (if several ports are supported)
		  port_index <= data_in;
		  // return port type (currently supports only 0=serial)
		  data_out <= 8'd0;
	       end else begin
		  // ... further bytes are subcommand specific

		  // port subcommand 0: get status
		  if(port_cmd == 8'd0 && port_index == 8'd0) begin
		     if(state == 4'd2)       data_out <= port_out_available;
		     else if(state == 4'd3)  data_out <= port_in_available;
		     // port status for type 0 (serial) is still close to the format
		     // that was introduced with the first MiST
		     else if(state == 4'd4)  data_out <= port_status[31:24];  // bitrate[7:0]
		     else if(state == 4'd5)  data_out <= port_status[23:16];  // bitrate[15:8]
		     else if(state == 4'd6)  data_out <= port_status[15:8];   // bitrate[23:16]
		     else if(state == 4'd7)  data_out <= port_status[7:0];    // databits, parity and stopbits
		     else                    data_out <= 8'h00;
		  end
		  
		  // port subcommand 1: read port data
		  else if(port_cmd == 8'd1 && port_index == 8'd0) begin
		     data_out <= port_out_data;

		     // reading the byte ack's the mfp's fifo. Since the
		     // data arrives with one byte delay at the MCU we need
		     // to make sure that the last read will not trigger
		     // another fifo read. The MCU will thus not set bit[0] for
		     // the last read to suppress the fifo read
		     port_out_strobe <= data_in[0];
		  end
		  
		  // port subcommand 2: write port data
		  else if(port_cmd == 8'd2 && port_index == 8'd0) begin
		     port_in_data <= data_in;
		     port_in_strobe <= 1'b1;
		  end
		  
	       end
            end // if (command == 8'd7)
	   
            // CMD 8: read (menu) config
            if(command == 8'd8) begin
	       data_out <= menu_rom_data;
	       menu_rom_addr <= menu_rom_addr + 12'd1;
	    end

            // CMD 11 (FalconFPGA IDE1): IDE identity strings and byte swap for one unit
            if(command == 8'd11) begin
               if(state == 4'd0) begin
                  ide_unit <= data_in[0];
                  ide_swap[data_in[0]] <= data_in[1];
                  ide_idx <= 7'd0;
               end else if(ide_idx < 7'd68) begin
                  ide_id_we <= 1'b1;
                  ide_id_addr <= { ide_unit, ide_idx };
                  ide_id_d <= data_in;
                  ide_idx <= ide_idx + 7'd1;
                  if(ide_idx == 7'd67) ide_id_set[ide_unit] <= 1'b1;
               end
            end

            // CMD 12 (FalconFPGA SCSI1): SCSI ID, write protect and INQUIRY strings for one SCSI unit
            if(command == 8'd12) begin
               if(state == 4'd0) begin
                  scsi_unit <= data_in[6:4];
                  scsi_cfg_unit <= data_in[6:4];
                  scsi_cfg_id <= data_in[2:0];
                  scsi_cfg_wp <= data_in[7];
                  scsi_cfg_id_we <= 1'b1;
                  scsi_idx <= 5'd0;
               end else if(scsi_idx < 5'd28) begin
                  scsi_cfg_we <= 1'b1;
                  scsi_cfg_addr <= { scsi_unit, scsi_idx };
                  scsi_cfg_d <= data_in;
                  scsi_idx <= scsi_idx + 5'd1;
               end
            end

            // CMD 13 (FalconFPGA BLI-112): persistent NVRAM (0=status, 1=read 64B, 2=write 64B)
            if(command == 8'd13) begin
               if(state == 4'd0) begin
                  nv_sub <= data_in[1:0];
                  if(data_in[1:0] == 2'd0) begin
                     data_out <= { 7'd0, nv_dirty_s[1] };
                  end else if(data_in[1:0] == 2'd1) begin
                     data_out <= nv_rdata;
                     nv_raddr <= 6'd1;
                     nv_clr_tog <= ~nv_clr_tog;
                  end else if(data_in[1:0] == 2'd2) begin
                     nv_idx <= 6'd0;
                     nv_active <= 1'b1;
                  end
               end else begin
                  if(nv_sub == 2'd1) begin
                     data_out <= nv_rdata;
                     nv_raddr <= nv_raddr + 6'd1;
                  end else if(nv_sub == 2'd2 && nv_active) begin
                     nv_waddr <= nv_idx;
                     nv_wdata <= data_in;
                     nv_wr_tog <= ~nv_wr_tog;
                     if(nv_idx == 6'd63) nv_active <= 1'b0;
                     else nv_idx <= nv_idx + 6'd1;
                  end
               end
            end

            // CMD 9: jtagsel
            if(command == 8'd9) begin
               if(state == 4'd0) jtagsel <= data_in[0];
	    end

            // CMD 10: RTC
            if(command == 8'd10) begin
               if(state == 4'd0) begin
                  // first byte is the subcommand
                  rtc_cmd <= data_in;
               end else begin
                  // ... further bytes are subcommand specific
                  // subcommand 0: set time
                  if(rtc_cmd == 8'd0) begin
                     // byte 1 is the flags field (data source, dst), currently unused
                     if(state >= 4'd2) begin
                        logic [2:0] rtc_index = state-3'd2;
                        rtc <= { !rtc[11], rtc_index, data_in };
                     end
                  end
               end
            end	   	   
	end
      end // if (data_in_strobe)
   end
end
    
endmodule
