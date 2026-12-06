| joytest.s - JOYTEST.TOS: shows what the keyboard processor (IKBD) reports for the two
| joystick ports, to check a USB pad that the helper presents as the joystick in port 1.
|
| It takes the IKBD joystick vector (XBIOS Kbdvbase, joyvec), switches joystick event
| reporting on (IKBD command $14) and prints a line for every packet: the state of port 1
| and port 0 as U D L R F (up, down, left, right, fire; "-" = not active) and the three raw
| bytes of the packet. Any key ends it and gives the vector back.
|
| Command $14 also turns the mouse off (port 0 is then reported as a joystick), as on a
| real ST: at the end the program sends $08, relative mouse reporting, to turn it on again.
| (The first version did not, and left the Falcon without a mouse until a reset.)
|
| Position independent, no relocation: build.sh puts a GEMDOS header in front of the text.
| GNU as syntax (m68k-elf-as).
        .text
        .globl  _start
_start:
        lea     banner(%pc),%a0
        bsr     puts

        move.w  #34,-(%sp)              | Kbdvbase
        trap    #14
        addq.l  #2,%sp
        move.l  %d0,%a3                 | table of IKBD vectors
        lea     oldjoy(%pc),%a0
        move.l  24(%a3),(%a0)           | joyvec
        lea     joyh(%pc),%a0
        move.l  %a0,24(%a3)

        pea     cmd14(%pc)              | Ikbdws: joystick event reporting
        move.w  #0,-(%sp)               | one byte
        move.w  #25,-(%sp)
        trap    #14
        addq.l  #8,%sp

loop:   lea     flag(%pc),%a0
        tst.b   (%a0)
        beq.s   nonew
        clr.b   (%a0)
        bsr     show
nonew:  move.w  #0x0B,-(%sp)            | Cconis: a key?
        trap    #1
        addq.l  #2,%sp
        tst.w   %d0
        beq.s   loop
        move.w  #8,-(%sp)               | Cnecin: take it
        trap    #1
        addq.l  #2,%sp

        lea     oldjoy(%pc),%a0
        move.l  (%a0),24(%a3)
        pea     cmd08(%pc)              | Ikbdws: relative mouse reporting, the mouse is back
        move.w  #0,-(%sp)
        move.w  #25,-(%sp)
        trap    #14
        addq.l  #8,%sp
        clr.w   -(%sp)                  | Pterm0
        trap    #1

| IKBD joystick packet (interrupt): a0 = header ($FE port 0, $FF port 1), port 0, port 1
joyh:   move.l  %a1,-(%sp)
        lea     state(%pc),%a1
        move.b  (%a0),(%a1)
        move.b  1(%a0),1(%a1)
        move.b  2(%a0),2(%a1)
        lea     flag(%pc),%a1
        st      (%a1)
        move.l  (%sp)+,%a1
        rts

show:   lea     state(%pc),%a4
        lea     txt1(%pc),%a0
        bsr     puts
        move.b  2(%a4),%d0
        bsr     bits
        lea     txt0(%pc),%a0
        bsr     puts
        move.b  1(%a4),%d0
        bsr     bits
        lea     txtr(%pc),%a0
        bsr     puts
        move.b  (%a4),%d0
        bsr     hex
        moveq   #' ',%d0
        bsr     putc
        move.b  1(%a4),%d0
        bsr     hex
        moveq   #' ',%d0
        bsr     putc
        move.b  2(%a4),%d0
        bsr     hex
        lea     crlf(%pc),%a0
        bsr     puts
        rts

| d0.b = joystick state: bit 0 up, 1 down, 2 left, 3 right, 7 fire
bits:   movem.l %d3-%d4/%a5,-(%sp)
        move.b  %d0,%d3
        lea     names(%pc),%a5
        moveq   #0,%d4
1:      moveq   #'-',%d0
        btst    %d4,%d3
        beq.s   2f
        move.b  (%a5,%d4.w),%d0
2:      bsr     putc
        addq.w  #1,%d4
        cmp.w   #4,%d4
        bne.s   1b
        moveq   #'-',%d0
        btst    #7,%d3
        beq.s   3f
        moveq   #'F',%d0
3:      bsr     putc
        movem.l (%sp)+,%d3-%d4/%a5
        rts

hex:    move.l  %d3,-(%sp)
        move.b  %d0,%d3
        lsr.b   #4,%d0
        bsr     nib
        move.b  %d3,%d0
        bsr     nib
        move.l  (%sp)+,%d3
        rts
nib:    and.w   #15,%d0
        add.b   #'0',%d0
        cmp.b   #'9',%d0
        bls.s   putc
        addq.b  #7,%d0
putc:   and.w   #255,%d0                | Cconout
        move.w  %d0,-(%sp)
        move.w  #2,-(%sp)
        trap    #1
        addq.l  #4,%sp
        rts

puts:   move.l  %a0,-(%sp)              | Cconws
        move.w  #9,-(%sp)
        trap    #1
        addq.l  #6,%sp
        rts

banner: .ascii  "JOYTEST - joystick ports as the keyboard processor reports them\r\n"
        .ascii  "Move the stick or pad and press fire. U D L R F = up down left right fire.\r\n"
        .asciz  "The mouse is off while this runs. Any key ends.\r\n\r\n"
txt1:   .asciz  "port 1: "
txt0:   .asciz  "   port 0: "
txtr:   .asciz  "   packet: "
crlf:   .asciz  "\r\n"
names:  .ascii  "UDLR"
cmd14:  .byte   0x14
cmd08:  .byte   0x08
        .even
oldjoy: .long   0
state:  .byte   0, 0, 0
flag:   .byte   0
        .even
