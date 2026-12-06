// dsp56_phase.v - T-phase tracker. PRIVATE. (BLI-58 first attempt)
// clk_dsp = EXTAL (32 MHz). EXTAL high in T0/T2, low in T1/T3 (UM Fig. 9-7 p. 9-8):
// rising edges start T0, T2 and the rising TW phases; falling edges start T1, falling TWs and T3.
// One wait state = two TW phases (UM Sec. 9.2, Fig. 9-8). rcnt counts rising edges inside the Icyc:
//   rcnt 0 = T0, 1 = T2, 2..W+1 = TW(rise).  Falling edge after rcnt==0 is T1, after rcnt==W+1 is T3.
`default_nettype none
module dsp56_phase (
    input  wire       clk_dsp,
    input  wire       reset_n,
    input  wire [3:0] cur_w,        // wait states of the current Icyc (BCR field / 0)
    output reg  [4:0] rcnt,
    output wire       icyc_last     // next rising edge starts T0
);
    assign icyc_last = (rcnt == {1'b0, cur_w} + 5'd1);
    always @(posedge clk_dsp) begin
        if (!reset_n) rcnt <= 5'd0;
        else if (icyc_last) rcnt <= 5'd0;
        else rcnt <= rcnt + 5'd1;
    end
endmodule
`default_nettype wire
