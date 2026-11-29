| [AX1] An index written by movea.w right after a memory load of the base (TOS $E226F2..$E226F8). Expect 34 34 34 35 35 35 34.
        .text
        .org 0
        .long 0x00008000
        .long 0x00fc0008
        lea 0x6800,a1
        lea str(pc),a0
3:      move.b (a0)+,(a1)+
        bne 3b
        lea -64(sp),sp
        link a6,#-6
        move.l #0x6800,12(a6)
        lea 0x5000,a5
        moveq #3,d6
        addw #1,d6
        moveal 12(a6),a0
        moveaw d6,a1
        moveb (0,a0,a1.l),d0
        move.b d0,(a5)+
        moveq #3,d6
        lea 0x6800,a0
        addw #1,d6
        moveaw d6,a1
        moveb (0,a0,a1.l),d0
        move.b d0,(a5)+
        moveq #3,d6
        addw #1,d6
        moveaw d6,a1
        nop
        moveb (0,a0,a1.l),d0
        move.b d0,(a5)+
        moveq #5,d6
        movea.l d6,a1
        moveb (0,a0,a1.l),d0
        move.b d0,(a5)+
        moveq #5,d6
        moveaw d6,a1
        moveb (0,a0,a1.w),d0
        move.b d0,(a5)+
        lea 0x6806,a1
        moveaw d6,a1
        move.b (0x6800,a1),d0
        move.b d0,(a5)+
        moveq #3,d6
        addw #1,d6
        moveb (0,a0,d6.w),d0
        move.b d0,(a5)+
        unlk a6
        move.l #0x600dc0de,0x3300
4:      bra 4b
str:    .asciz "0123456789"
        .even
