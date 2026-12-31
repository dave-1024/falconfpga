// falcon_top.sv - FAL_01: Falcon030 v1 toplevel for the Tang Console 138K
//
// FalconFPGA, Falcon030_rtl. Copyright (C) 2026 FalconFPGA project (dave-1024).
// SPDX-License-Identifier: GPL-3.0-or-later
//
// Same board pins and helper (AE350, flash mux, USB, mailbox) as the
// ST console138k top. The ST core (misterynano)
// is replaced by falcon_soc (WF68K30L, SDRAM arbiter, scanout, TOS loader).
// HDMI is 640x480@60 from the scanout through hdmi_640 and its own 25.2 MHz
// PLL (gowin_pll_hdmi). Do not treat pll_160m clkout1 as a pixel clock: it
// is 32 MHz clk32. MFP, ACIAs, IKBD, falcon_fdc and falcon_pbus are in
// falcon_soc; helper HID (and USB host) is in this top. OSD "TOS ROM" is
// sysctrl slot / sd_card image 4 (falcon.xml). Floppy A: is image 0.
`include "build_sel.vh"

`define GOWIN

// FalconFPGA stage 1: HDMI_TESTPATTERN disconnects the Atari core video from
// the HDMI output and instead drives a standalone 640x480@60 (VIC 1, 25.2 MHz)
// colour-bar test pattern from its own PLL (hdmi_testpattern_640.sv). The core
// (clocks, SDRAM, OSD, scandoubler, lcd_* outputs) keeps running unchanged.
// Stage 2: by default hdmi_tp now shows the ST video through a BSRAM frame
// buffer (ST_VIDEO parameter at the hdmi_tp instance; 0 = colour bars).
// Comment this line out to restore the original video2hdmi path.
// ---------------------------------------------------------------------------
// BUILD OPTION: DIAG_OVERLAY (debug only, OFF by default)
// Uncomment the `define below and rebuild to draw the diagnostic overlay on the
// HDMI picture: three rows of status squares plus six 32-bit "bit-bar" rows
// (68030 bus state, first bus error, last bus cycle, bridge state, last program
// fetch). leds_n[1] then blinks while the 68030 runs bus cycles. The bar key is
// in docs/DIAG_OVERLAY.md. It costs fabric and some timing margin and covers
// part of the screen, so it is for debugging only; with the define commented
// out the debug wiring is unused and removed by synthesis (normal build).
// Needs HDMI_TESTPATTERN and ST_VIDEO=1 (both are the default).
// ---------------------------------------------------------------------------
//`define DIAG_OVERLAY

// Frame buffer self-test (separate mode, only with DIAG_OVERLAY): 1 = the
// frame buffer is filled from a locally generated fake ST picture (colour
// bars, grey ramp, checkerboard, white frame) INSTEAD of the real ST video.
// 0 = real ST video (default for this build).
`define DIAG_FB_SELFTEST 0

module top(
  input			clk, // 50 MHz in

  input			reset_n, // S2
  input			user_n, // S1

  output [1:0]	leds_n,

  // SOM DDR3, helper bring-up only. J9 SDRAM is unchanged.
  output [2:0]	DDR3_BANK,
  output		DDR3_CS_N,
  output		DDR3_RAS_N,
  output		DDR3_CAS_N,
  output		DDR3_WE_N,
  output		DDR3_CK,
  output		DDR3_CK_N,
  output		DDR3_CKE,
  output		DDR3_RESET_N,
  output		DDR3_ODT,
  output [13:0]	DDR3_ADDR,
  output [1:0]	DDR3_DM,
  inout  [15:0]	DDR3_DQ,
  inout  [1:0]	DDR3_DQS,
  inout  [1:0]	DDR3_DQS_N,

  // interface to Tang onboard BL616 UART
  //input		uart_rx,
  //output		uart_tx,
  // onboard Bl616 monitor console port interface
  //output		bl616_mon_tx,
  //input			bl616_mon_rx,

  // spi flash interface (inout: AE350 serial proof needs true IOBUFs on all
  // six MSPI balls, matching Hybrid030; desktop still drives cs/clk as outs)
  inout			mspi_cs,
  inout			mspi_clk,
  inout			mspi_di,
  inout			mspi_hold,
  inout			mspi_wp,
  inout			mspi_do,

  // MiSTer SDRAM module
  output		O_sdram_clk,
  output		O_sdram_cs_n, // chip select
  output		O_sdram_cas_n, // columns address select
  output		O_sdram_ras_n, // row address select
  output		O_sdram_wen_n, // write enable
  inout [15:0]	IO_sdram_dq, // 16 bit bidirectional data bus
  output [12:0]	O_sdram_addr, // 13 bit multiplexed address bus
  output [1:0]	O_sdram_ba, // two banks
  output [1:0]	O_sdram_dqm, // 16/2

  // give explicit directions for pmod1 as it's being used for the
  // FPGA Companion and this allows for clock buffering. Clock glitches
  // were observed when using inouts for the companion
  input			pmod_companion_din,
  output		pmod_companion_dout,
  input			pmod_companion_clk,
  input			pmod_companion_ss,
  output		pmod_companion_intn,

  // two dual shock controllers on left PMOD, only P1 is used
  // by MiSTeryNano for joystick
  output		ds1_csn,
  output		ds1_sclk,
  output		ds1_mosi,
  input			ds1_miso,
  output		ds2_csn,
  output		ds2_sclk,
  output		ds2_mosi,
  input			ds2_miso, 

  output		jtagseln,
  input			bl616_jtagsel,

  // interface to onboard BL616 µC
  input			spi_sclk, 
  input			spi_csn,
  output		spi_dir,
  input			spi_dat,
  output		spi_irqn,

  // debug uart from/to BL616
  //input			bl616_reconfig,
  input			bl616_tx,
  //output		bl616_rx,
  // external UART signals, the BL616 UART is bridged to
  output		uart_ext_tx,

  // SD card slot
  output		sd_clk,
  inout			sd_cmd, // MOSI
  inout [3:0]	sd_dat, // 0: MISO

  output		lcd_clk,
  output		lcd_en, //lcd data enable     
  output		lcd_hs, //lcd data enable     
  output		lcd_vs, //lcd data enable     
  output [7:0]	lcd_r, //lcd red
  output [7:0]	lcd_g, //lcd green
  output [7:0]	lcd_b, //lcd blue
  output		lcd_bl, //drive low to turn bl off

  // I2S DAC
  output		i2s_bclk,
  output		i2s_lrck,
  output		i2s_din,
  output		pa_en,
	   
  // hdmi/tdms
  output		tmds_clk_n,
  output		tmds_clk_p,
  output [2:0]	tmds_d_n,
  output [2:0]	tmds_d_p
`ifdef ST_HELPER_USB
  ,
  // USB-A host ports (pins from the NESTang Console port, as in Hybrid030)
  inout			usb1_dp, // H13
  inout			usb1_dn, // G13
  inout			usb2_dp, // M15
  inout			usb2_dn  // M16
`endif
);

// route BL616 debug uart via the twi signals through the FPGA to
// unused pins on PMOD1 (the middle one)
wire [1:0]   fcal_rpt;    // [F85] flash_cal report {own, tx} (misterynano)
wire         jp_own, jp_tx;  // joypad serial readback borrows U15 while the helper TX is quiet
assign bl616_rx = 1'b0;          // from PMOD to BL616, nowadays unused
`ifdef AE350_SERIAL
assign uart_ext_tx = banner_busy ? banner_tx : ae350_uart_tx; // U15. PIN, then AE350.
`elsif ST_HELPER
// U15 (BL616 USB serial, 115200 8N1): fabric letters while the AE350 is in
// reset, the AE350's UART2 while it runs (st_helper_ctrl.v).
// [F69] while the main PLL is not locked (por) pll_wdog.v owns U15 and sends its status line.
`ifdef DIAG_HEARTBEAT
// [F72] debug: once a second the 68030/ST heartbeat line borrows U15 while the AE350 UART is idle (cpu_heartbeat.v).
wire hb_own, hb_tx;
assign uart_ext_tx = por ? wd_tx : fcal_rpt[1] ? fcal_rpt[0] : diag_dump[1] ? diag_dump[0] : hb_own ? hb_tx : jp_own ? jp_tx : sth_ae_run ? ae350_uart_tx : sth_fab_tx;
`else
assign uart_ext_tx = por ? wd_tx : fcal_rpt[1] ? fcal_rpt[0] : jp_own ? jp_tx : sth_ae_run ? ae350_uart_tx : sth_fab_tx;
`endif
`else
assign uart_ext_tx = bl616_tx;   // desktop image
`endif

wire clk32;
wire pll_lock;
// FalconFPGA 9 Oct 2026: the 50 MHz board clock for FABRIC logic (pll_init
// FSMs, S0 debounce, DDR3/AE350 reset debounce, SPI-ext detect) goes through
// a DCE (global clock enable buffer) so it is distributed on the global clock network. Before, the
// router used generic routing for it (PR1014) and the pll_init hold paths had
// 0.5-0.8 ns clock skew (hold slack 0.005-0.03 ns, negative in some
// placements). The PLL CLKIN inputs still take the pad directly.
wire clk_g;
DCE u_clk_g ( .CLKIN(clk), .CE(1'b1), .CLKOUT(clk_g) );
// [F69] PLL lock watchdog on the raw 50 MHz clock: restarts a PLL_INIT whose PLL has not locked in 50 ms,
// and reports retries/lock bits on U15 while the fabric is still in por (docs/HELPER_SILENCE.md).
wire [2:0] wd_init_rst; wire wd_tx; wire [7:0] wd_status; wire ae350_pll_lock;
pll_wdog #(.N(3)) u_pll_wdog ( .clk(clk_g), .lock_a({DDR3_LOCK, ae350_pll_lock, pll_lock}),
    .init_rst(wd_init_rst), .tx(wd_tx), .status(wd_status) );
wire flash_clk;

// S0 is AA13, port reset_n, pull-up. A press after lock reloads the ST reset
// counter (the same path as the cold-start second pulse). Ignored until the
// arm counter fills, so a sample at config cannot hold the CPU in reset.
// S1 (user_n) stays unused.
reg [1:0]  s0_sync = 2'b11;
reg [15:0] s0_arm  = 16'd0;
always @(posedge clk_g) begin
    if (!pll_lock) begin
        s0_sync <= 2'b11;
        s0_arm  <= 16'd0;
    end else begin
        s0_sync <= {s0_sync[0], reset_n};
        if (s0_arm != 16'hffff) s0_arm <= s0_arm + 16'd1;
    end
end
wire s0_reset = (s0_arm == 16'hffff) && !s0_sync[1];
// S1 releases the 030. There is no 20 second timeout.
reg [1:0] s1_sync = 2'b11;
reg       s1_release = 1'b0;
always @(posedge clk32) begin
    if (por32) begin
        s1_sync <= 2'b11;
        s1_release <= 1'b0;
    end else begin
        s1_sync <= {s1_sync[0], user_n};
        if (s1_sync == 2'b00)
            s1_release <= 1'b1;
    end
end
// S8d DEBUG (SDR-1 bomb / USB-drop chase, David 17:16 UK): count main-PLL (pll_160m) lock losses after the first lock.
// clk_g is the raw 50 MHz board clock (no PLL in its path) and this logic has no por reset, so the count survives a
// lock glitch; shown on the HUD row 3 yellow slot as {wd_status[7:0], lk_loss[7:0]}.
reg [1:0] lk_s = 2'b00; reg lk_seen = 1'b0; reg [7:0] lk_loss = 8'd0;
always @(posedge clk_g) begin
    lk_s <= {lk_s[0], pll_lock};
    if (lk_s == 2'b11) lk_seen <= 1'b1;
    if (lk_seen && lk_s == 2'b10 && lk_loss != 8'hFF) lk_loss <= lk_loss + 8'd1;
end
wire por = !pll_lock;  // FalconFPGA: no BL616 jtagsel gating (stock BL616 firmware never drives it low; matches Nano 20K)
// FalconFPGA 9 Oct 2026: por (= !pll_lock, a clk_osc flop in pll_hdmi's
// pll_init) is asynchronous to every fabric clock. Each domain gets its own
// copy that asserts at once and deasserts synchronously (reset_sync.v), so
// the release meets recovery/removal in-domain. Sequencing is unchanged: the
// copies only leave reset 3 clocks of their own domain after lock.
wire por32;      // clk32 domain (ST core, helper control, MCU link, audio)
wire por_flash;  // flash_clk domain (ST flash controller, sth_frel)
reset_sync #(.STAGES(3)) u_por32_sync  ( .clk(clk32),     .arst(por), .rst(por32) );
reset_sync #(.STAGES(3)) u_porfl_sync  ( .clk(flash_clk), .arst(por), .rst(por_flash) );

reg     spi_ext = 1'b0;       // set when the external SPI interface on PMOD is active
reg boot_button_detected = 1'b1;
always @(posedge pll_lock)
  boot_button_detected <= !user_n || !reset_n;   
// boot_button_detected, disabled to fix tc138k booting, needs to be investigated !!!

// enable JTAG if any button has been pressed during boot and also once
// the external FPGA Companion has been seen
assign jtagseln = !(!pll_lock || spi_ext || bl616_jtagsel);
// -------------------------- FPGA Companion interface -----------------------

// map output data onto both spi outputs
wire spi_io_dout;
wire spi_intn;

// intn and dout are outputs driven by the FPGA to the MCU
// din, ss and clk are inputs coming from the MCU
`ifdef ST_HELPER
// ST_HELPER: the AE350 is the companion MCU (st_helper_mculink.v). The BL616
// (and a PMOD companion) are kept OFF the link so the two masters can never
// fight: their SS#/SCK/MOSI inputs are ignored, the BL616 MISO pin (spi_dir)
// is tristated and its IRQ pin (spi_irqn, C22 in this build) is held
// inactive high. The stock BL616 firmware only keeps the USB serial bridge
// (U15) and its JTAG/programming role; it is never reflashed.
assign spi_dir  = 1'bz;
assign spi_irqn = 1'b1;
assign pmod_companion_dout = 1'b0;
assign pmod_companion_intn = 1'b1;
`else
assign spi_dir = pll_lock?spi_io_dout:1'b1;
assign spi_irqn = pll_lock?spi_intn:1'b1;

assign pmod_companion_dout = spi_io_dout;
assign pmod_companion_intn = spi_intn;
`endif
   
// by default the internal SPI is being used. Once there is
// a select from the external spi, then the connection is
// being switched
always @(posedge clk_g) begin
    if(!pll_lock)
        spi_ext = 1'b0;
    else begin
        // spi_ext is activated once the m0s pins 2 (ss or csn) is
        // driven low by the m0s dock. This means that a m0s dock
        // is connected and the FPGA switches its inputs to the
        // m0s. Until then the inputs of the internal BL616 are
        // being used.
        if(pmod_companion_ss == 1'b0)
            spi_ext = 1'b1;
    end
end

// switch between internal SPI connected to the on-board bl616
// or to the external one possibly connected to a FPGA Companion
`ifdef ST_HELPER
// ST_HELPER: mcu_spi is driven only by the AE350 (st_helper_mculink below).
wire spi_io_din, spi_io_ss, spi_io_clk;
`else
wire spi_io_din = spi_ext?pmod_companion_din:spi_dat;
wire spi_io_ss = spi_ext?pmod_companion_ss:spi_csn;
wire spi_io_clk = spi_ext?pmod_companion_clk:spi_sclk;
`endif

wire [15:0] audio [2];
wire        vreset;
wire [1:0]  vmode;
wire [1:0]  screen;

wire [5:0] leds_int_n;
// leds_n[0] latches on from the first 030 ROM fetch. Active low.
wire rom_fetch;
`ifdef DIAG_OVERLAY
// DIAG: leds_n[1] blinks (~2 Hz) while the 030 starts bus cycles (030 AS
// seen by the bridge in the last ~0.13-0.26 s); steady = no 030 bus cycles.
// Same expression style as leds_n[0].
wire diag_led_030;
assign leds_n = {~diag_led_030, ~rom_fetch};
`else
// margin-clean: leds_n[1] (68030 HALTED) came straight from the exception-handler state flop inside the CPU, one net
// from the CPU to the board pin. It now goes through two local flops on clk_cpu030 (the second packs into the output
// IOB, -oreg_in_iob), so the LED no longer pulls on the CPU's placement. The LED is 2 cpu clocks (~120 ns) late; nothing
// else reads leds_int_n[1].
reg led_halt_q0 = 1'b0, led_halt_q1 = 1'b0;   // clocked below, after clk_cpu030 is declared
assign leds_n = {led_halt_q1, ~rom_fetch};
`endif

assign lcd_bl = 1'bz;
   
// MiSTer SDRAM is only 16 bits wide
wire [31:0] sdram_dq;  
assign IO_sdram_dq = sdram_dq[15:0];
   
wire [3:0] sdram_dqm;  
assign O_sdram_dqm = sdram_dqm[1:0];

// ------ dual shock interface ------------

assign ds2_csn = 1'b1;   

// signals coming from dualshock2 p1
wire [4:0] ds1_p1;   

assign ds1_p1[0] = |ds1_buttons;
wire [3:0] ds1_buttons;   
   
dualshock2 ds2_p1 (
  .clk          ( clk32     ), // ds2 module actually expects 31.5 Mhz
  .rst          ( por32     ),			   
  .vsync        ( !lcd_vs   ), // refresh once a screen
				   
  .ds2_dat      ( ds1_miso  ), // connections to dualshock p1 port
  .ds2_cmd      ( ds1_mosi  ),
  .ds2_att      ( ds1_csn   ),
  .ds2_clk      ( ds1_sclk  ),
  .ds2_ack      (           ),

  .key_down     ( ds1_p1[1] ),
  .key_up       ( ds1_p1[2] ),
  .key_right    ( ds1_p1[3] ),
  .key_left     ( ds1_p1[4] ),

  .key_triangle ( ds1_buttons[0] ),
  .key_circle   ( ds1_buttons[1] ),
  .key_cross    ( ds1_buttons[2] ),
  .key_square   ( ds1_buttons[3] )
);  

// ------ feed audio into i2s dac ------------
assign pa_en = 1'b1;   // enable headphone amplifier

// generate 48k * 32 = 1536kHz audio clock. TODO: this is too
// imprecise
reg clk_audio;
reg [7:0] aclk_cnt;
always @(posedge clk32) begin
    if(aclk_cnt < 32000000 / 1536000 / 2 -1)
        aclk_cnt <= aclk_cnt + 8'd1;
    else begin
        aclk_cnt <= 8'd0;
        clk_audio <= ~clk_audio;
    end
end

// count 32 bits
reg [4:0] audio_bit_cnt;
always @(posedge clk_audio) begin
    if(por32)
        audio_bit_cnt <= 5'd0;
    else 
        audio_bit_cnt <= audio_bit_cnt + 5'd1;
end

// generate i2s signals
assign i2s_bclk = clk_audio;
assign i2s_lrck = por32?1'b0:audio_bit_cnt[4];
assign i2s_din = por32?1'b0:audio[i2s_lrck][15-audio_bit_cnt[3:0]];
   
// FalconFPGA stage 2: raw ST video (clk32 domain) for the 640x480 frame buffer
wire       st_video_hs_n, st_video_vs_n, st_video_de;
wire [3:0] st_video_r, st_video_g, st_video_b;
wire [7:0]  diag_flags;
wire [16:0] diag_rom_idx;
wire [15:0] diag_rom_data;
wire [3:0]  diag_030;
wire [167:0] diag_trace;
wire [1:0]   diag_dump;   // [F77] {own, tx} register dump while the 030 is halted (DIAG_DUMP)
wire         diag_go;
wire [23:0] diag_vbase;

// Helper bring-up. DDR3 trains, then the AE350 is released and owns MSPI
// until it drives GPIO 0xA5, or 20 seconds pass. The ready bit is latched,
// the AE350 is put back in reset, and the 030 gets the flash for TOS.
wire        DDR3_MEMORY_CLK, DDR3_CLK_IN, DDR3_RW_CLK, DDR3_LOCK, DDR3_STOP;
wire        CORE_CLK, DDR_CLK, AHB_CLK, APB_CLK, RTC_CLK;
wire        ddr3_init_completed;
wire        ae350_flash_csn, ae350_flash_miso, ae350_flash_mosi;
wire        ae350_uart_tx;
wire        ae350_flash_holdn, ae350_flash_wpn;
// syn_keep: the ae350_flash_clk SDC clock is attached to this net. Gowin
// V1.9.12.04 synthesis otherwise renames it (n250_3) and PnR stops (TA2003).
// (Restored after the 9fe250b pmmu merge dropped it.)
(* syn_keep = 1 *) wire ae350_flash_clk;
`ifdef AE350_SERIAL
`elsif ST_HELPER
// ST_HELPER: the SoC drives ae350_flash_csn/clk/mosi; they reach the MSPI
// balls only until the one-way switch (see the flash pad block below).
// ae350_flash_miso is fed from the R22 ball there.
`else
// Desktop image. Inouts cannot be tied to constants. Not on the ST flash pins.
assign ae350_flash_csn = 1'b1;
assign ae350_flash_miso = 1'b1;
assign ae350_flash_mosi = 1'b1;
assign ae350_flash_clk = 1'b0;
assign ae350_flash_holdn = 1'b1;
assign ae350_flash_wpn = 1'b1;
`endif
wire [31:0] ae350_gpio;
wire        ddr3_rstn;
wire [31:0] extm_hrdata;
wire        extm_hreadyout;
wire [1:0]  extm_hresp;

gowin_pll_ae350 u_gowin_pll_ae350 (
    .clkin(clk), .init_clk(clk_g),
    .clkout0(DDR_CLK), .clkout1(CORE_CLK), .clkout2(AHB_CLK),
    .clkout3(APB_CLK), .clkout4(RTC_CLK),
    .lock(ae350_pll_lock), .init_rst(wd_init_rst[1])
);
gowin_pll_ddr3 u_gowin_pll_ddr3 (
    .clkin(clk), .init_clk(clk_g), .init_rst(wd_init_rst[2]),
    .enclk0(1'b1), .enclk1(1'b1), .enclk2(DDR3_STOP),
    .clkout0(DDR3_CLK_IN), .clkout1(DDR3_RW_CLK),
    .clkout2(DDR3_MEMORY_CLK), .lock(DDR3_LOCK)
);
`ifdef ST_HELPER
// ST_HELPER: S0 resets the ST only. The helper runs from DDR3 and its flash
// has been handed to the ST, so a DDR3 reset would kill it for good. DDR3
// reset is released 20 ms after configuration, independent of S0.
key_debounce u_key_debounce_ddr3 (
    .out(ddr3_rstn), .in(1'b1), .clk(clk_g), .rstn(1'b1)
);
`else
key_debounce u_key_debounce_ddr3 (
    .out(ddr3_rstn), .in(reset_n), .clk(clk_g), .rstn(1'b1)
);
`endif

reg [1:0] ddr3_init_sync;
reg [29:0] helper_timer;
reg [7:0]  gpio_s0, gpio_s1;
reg [1:0]  ready_match;
reg        helper_ready;
reg [1:0]  phase;
reg [15:0] reinit_cnt;
reg        flash_ready_s0, flash_ready_s1;
localparam PH_HOLD = 2'd0, PH_LOAN = 2'd1, PH_REINIT = 2'd2, PH_RUN = 2'd3;
`ifdef AE350_SERIAL
// Proof image. 030 stays in reset. Flash is on the AE350 from t0 (hybrid).
// Stub is linked for DDR, so no D means it cannot reach main.
// Release AE350 only after ddr3_init has been stable ~20 ms (hybrid key_debounce).
wire flash_reinit = 1'b0;
wire helper_hold = 1'b1;
wire ae350_rstn_deb;
key_debounce u_key_debounce_ae350 (
    .out(ae350_rstn_deb), .in(ddr3_init_sync[1]), .clk(clk_g), .rstn(1'b1)
);
reg ae350_loan;
reg ae350_run;
reg [8:0] banner_div;
reg [3:0] banner_bit;
reg [3:0] banner_idx;
reg [7:0] banner_shift;
reg banner_busy;
reg banner_tx;
reg [1:0] banner_st;
reg [15:0] loan_wait;
localparam BST_PIN = 0, BST_WAIT = 1, BST_TAIL = 2, BST_LOAN = 3;
always @(posedge clk32) begin
    if (por32) begin
        ae350_loan <= 0;
        ae350_run <= 0;
        banner_div <= 0;
        banner_bit <= 0;
        banner_idx <= 0;
        banner_shift <= 8'h50; // P
        banner_busy <= 1;
        banner_tx <= 1;
        banner_st <= BST_PIN;
        loan_wait <= 0;
    end else if (banner_st == BST_WAIT) begin
        if (ddr3_init_sync[1] || helper_timer >= 30'd256_000_000) begin
            banner_shift <= ddr3_init_sync[1] ? 8'h44 : 8'h58; // D or X
            banner_bit <= 0;
            banner_idx <= 0;
            banner_st <= BST_TAIL;
        end
    end else if (banner_st == BST_LOAN) begin
        ae350_loan <= 1;
        // Hybrid waits ~20 ms after DDR3_INIT via key_debounce before AE350 reset.
        if (ae350_rstn_deb) begin
            banner_shift <= 8'h52; // R
            banner_bit <= 0;
            banner_idx <= 1;
            banner_st <= BST_TAIL;
        end
    end else if (banner_busy) begin
        if (banner_div != 9'd277) banner_div <= banner_div + 1;
        else begin
            banner_div <= 0;
            if (banner_bit == 0) begin
                banner_tx <= 0;
                banner_bit <= 1;
            end else if (banner_bit <= 8) begin
                banner_tx <= banner_shift[0];
                banner_shift <= {1'b1, banner_shift[7:1]};
                banner_bit <= banner_bit + 1;
            end else begin
                banner_tx <= 1;
                banner_bit <= 0;
                if (banner_st == BST_PIN) begin
                    if (banner_idx == 4) banner_st <= BST_WAIT;
                    else begin
                        banner_idx <= banner_idx + 1;
                        case (banner_idx)
                            0: banner_shift <= 8'h49; // I
                            1: banner_shift <= 8'h4E; // N
                            2: banner_shift <= 8'h0D;
                            default: banner_shift <= 8'h0A;
                        endcase
                    end
                end else if (banner_idx == 0) begin
                    banner_st <= BST_LOAN; // D or X sent, lend flash
                end else begin
                    ae350_run <= 1;        // R sent, release CPU, hand over the pin
                    banner_busy <= 0;
                end
            end
        end
    end
end
`elsif ST_HELPER
// ---------------------------------------------------------------------------
// ST_HELPER (build_st_helper.tcl): boot-then-release. The AE350 boots from
// the flash first while the ST is held, then the flash goes to the ST for
// good and TOS boots; the helper keeps running from DDR3. Details and the
// safety argument: st_helper_ctrl.v. Mailbox: st_helper_mailbox.v.
// ---------------------------------------------------------------------------
wire       sth_ae_run, sth_flash_to_st, sth_st_release;
wire       sth_helper_up, sth_helper_fail, sth_fab_tx, sth_ae_rxd;
wire [7:0] sth_boot_code, sth_gpio;
st_helper_ctrl u_sth_ctrl (
    .clk         ( clk32               ),
    .rst         ( por32               ),
    .ddr3_init_a ( ddr3_init_completed ),
    .ae_gpio_a   ( ae350_gpio[7:0]     ),
    .ae_csn_a    ( ae350_flash_csn     ),
    .s1_n_a      ( user_n              ),
    .fu_done     ( fu_done             ),   // [F70] flash out of continuous read
    .ae_run      ( sth_ae_run          ),
    .flash_to_st ( sth_flash_to_st     ),
    .st_release  ( sth_st_release      ),
    .helper_up   ( sth_helper_up       ),
    .helper_fail ( sth_helper_fail     ),
    .boot_code   ( sth_boot_code       ),
    .ae_gpio     ( sth_gpio            ),
    .fab_tx      ( sth_fab_tx          )
);
wire ae350_run   = sth_ae_run;
wire helper_hold = ~sth_st_release;        // ST (030 + chipset) in reset until the switch
// The ST flash controller is held in reset (flash_ready low) until the pads
// are the ST's; its reset is released synchronously to flash_clk.
reg [1:0] sth_frel = 2'b00;
always @(posedge flash_clk or posedge por_flash)
    if (por_flash) sth_frel <= 2'b00;
    else     sth_frel <= {sth_frel[0], sth_st_release};
wire flash_reinit = ~sth_frel[1];
`else
// Desktop image. AE350 stays in reset and off the flash pins.
wire ae350_run = 1'b0;
wire flash_reinit = 1'b0;
wire helper_hold = 1'b0;
`endif
// Falcon has no ST flash controller (TOS is loaded from the SD card). The
// leftover helper-phase FSM below still samples flash_ready; treat it as ready.
wire flash_ready = 1'b1;
always @(posedge clk32) begin
    if (por32) begin
        ddr3_init_sync <= 2'b00;
        helper_timer <= 30'd0;
        gpio_s0 <= 8'h00;
        gpio_s1 <= 8'h00;
        ready_match <= 2'b00;
        helper_ready <= 1'b0;
        phase <= PH_HOLD;
        reinit_cnt <= 16'd0;
        flash_ready_s0 <= 1'b0;
        flash_ready_s1 <= 1'b0;
    end else begin
        ddr3_init_sync <= {ddr3_init_sync[0], ddr3_init_completed};
        if (helper_timer != 30'd640_000_000)
            helper_timer <= helper_timer + 30'd1;
        gpio_s0 <= ae350_gpio[7:0];
        gpio_s1 <= gpio_s0;
        if (ae350_run && gpio_s1 == 8'hA5)
            ready_match <= ready_match + 2'b01;
        else
            ready_match <= 2'b00;
        if (ready_match == 2'b11)
            helper_ready <= 1'b1;
        flash_ready_s0 <= flash_ready;
        flash_ready_s1 <= flash_ready_s0;
        case (phase)
            PH_HOLD: if (s1_release)
                    phase <= PH_REINIT;
                else if (flash_ready_s1 && ddr3_init_sync[1])
                    phase <= PH_LOAN;
            PH_LOAN: if (helper_ready || s1_release)
                    phase <= PH_REINIT;
            PH_REINIT: begin
                reinit_cnt <= reinit_cnt + 16'd1;
                if (reinit_cnt == 16'd33792)
                    phase <= PH_RUN;
            end
            default: phase <= PH_RUN;
        endcase
        if (phase != PH_REINIT)
            reinit_cnt <= 16'd0;
    end
end
wire helper_timeout = (helper_timer == 30'd640_000_000);

// ---- HDMI frame buffer in DDR3 (hdl/video/falcon_ddr3_fb.v, docs/hdmi_ddr3_fb_plan.md) ----
// RGB-monitor mode only; the VGA path does not use it. Lane 4 writes the decoder's
// pixels, lane 5 reads them back for HDMI.
wire [31:0] fb3_a4, fb3_d4, fb3_a5, fb3_d5;
wire [3:0]  fb3_m4;
wire [7:0]  fb3_bc4, fb3_bc5;
wire        fb3_en4, fb3_go4, fb3_wait4, fb3_done4, fb3_en5, fb3_go5, fb3_val5, fb3_rdy5;
reg         fb3_start = 1'b0;     // clk32: ST released and DDR3 trained
always @(posedge clk32) fb3_start <= ~helper_hold & ddr3_init_sync[1];

RiscV_AE350_SOC_Top u_RiscV_AE350_SOC_Top (
`ifdef AE350_SERIAL
    // Direct to pads, hybrid map (no assign middleman on CSN/CLK).
    .FLASH_SPI_CSN(mspi_cs), .FLASH_SPI_CLK(mspi_clk),
    .FLASH_SPI_MOSI(mspi_di), .FLASH_SPI_MISO(mspi_do),
    .FLASH_SPI_HOLDN(mspi_hold), .FLASH_SPI_WPN(mspi_wp),
`else
    .FLASH_SPI_CSN(ae350_flash_csn), .FLASH_SPI_MISO(ae350_flash_miso), .FLASH_SPI_MOSI(ae350_flash_mosi),
    .FLASH_SPI_CLK(ae350_flash_clk), .FLASH_SPI_HOLDN(ae350_flash_holdn), .FLASH_SPI_WPN(ae350_flash_wpn),
`endif
    .DDR3_MEMORY_CLK(DDR3_MEMORY_CLK), .DDR3_CLK_IN(DDR3_CLK_IN),
    .DDR3_RSTN(ddr3_rstn), .DDR3_LOCK(DDR3_LOCK), .DDR3_STOP(DDR3_STOP),
    .DDR3_INIT(ddr3_init_completed),
    .DDR3_BANK(DDR3_BANK), .DDR3_CS_N(DDR3_CS_N), .DDR3_RAS_N(DDR3_RAS_N),
    .DDR3_CAS_N(DDR3_CAS_N), .DDR3_WE_N(DDR3_WE_N),
    .DDR3_CK(DDR3_CK), .DDR3_CK_N(DDR3_CK_N), .DDR3_CKE(DDR3_CKE),
    .DDR3_RESET_N(DDR3_RESET_N), .DDR3_ODT(DDR3_ODT), .DDR3_ADDR(DDR3_ADDR),
    .DDR3_DM(DDR3_DM), .DDR3_DQ(DDR3_DQ), .DDR3_DQS(DDR3_DQS),
    .DDR3_DQS_N(DDR3_DQS_N),
    // HDMI frame buffer (falcon_ddr3_fb): lane 4 writer + lane 5 reader. EXTM idle.
    .clk_lane4(DDR3_RW_CLK), .addr_lane4(fb3_a4), .wr_mask_lane4(fb3_m4),
    .wr_data_lane4(fb3_d4), .wr_en_lane4(fb3_en4), .wr_go_lane4(fb3_go4),
    .burstcount_lane4(fb3_bc4), .wr_wait_lane4(fb3_wait4), .wr_done_lane4(fb3_done4),
    .clk_lane5(DDR3_RW_CLK), .addr_lane5(fb3_a5), .rd_en_lane5(fb3_en5),
    .rd_go_lane5(fb3_go5), .burstcount_lane5(fb3_bc5),
    .rd_valid_lane5(fb3_val5), .rd_data_lane5(fb3_d5), .rd_rdy_lane5(fb3_rdy5),
    .EXTM_HADDR(32'd0), .EXTM_HBURST(3'd0), .EXTM_HPROT(4'd0),
    .EXTM_HREADY(extm_hreadyout), .EXTM_HSEL(1'b0), .EXTM_HSIZE(3'd0),
    .EXTM_HTRANS(2'd0), .EXTM_HWDATA(64'd0), .EXTM_HWRITE(1'b0),
    .EXTM_HRDATA(extm_hrdata), .EXTM_HREADYOUT(extm_hreadyout),
    .EXTM_HRESP(extm_hresp),
    .TCK_IN(1'b0), .TMS_IN(1'b1), .TRST_IN(1'b1), .TDI_IN(1'b0),
    .TDO_OUT(), .TDO_OE(),
`ifdef ST_HELPER
    // UART2 RX = ST mailbox TX AND the BL616 USB-serial TX (V14, idle high,
    // "uart_rx" in the CST), so David can also type to the helper from the
    // PC terminal. Two senders at once garble each other (debug use only).
    .UART2_TXD(ae350_uart_tx), .UART2_RTSN(), .UART2_RXD(sth_ae_rxd & bl616_jtagsel),
    // companion MISO -> CTS (MSR b4 = MISO) once the link is up; MCR AFE is
    // off, so CTS never throttles TX
    .UART2_CTSN(sth_helper_up ? ~spi_io_dout : 1'b0),
`else
    .UART2_TXD(ae350_uart_tx), .UART2_RTSN(), .UART2_RXD(1'b1), .UART2_CTSN(1'b0),
`endif
`ifdef ST_HELPER
    // companion IRQ# -> DCD (MSR b7), link up -> DSR (MSR b5)
    // RI (MSR b6) = the SoC's own flash CS# asserted (diagnostic: the
    // firmware prints it around the flash release, see mailbox.c)
    .UART2_DCDN(sth_helper_up ? spi_intn : 1'b1), .UART2_DSRN(~sth_helper_up), .UART2_RIN(ae350_flash_csn),
`else
    .UART2_DCDN(1'b0), .UART2_DSRN(1'b0), .UART2_RIN(1'b0),
`endif
    .UART2_DTRN(), .UART2_OUT1N(), .UART2_OUT2N(),
    .GPIO(ae350_gpio),
    .CORE_CLK(CORE_CLK), .DDR_CLK(DDR_CLK), .AHB_CLK(AHB_CLK),
    .APB_CLK(APB_CLK), .RTC_CLK(RTC_CLK),
    .POR_RSTN(ae350_run), .HW_RSTN(ae350_run)
);

`ifdef AE350_SERIAL
// Proof: AE350 owns MSPI exclusively (030 held). SOC flash ports are wired
// straight to the six MSPI balls (hybrid map). ae350_loan only times reset.
wire        nano_mspi_cs, nano_mspi_hold, nano_mspi_wp, nano_mspi_do, nano_mspi_di, mspi_clk_pll;
`endif

`ifdef ST_HELPER
// ---------------------------------------------------------------------------
// ST_HELPER flash pads. One mux, switched ONCE by sth_flash_to_st (sticky,
// clk32 register), while the AE350's CS# has been high for 8 us and the ST
// flash controller is in reset (CS# high): no CS# glitch, and an SCK glitch
// with CS# high is ignored by the flash.
//   before: AE350 owns the balls, hybrid / serial-proof map:
//           CSN T19, CLK L12, MOSI -> P22 (mspi_di, IO0), MISO <- R22
//           (mspi_do, IO1), WP# P21 = 1, HOLD# R21 = 1.
//   after:  exactly the desktop ST flash controller: CS#, SCK = PLL clkout4
//           (100 MHz, 22.5 deg), IO0/IO1 bidirectional with the controller's
//           OWN output enables (dual-I/O read 0xBB), HOLD# = 1, WP# = 0.
// The pads are real IOBUFs on IO0/IO1 (tristate with the ST's OE), so the
// dual-I/O turnaround that the 988c846 runtime mux broke is preserved.
// Once switched, the AE350's CS# goes nowhere and its CLK/MOSI/MISO become
// the FPGA-Companion SPI link to mcu_spi (st_helper_mculink.v), never the flash.
// ---------------------------------------------------------------------------
wire        st_mspi_cs, mspi_clk_pll;
wire [1:0]  st_mspi_io_o, st_mspi_io_oe;
// [F70] Before the AE350 is released, flash_unstick.v takes the flash out of the ST reader's continuous-read mode
// (left over from before a JTAG reconfigure) and resets it (0x66/0x99). It owns the pads only while fu_busy (AE350 in reset).
wire fu_busy, fu_done, fu_csn, fu_sck, fu_io0, fu_io1_oe;
flash_unstick u_flash_unstick ( .clk(clk32), .rst(por32), .busy(fu_busy), .done(fu_done),
    .csn(fu_csn), .sck(fu_sck), .io0(fu_io0), .io1_oe(fu_io1_oe) );
wire fu_own = fu_busy & ~sth_flash_to_st;
// [F71] AE350-side signals are premuxed so mspi_clk keeps f69's single 2:1 mux after the PLL clock.
// [F73] syn_keep: the SCK pad LUT stays a 3-input mux of the PLL clock as in f69 (pmmu f70: TOS read as garbage).
wire ae_side_csn /* synthesis syn_keep=1 */ = fu_own ? fu_csn : ae350_flash_csn;
wire ae_side_clk /* synthesis syn_keep=1 */ = fu_own ? fu_sck : ae350_flash_clk;
assign mspi_cs   = sth_flash_to_st ? st_mspi_cs   : ae_side_csn;
assign mspi_clk  = sth_flash_to_st ? mspi_clk_pll : ae_side_clk;
assign mspi_di   = sth_flash_to_st ? (st_mspi_io_oe[0] ? st_mspi_io_o[0] : 1'bz)
                                   : fu_own ? fu_io0 : ae350_flash_mosi;
assign mspi_do   = (sth_flash_to_st && st_mspi_io_oe[1]) ? st_mspi_io_o[1] : (fu_own && fu_io1_oe) ? 1'b1 : 1'bz;
assign mspi_hold = 1'b1;                   // both masters keep HOLD# high
assign mspi_wp   = ~sth_flash_to_st;       // AE350: 1 (as its IP), ST: 0 (as flash_dspi.v)
// After the switch the AE350's (now idle) flash SPI controller becomes the
// FPGA-Companion SPI master: MISO returns mcu_spi's dout once the link is up.
assign ae350_flash_miso = sth_flash_to_st ? (sth_helper_up ? spi_io_dout : 1'b1)
                                          : mspi_do;

// AE350 -> core companion link (replaces the BL616), see st_helper_mculink.v
st_helper_mculink u_sth_mculink (
    .clk_ae    ( AHB_CLK          ),
    .link_en_a ( sth_helper_up    ),
    .ae_ss_n_a ( ae350_gpio[0]    ),
    .ae_sck_a  ( ae350_gpio[1]    ),   // bit-banged (see st_helper_mculink.v)
    .ae_mosi_a ( ae350_gpio[2]    ),
    .ss_n      ( spi_io_ss        ),
    .sck       ( spi_io_clk       ),
    .mosi      ( spi_io_din       )
);

// Helper mailbox at $FFFB00-$FFFB1F (ST side), UART2 link (helper side)
wire        ext_io_cs, ext_io_rw, ext_io_uds_n, ext_io_lds_n, ext_io_dtack;
wire [4:1]  ext_io_a;
wire [15:0] ext_io_wdata, ext_io_rdata;
st_helper_mailbox u_sth_mailbox (
    .clk         ( clk32           ),
    .rst         ( por32           ),
    .cs          ( ext_io_cs       ),
    .uds_n       ( ext_io_uds_n    ),
    .lds_n       ( ext_io_lds_n    ),
    .rw          ( ext_io_rw       ),
    .a           ( ext_io_a        ),
    .wdata       ( ext_io_wdata    ),
    .rdata       ( ext_io_rdata    ),
    .dtack       ( ext_io_dtack    ),
    .ae_txd_a    ( ae350_uart_tx   ),
    .ae_rxd      ( sth_ae_rxd      ),
    .ae_run      ( sth_ae_run      ),
    .helper_up   ( sth_helper_up   ),
    .helper_fail ( sth_helper_fail ),
    .boot_code   ( sth_boot_code   ),
    .ae_gpio     ( sth_gpio        )
);
`endif

// ==================================================================
// ======================== Falcon030 fabric ========================
// ==================================================================

// Flash stays with the AE350; the core has no ST flash TOS controller.
assign st_mspi_cs    = 1'b1;
assign st_mspi_io_o  = 2'b00;
assign st_mspi_io_oe = 2'b00;

// Mailbox I/O window: not yet decoded on the Falcon bus. Hold the ST-side
// cycle idle; the mailbox drives rdata/dtack. Helper still runs from DDR3.
assign ext_io_cs    = 1'b0;
assign ext_io_rw    = 1'b1;
assign ext_io_uds_n = 1'b1;
assign ext_io_lds_n = 1'b1;
assign ext_io_a     = 4'd0;
assign ext_io_wdata = 16'd0;

// Pads / leftover ST video path (no ST framebuffer, no LCD, no video2hdmi)
assign lcd_clk = 1'b0;
assign lcd_hs  = 1'b1;
assign lcd_vs  = 1'b1;
assign lcd_en  = 1'b0;
assign lcd_r   = 8'h00;
assign lcd_g   = 8'h00;
assign lcd_b   = 8'h00;
assign vreset  = 1'b0;
assign vmode   = 2'b00;
assign screen  = 2'b00;
assign audio[0] = 16'h0000;
assign audio[1] = 16'h0000;
assign st_video_hs_n = 1'b1;
assign st_video_vs_n = 1'b1;
assign st_video_de   = 1'b0;
assign st_video_r    = 4'h0;
assign st_video_g    = 4'h0;
assign st_video_b    = 4'h0;
assign diag_flags    = 8'h00;
assign diag_rom_idx  = 17'd0;
assign diag_rom_data = 16'd0;
assign diag_030      = 4'd0;
assign diag_trace    = 168'd0;
assign diag_dump     = 2'b00;
assign fcal_rpt      = 2'b00;
assign diag_vbase    = 24'd0;

wire        soc_reset = por32 | helper_hold;
wire        ram_ready, tos_err, cpu_reset, scan_underrun, cpu_halted_n;
wire [15:0] ym_sample;        // BLI-35: YM mix, clk_cpu030 domain, held 256 clk after ym_tog changes
wire        ym_tog;
wire [15:0] snd_l, snd_r;     // DMA1: Falcon DAC mix (DMA sound + PSG), clk32 domain, held 512 clk after snd_tog changes
wire        snd_tog;
wire [1:0]  system_audio_h;   // BLI-35: helper option "A" (falcon.xml Sound output): 0 = off (DVI), 1 = HDMI sound
wire [31:0] loader_status;
wire        sd_clk_unused, sd_cke_unused;
wire [9:0]  hdmi_cx, hdmi_cy;
wire        hdmi_hs, hdmi_vs, hdmi_de, hdmi_vbl, hdmi_hbl;
wire [7:0]  hdmi_r, hdmi_g, hdmi_b;
wire [7:0]  soc_r, soc_g, soc_b;      // BLI-24: scanout picture before the helper OSD
wire        fb_we, fb_on, fb_hdmi, fb_vdbl, fb_vquad;
wire [9:0]  fb_x, fb_line, fb_vtop, fb_vbot;
wire [23:0] fb_d;
wire [7:0]  fbo_r, fbo_g, fbo_b;      // picture after the DDR3 frame buffer (before the helper OSD)
falcon_ddr3_fb u_ddr3fb (
    .clk(DDR3_RW_CLK), .start_a(fb3_start),
    .addr_lane5(fb3_a5), .rd_go_lane5(fb3_go5), .rd_en_lane5(fb3_en5), .burstcount_lane5(fb3_bc5),
    .rd_rdy_lane5(fb3_rdy5), .rd_valid_lane5(fb3_val5), .rd_data_lane5(fb3_d5),
    .addr_lane4(fb3_a4), .wr_mask_lane4(fb3_m4), .wr_data_lane4(fb3_d4), .wr_en_lane4(fb3_en4),
    .wr_go_lane4(fb3_go4), .burstcount_lane4(fb3_bc4), .wr_wait_lane4(fb3_wait4), .wr_done_lane4(fb3_done4),
    .clk_32(clk32), .pix_we(fb_we), .pix_x(fb_x), .pix_d(fb_d), .pix_line(fb_line),
    .fb_on(fb_on), .vtop(fb_vtop), .vbot(fb_vbot), .vdbl(fb_vdbl), .vquad(fb_vquad),
    .clk_pixel(clk_hdmi), .cx(hdmi_cx), .cy(hdmi_cy),
    .r_in(soc_r), .g_in(soc_g), .b_in(soc_b),
    .r_out(fbo_r), .g_out(fbo_g), .b_out(fbo_b)
);
wire [63:0] sd_img_size;
wire [15:0] sd_img_mounted;
wire        sd_busy, sd_done, sd_err, sd_rd_byte_strobe;
wire [8:0]  sd_byte_index;
wire [7:0]  sd_rd_data, sd_wr_data;
wire        fdc_img_mounted = sd_img_mounted[0];
wire [31:0] tos_sd_lba, fdc_sd_lba;
wire        tos_sd_rd, fdc_sd_rd, fdc_sd_wr;
// IDE1: the IDE (sd_card slots 2/3) is the lowest-priority SD user. ide_own is granted only while no TOS/FDC
// request is up and the card is idle, masks the TOS/FDC requests and acks while it is held, and is released
// when the IDE's transfer has finished (busy seen and fallen). TOS/FDC behaviour is unchanged otherwise.
wire [31:0] ide_sd_lba;
wire [1:0]  ide_sd_rd, ide_sd_wr;
wire [7:0]  ide_sd_din, fdc_sd_din_w;
reg         ide_own = 1'b0, ide_seen = 1'b0;
// SCSI1: the Falcon SCSI targets (sd_card slots 5/6/7/1 = units 0-3) share the IDE's low-priority grant:
// IDE first, then SCSI, never while the other one or TOS/FDC is busy. hd_own masks TOS/FDC as ide_own did.
wire [31:0] scsi_sd_lba;
wire [6:0]  scsi_sd_rd, scsi_sd_wr;
wire [7:0]  scsi_sd_din;
reg         scsi_own = 1'b0;
wire        hd_own = ide_own | scsi_own;
always @(posedge clk32) begin
    if (por32 || gate_cold_reset) begin ide_own <= 1'b0; scsi_own <= 1'b0; ide_seen <= 1'b0; end
    else if (!hd_own) begin
        if (!tos_sd_rd && !fdc_sd_rd && !fdc_sd_wr && !sd_busy) begin
            if (|ide_sd_rd || |ide_sd_wr) begin ide_own <= 1'b1; ide_seen <= 1'b0; end
            else if (|scsi_sd_rd || |scsi_sd_wr) begin scsi_own <= 1'b1; ide_seen <= 1'b0; end
        end
    end else begin
        if (sd_busy) ide_seen <= 1'b1;
        else if (ide_seen) begin ide_own <= 1'b0; scsi_own <= 1'b0; ide_seen <= 1'b0; end
    end
end
wire        tos_sd_ack = sd_busy && !hd_own;
wire        fdc_sd_ack = sd_busy && !hd_own;
wire        ide_sd_ack = sd_busy && ide_own;
wire        scsi_sd_ack = sd_busy && scsi_own;
assign      sd_wr_data = ide_own ? ide_sd_din : scsi_own ? scsi_sd_din : fdc_sd_din_w;
wire        scsi_cfg_we, scsi_cfg_id_we, scsi_cfg_wp;
wire [7:0]  scsi_cfg_addr;
wire [7:0]  scsi_cfg_d;
wire [2:0]  scsi_cfg_unit;
wire [2:0]  scsi_cfg_id;
wire        ide_id_we;
wire [7:0]  ide_id_addr, ide_id_d;
wire [1:0]  ide_id_set, ide_swap;
// Latch per-slot sizes: sd_card.v keeps only the last mounted image's size.
reg  [31:0] tos_img_size_r, fdc_img_size_r;
wire [1:0]  system_floppy_wprot;
wire [1:0]  system_reset;
wire        tos_mnt_go;
wire [31:0] tos_mnt_size;
always @(posedge clk32) begin
    if (por32) begin
        tos_img_size_r <= 32'd0;
        fdc_img_size_r <= 32'd0;
    end else begin
        if (sd_img_mounted[4]) tos_img_size_r <= sd_img_size[31:0];
        if (sd_img_mounted[0]) fdc_img_size_r <= sd_img_size[31:0];
    end
end
// Sticky TOS mount: see tos_mount_latch.v. Reset by por32 only; go waits for
// !soc_reset && ram_ready plus 1 ms for the helper's CMD 6 direct-map.
// BLI-144: rising edge of R[1] (cold_reset) re-triggers TOS reload if a 512K TOS image was mounted.
reg         cold_rst_d = 1'b0;
always @(posedge clk32) cold_rst_d <= por32 ? 1'b0 : gate_cold_reset;
wire        cold_rst_rise = gate_cold_reset && !cold_rst_d;
wire        tos_cold_retrig = cold_rst_rise && (tos_img_size_r == 32'd524288);
wire        tos_mnt_sticky;
tos_mount_latch #(.DELAY(32_000)) u_tos_mnt (
    .clk(clk32), .por(por32), .hold(soc_reset | gate_cold_reset), .ram_ready(ram_ready),
    .img_mounted(sd_img_mounted[4] | tos_cold_retrig),
    .img_size(sd_img_mounted[4] ? sd_img_size[31:0] : tos_img_size_r),
    .go(tos_mnt_go), .size(tos_mnt_size), .sticky(tos_mnt_sticky)
);

// HID / IKBD
wire [7:0]  keyboard[14:0];
wire [14:0] keyboard_matrix_out;
wire [7:0]  keyboard_matrix_in =
              (!keyboard_matrix_out[0]?keyboard[0]:8'hff)&
              (!keyboard_matrix_out[1]?keyboard[1]:8'hff)&
              (!keyboard_matrix_out[2]?keyboard[2]:8'hff)&
              (!keyboard_matrix_out[3]?keyboard[3]:8'hff)&
              (!keyboard_matrix_out[4]?keyboard[4]:8'hff)&
              (!keyboard_matrix_out[5]?keyboard[5]:8'hff)&
              (!keyboard_matrix_out[6]?keyboard[6]:8'hff)&
              (!keyboard_matrix_out[7]?keyboard[7]:8'hff)&
              (!keyboard_matrix_out[8]?keyboard[8]:8'hff)&
              (!keyboard_matrix_out[9]?keyboard[9]:8'hff)&
              (!keyboard_matrix_out[10]?keyboard[10]:8'hff)&
              (!keyboard_matrix_out[11]?keyboard[11]:8'hff)&
              (!keyboard_matrix_out[12]?keyboard[12]:8'hff)&
              (!keyboard_matrix_out[13]?keyboard[13]:8'hff)&
              (!keyboard_matrix_out[14]?keyboard[14]:8'hff);
wire [5:0]  hid_mouse;
wire [7:0]  hid_joy [4];
wire [7:0]  hid_joy_extra [4];  // extra gamepad buttons (hid.v), from the helper joystick report
wire [20:0] jpad_a, jpad_b;     // enhanced joypad ports A/B (falcon_io.v bit map)
wire [7:0]  jp_sel, jp_wcnt;    // select latch / write count from falcon_io (readback)

// HG-1 helper-isolation test (debug builds only: FALCON_HELPER_GATE=1 in the build env).
// Every mouse-button edge passes through to the IKBD, then all helper HID inputs (keys, mouse
// motion/buttons, joystick, user reset, monitor option) are frozen for 2 s, so whatever GEM does
// after a click (e.g. the form_alert parse) runs with the helper link quiet. Release builds: wires.
wire [7:0] gate_kbd_in; wire [5:0] gate_mouse; wire [4:0] gate_joy1;
wire       gate_user_reset, gate_cold_reset, gate_video;
wire       system_video_h;   // sysctrl option V (VID-SPLIT), before the HG-1 gate
wire       system_ttram_h;   // TT1: sysctrl option T, EXPERIMENTAL 16 MB TT-RAM (falcon_soc latches it at CPU reset)
wire       system_aud_swap;  // BLI-42: sysctrl option I, swap digital ADC test-tone L/R
`ifdef FALCON_HELPER_GATE
reg [26:0] hg_cnt = 27'd0;
reg [5:0]  hg_mouse = 6'd0;
reg [4:0]  hg_joy1 = 5'd0;
reg        hg_rst = 1'b0, hg_cold = 1'b0, hg_vid = 1'b0;
reg [7:0]  hg_edges = 8'd0;
wire       hg_frozen = (hg_cnt != 27'd0);
always @(posedge clk32) begin
    if (por32) begin hg_cnt <= 27'd0; hg_edges <= 8'd0; end
    else if (hg_frozen) hg_cnt <= hg_cnt - 27'd1;
    else begin
        hg_mouse <= hid_mouse; hg_joy1 <= hid_joy[0][4:0]; hg_rst <= system_reset[0]; hg_cold <= system_reset[1]; hg_vid <= system_video_h;
        if (hid_mouse[5:4] != hg_mouse[5:4]) begin hg_cnt <= 27'd64_000_000; hg_edges <= hg_edges + 8'd1; end
    end
end
assign gate_kbd_in = hg_frozen ? 8'hff : keyboard_matrix_in;
assign gate_mouse  = hg_mouse;
assign gate_joy1   = hg_joy1;
assign gate_user_reset = hg_rst;
assign gate_cold_reset = hg_cold;
assign gate_video  = hg_vid;
`else
assign gate_kbd_in = keyboard_matrix_in;
assign gate_mouse  = hid_mouse;
assign gate_joy1   = hid_joy[0][4:0];
assign gate_user_reset = system_reset[0];
assign gate_cold_reset = system_reset[1];
assign gate_video  = system_video_h;
`endif

// LEDs: [0] ROM/TOS loader done (was rom_fetch), [1] CPU running
assign rom_fetch   = ~cpu_reset & ram_ready & ~tos_err;
assign leds_int_n  = {4'b1111, cpu_halted_n, ~(cpu_reset | tos_err)};

// BLI-112: persistent NVRAM bridge wires (sysctrl <-> falcon_soc/falcon_nvram)
wire       nv_wr_tog, nv_clr_tog, nv_dirty;
wire [5:0] nv_waddr, nv_raddr;
wire [7:0] nv_wdata, nv_rdata;

// VID-SPLIT: helper option "V" (falcon.xml list Monitor): 0 = VGA 60 Hz, 1 = RGB 50/60 Hz -> $FF8006 b7:6
falcon_soc u_soc (
    .clk_32          ( clk32        ),
    .clk_sd          ( clk_sd       ),
    .clk_cpu         ( clk_cpu030   ),
    .clk_cpu_n       ( clk_cpu030_n ),
    .clk_pixel       ( clk_hdmi     ),
    .por             ( soc_reset    ),
    .loader_reset    ( por32 | gate_cold_reset ),
    .user_reset      ( gate_user_reset ),
    .cold_reset      ( gate_cold_reset ),
    .mon_rgb         ( gate_video ),
    .ttram_on        ( system_ttram_h ),
    .aud_swap        ( system_aud_swap ),
    .sd_clk          ( sd_clk_unused ),
    .sd_cke          ( sd_cke_unused ),
    .sd_cs           ( O_sdram_cs_n ),
    .sd_we           ( O_sdram_wen_n),
    .sd_ras          ( O_sdram_ras_n),
    .sd_cas          ( O_sdram_cas_n),
    .sd_data         ( sdram_dq     ),
    .sd_addr         ( O_sdram_addr ),
    .sd_dqm          ( sdram_dqm    ),
    .sd_ba           ( O_sdram_ba   ),
    .ram_ready       ( ram_ready    ),
    .tos_img_mounted ( tos_mnt_go ),
    .tos_img_size    ( tos_mnt_size ),
    .tos_sd_lba      ( tos_sd_lba   ),
    .tos_sd_rd       ( tos_sd_rd    ),
    .tos_sd_ack      ( tos_sd_ack   ),
    .tos_sd_buff_addr( sd_byte_index ),
    .tos_sd_dout     ( sd_rd_data   ),
    .tos_sd_dout_strobe ( sd_rd_byte_strobe ),
    .tos_err         ( tos_err      ),
    .cpu_reset       ( cpu_reset    ),
    .fdc_img_mounted ( fdc_img_mounted ),
    .fdc_img_size    ( sd_img_mounted[0] ? sd_img_size[31:0] : fdc_img_size_r ),
    .fdc_img_wp      ( system_floppy_wprot[0] ),
    .fdc_sd_lba      ( fdc_sd_lba   ),
    .fdc_sd_rd       ( fdc_sd_rd    ),
    .fdc_sd_wr       ( fdc_sd_wr    ),
    .fdc_sd_ack      ( fdc_sd_ack   ),
    .fdc_sd_err      ( sd_err       ),
    .fdc_sd_buff_addr( sd_byte_index ),
    .fdc_sd_dout     ( sd_rd_data   ),
    .fdc_sd_din      ( fdc_sd_din_w ),
    .fdc_sd_dout_strobe ( sd_rd_byte_strobe ),
    .ide_img_mounted ( sd_img_mounted[3:2] ),
    .ide_img_size    ( sd_img_size[39:0] ),
    .ide_sd_lba      ( ide_sd_lba   ),
    .ide_sd_rd       ( ide_sd_rd    ),
    .ide_sd_wr       ( ide_sd_wr    ),
    .ide_sd_ack      ( ide_sd_ack   ),
    .ide_sd_err      ( sd_err       ),
    .ide_sd_buff_addr( sd_byte_index ),
    .ide_sd_dout     ( sd_rd_data   ),
    .ide_sd_din      ( ide_sd_din   ),
    .ide_sd_dout_strobe ( sd_rd_byte_strobe ),
    .ide_id_we       ( ide_id_we    ),
    .ide_id_addr     ( ide_id_addr  ),
    .ide_id_d        ( ide_id_d     ),
    .ide_id_set      ( ide_id_set   ),
    .ide_swap        ( ide_swap     ),
    .scsi_img_mounted( { sd_img_mounted[10:8], sd_img_mounted[1], sd_img_mounted[7:5] } ),
    .scsi_img_size   ( sd_img_size[39:0] ),
    .scsi_sd_lba     ( scsi_sd_lba  ),
    .scsi_sd_rd      ( scsi_sd_rd   ),
    .scsi_sd_wr      ( scsi_sd_wr   ),
    .scsi_sd_ack     ( scsi_sd_ack  ),
    .scsi_sd_err     ( sd_err       ),
    .scsi_sd_buff_addr( sd_byte_index ),
    .scsi_sd_dout    ( sd_rd_data   ),
    .scsi_sd_din     ( scsi_sd_din  ),
    .scsi_sd_dout_strobe ( sd_rd_byte_strobe ),
    .scsi_cfg_we     ( scsi_cfg_we  ),
    .scsi_cfg_addr   ( scsi_cfg_addr ),
    .scsi_cfg_d      ( scsi_cfg_d   ),
    .scsi_cfg_id_we  ( scsi_cfg_id_we ),
    .scsi_cfg_unit   ( scsi_cfg_unit ),
    .scsi_cfg_id     ( scsi_cfg_id  ),
    .scsi_cfg_wp     ( scsi_cfg_wp  ),
    .keyboard_matrix_out ( keyboard_matrix_out ),
    .keyboard_matrix_in  ( gate_kbd_in  ),
    .joy0            ( gate_mouse   ),
    .joy1            ( gate_joy1    ),
    .jpad_a          ( jpad_a       ),
    .jpad_b          ( jpad_b       ),
    .jp_sel          ( jp_sel       ),
    .jp_wcnt         ( jp_wcnt      ),
    .cx(hdmi_cx), .cy(hdmi_cy),
    .hsync(hdmi_hs), .vsync(hdmi_vs), .de(hdmi_de),
    .vr(soc_r), .vg(soc_g), .vb(soc_b),   // BLI-24: through falcon_osd_hdmi
    .fb_we(fb_we), .fb_x(fb_x), .fb_d(fb_d), .fb_line(fb_line),
    .fb_on(fb_on), .fb_hdmi(fb_hdmi),
    .fb_vtop(fb_vtop), .fb_vbot(fb_vbot), .fb_vdbl(fb_vdbl), .fb_vquad(fb_vquad),
    .vbl(hdmi_vbl), .hbl(hdmi_hbl),
    .scan_underrun   ( scan_underrun ),
    .cpu_halted_n    ( cpu_halted_n ),
    .ym_sample       ( ym_sample    ),
    .ym_tog          ( ym_tog       ),
    .snd_l           ( snd_l        ),
    .snd_r           ( snd_r        ),
    .snd_tog         ( snd_tog      ),
    .floppy_step     ( floppy_step  ),   // BLI-70
    .dbg_mnt         ( sd_img_mounted[4] ),
    .dbg_mnt_size    ( sd_img_mounted[4] ? sd_img_size[31:0] : tos_img_size_r ),
    .dbg_hold        ( soc_reset ),
    .dbg_lock        ( {wd_status, lk_loss} ),   // S8d DEBUG
    .dbg_sticky      ( tos_mnt_sticky ),
    .loader_status   ( loader_status ),
    .dsp_probe       ( dsp_probe ),
    .nv_wr_tog       ( nv_wr_tog ),
    .nv_waddr        ( nv_waddr ),
    .nv_wdata        ( nv_wdata ),
    .nv_raddr        ( nv_raddr ),
    .nv_rdata        ( nv_rdata ),
    .nv_clr_tog      ( nv_clr_tog ),
    .nv_dirty        ( nv_dirty )
);
// sd7q (BLI-103): lean DSP freeze probe read by the helper console 'sdstate' (SD cmd 10, 12 bytes).
wire [18:0] dsp_probe; wire [95:0] dq_snap;
// f1s (FPU882): Hmmm DSP probe ring (dspq, sd7q-sd7s-g, BLI-103) removed; helper cmd 10 snapshot reads 0.
assign dq_snap = 96'h0;

// ----- helper SPI (AE350) + OSD XML + SD images (TOS ROM = index 4) -----
wire       mcu_sys_strobe, mcu_hid_strobe, mcu_osd_strobe, mcu_sdc_strobe, mcu_start;
wire [7:0] mcu_data_out, sys_data_out, sdc_data_out;
wire [7:0] hid_data_out;
wire [7:0] osd_data_out = 8'h55;
wire [7:0] int_ack;
wire       hid_int;
wire       sdc_int;
wire       sdc_iack = int_ack[3];
wire [1:0] system_leds;
wire       jtagsel_unused;
wire [23:0] ws2812_color;

mcu_spi mcu (
    .clk(clk32), .reset(por32),
    .spi_io_ss(spi_io_ss), .spi_io_clk(spi_io_clk),
    .spi_io_din(spi_io_din), .spi_io_dout(spi_io_dout),
    .mcu_sys_strobe(mcu_sys_strobe), .mcu_hid_strobe(mcu_hid_strobe),
    .mcu_osd_strobe(mcu_osd_strobe), .mcu_sdc_strobe(mcu_sdc_strobe),
    .mcu_start(mcu_start), .mcu_dout(mcu_data_out),
    .mcu_sys_din(sys_data_out), .mcu_hid_din(hid_data_out),
    .mcu_osd_din(osd_data_out), .mcu_sdc_din(sdc_data_out)
);

// BLI-24: the helper's OSD (F12 menu) on HDMI. The Falcon top had the OSD SPI target unconnected (osd_data_out
// = 8'h55, no st_helper_osd), so the helper drew its menu into nothing and swallowed the keys while it was "open".
wire system_drv_led;   // sysctrl option L: on-screen drive activity lights (1 = on, default)
falcon_osd_hdmi u_osd (
    .clk(clk32), .reset(por32),
    .data_in_strobe(mcu_osd_strobe), .data_in_start(mcu_start), .data_in(mcu_data_out),
    .drv_led_en(system_drv_led),
    .fdd_rd(fdc_sd_rd & ~tos_sd_rd & ~hd_own),
    .fdd_wr(fdc_sd_wr & ~tos_sd_rd & ~hd_own),
    .ide_rd(ide_own & (|ide_sd_rd)),
    .ide_wr(ide_own & (|ide_sd_wr)),
    .scsi_rd(scsi_own & (|scsi_sd_rd)),
    .scsi_wr(scsi_own & (|scsi_sd_wr)),
    .clk_pixel(clk_hdmi), .cx(hdmi_cx), .cy(hdmi_cy),
    .r_in(fbo_r), .g_in(fbo_g), .b_in(fbo_b),
    .r_out(hdmi_r), .g_out(hdmi_g), .b_out(hdmi_b)
);

sysctrl sysctrl (
    .clk(clk32), .reset(por32),
    .data_in_strobe(mcu_sys_strobe), .data_in_start(mcu_start),
    .data_in(mcu_data_out), .data_out(sys_data_out),
    .int_out_n(spi_intn),
    .int_in({ 4'b0000, sdc_int, 1'b0, hid_int, 1'b0 }),
    .int_ack(int_ack),
    .buttons({ 1'b0, s0_reset }),
    .leds(system_leds),
    .jtagsel(jtagsel_unused),
    .color(ws2812_color),
    .port_status(loader_status), .port_out_available(8'd0), .port_out_strobe(),
    .port_out_data(8'd0), .port_in_available(8'd0), .port_in_strobe(), .port_in_data(),
    .rtc(),
    .system_chipset(), .system_memory(system_ttram_h), .system_video(system_video_h), .system_reset(system_reset),
    .system_scanlines(), .system_volume(system_audio_h), .system_screen(),
    .system_floppy_wprot(system_floppy_wprot), .system_cubase_en(),
    .system_port_mouse(), .system_port_joy(), .system_tos_slot(), .system_fdd_snd(system_fdd_snd),
    .system_drv_led(system_drv_led),
    .system_aud_swap(system_aud_swap),
    .ide_id_we(ide_id_we), .ide_id_addr(ide_id_addr), .ide_id_d(ide_id_d), .ide_id_set(ide_id_set), .ide_swap(ide_swap),
    .scsi_cfg_we(scsi_cfg_we), .scsi_cfg_addr(scsi_cfg_addr), .scsi_cfg_d(scsi_cfg_d), .scsi_cfg_id_we(scsi_cfg_id_we),
    .scsi_cfg_unit(scsi_cfg_unit), .scsi_cfg_id(scsi_cfg_id), .scsi_cfg_wp(scsi_cfg_wp),
    .nv_dirty(nv_dirty), .nv_rdata(nv_rdata), .nv_raddr(nv_raddr),
    .nv_clr_tog(nv_clr_tog), .nv_wr_tog(nv_wr_tog), .nv_waddr(nv_waddr), .nv_wdata(nv_wdata)
);

wire hid_iack = int_ack[1];
`ifdef ST_HELPER_USB
wire [7:0] hid_data_out_hid;
wire [7:0] usb_data_out, usbh_data_out;
wire       usb_active, usbh_active;
assign hid_data_out = usbh_active ? usbh_data_out : usb_active ? usb_data_out : hid_data_out_hid;
// USB host, 2026-12-06: the usb1 port (H13/G13) is the new low/full-speed host engine
// (hdl/usbh, companion commands 0x41..0x43); the usb2 port (M15/M16) keeps the
// low-speed core (command 0x40, port 1).
st_helper_usb #(.PORT0(0)) st_helper_usb (
    .clk32(clk32), .reset(por32),
    .usb1_dp(), .usb1_dn(),
    .usb2_dp(usb2_dp), .usb2_dn(usb2_dn),
    .data_in_strobe(mcu_hid_strobe), .data_in_start(mcu_start),
    .data_in(mcu_data_out), .active(usb_active), .data_out(usb_data_out)
);
// 48 MHz for the engine: its own PLL (VCO 1200 MHz / 25) with a lock watchdog of its own
wire clk_usb48, usb48_lock, usb48_init_rst, por48;
gowin_pll_usb48 pll_usb48 (
    .clkin(clk), .init_clk(clk_g), .init_rst(usb48_init_rst),
    .clkout0(clk_usb48), .lock(usb48_lock)
);
// lock watchdog as pll_wdog.v does for the other PLLs: no lock for 50 ms restarts the PLL_INIT search
reg [21:0] usb48_wd_cnt = 22'd0;
reg [4:0]  usb48_wd_pulse = 5'd0;
reg [1:0]  usb48_lock_s = 2'b00;
reg        usb48_init_rst_r = 1'b0;
assign usb48_init_rst = usb48_init_rst_r;
always @(posedge clk_g) begin
    usb48_lock_s <= { usb48_lock_s[0], usb48_lock };
    if (usb48_wd_pulse != 5'd0) begin
        usb48_wd_pulse <= usb48_wd_pulse - 5'd1;
        usb48_init_rst_r <= (usb48_wd_pulse != 5'd1);
        usb48_wd_cnt <= 22'd0;
    end else if (usb48_lock_s[1]) begin
        usb48_wd_cnt <= 22'd0; usb48_init_rst_r <= 1'b0;
    end else if (usb48_wd_cnt == 22'd2500000) usb48_wd_pulse <= 5'd17;
    else usb48_wd_cnt <= usb48_wd_cnt + 22'd1;
end
reset_sync #(.STAGES(3)) u_por48_sync ( .clk(clk_usb48), .arst(por | ~usb48_lock), .rst(por48) );
st_helper_usbh st_helper_usbh (
    .clk32(clk32), .reset(por32), .clk48(clk_usb48), .rst48(por48),
    .usb_dp(usb1_dp), .usb_dn(usb1_dn),
    .data_in_strobe(mcu_hid_strobe), .data_in_start(mcu_start),
    .data_in(mcu_data_out), .active(usbh_active), .data_out(usbh_data_out)
);
`else
// no USB host: hid.v still answers the helper
`endif

// Enhanced joypad ports (Jaguar pads) from USB gamepads, plus remote test buttons.
// The helper sends each gamepad as a companion joystick report. hid.v keeps the classic
// byte (hid_joy) and now also the extra-button byte (hid_joy_extra).
// Companion joystick byte: bit0 Right, bit1 Left, bit2 Down, bit3 Up, bit4 A, bit5 B, bit6 X, bit7 Y.
// Extra byte, mapped pads: bit2 Back/Select, bit3 Start.
// Jaguar mapping: D-pad -> D-pad, A -> A, B -> B, X or Y -> C, Select/Back -> Option, Start -> Pause.
// Joystick 0 (first gamepad, also the IKBD joystick in port 1) drives pad A.
// Joystick 1 (second gamepad) drives pad B. The IKBD joystick is unchanged.
function [20:0] jag_map(input [7:0] j, input [7:0] x);
    jag_map = { 12'd0,
                x[3],                 // [8] Pause  <- Start
                x[2],                 // [7] Option <- Select/Back
                j[6] | j[7],          // [6] C      <- X / Y
                j[5],                 // [5] B
                j[4],                 // [4] A
                j[0],                 // [3] Right
                j[1],                 // [2] Left
                j[2],                 // [1] Down
                j[3] };               // [0] Up
endfunction
wire [20:0] usb_jag_a = jag_map(hid_joy[0], hid_joy_extra[0]);
wire [20:0] usb_jag_b = jag_map(hid_joy[1], hid_joy_extra[1]);
reg  [20:0] usb_jag_a_r, usb_jag_b_r;
always @(posedge clk32) begin
    usb_jag_a_r <= usb_jag_a;
    usb_jag_b_r <= usb_jag_b;
end
wire [20:0] jp_virt;
assign jpad_a = usb_jag_a_r | jp_virt;
assign jpad_b = usb_jag_b_r;
falcon_jpad_ctl u_jpad_ctl (
    .clk(clk32), .reset(por32), .rxd(bl616_jtagsel), .helper_tx(ae350_uart_tx),
    .usb_pad(usb_jag_a_r), .sel_in(jp_sel), .wcnt_in(jp_wcnt),
    .vpad(jp_virt), .own(jp_own), .tx(jp_tx));

hid hid (
    .clk(clk32), .reset(por32),
    .data_in_strobe(mcu_hid_strobe), .data_in_start(mcu_start),
    .data_in(mcu_data_out),
`ifdef ST_HELPER_USB
    .data_out(hid_data_out_hid),
`else
    .data_out(hid_data_out),
`endif
    .db9_port(6'd0),
    .irq(hid_int), .iack(hid_iack),
    .mouse(hid_mouse), .keyboard(keyboard), .joystick(hid_joy), .joystick_extra(hid_joy_extra)
);

// Image 4 = TOS ROM (read-only); image 0 = floppy A:. TOS wins if both request.
wire        sd_tos_busy = tos_sd_rd;
// SD1: same SD hardening as the ST core (ST_SD_WRITE_FIX + ST_SD_HARDEN, see hdl/misc/sd_rw.v):
// wait for DAT0 idle before CMD17/CMD24, bounded CMD24 retries, 1 s write-busy wait, data-response
// token check, card re-init + retry, give-up completes the request and raises sd_err (-> FDC CRC error).
// DEBUG_LOG: SD write ring + sd_rw state/counters for console sdrw / sdwlog / sdstate (SDC commands 9..11).
// margin-clean: built only with `define SD_WRITE_DEBUG (FALCON_SD_WRITE_DEBUG=1 for build_falcon.tcl); off by default.
// The write-failure flag (sd_err) and the WRITE_FIX/HARDEN retry logic are not part of the log and are always built.
// Without it commands 9..11 answer 0x00 bytes (sd_card.v), so those console commands print zeros and nothing hangs.
`ifdef SD_WRITE_DEBUG
localparam SD_DEBUG_LOG = 1;
`else
localparam SD_DEBUG_LOG = 0;
`endif
sd_card #(.CLK_DIV(3'd0), .WRITE_FIX(1), .HARDEN(1), .DEBUG_LOG(SD_DEBUG_LOG)) sd_card (
    .rstn(!por32), .clk(clk32),
    .sdclk(sd_clk), .sdcmd(sd_cmd), .sddat(sd_dat),
    .data_strobe(mcu_sdc_strobe), .data_start(mcu_start),
    .data_in(mcu_data_out), .data_out(sdc_data_out),
    .image_size(sd_img_size), .image_mounted(sd_img_mounted),
    .irq(sdc_int), .iack(sdc_iack),
    // slots: 0 floppy A, 1 SCSI unit 3, 2/3 IDE, 4 TOS, 5/6/7 SCSI units 0/1/2, 8/9/10 SCSI units 4/5/6
    .rstart({ 5'b00000, {3{scsi_own}} & scsi_sd_rd[6:4],
              scsi_own & scsi_sd_rd[2], scsi_own & scsi_sd_rd[1], scsi_own & scsi_sd_rd[0], tos_sd_rd & ~hd_own,
              ide_own & ide_sd_rd[1], ide_own & ide_sd_rd[0], scsi_own & scsi_sd_rd[3], fdc_sd_rd & ~sd_tos_busy & ~hd_own }),
    .wstart({ 5'b00000, {3{scsi_own}} & scsi_sd_wr[6:4],
              scsi_own & scsi_sd_wr[2], scsi_own & scsi_sd_wr[1], scsi_own & scsi_sd_wr[0], 1'b0,
              ide_own & ide_sd_wr[1], ide_own & ide_sd_wr[0], scsi_own & scsi_sd_wr[3], fdc_sd_wr & ~sd_tos_busy & ~hd_own }),
    .rsector(ide_own ? ide_sd_lba : scsi_own ? scsi_sd_lba : sd_tos_busy ? tos_sd_lba : fdc_sd_lba),
    .idx_dbg(240'd0),
    .dq_snap(dq_snap),
    .rsrc(),
    .rbusy(sd_busy), .sd_err(sd_err), .rdone(sd_done),
    .inbyte(sd_wr_data),
    .outen(sd_rd_byte_strobe), .outaddr(sd_byte_index), .outbyte(sd_rd_data)
);

// ==================================================================
// ========================= clock generation =======================
// ==================================================================

/*
Input clock: 50 Mhz
pf: 800.0 Mhz (IDIV 1, MDIV 16, ODIV 5/25/25/8/8)
Output0:
  Freq: 160.0 Mhz
  Phase: 0.0°
Output1:
  Freq: 32.0 Mhz
  Phase: 0.0°
Output2:
  Freq: 32.0 Mhz
  Phase: 338.4° (nearest step to 337.5° with ODIV 25)
Output3:
  Freq: 100.0 Mhz
  Phase: 0.0°
Output4:
  Freq: 100.0 Mhz
  Phase: 22.5°
*/
 
wire	   clk_sd;       // SDR-1: pll_160m clkout0: 80 MHz SDRAM controller clock (VCO 800 / 10)
wire	   clk_pixel;    // pll_160m clkout1: 32 MHz == clk32. NOT the 25.2 MHz HDMI clock.
wire	   clk_cpu030;   // 16 MHz 68030 clock, phase-locked to clk32
wire	   clk_cpu030_n; // clk_cpu030 at 180 degrees (WF68K30L falling-edge registers)
`ifndef DIAG_OVERLAY
always @(posedge clk_cpu030) begin led_halt_q0 <= ~leds_int_n[1]; led_halt_q1 <= led_halt_q0; end   // LED: see leds_n
`endif
wire	   clk_hdmi;     // 25.2 MHz, CLKDIV/5 of gowin_pll_hdmi (scanout + hdmi_640)
wire	   clk_hdmi_x5;  // 126 MHz TMDS clock
wire	   hdmi_pll_lock;
pll_160m pll_hdmi (
               .clkout0(clk_sd),             // 80 MHz, SDRAM controller (falcon_sdram_fast)
               .clkout1(clk_pixel),          // 32 MHz
               .clkout2(O_sdram_clk),        // 80 MHz, 306 deg (-1.875 ns): SDRAM pad clock
               .clkout3(flash_clk),          // 100 MHz
`ifdef AE350_SERIAL
               .clkout4(mspi_clk_pll),       // 100 MHz, shifted by 22,5°
`elsif ST_HELPER
               .clkout4(mspi_clk_pll),       // 100 MHz, 22,5°: to the SCK pad mux
`else
               .clkout4(mspi_clk),           // 100 MHz, shifted by 22,5°
`endif
               .clkout5(clk_cpu030),         // 16 MHz, WF68K30L CPU clock
               .clkout6(clk_cpu030_n),       // 16 MHz, 180 deg: WF68K30L falling-edge registers
               .lock(pll_lock),
               .clkin(clk),
               .init_clk(clk_g),
               .init_rst(wd_init_rst[0])   // [F69]
	       );

assign clk32 = clk_pixel;   // the 32 Mhz system clock is the pixel clock

// ------------------------- DIAG status collection -------------------------
wire [19:0] diag_now, diag_ever;
wire        diag_vs_blink, diag_hs_blink, diag_fb_we;
wire [15:0] diag_word;
wire [191:0] diag_rows;
`ifdef DIAG_OVERLAY
diag_collect diag_collect (
    .clk            ( clk32               ),
    .st_hs_n        ( st_video_hs_n       ),
    .st_vs_n        ( st_video_vs_n       ),
    .st_de          ( st_video_de         ),
    .st_rgb         ( { st_video_r, st_video_g, st_video_b } ),
    .cpu_as_n       ( diag_flags[6]       ),
    .cpu_halted_n   ( diag_flags[7]       ),
    .rom_n          ( diag_flags[5]       ),
    .rom_idx        ( diag_rom_idx        ),
    .rom_data       ( diag_rom_data       ),
    .c030_run_async ( diag_030[0]         ),
    .c030_req       ( diag_030[1]         ),
    .c030_rom_fetch ( rom_fetch           ),
    .c030_dsack     ( diag_030[2]         ),
    .c030_berr      ( diag_030[3]         ),
    .st_resb        ( diag_flags[4]       ),
    .ram_ready      ( diag_flags[3]       ),
    .sd_ready       ( diag_flags[1]       ),
    .mcu_reset      ( diag_flags[0]       ),
    .mcu_ss_async   ( spi_io_ss           ),
    .pll_lock_async ( pll_lock            ),
    .fb_we          ( diag_fb_we          ),
    .now            ( diag_now            ),
    .ever           ( diag_ever           ),
    .vs_blink       ( diag_vs_blink       ),
    .hs_blink       ( diag_hs_blink       ),
    .rom_word0      ( diag_word           ),
    .led_030        ( diag_led_030        )
);
localparam DIAG_EN = 1;
localparam DIAG_ST = `DIAG_FB_SELFTEST;
// diag030c bit-bar rows (MSB = leftmost bar), see diag_overlay.v:
//   a: first BERR address A31:0
//   b: {got, FC2:0, RW, SIZE1:0, bad_space, $FF8201 byte, $FF8203 byte,
//       wr_hi, wr_mid, 6 unused}
//   c: A31:0 of the last bus cycle started by the 030
//   d: last-start FC/RW/SIZE, in-progress/hung, termination, IACK, CPU pins
//   e: bridge 68000-side state
//   f: {bus cycles started mod 256, live last program fetch A23:0}
`ifdef DIAG_PMMU
// [F76] PMMU overlay (cpu030_st_bridge.v DIAG_PMMU): rows a-e = PMMU page (TC/CRP/SRP or TT0/TT1/FAULT/PC/MMUSR+SSW),
// row f top byte = last exception vector.
assign diag_rows = { diag_trace, 24'd0 };
`else
assign diag_rows = { diag_trace[159:128],
                     diag_trace[167:160], diag_vbase[15:0], diag_vbase[23:16],
                     diag_trace[127:0] };
`endif
`else
assign diag_rows = 192'd0;
assign diag_now = 20'd0;  assign diag_ever = 20'd0;  assign diag_word = 16'd0;
assign diag_vs_blink = 1'b0;  assign diag_hs_blink = 1'b0;
localparam DIAG_EN = 0;
localparam DIAG_ST = 0;
`endif

// HDMI 640x480@60 (CEA VIC 1) from falcon_scanout, not the ST frame buffer.
// Own PLL: 50 MHz -> 126 MHz -> CLKDIV/5 = 25.2 MHz. pll_160m's clk_pixel is 32 MHz.
gowin_pll_hdmi pll_hdmi640 (
    .clkin    ( clk      ),
    .init_clk ( clk_g    ),
    .clkout0  ( clk_hdmi_x5 ),
    .lock     ( hdmi_pll_lock )
);

CLKDIV #(.DIV_MODE("5")) clkdiv_hdmi640 (
    .HCLKIN ( clk_hdmi_x5 ),
    .RESETN ( 1'b1        ),
    .CALIB  ( 1'b0        ),
    .CLKOUT ( clk_hdmi    )
);

reg [1:0] hdmi_lock_sync = 2'b00;
reg [7:0] hdmi_rst_cnt   = 8'd0;
always @(posedge clk_hdmi) begin
    hdmi_lock_sync <= { hdmi_lock_sync[0], hdmi_pll_lock };
    if (!hdmi_lock_sync[1])
        hdmi_rst_cnt <= 8'd0;
    else if (hdmi_rst_cnt != 8'hff)
        hdmi_rst_cnt <= hdmi_rst_cnt + 8'd1;
end
wire hdmi_pix_rst = (hdmi_rst_cnt != 8'hff);

// 48 kHz HDMI audio clock: 25.2 MHz / 525. BLI-35: carries the YM when Sound output = HDMI.
// Named hdmi_* so it does not collide with the I2S clk_audio / aclk_cnt above.
reg [9:0] hdmi_aclk_cnt  = 10'd0;
reg       hdmi_clk_audio = 1'b0;
always @(posedge clk_hdmi) begin
    if (hdmi_aclk_cnt == 10'd524) hdmi_aclk_cnt <= 10'd0;
    else                          hdmi_aclk_cnt <= hdmi_aclk_cnt + 10'd1;
    hdmi_clk_audio <= (hdmi_aclk_cnt < 10'd262);
end
// BLI-35: Sound output switch and YM sample into the HDMI domain (asynchronous clock groups).
// hdmi_audio_en: option A bit 0 (clk32 flop, changes only on a helper write), 2-flop synchronised;
// hdmi_640 applies it at the start of a frame. The YM sample is held 256 clk_cpu030 (16 us) after
// each ym_tog change, so it is captured 3 flops (about 120 ns) after the synchronised toggle.
reg  [1:0]  hdmi_aen_sync = 2'b00;
reg  [2:0]  hdmi_ymt_sync = 3'b000;
// DMA1: the sample is now the Falcon DAC mix from falcon_dmasnd (DMA sound + PSG through the crossbar),
// stereo, clk32 domain, held 512 clk32 (16 us) after each snd_tog change; same 3-flop capture.
// HDMI audio handoff (3 Dec 2026): hdmi_snd_l/r feed packet_picker, which samples them on the RISING edge of
// hdmi_clk_audio, a fabric clock made by a clk_hdmi flop (not a constrained generated clock). Before,
// hdmi_snd_l/r changed on whatever clk_hdmi edge the synchronised snd_tog fired, so about one sample update
// in 525 landed on the very clk_hdmi edge that also launches the hdmi_clk_audio rise: an unanalysed race
// whose outcome depends only on placement. Some bits came from the old sample and some from the new one:
// single-sample spikes, L and R independently. Now the new sample is held in hdmi_snd_n* and copied to
// hdmi_snd_l/r only at hdmi_aclk_cnt == 262, the clk_audio FALLING edge, 262 clk_hdmi (10.4 us) away from
// either rise.
reg  [15:0] hdmi_snd_l = 16'd0, hdmi_snd_r = 16'd0;
reg  [15:0] hdmi_snd_nl = 16'd0, hdmi_snd_nr = 16'd0;
always @(posedge clk_hdmi) begin
    hdmi_aen_sync <= { hdmi_aen_sync[0], system_audio_h[0] };
    hdmi_ymt_sync <= { hdmi_ymt_sync[1:0], snd_tog };
    if (hdmi_ymt_sync[2] ^ hdmi_ymt_sync[1]) begin hdmi_snd_nl <= snd_l; hdmi_snd_nr <= snd_r; end
    if (hdmi_aclk_cnt == 10'd262) begin hdmi_snd_l <= hdmi_snd_nl; hdmi_snd_r <= hdmi_snd_nr; end
end
wire hdmi_audio_en = hdmi_aen_sync[1];
wire [15:0] hdmi_audio [1:0];
// BLI-70: floppy head-step click (option "E", floppy_click.v) added to both channels with saturation.
// fdd_click is 0 while the option is off, so hdmi_audio is then bit-identical to the old value.
wire        floppy_step;        // clk32, fdc1772 step pulse (1 ms per head step)
wire        system_fdd_snd;     // clk32, sysctrl option E
wire signed [15:0] fdd_click;
floppy_click u_floppy_click (
    .clk_hdmi    ( clk_hdmi ),
    .sample_tick ( hdmi_aclk_cnt == 10'd262 ),
    .step        ( floppy_step ),
    .enable      ( system_fdd_snd ),
    .click       ( fdd_click )
);
wire signed [15:0] fdd_mix_l, fdd_mix_r;
floppy_click_mix u_fdd_mix_l ( .audio(hdmi_snd_l), .click(fdd_click), .mixed(fdd_mix_l) );
floppy_click_mix u_fdd_mix_r ( .audio(hdmi_snd_r), .click(fdd_click), .mixed(fdd_mix_r) );
assign hdmi_audio[0] = hdmi_audio_en ? fdd_mix_l : 16'h0000;   // left
assign hdmi_audio[1] = hdmi_audio_en ? fdd_mix_r : 16'h0000;   // right

wire [2:0] tmds;
wire       tmds_clock;
hdmi_640 #(
    .DVI_OUTPUT(0),   // BLI-35: run-time switch below (audio_en = 0 is the old DVI_OUTPUT(1) stream)
    .AUDIO_RATE(48000), .AUDIO_BIT_WIDTH(16),
    .VENDOR_NAME( { "MiSTle", 16'd0} ),
    .PRODUCT_DESCRIPTION( {"Falcon030 v1  ", 16'd0} )
) u_hdmi (
    .clk_pixel_x5      ( clk_hdmi_x5  ),
    .clk_pixel         ( clk_hdmi     ),
    .clk_audio         ( hdmi_clk_audio ),
    .reset             ( hdmi_pix_rst ),
    .cx                ( hdmi_cx      ),
    .cy                ( hdmi_cy      ),
    .hsync             ( hdmi_hs      ),
    .vsync             ( hdmi_vs      ),
    .rgb               ( { hdmi_r, hdmi_g, hdmi_b } ),
    .audio_sample_word ( hdmi_audio   ),
    .audio_en          ( hdmi_audio_en ),
    .tmds              ( tmds         ),
    .tmds_clock        ( tmds_clock   )
);

ELVDS_OBUF tmds_bufds [3:0] (
    .I  ( { tmds_clock, tmds }     ),
    .O  ( { tmds_clk_p, tmds_d_p } ),
    .OB ( { tmds_clk_n, tmds_d_n } )
);

`ifndef DIAG_HEARTBEAT
assign diag_go = 1'b0;   // [F77] no dump without the heartbeat's U15 arbitration
`endif
`ifdef DIAG_HEARTBEAT
// [F72] instance here, after diag_flags/por32/sth_ae_run are declared
cpu_heartbeat u_cpu_heartbeat ( .clk(clk32), .rst(por32 | ~sth_ae_run), .ae_tx(ae350_uart_tx),
    .flags(diag_flags), .c030(diag_030), .rom_idx(diag_rom_idx), .rom_data(diag_rom_data), .trace(diag_trace), .ext_busy(diag_dump[1]), .go_ext(diag_go), .own(hb_own), .tx(hb_tx) );
`endif

endmodule

// To match emacs with gw_ide default
// Local Variables:
// tab-width: 4
// End:

