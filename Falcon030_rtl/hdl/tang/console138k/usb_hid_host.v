// FalconFPGA USB RX fix (2026-12-03): the receiver no longer counts bits from
// the moment the microcode reaches its `start` instruction. That instruction
// is armed about 2.5 bit times after the host's EOP, and a low-speed device
// may answer after 2 bit times, so a fast device's first SYNC bit was
// sometimes missed and every byte of the report came out shifted by one bit
// (a keyboard's Backspace 0x2A read as R 0x15). Now:
//  - bit counting starts at the end of SYNC (the first two K samples in a
//    row), using a mid-bit line sample that runs whenever the host is not
//    driving, so a late `start` still finds the SYNC;
//  - a USB CRC16 is checked over each data packet, and keyboard, mouse and
//    gamepad outputs (and the `report` pulse) change only at the EOP of a
//    packet whose CRC is right; a damaged report is dropped, not used;
//  - the microcode's receive sample limit is 120 instead of 104 (ROM nibble),
//    so a report with many stuffed bits still reaches its EOP.
// FalconFPGA ST_HELPER_USB (2026-10-06): usbce clock enable added (all three
// always blocks and the ROM), so the core can run on clk32 with a 3-of-8
// enable (12 MHz average) instead of needing its own 12 MHz clock net.
// NOTE (FalconFPGA, 2026-07-13): three unpacked-array ranges converted from
// SystemVerilog single-value form to Verilog-2001 ([N] -> [0:N-1]) for Gowin
// plain-Verilog synthesis mode. No functional change. Upstream:
// https://github.com/nand2mario/usb_hid_host
// Usb_hid_host: A compact USB HID host core.
//
// nand2mario, 8/2023, based on work by hi631
// 
// This should support keyboard, mouse and gamepad input out of the box, over low-speed 
// USB (1.5Mbps). Just connect D+, D-, VBUS (5V) and GND, and two 15K resistors between 
// D+ and GND, D- and GND. Then provide a 12Mhz clock through usbclk.
//
// See https://github.com/nand2mario/usb_hid_host
// 
// 3/22/2025: add LB and RB buttons, and SNES layout output `game_snes`

module usb_hid_host (
    input  usbclk,		            // 12MHz clock (FalconFPGA: or faster, see usbce)
    input  usbce,                   // FalconFPGA: clock enable, 12 MHz average
    input  usbrst_n,	            // reset
    inout  usb_dm, usb_dp,          // USB D- and D+

    output reg [1:0] typ,           // device type. 0: no device, 1: keyboard, 2: mouse, 3: gamepad
    output reg report,              // pulse after report received from device. 
                                    // key_*, mouse_*, game_* valid depending on typ
    output conerr,                  // connection or protocol error

    // keyboard
    output reg [7:0] key_modifiers,
    output reg [7:0] key1, key2, key3, key4,

    // mouse
    output reg [7:0] mouse_btn,     // {5'bx, middle, right, left}
    output reg signed [7:0] mouse_dx,      // signed 8-bit, cleared after `report` pulse
    output reg signed [7:0] mouse_dy,      // signed 8-bit, cleared after `report` pulse

    // gamepad 
    output [11:0] game_snes,        // SNES layout buttons (R L X A RT LT DN UP START SELECT Y B)
    output reg game_l, game_r, game_u, game_d,  // left right up down
    output reg game_a, game_b, game_x, game_y, game_sel, game_sta,  // buttons 
    output reg game_lb, game_rb,

    // debug
    output [63:0] dbg_hid_report	// last HID report
);

wire data_rdy;          // data ready
wire data_strobe;       // data strobe for each byte
wire [7:0] ukpdat;		// actual data
wire eop;               // FalconFPGA: pulse at the EOP of a received packet
wire crcok;             // FalconFPGA: CRC16 of that packet was right (valid with eop)
reg [7:0] regs [0:6];     // 0 (VID_L), 1 (VID_H), 2 (PID_L), 3 (PID_H), 4 (INTERFACE_CLASS), 5 (INTERFACE_SUBCLASS), 6 (INTERFACE_PROTOCOL)
wire save;			    // save dat[b] to output register r
wire [3:0] save_r;      // which register to save to
wire [3:0] save_b;      // dat[b]
wire connected;
reg retry;              // retry because we did not detect a HID device

assign game_snes = {game_rb, game_lb, game_x, game_a, game_r, game_l, game_d, game_u, game_sta, game_sel, game_y, game_b};

ukp ukp(
    .usbrst_n(usbrst_n & ~retry), .usbclk(usbclk), .usbce(usbce),
    .usb_dp(usb_dp), .usb_dm(usb_dm), .usb_oe(),
    .ukprdy(data_rdy), .ukpstb(data_strobe), .ukpdat(ukpdat), .ukpeop(eop), .ukpcrcok(crcok),
    .save(save), .save_r(save_r), .save_b(save_b),
    .connected(connected), .conerr(conerr));

reg  [3:0] rcvct;		// counter for recv data
reg  data_strobe_r, data_rdy_r;	// delayed data_strobe and data_rdy
reg  [7:0] dat[0:7];		// data in last response
assign dbg_hid_report = {dat[7], dat[6], dat[5], dat[4], dat[3], dat[2], dat[1], dat[0]};
// assign dbg_regs = regs;

// Gamepad types, see response_recognition below
// localparam D_GENERIC = 0;
// localparam D_GAMEPAD = 1;			
// localparam D_DS2_ADAPTER = 2;
// reg [3:0] dev = D_GENERIC;			// device type recognized through VID/PID
// assign dbg_dev = dev;

reg valid = 0;		    // whether current gamepad report is valid

reg [3:0] pktct = 0;      // FalconFPGA: bytes of the packet being received
always @(posedge usbclk) if (usbce) begin : process_in_data
    data_rdy_r <= data_rdy; data_strobe_r <= data_strobe;
    report <= 0;                    // ensure pulse
    if (report == 1) begin
        // clear mouse movement for later
        mouse_dx <= 0; mouse_dy <= 0;
    end
    if(~data_rdy) rcvct <= 0;
    else begin
        if(data_strobe && ~data_strobe_r) begin  // rising edge of ukp data strobe
            dat[rcvct] <= ukpdat;   // staged; used below only if the CRC is right
            rcvct <= rcvct + 1;
            if (pktct != 4'd15) pktct <= pktct + 4'd1;
        end
    end
    // FalconFPGA: outputs change only at the EOP of a data packet with a good
    // CRC16 (upstream wrote them byte by byte and pulsed `report` when the
    // byte stream ended, so a misaligned or damaged report was used as is).
    if (eop) begin
        pktct <= 0;
        if (crcok && pktct != 0 && typ != 0) begin
            report <= 1;
            if (typ == 1) begin     // keyboard
                key_modifiers <= dat[0];
                key1 <= dat[2];
                key2 <= dat[3];
                key3 <= dat[4];
                key4 <= dat[5];
            end else if (typ == 2) begin    // mouse
                mouse_btn <= dat[0];
                mouse_dx <= dat[1];
                mouse_dy <= dat[2];
            end else if (typ == 3) begin    // gamepad
                // A typical report layout:
                // - d[3] is X axis (0: left, 255: right)
                // - d[4] is Y axis
                // - d[5][7:4] is buttons YBAX
                // - d[6][5:4] is buttons START,SELECT
                // - d[6][1:0] is buttons LB,RB
                // Variations:
                // - Some gamepads uses d[0] and d[1] for X and Y axis.
                // - Some transmits a different set when d[0][1:0] is 2 (a dualshock adapater)
                // For DualShock2 adapter, d[0][1:0] == 2'b10 marks an irrelevant record
                if (dat[0][1:0] != 2'b10) begin
                    valid <= 1;
                    game_x <= dat[5][4];
                    game_a <= dat[5][5];
                    game_b <= dat[5][6];
                    game_y <= dat[5][7];
                    game_sel <= dat[6][4];
                    game_sta <= dat[6][5];
                    game_lb <= dat[6][0];
                    game_rb <= dat[6][1];
                end else
                    valid <= 0;
                if (dat[0]==8'h00) {game_l, game_r} <= 2'b10;
                if (dat[0]==8'h7f) {game_l, game_r} <= 2'b00;
                if (dat[0]==8'hff) {game_l, game_r} <= 2'b01;
                if (dat[1]==8'h00) {game_u, game_d} <= 2'b10;
                if (dat[1]==8'h7f) {game_u, game_d} <= 2'b00;
                if (dat[1]==8'hff) {game_u, game_d} <= 2'b01;
            end
        end
    end
    if (conerr) begin                          // clear everything on connection error
        game_l <= 0; game_r <= 0; game_u <= 0; game_d <= 0;
        game_a <= 0; game_b <= 0; game_x <= 0; game_y <= 0;
        game_sel <= 0; game_sta <= 0;
        game_lb <= 0; game_rb <= 0;
    end
end

reg save_delayed;
reg connected_r;
always @(posedge usbclk) if (usbce) begin : response_recognition
    save_delayed <= save;
    retry <= 0;
    if (save) begin
        regs[save_r] <= dat[save_b];
    end else if (save_delayed && ~save && save_r == 6) begin     
        // falling edge of save for bInterfaceProtocol
        if (regs[4] == 3) begin  // bInterfaceClass. 3: HID, other: non-HID
            if (regs[5] == 1)    // bInterfaceSubClass. 1: Boot device
                typ <= regs[6] == 1 ? 1 : 2;     // bInterfaceProtocol. 1: keyboard, 2: mouse
            else
                typ <= 3;       // gamepad
        end else
            retry <= 1;  // not a HID device, wait a while (200ms) and retry
    end
    connected_r <= connected;
    if (~connected & connected_r) typ <= 0;   // clear device type on disconnect
end

endmodule

module ukp(
    input usbrst_n,
    input usbclk,				// 12MHz clock
    input usbce,
    inout usb_dp, usb_dm,		// D+, D-
    output usb_oe,
    output reg ukprdy, 			// data frame is outputing
    output ukpstb,				// strobe for a byte within the frame
    output reg [7:0] ukpdat,	// output data when ukpstb=1
    output reg ukpeop = 0,		// FalconFPGA: pulse at the EOP of a received packet
    output reg ukpcrcok = 0,	// FalconFPGA: its CRC16 was right (valid with ukpeop)
    output reg save,			// save: regs[save_r] <= dat[save_b]
    output reg [3:0] save_r, save_b,
    output reg connected,
    output conerr
);

    parameter S_OPCODE = 0;
    parameter S_LDI0 = 1;
    parameter S_LDI1 = 2;
    parameter S_B0 = 3;
    parameter S_B1 = 4;
    parameter S_B2 = 5;
    parameter S_S0 = 6;
    parameter S_S1 = 7;
    parameter S_S2 = 8;
    parameter S_TOGGLE0 = 9;
    parameter S_TOGGLE1 = 10;

    reg dpi, dmi;						// FalconFPGA: declared before use (iverilog)
    reg ukprdyd, nakd;
    wire [3:0] inst;
    reg  [3:0] insth;
    wire sample;						// 1: an IN sample is available
    // reg connected = 0;
    reg inst_ready = 0, up = 0, um = 0, cond = 0, nak = 0, dmis = 0;
    reg ug, ugw, nrzon;					// ug=1: output enabled, 0: hi-Z
    reg bank = 0, record1 = 0;
    reg [1:0] mbit = 0;					// 1: out4/outb is transmitting
    reg [3:0] state = 0, stated;
    reg [7:0] wk = 0;					// W register
    reg [7:0] sb = 0;					// out value
    reg [3:0] sadr;						// out4/outb write ptr
    reg [13:0] pc = 0, wpc;				// program counter, wpc = next pc
    reg [2:0] timing = 0;				// T register (0~7)
    reg [3:0] lb4 = 0, lb4w;
    reg [13:0] interval = 0;
    reg [6:0] bitadr = 0;				// 0~127
    reg [7:0] data = 0;					// received data
    reg [2:0] nrztxct, nrzrxct;			// NRZI trans/recv count for bit stuffing
    reg synced = 0;					// FalconFPGA: end of SYNC found, bits are being counted
    reg dmil = 1;						// FalconFPGA: D- at the last mid-bit sample
    reg [15:0] crc = 16'hFFFF;			// FalconFPGA: USB CRC16 of the data field
    wire interval_cy = interval == 12001;
    wire next = ~(state == S_OPCODE & (
        inst ==2 & dmi |								// start
        (inst==4 || inst==5) & timing != 0 |			// out0/hiz
        inst ==13 & (~sample | (dpi | dmi) & wk != 1) |	// in 
        inst ==14 & ~interval_cy						// wait
    ));
    wire branch = state == S_B1 & cond;
    wire retpc  = state == S_OPCODE && inst==7  ? 1 : 0;
    wire jmppc  = state == S_OPCODE && inst==15 ? 1 : 0;
    wire dbit   = sb[7-sadr[2:0]];
    wire record;
    reg  dmid;
    reg [23:0] conct;
    assign conerr = conct[23] || ~usbrst_n;

    usb_hid_host_rom ukprom(.clk(usbclk), .ce(usbce), .adr(pc), .data(inst));

    always @(posedge usbclk) if (usbce) begin
        if(~usbrst_n) begin 
            pc <= 0; connected <= 0; cond <= 0; inst_ready <= 0; state <= S_OPCODE; timing <= 0; 
            mbit <= 0; bitadr <= 0; nak <= 1; ug <= 0;
            save <= 0;
        end else begin
            dpi <= usb_dp; dmi <= usb_dm;
            save <= 0;		// ensure pulse
            if (inst_ready) begin
                // Instruction decoding
                case(state)
                    S_OPCODE: begin
                        insth <= inst;
                        if(inst==1) state <= S_LDI0;						// op=ldi
                        if(inst==3) begin sadr <= 3; state <= S_S0; end		// op=out4
                        if(inst==4) begin ug <= 9; up <= 0; um <= 0; end
                        if(inst==5) begin ug <= 0; end
                        if(inst==6) begin sadr <= 7; state <= S_S0; end		// op=outb
                        if (inst[3:2]==2'b10) begin							// op=10xx(BZ,BC,BNAK,DJNZ)
                            state <= S_B0;
                            case (inst[1:0])
                                2'b00: cond <= ~dmi;
                                2'b01: cond <= connected;
                                2'b10: cond <= nak;
                                2'b11: cond <= wk != 1;
                            endcase
                        end
                        if(inst==11 | inst==13 & sample) wk <= wk - 8'd1;	// op=DJNZ,IN
                        if(inst==15) begin state <= S_B2; cond <= 1; end	// op=jmp
                        if(inst==12) state <= S_TOGGLE0;
                    end
                    // Instructions with operands
                    // ldi
                    S_LDI0: begin	wk[3:0] <= inst; state <= S_LDI1;	end
                    S_LDI1: begin	wk[7:4] <= inst; state <= S_OPCODE; end
                    // branch/jmp
                    S_B2: begin lb4w <= inst; state <= S_B0; end
                    S_B0: begin lb4  <= inst; state <= S_B1; end
                    S_B1: state <= S_OPCODE;
                    // out
                    S_S0: begin sb[3:0] <= inst; state <= S_S1; end
                    S_S1: begin sb[7:4] <= inst; state <= S_S2; mbit <= 1; end
                    // toggle and save
                    S_TOGGLE0: begin 
                        if (inst == 15) connected <= ~connected;// toggle
                        else save_r <= inst;                    // save
                        state <= S_TOGGLE1;
                      end
                    S_TOGGLE1: begin
                        if (inst != 15) begin
                            save_b <= inst;
                            save <= 1;
                        end
                        state <= S_OPCODE;
                    end
                endcase
                // pc control
                if (mbit==0) begin 
                    if(jmppc) wpc <= pc + 4;
                    if (next | branch | retpc) begin
                        if(retpc) pc <= wpc;					// ret
                        else if(branch)
                            if(insth==15)						// jmp
                                pc <= { inst, lb4, lb4w, 2'b00 };
                            else								// branch
                                pc <= { 4'b0000, inst, lb4, 2'b00 };
                        else	pc <= pc + 1;					// next
                        inst_ready <= 0;
                    end
                end
            end
            else inst_ready <= 1;
            // bit transmission (out4/outb)
            if (mbit==1 && timing == 0) begin
                if(ug==0) nrztxct <= 0;
                else
                    if(dbit) nrztxct <= nrztxct + 1;
                    else     nrztxct <= 0;
                if(insth == 4'd6) begin
                    if(nrztxct!=6) begin up <= dbit ?  up : ~up; um <= dbit ? ~up :  up; end
                    else           begin up <= ~up; um <= up; nrztxct <= 0; end
                end else begin
                    up <=  sb[{1'b1,sadr[1:0]}]; um <= sb[sadr[2:0]];
                end
                ug <= 1'b1; 
                if(nrztxct!=6) sadr <= sadr - 4'd1;
                if(sadr==0) begin mbit <= 0; state <= S_OPCODE; end
            end
            // start instruction
            dmid <= dmi;
            ukpeop <= 0;                        // FalconFPGA: pulse
            if (inst_ready & state == S_OPCODE & inst == 4'b0010) begin // op=start
                bitadr <= 0; nak <= 1; nrzrxct <= 0;
                synced <= 0;                    // FalconFPGA: hunt for the end of SYNC
                dmil <= 1;                      // `start` waits out a J: the bit before the next K
            end else begin
                if(ug==0 && dmi!=dmid) timing <= 1;
                else                   timing <= timing + 1;
                // FalconFPGA: mid-bit line sample whenever the line is not
                // driven (not during `start`, which holds `timing` still)
                if (ug==0 && timing==4) dmil <= dmi;
            end
            // IN instruction
            if (sample) begin
                if (~synced) begin
                    // FalconFPGA: SYNC is KJKJKJKK. Its first K can come before
                    // `start` is armed, or before `timing` has locked to it, so
                    // bits are counted from the first two K samples in a row
                    // (bit 7 of SYNC) instead of from `start`. A packet ended
                    // (SE0) before any SYNC leaves nak = 1, as before.
                    if (~dmil && ~dmi && dpi) begin
                        synced <= 1;
                        bitadr <= 8;            // the next bit is PID bit 0
                        nrzrxct <= 1;           // SYNC ends with a 1 (bit stuffing)
                        dmis <= dmi;
                        crc <= 16'hFFFF;
                    end
                end else begin
                if (bitadr == 8) nak <= dmi;
                if(nrzrxct!=6) begin
                    data[6:0] <= data[7:1];
                    data[7] <= dmis ~^ dmi;		    // ~^/^~ is XNOR, testing bit equality
                    bitadr <= bitadr + 1; nrzon <= 0;
                    // FalconFPGA: USB CRC16 over the data field and its CRC
                    // (everything after the PID); residual 0x800D when right
                    if (bitadr >= 16 && (dpi | dmi))
                        crc <= { crc[14:0], 1'b0 } ^ (((dmis ~^ dmi) ^ crc[15]) ? 16'h8005 : 16'h0000);
                end else nrzon <= 1;
                dmis <= dmi;
                if(dmis ~^ dmi) nrzrxct <= nrzrxct + 1;
                else           nrzrxct <= 0;
                if (~dmi && ~dpi) begin
                    ukprdy <= 0;      // SE0: packet is finished. Mouses send length 4 reports.
                    ukpeop <= 1;      // FalconFPGA
                    ukpcrcok <= (crc == 16'h800D);
                    synced <= 0;
                end
                end
            end
            if (ug==0) begin
                if(bitadr==24) ukprdy <= 1;			// ignore first 3 bytes
                if(bitadr==88) ukprdy <= 0;			// output next 8 bytes
            end
            if ((bitadr>11 & bitadr[2:0] == 3'b000) & (timing == 2)) ukpdat <= data;
            // Timing
            interval <= interval_cy ? 0 : interval + 1;
            record1 <= record;
            if (~record & record1) bank <= ~bank;
            // Connection status & WDT
            ukprdyd <= ukprdy;
            nakd <= nak;
            if (ukprdy && ~ukprdyd || inst_ready && state == S_OPCODE && inst == 4'b0010) 
                conct <= 0;     // reset watchdog on data received or START instruction
            else begin 
                if(conct[23:22]!=2'b11) conct <= conct + 1;
                else begin pc <= 0; conct <= 0; end		// !! WDT ON
            end 
        end
    end

    assign usb_dp = ug ? up : 1'bZ;
    assign usb_dm = ug ? um : 1'bZ;
    assign usb_oe = ug;
    assign sample = inst_ready & state == S_OPCODE & inst == 4'b1101 & timing == 4; // IN
    assign record = connected & ~nak;
    assign ukpstb = ~nrzon & ukprdy & (bitadr[2:0] == 3'b100) & (timing == 2);
endmodule

module usb_hid_host_rom(clk, ce, adr, data);
	input clk;
	input ce;
	input [13:0] adr;
	output [3:0] data;
	reg [3:0] data; 
	reg [3:0] mem [0:535];
	initial $readmemh("usb_hid_host_rom.hex", mem);
	always @(posedge clk) if (ce) data <= mem[adr];
endmodule
