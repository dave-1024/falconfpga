// dsp56_u44.v - Falcon U44 GAL20V8 (Atari C014386) equations. PRIVATE.
// From board/U44_C014386.lcr (read out by Lyndon Amsdon, supplied by David). Pure gating, no clock.
`default_nettype none
module dsp56_u44 (
    input  wire [23:6] a,          // 68030 address (A23-A20, A15-A6 used)
    input  wire        dspds,      // data strobe qualifier (active high as in the LCR)
    input  wire        ieomfp,     // MFP IEO (daisy chain out)
    input  wire        iack_n,     // level-6 interrupt acknowledge, active low
    input  wire        mfpint_n,   // MFP interrupt, active low
    output wire        axdsp,      // address matches $FFA200-$FFA23F (with A19-A16 undecoded)
    output wire        dspcs_n,
    output wire        dsk0_n,     // 8-bit DSACK0
    output wire        hack_n
);
    wire adr = a[23] & a[22] & a[21] & a[20] & a[15] & ~a[14] & a[13] & ~a[12] & ~a[11] & ~a[10] & a[9] & ~a[8] & ~a[7] & ~a[6];
    wire hack = ~mfpint_n & ~iack_n & ieomfp;
    assign axdsp   = adr;
    assign dspcs_n = ~(adr & dspds);
    assign dsk0_n  = ~((adr & dspds) | hack);
    assign hack_n  = ~hack;
endmodule
`default_nettype wire
