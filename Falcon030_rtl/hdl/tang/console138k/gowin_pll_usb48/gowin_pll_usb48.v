// gowin_pll_usb48.v - 48 MHz for the USB host engine (hdl/usbh): 50 MHz in,
// VCO 1200 MHz (MDIV 24), CLKOUT0 = VCO / 25. The USB host needs a bit time of
// exactly 4 (full speed) or 32 (low speed) clocks, and no output of the other
// PLLs (VCO 800 MHz) divides to 48 MHz.
// Same structure as gowin_pll_ae350.v: the PLL with Gowin's PLL_INIT (ICP / LPF
// search), init_rst and lock for a pll_wdog.v. gowin_pll_usb48_mod.v is the
// Hybrid030 gowin_pll_usb_mod.v (12 MHz, VCO 900) with MDIV 24 and ODIV0 25.
module gowin_pll_usb48(
    clkin,
    init_clk,
    init_rst,
    clkout0,
    lock
);

input clkin;
input init_clk;
input init_rst;
output clkout0;
output lock;
wire [5:0] icpsel;
wire [2:0] lpfres;
wire pll_lock;
wire pll_rst;

    gowin_pll_usb48_MOD u_pll(
        .clkout0(clkout0),
        .lock(pll_lock),
        .clkin(clkin),
        .reset(pll_rst),
        .icpsel(icpsel),
        .lpfres(lpfres),
        .lpfcap(2'b00)
    );

    PLL_INIT u_pll_init(
        .CLKIN(init_clk),
        .I_RST(init_rst),
        .O_RST(pll_rst),
        .PLLLOCK(pll_lock),
        .O_LOCK(lock),
        .ICPSEL(icpsel),
        .LPFRES(lpfres)
    );
    defparam u_pll_init.CLK_PERIOD = 20;
    defparam u_pll_init.MULTI_FAC = 24;

endmodule
