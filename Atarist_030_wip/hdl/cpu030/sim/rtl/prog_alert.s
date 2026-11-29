| TOS 4.04 form_alert parser ($E22672/$E22790, copied to $FC1000) on "[1][Line one|Line two|Three][ OK |Cancel]".
| Objects 2..9 text buffers at $5050+.. ; objects 10/11 ob_spec $00FF1100 (as the next tree in ROM). Counts at $5000..$5009.
        .text
        .org 0
        .long 0x00008000
        .long 0x00fc0008
        lea 0x6000,a4
        move.w #12*24/2-1,d1
        move.l a4,a0
1:      clr.w (a0)+
        dbf d1,1b
        moveq #2,d1
2:      move.w d1,d0
        muls.w #24,d0
        move.w d1,d2
        muls.w #0x18,d2
        add.l #0x5020,d2
        move.l d2,(12,a4,d0.l)
        addq.w #1,d1
        cmp.w #10,d1
        blt 2b
        move.l #0x00ff1100,(12+240,a4)
        move.l #0x00ff1100,(12+264,a4)
        lea 0x6800,a1
        lea str(pc),a0
3:      move.b (a0)+,(a1)+
        bne 3b
        pea 0x5008
        pea 0x5006
        pea 0x5004
        pea 0x5002
        pea 0x5000
        pea 0x6800
        pea 0x6000
        jsr 0xfc1000+(0xe22790-0xe22672)
        lea 28(sp),sp
        move.l #0x600dc0de,0x3300
4:      bra 4b
str:    .asciz "[1][Line one|Line two|Three][ OK |Cancel]"
        .even
