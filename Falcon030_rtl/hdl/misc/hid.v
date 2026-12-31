/*
    hid.v
 
    hid (keyboard, mouse etc) interface to the IO MCU
  */

module hid (
  input		   clk,
  input		   reset,

  input		   data_in_strobe,
  input		   data_in_start,
  input [7:0]      data_in,
  output reg [7:0] data_out,

  // input local db9 port events to be sent to MCU
  input  [5:0]    db9_port,
  output reg	  irq,
  input			  iack,

  // output HID data received from USB
  output [5:0]     mouse,
  output reg [7:0] keyboard[14:0],
  output reg [7:0] joystick [4],
  // Extra gamepad buttons from SPI_HID_JOYSTICK bytes 4.. (the helper already sends them;
  // the classic joystick byte is unchanged). 1 = pressed.
  // Mapped pads: [0] left shoulder, [1] right shoulder, [2] Back/Select, [3] Start,
  // [4] left trigger, [5] right trigger, [6] left stick, [7] right stick.
  output reg [7:0] joystick_extra [4]
);

reg [1:0] mouse_btns;
reg [1:0] mouse_x;
reg [1:0] mouse_y;

assign mouse = { mouse_btns, mouse_x, mouse_y };

// limit the rate at which mouse movement data is sent to the
// ikbd
// FalconFPGA (2026-12-03): a USB mouse moved at a normal speed reports
// 1500-6000 counts/s; the IKBD ROM tracks about 2000 quadrature steps/s (the
// IKBD documentation: 200 counts/inch at 10 inch/s; in simulation with the
// real ROM it reverses at ~3900 steps/s). Upstream stepped every 2^15 clocks
// (~980/s) from an 8 bit backlog without saturation, so at normal speeds the
// backlog passed +127 within ~0.1 s, wrapped to negative and the pointer ran
// the other way ("slow moves fine, normal moves chaos"). Now: one step every
// 2^14 clocks (clk32: ~1950/s per axis), still one step per USB count (the
// pointer speed of slow moves is unchanged), and a backlog that saturates at
// +-254 counts: a very fast move loses some distance instead of reversing.
// sim/tb_mouse_ikbd.v replays a recorded mouse through the real IKBD.
reg [13:0] mouse_div;
reg [3:0] state;
reg [7:0] command;  
reg [7:0] device;   // used for joystick
   
reg [8:0] mouse_x_cnt;   // backlog in USB counts, one quadrature step each
reg [8:0] mouse_y_cnt;

// FalconFPGA: backlog (9 bit signed) + USB count (8 bit signed), clamped to -254..254
// (254, not 255: an equivalent limit that gave a build meeting the 16 MHz CPU floor
// with Gowin EDU V1.9.11.03)
function [8:0] sat_add9(input [8:0] a, input [7:0] b);
    reg [9:0] s;
    begin
        s = { a[8], a } + { {2{b[7]}}, b };
        if (!s[9] && (s[8] || s[7:0] == 8'hFF)) sat_add9 = 9'd254;
        else if (s[9] && (!s[8] || s[7:0] <= 8'h01)) sat_add9 = 9'h102;    // -254
        else                     sat_add9 = s[8:0];
    end
endfunction

reg irq_enable;
reg [5:0] db9_portD;
reg [5:0] db9_portD2;

// translate incoming HID key codes into
// Atari ST key matrix positions
wire [2:0] kbd_row;
wire [3:0] kbd_column;   
keymap keymap (
       .code   ( data_in[6:0] ),
       .row    ( kbd_row      ),
       .column ( kbd_column   )
);  
   
// process mouse events
always @(posedge clk) begin
   if(reset) begin
      state <= 4'd0;
      mouse_div <= 14'd0;
      irq <= 1'b0;
      irq_enable <= 1'b0;

      // by default no joystick is touched
      joystick[0] <= 8'h00;
      joystick[1] <= 8'h00;
      joystick[2] <= 8'h00;
      joystick[3] <= 8'h00;
      joystick_extra[0] <= 8'h00;
      joystick_extra[1] <= 8'h00;
      joystick_extra[2] <= 8'h00;
      joystick_extra[3] <= 8'h00;
      
      // reset entire keyboard to 1's
      keyboard[ 0] <= 8'hff; keyboard[ 1] <= 8'hff; keyboard[ 2] <= 8'hff;
      keyboard[ 3] <= 8'hff; keyboard[ 4] <= 8'hff; keyboard[ 5] <= 8'hff;
      keyboard[ 6] <= 8'hff; keyboard[ 7] <= 8'hff; keyboard[ 8] <= 8'hff;
      keyboard[ 9] <= 8'hff; keyboard[10] <= 8'hff; keyboard[11] <= 8'hff;
      keyboard[12] <= 8'hff; keyboard[13] <= 8'hff; keyboard[14] <= 8'hff;      

   end else begin
      // bring db9 data into local clock domain
      db9_portD <= db9_port;
      db9_portD2 <= db9_portD;
      
      // monitor db9 port for changes and raise interrupt
      if(irq_enable) begin
        if(db9_portD2 != db9_portD) begin
            // irq_enable prevents further interrupts until
            // the db9 state has actually been read by the MCU
            irq <= 1'b1;
            irq_enable <= 1'b0;
        end
      end

      if(iack) irq <= 1'b0;      // iack clears interrupt

      if(data_in_strobe) begin      
        if(data_in_start) begin
            state <= 4'd0;
            command <= data_in;
        end else begin
            if(state != 4'd15) state <= state + 4'd1;
	    
            // CMD 0: status data
            if(command == 8'd0) begin
                if(state == 4'd0) data_out <= 8'h01;   // version 1
                if(state == 4'd1) data_out <= 8'h00;   // subversion 0
            end
	   
            // CMD 1: keyboard data
            if(command == 8'd1) begin
	       // kbd_column and kbd_row are derived from data_in
               if(state == 4'd0) keyboard[kbd_column][kbd_row] <= data_in[7]; 
            end
	       
            // CMD 2: mouse data
            if(command == 8'd2) begin
                if(state == 4'd0) mouse_btns <= data_in[1:0];
                if(state == 4'd1) mouse_x_cnt <= sat_add9(mouse_x_cnt, data_in);
                if(state == 4'd2) mouse_y_cnt <= sat_add9(mouse_y_cnt, data_in);
            end

            // CMD 3: receive digital joystick data
            if(command == 8'd3) begin
               if(state == 4'd0) device <= data_in;
               if(state == 4'd1 && device <= 8'd4) 
		 joystick[device] <= data_in;
               // data bytes: 0 index, 1 digital joystick, 2 analog X, 3 analog Y, 4 extra buttons
               if(state == 4'd4 && device < 8'd4)
                 joystick_extra[device] <= data_in;
            end

            // CMD 4: send digital joystick data to MCU
            if(command == 8'd4) begin
                if(state == 4'd0) irq_enable <= 1'b1;    // (re-)enable interrupt
                data_out <= {2'b00, db9_portD };               
            end

        end
      end else begin // if (data_in_strobe)
        mouse_div <= mouse_div + 14'd1;      
        if(mouse_div == 14'd0) begin
            if(mouse_x_cnt != 9'd0) begin
                if(mouse_x_cnt[8]) begin
                    mouse_x_cnt <= mouse_x_cnt + 9'd1;
                    // 2 bit gray counter to emulate the mouse's light barriers
                    mouse_x[0] <=  mouse_x[1];
                    mouse_x[1] <= ~mouse_x[0];		  
                end else begin
                    mouse_x_cnt <= mouse_x_cnt - 9'd1;
                    mouse_x[0] <= ~mouse_x[1];
                    mouse_x[1] <=  mouse_x[0];
                end	    
            end // if (mouse_x_cnt != 0)
	    
            if(mouse_y_cnt != 9'd0) begin
                if(mouse_y_cnt[8]) begin
                    mouse_y_cnt <= mouse_y_cnt + 9'd1;
                    mouse_y[0] <=  mouse_y[1];
                    mouse_y[1] <= ~mouse_y[0];		  
                end else begin
                    mouse_y_cnt <= mouse_y_cnt - 9'd1;
                    mouse_y[0] <= ~mouse_y[1];
                    mouse_y[1] <=  mouse_y[0];
                end	    
            end
        end
      end
   end
end
    
endmodule
