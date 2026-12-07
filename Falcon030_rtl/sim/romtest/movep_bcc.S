| MOVEP next to Bcc / DBcc: MOVEP memory to register stores its displacement when it leaves START_OP (STORE_DISPL).
| MOVEP in both directions and sizes, straight after a taken / not taken Bcc.B, after a compare (ALU busy, CCR
| forwarded), inside DBcc loops, as a branch target, and with the address register written just before (AR_IN_USE).
| Results go to $2000.., so a bus trace shows them:
|   romtest/run.sh romtest/movep_bcc.S /tmp/mvp ; grep "W A=0000[23]" /tmp/mvp/run.log
| The whole run.log (every bus cycle with its clock) must be the same for two CPU versions that claim equal cycles.
    .text
    .org 0
    .long 0x00010000
    .long 0x00E00010
    .org 0x10
    move.l  #1,0x400.w
    lea     0x2000.w,%a0
    lea     0x3000.w,%a1
    move.l  #0x11223344,(%a1)
    move.l  #0x55667788,4(%a1)
    move.l  #0x99AABBCC,8(%a1)
    move.l  #0xDDEEFF01,12(%a1)
| plain, both directions and sizes
    movep.w 0(%a1),%d0
    move.l  %d0,(%a0)+
    movep.l 1(%a1),%d1
    move.l  %d1,(%a0)+
    move.l  #0xCAFEBABE,%d2
    movep.l %d2,16(%a1)
    movep.w %d2,25(%a1)
    move.l  16(%a1),(%a0)+
    move.l  20(%a1),(%a0)+
    move.l  24(%a1),(%a0)+
| address register written just before (AR_IN_USE)
    lea     0x3004.w,%a2
    movep.l 0(%a2),%d3
    move.l  %d3,(%a0)+
    addq.l  #2,%a2
    movep.w 1(%a2),%d3
    move.l  %d3,(%a0)+
    movea.l %a1,%a3
    movep.l %d3,32(%a3)
    move.l  32(%a1),(%a0)+
    move.l  36(%a1),(%a0)+
| straight after a compare and a Bcc.B, taken and not taken, every condition pair
    .macro  BM cc, v
    moveq   #\v,%d4
    cmp.w   #5,%d4
    b\cc\().s 1f
    movep.w 2(%a1),%d5
    move.l  %d5,(%a0)+
1:  movep.l 3(%a1),%d6
    move.l  %d6,(%a0)+
    subq.l  #1,%d4
    b\cc\().s 2f
    movep.l %d4,40(%a1)
2:  movep.w 4(%a1),%d7
    move.l  %d7,(%a0)+
    .endm
    BM      eq, 5
    BM      ne, 5
    BM      eq, 6
    BM      ne, 6
    BM      hi, 9
    BM      ls, 9
    BM      ge, 1
    BM      lt, 1
    BM      pl, 5
    BM      mi, 5
    BM      cc, 2
    BM      cs, 2
    move.l  40(%a1),(%a0)+
    move.l  44(%a1),(%a0)+
| inside DBcc loops, MOVEP first and last in the body, counter and data in turn
    moveq   #6,%d0
    lea     0x3000.w,%a2
3:  movep.w 0(%a2),%d1
    add.l   %d1,%d2
    addq.l  #1,%a2
    dbf     %d0,3b
    move.l  %d2,(%a0)+
    moveq   #6,%d0
    lea     0x3040.w,%a2
4:  rol.l   #5,%d2
    movep.l %d2,0(%a2)
    dbf     %d0,4b
    move.l  0x3040.w,(%a0)+
    move.l  0x3044.w,(%a0)+
    moveq   #4,%d0
5:  movep.l 1(%a1),%d3
    cmp.l   #0x22446688,%d3
    dbeq    %d0,5b
    move.l  %d0,(%a0)+
    move.l  %d3,(%a0)+
| MOVEP as the target of a taken DBcc and of BRA
    moveq   #2,%d0
    bra.s   7f
6:  movep.w %d0,50(%a1)
    addq.l  #4,%a1
7:  movep.l 0(%a1),%d5
    add.l   %d5,%d6
    dbf     %d0,6b
    move.l  %d6,(%a0)+
    move.l  0x3030.w,(%a0)+
    move.l  0x3034.w,(%a0)+
    move.l  0x3038.w,(%a0)+
    move.l  #2,0x404.w
9:  bra.s   9b
