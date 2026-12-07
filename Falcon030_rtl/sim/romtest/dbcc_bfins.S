| DBcc next to BFINS: the early taken DBcc (F161: DR_DNZ / DR_DEC) and the BFINS pattern both use data register
| read port 2. DBcc on every data register (taken, expiring at once, counter written just before, cc true),
| BFINS to a register and to memory with offset / width / pattern in registers (also the loop counter), and
| BFINS straight before and after a DBcc. Results go to $2000.., so a bus trace shows them:
|   romtest/run.sh romtest/dbcc_bfins.S /tmp/dbf ; grep "W A=0000[23]" /tmp/dbf/run.log
| The whole run.log (every bus cycle with its clock) must be the same for two CPU versions that claim equal cycles.
    .text
    .org 0
    .long 0x00010000
    .long 0x00E00010
    .org 0x10
    move.l  #1,0x400.w
    lea     0x2000.w,%a0
    lea     0x3000.w,%a1
    moveq   #0,%d7
    .macro  LOOPR r
    moveq   #5,\r
1:  addq.l  #1,%d6
    dbf     \r,1b
    move.l  \r,(%a0)+
    move.l  #0x00030000,\r      | low word 0: expires at once
1:  addq.l  #1,%d6
    dbf     \r,1b
    move.l  \r,(%a0)+
    moveq   #8,\r
1:  subq.w  #2,\r               | counter written right before the DBcc
    dbf     \r,1b
    move.l  \r,(%a0)+
    moveq   #9,\r
1:  cmp.w   #4,\r
    dbeq    \r,1b               | cc true ends it
    move.l  \r,(%a0)+
    .endm
    LOOPR   %d0
    LOOPR   %d1
    LOOPR   %d2
    LOOPR   %d3
    LOOPR   %d4
    LOOPR   %d5
    LOOPR   %d7
    move.l  %d6,(%a0)+
| BFINS to a register, offset and width in registers, inside a DBcc loop
    move.l  #0x12345678,%d1
    moveq   #0,%d2
    moveq   #7,%d3
    moveq   #4,%d4
    moveq   #12,%d5
2:  bfins   %d1,%d2{%d4:%d5}
    rol.l   #3,%d1
    addq.l  #5,%d4
    dbf     %d3,2b
    move.l  %d2,(%a0)+
    move.l  %d3,(%a0)+
| pattern register = the loop counter, immediate offset/width
    moveq   #0,%d2
    moveq   #11,%d3
2:  bfins   %d3,%d2{#8:#8}
    ror.l   #4,%d2
    dbf     %d3,2b
    move.l  %d2,(%a0)+
| width register = the loop counter, pattern in another register
    moveq   #-1,%d2
    move.l  #0x0F0F3355,%d1
    moveq   #20,%d3
2:  bfins   %d1,%d2{#3:%d3}
    move.l  %d2,(%a0)+
    dbf     %d3,2b
| BFINS to memory, all forms, in loops; a field that spans five bytes
    clr.l   (%a1)
    clr.l   4(%a1)
    clr.l   8(%a1)
    moveq   #6,%d3
    moveq   #3,%d4
    moveq   #0,%d5              | width 0 = 32
    move.l  #0xA5C3F00F,%d1
2:  bfins   %d1,(%a1){%d4:%d5}
    bfins   %d3,6(%a1){#5:#9}
    bfins   %d1,4(%a1,%d3.w){%d3:#17}
    addq.l  #7,%d4
    rol.l   #5,%d1
    dbf     %d3,2b
    move.l  (%a1),(%a0)+
    move.l  4(%a1),(%a0)+
    move.l  8(%a1),(%a0)+
    move.l  12(%a1),(%a0)+
| DBcc straight after BFINS on every register as counter, BFINS straight after a taken DBcc
    .macro  MIX r
    moveq   #3,\r
1:  bfins   %d1,%d2{#1:#30}
    dbf     \r,1b
    bfins   \r,%d2{#0:#16}
    move.l  %d2,(%a0)+
    .endm
    MIX     %d0
    MIX     %d3
    MIX     %d4
    MIX     %d5
    MIX     %d6
    MIX     %d7
    move.l  #2,0x404.w
9:  bra.s   9b
