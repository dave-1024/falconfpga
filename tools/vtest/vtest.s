; VTEST.PRG - BLI-55 edge test for overscan / custom screen modes (FalconFPGA, TOS 4.04).
; Steps through a list of Videl setups, writing the Videl timing registers directly:
;   HHT HBB HBE HDB HDE HSS ($FF8282..$FF828C), VFT VBB VBE VDB VDE VSS ($FF82A2..$FF82AC),
;   VMC $FF82C0 (monitor/sync), VCO/VMODE $FF82C2 (dot clock, bit 0 line doubling, bit 1 interlace),
;   SPSHIFT $FF8266 / ST shift $FF8260, line offset $FF820E, line width VWRAP $FF8210, screen base.
; Each screen: 1-px bright border on the outermost pixels, 16-px grid, corner marks (8x8 blocks in the
; four corners, inside the border) and a label top-left (mode number, name, size, depth).
; Key version: any key = next mode, ESC = restore.  Auto version (-DAUTOADV): next mode every 150 VBL.
; At the end of the list (or ESC) the boot Videl registers, palettes, shift registers and screen are restored.
; Double buffered: each mode is drawn into a hidden buffer and only then switched on (Vsync, registers,
; palettes and screen base together), so no half-drawn frame or old picture in the new format is shown.
        section text
start:  move.l  4(sp),a5
        lea     stack_top,sp
        move.l  $c(a5),d0
        add.l   $14(a5),d0
        add.l   $1c(a5),d0
        add.l   #$100,d0
        move.l  d0,-(sp)
        move.l  a5,-(sp)
        clr.w   -(sp)
        move.w  #$4a,-(sp)              ; Mshrink
        trap    #1
        lea     12(sp),sp

        clr.l   -(sp)
        move.w  #$20,-(sp)              ; Super(0)
        trap    #1
        addq.l  #6,sp
        move.l  d0,sav_ssp

        bsr     save_regs

        move.l  #$100000,-(sp)          ; Mxalloc 1 MB, ST-RAM only
        move.w  #0,-(sp)
        move.w  #68,-(sp)
        trap    #1
        addq.l  #8,sp
        tst.l   d0
        beq     quit
        move.l  d0,buf_raw
        add.l   #255,d0
        and.l   #$FFFFFF00,d0
        move.l  d0,scr                  ; draw buffer (hidden)
        add.l   #$40000,d0              ; second 256 KB (largest mode is 184 KB, 2 x 256 KB fits the 1 MB)
        move.l  d0,front
        lea     mode_tab,a6
        moveq   #0,d7                   ; mode index

loop:   tst.w   (a6)
        bmi     done
        bsr     prep_mode               ; parameters + our palette values only, no hardware writes
        bsr     draw                    ; draw into the hidden buffer
        bsr     show_mode               ; Vsync, then all Videl/palette writes + screen base = drawn buffer
        bsr     wait_next               ; d0.b = last key (0 none)
        cmp.b   #$1b,d0
        beq     done
        lea     M_LEN(a6),a6
        addq.w  #1,d7
        bra     loop

done:   bsr     restore_regs
        move.l  buf_raw,d0
        beq.s   quit
        move.l  d0,-(sp)
        move.w  #73,-(sp)               ; Mfree
        trap    #1
        addq.l  #6,sp
quit:   move.l  sav_ssp,-(sp)
        move.w  #$20,-(sp)
        trap    #1
        addq.l  #6,sp
        clr.w   -(sp)
        trap    #1

; ---------------- save / restore ----------------
; S21 fix: the old loops ended on 'bmi' but every Videl address ($8200..$82C2) is a negative word, so they
; exited at once and no Videl register was saved or restored (only the palettes). Now explicit, with the
; TOS mode word (Vsetmode(-1)) saved to pick the shifter restore order the way TOS 4.04 VsetScreen does:
; base ($8201/$8203/$820D), sync $820A, H regs, V regs, $820E, $8210, $82C2, $82C0, then for ST-compatible
; modes (STMODES bit 7) SPSHIFT $8266 followed by ST shift $8260; for Falcon modes $8260 then $8266.
save_regs:
        move.w  #-1,-(sp)
        move.w  #88,-(sp)               ; Vsetmode(-1): current TOS mode word
        trap    #14
        addq.l  #4,sp
        lea     saved,a1
        move.w  d0,(a1)+                ; +0 mode word
        move.b  $ffff8201.w,(a1)+       ; +2 base hi
        move.b  $ffff8203.w,(a1)+       ; +3 base mid
        move.b  $ffff820d.w,(a1)+       ; +4 base lo
        move.b  $ffff820a.w,(a1)+       ; +5 sync
        move.b  $ffff8260.w,(a1)+       ; +6 ST shift
        move.b  $ffff8265.w,(a1)+       ; +7 hscroll
        lea     vreglist,a0
.r:     move.w  (a0)+,d0                ; 0 terminates (addresses are negative words)
        beq.s   .p
        movea.w d0,a2
        move.w  (a2),(a1)+
        bra.s   .r
.p:     lea     $ffff8240.w,a2          ; ST palette
        moveq   #15,d1
.s:     move.w  (a2)+,(a1)+
        dbra    d1,.s
        lea     $ffff9800.w,a2          ; Falcon palette
        move.w  #255,d1
.f:     move.l  (a2)+,(a1)+
        dbra    d1,.f
        rts

restore_regs:
        move.w  #37,-(sp)               ; Vsync, then everything in the same blanking
        trap    #14
        addq.l  #2,sp
        lea     saved,a1
        move.w  (a1)+,d7                ; mode word
        move.b  (a1)+,$ffff8201.w
        move.b  (a1)+,$ffff8203.w
        move.b  (a1)+,$ffff820d.w
        move.b  (a1)+,$ffff820a.w
        move.b  (a1)+,d6                ; ST shift
        move.b  (a1)+,d5                ; hscroll
        lea     vreglist,a0
.r:     move.w  (a0)+,d0
        beq.s   .sh
        movea.w d0,a2
        cmpa.w  #$8266,a2
        beq.s   .spsh
        move.w  (a1)+,(a2)
        bra.s   .r
.spsh:  move.w  (a1)+,d4                ; SPSHIFT: written last, below
        bra.s   .r
.sh:    move.b  d5,$ffff8265.w
        btst    #7,d7                   ; STMODES?
        beq.s   .fal
        move.w  d4,$ffff8266.w
        move.b  d6,$ffff8260.w
        bra.s   .p
.fal:   move.b  d6,$ffff8260.w
        move.w  d4,$ffff8266.w
.p:     lea     $ffff8240.w,a2
        moveq   #15,d1
.s:     move.w  (a1)+,(a2)+
        dbra    d1,.s
        lea     $ffff9800.w,a2
        move.w  #255,d1
.f:     move.l  (a1)+,(a2)+
        dbra    d1,.f
        rts

; ---------------- mode from entry a6 ----------------
; prep_mode: derived values (bpp, line bytes, size) and palette values for drawing. No hardware access,
; so the picture still on screen (previous mode) is not disturbed while the next one is drawn.
prep_mode:
        move.w  M_BPP(a6),bpp
        move.w  M_VWRAP(a6),d0
        add.w   d0,d0
        move.w  d0,lbytes
        move.w  M_W(a6),wid
        move.w  M_H(a6),hgt
        bsr     set_palette             ; fills c_bg/c_fg/c_grid/c_corn only
        rts

; show_mode: switch the Videl to the mode in a6 and display the buffer just drawn (scr), then
; swap scr/front so the next mode is drawn in the now-hidden buffer.
show_mode:
        move.w  #37,-(sp)               ; Vsync
        trap    #14
        addq.l  #2,sp
        move.w  M_HHT(a6),$ffff8282.w
        move.w  M_HBB(a6),$ffff8284.w
        move.w  M_HBE(a6),$ffff8286.w
        move.w  M_HDB(a6),$ffff8288.w
        move.w  M_HDE(a6),$ffff828a.w
        move.w  M_HSS(a6),$ffff828c.w
        move.w  M_VFT(a6),$ffff82a2.w
        move.w  M_VBB(a6),$ffff82a4.w
        move.w  M_VBE(a6),$ffff82a6.w
        move.w  M_VDB(a6),$ffff82a8.w
        move.w  M_VDE(a6),$ffff82aa.w
        move.w  M_VSS(a6),$ffff82ac.w
        move.w  M_VMC(a6),$ffff82c0.w
        move.w  M_VCO(a6),$ffff82c2.w
        move.w  M_LOFF(a6),$ffff820e.w
        move.w  M_VWRAP(a6),$ffff8210.w
        clr.w   $ffff8264.w             ; hscroll
        ; shifter select: SPSHIFT for Falcon-shifter modes, ST $8260 for ST-compatible ones
        tst.w   M_FLAGS(a6)
        bmi.s   .st
        move.w  M_SHIFT(a6),$ffff8266.w
        bra.s   .base
.st:    move.b  M_SHIFT+1(a6),$ffff8260.w
.base:  move.l  scr,d0                  ; screen base $FF8201/03/0D = buffer just drawn
        lsr.l   #8,d0
        move.b  d0,$ffff8203.w
        lsr.l   #8,d0
        move.b  d0,$ffff8201.w
        move.l  scr,d0
        move.b  d0,$ffff820d.w
        bsr     apply_palette           ; hardware palettes, same VBL as the mode switch
        move.l  scr,d0                  ; swap draw/visible buffers
        move.l  front,scr
        move.l  d0,front
        rts

set_palette:                            ; colour values used by draw (no hardware access)
        cmp.w   #16,bpp
        beq.s   .tc
        move.w  #0,c_bg                 ; index 0 black, 1 white, 2 green (grid), 3 yellow (corners)
        move.w  #1,c_fg
        move.w  #2,c_grid
        move.w  #3,c_corn
        rts
.tc:    move.w  #$0000,c_bg             ; true colour RGB565
        move.w  #$FFFF,c_fg
        move.w  #$07E0,c_grid
        move.w  #$FFE0,c_corn
        rts

apply_palette:
        cmp.w   #16,bpp
        beq.s   .out                    ; true colour: no palette
        ; index 0 black, 1 white, 2 bright green (grid), 3 yellow (corner marks), 4 blue, 5 red
        move.w  #$0000,$ffff8240.w
        move.w  #$0fff,$ffff8242.w
        move.w  #$00f0,$ffff8244.w
        move.w  #$0ff0,$ffff8246.w
        move.w  #$000f,$ffff8248.w
        move.w  #$0f00,$ffff824a.w
        move.l  #$00000000,$ffff9800.w
        move.l  #$fcfcfc00,$ffff9804.w
        move.l  #$00fc0000,$ffff9808.w
        move.l  #$fcfc0000,$ffff980c.w
        move.l  #$0000fc00,$ffff9810.w
        move.l  #$fc000000,$ffff9814.w
.out:   rts

; ---------------- wait ----------------
wait_next:
        ifd     AUTOADV
        move.w  #149,d6
.vs:    move.w  #37,-(sp)
        trap    #14
        addq.l  #2,sp
        move.w  #2,-(sp)                ; Bconstat(con)
        move.w  #1,-(sp)
        trap    #13
        addq.l  #4,sp
        tst.w   d0
        bne.s   .key
        dbra    d6,.vs
        moveq   #0,d0
        rts
.key:   endif
        move.w  #2,-(sp)                ; Bconin(con)
        move.w  #2,-(sp)
        trap    #13
        addq.l  #4,sp
        rts

; ---------------- drawing ----------------
; plot: d0.w = x, d1.w = y, d2.w = colour index (TC: RGB565)
plot:   movem.l d0-d6/a0,-(sp)
        movea.l scr,a0
        mulu    lbytes,d1
        add.l   d1,a0
        cmp.w   #16,bpp
        bne.s   .pl
        add.w   d0,d0
        move.w  d2,(a0,d0.w)
        bra     .out
.pl:    move.w  d0,d3
        lsr.w   #4,d3                   ; group
        mulu    bpp,d3
        add.l   d3,d3
        add.l   d3,a0
        move.w  d0,d4
        not.w   d4
        and.w   #15,d4                  ; bit
        move.w  bpp,d5
        subq.w  #1,d5
.plane: move.w  (a0),d6
        bclr    d4,d6
        lsr.w   #1,d2
        bcc.s   .z
        bset    d4,d6
.z:     move.w  d6,(a0)
        addq.l  #2,a0
        dbra    d5,.plane
.out:   movem.l (sp)+,d0-d6/a0
        rts

hline:  ; d1 = y, d2 = colour, d0 = x0, d3 = x1 inclusive, step d4
        movem.l d0/d3-d4,-(sp)
.l:     movem.l d0-d4,-(sp)
        bsr     plot
        movem.l (sp)+,d0-d4
        add.w   d4,d0
        cmp.w   d3,d0
        ble.s   .l
        movem.l (sp)+,d0/d3-d4
        rts

vline:  ; d0 = x, d2 = colour, d1 = y0, d3 = y1 inclusive, step d4
        movem.l d1/d3-d4,-(sp)
.l:     movem.l d0-d4,-(sp)
        bsr     plot
        movem.l (sp)+,d0-d4
        add.w   d4,d1
        cmp.w   d3,d1
        ble.s   .l
        movem.l (sp)+,d1/d3-d4
        rts

draw:
        ; clear whole buffer: height * lbytes
        movea.l scr,a0
        moveq   #0,d0
        move.w  hgt,d0
        mulu    lbytes,d0
        lsr.l   #2,d0
        subq.l  #1,d0
.cl:    clr.l   (a0)+
        subq.l  #1,d0
        bpl.s   .cl
        move.w  wid,d5
        subq.w  #1,d5                   ; w-1
        move.w  hgt,d6
        subq.w  #1,d6                   ; h-1
        ; grid: vertical lines x = 16,32,.. ; horizontal y = 16,32,..
        move.w  #16,d0
.gv:    cmp.w   d5,d0
        bge.s   .gvd
        moveq   #0,d1
        move.w  d6,d3
        moveq   #1,d4
        move.w  c_grid,d2
        bsr     vline
        add.w   #16,d0
        bra.s   .gv
.gvd:   move.w  #16,d1
.gh:    cmp.w   d6,d1
        bge.s   .ghd
        moveq   #0,d0
        move.w  d5,d3
        moveq   #1,d4
        move.w  c_grid,d2
        bsr     hline
        add.w   #16,d1
        bra.s   .gh
.ghd:
        ; label box: x 8..8+8*len+4, y 8..20 (background), then text at 10,10
        bsr     label
        ; corner marks: 8x8 blocks just inside the border at the four corners
        move.w  c_corn,d2
        moveq   #1,d0
        moveq   #1,d1
        bsr     block8
        move.w  d5,d0
        subq.w  #8,d0
        moveq   #1,d1
        bsr     block8
        moveq   #1,d0
        move.w  d6,d1
        subq.w  #8,d1
        bsr     block8
        move.w  d5,d0
        subq.w  #8,d0
        move.w  d6,d1
        subq.w  #8,d1
        bsr     block8
        ; 1-px border on the outermost pixels (last, so it is never overwritten)
        move.w  c_fg,d2
        moveq   #0,d1
        moveq   #0,d0
        move.w  d5,d3
        moveq   #1,d4
        bsr     hline
        move.w  d6,d1
        moveq   #0,d0
        bsr     hline
        moveq   #0,d0
        moveq   #0,d1
        move.w  d6,d3
        bsr     vline
        move.w  d5,d0
        moveq   #0,d1
        bsr     vline
        rts

block8: ; 8x8 filled block at d0,d1 colour d2
        movem.l d0-d6,-(sp)
        move.w  d1,blk_end
        addq.w  #7,blk_end
.r:     movem.l d0-d4,-(sp)
        move.w  d0,d3
        addq.w  #7,d3
        moveq   #1,d4
        bsr     hline
        movem.l (sp)+,d0-d4
        addq.w  #1,d1
        cmp.w   blk_end,d1
        ble.s   .r
        movem.l (sp)+,d0-d6
        rts

; build label string "nn NAME" into lbl and draw it in a background box
label:
        lea     lbl,a0
        move.w  d7,d0
        addq.w  #1,d0
        divu    #10,d0
        add.b   #'0',d0
        move.b  d0,(a0)+
        swap    d0
        add.b   #'0',d0
        move.b  d0,(a0)+
        move.b  #' ',(a0)+
        movea.l M_NAME(a6),a1
.cp:    move.b  (a1)+,(a0)+
        bne.s   .cp
        subq.l  #1,a0
        move.l  a0,d0
        sub.l   #lbl,d0
        move.w  d0,lbl_len
        ; background box: x 18 .. 18+8*len+4, y 24..35
        move.w  d0,d3
        lsl.w   #3,d3
        add.w   #22,d3                  ; right edge
        move.w  c_bg,d2
        moveq   #24,d1
.bx:    movem.l d1-d3,-(sp)
        moveq   #18,d0
        moveq   #1,d4
        bsr     hline
        movem.l (sp)+,d1-d3
        addq.w  #1,d1
        cmp.w   #35,d1
        ble.s   .bx
        ; characters
        lea     lbl,a3
        move.w  #20,txt_x
.ch:    moveq   #0,d0
        move.b  (a3)+,d0
        beq.s   .done
        move.w  txt_x,d1                  ; use d1 as x? no: keep x in txt_x
        bsr     glyph
        addq.w  #8,txt_x
        bra.s   .ch
.done:  rts

; glyph: d0 = char, txt_x = x, drawn at y=9, colour c_fg
glyph:  movem.l d0-d6/a0,-(sp)
        sub.w   #32,d0
        bmi.s   .o
        cmp.w   #59,d0
        bge.s   .o
        lsl.w   #3,d0
        lea     font8,a0
        add.w   d0,a0
        moveq   #0,d6                   ; row
.row:   move.b  (a0)+,d4
        moveq   #0,d3                   ; col
.col:   btst    #7,d4
        beq.s   .nx
        movem.l d3-d4/a0,-(sp)
        move.w  txt_x,d0
        add.w   d3,d0
        move.w  d6,d1
        add.w   #26,d1
        move.w  c_fg,d2
        bsr     plot
        movem.l (sp)+,d3-d4/a0
.nx:    lsl.b   #1,d4
        addq.w  #1,d3
        cmp.w   #8,d3
        blt.s   .col
        addq.w  #1,d6
        cmp.w   #8,d6
        blt.s   .row
.o:     movem.l (sp)+,d0-d6/a0
        rts

        section data
vreglist:                               ; restore order = TOS VsetScreen order; SPSHIFT handled apart
        dc.w    $8282,$8284,$8286,$8288,$828A,$828C
        dc.w    $82A2,$82A4,$82A6,$82A8,$82AA,$82AC
        dc.w    $820E,$8210,$82C2,$82C0,$8266
        dc.w    0
        even
; mode table. flags bit15: 1 = ST-compatible (write ST $8260), 0 = Falcon shifter (write SPSHIFT)
M_NAME = 2
M_W = 6
M_H = 8
M_BPP = 10
M_HHT = 12
M_HBB = 14
M_HBE = 16
M_HDB = 18
M_HDE = 20
M_HSS = 22
M_VFT = 24
M_VBB = 26
M_VBE = 28
M_VDB = 30
M_VDE = 32
M_VSS = 34
M_VMC = 36
M_VCO = 38
M_SHIFT = 40
M_FLAGS = 42
M_LOFF = 44
M_VWRAP = 46
M_LEN = 48
mode_tab:
;  name, w, h, bpp, hht,hbb,hbe,hdb,hde,hss, vft,vbb,vbe,vdb,vde,vss, vmc,vco, shift,flags, loff,vwrap
        dc.w    1
        dc.l    n1
        dc.w    640,480,4
        dc.w    $0C6,$08D,$015,$2A3,$07C,$096
        dc.w    $419,$3FF,$03F,$03F,$3FF,$415
        dc.w    $186,$008,$0000,$0000
        dc.w    0,160
        dc.w    1
        dc.l    n2
        dc.w    320,240,16
        dc.w    $0C6,$08D,$015,$2AC,$091,$096
        dc.w    $419,$3FF,$03F,$03F,$3FF,$415
        dc.w    $186,$005,$0100,$0000
        dc.w    0,320
        dc.w    1
        dc.l    n3
        dc.w    640,400,4
        dc.w    $1FE,$199,$050,$04D,$0FE,$1B2
        dc.w    $270,$265,$02F,$07E,$20E,$26B
        dc.w    $181,$006,$0000,$0000
        dc.w    0,160
        dc.w    1
        dc.l    n4
        dc.w    320,200,16
        dc.w    $0FE,$0CB,$027,$02E,$08F,$0D8
        dc.w    $271,$265,$02F,$07F,$20F,$26B
        dc.w    $181,$000,$0100,$0000
        dc.w    0,320
        dc.w    1
        dc.l    n5
        dc.w    416,276,4
        dc.w    $0FE,$0CB,$027,$2EC,$0AD,$0D8
        dc.w    $271,$265,$02F,$033,$25B,$26B
        dc.w    $181,$000,$0000,$0000
        dc.w    0,104
        dc.w    1
        dc.l    n6
        dc.w    384,240,16
        dc.w    $0FE,$0CB,$027,$00E,$0AF,$0D8
        dc.w    $271,$265,$02F,$057,$237,$26B
        dc.w    $181,$000,$0100,$0000
        dc.w    0,384
        dc.w    1
        dc.l    n7
        dc.w    768,480,4
        dc.w    $1FE,$199,$050,$00D,$13E,$1B2
        dc.w    $270,$265,$02F,$056,$236,$26B
        dc.w    $181,$006,$0000,$0000
        dc.w    0,192
; BLI-55 S27 (item b): picture position from the Videl border registers. TOS 4.04 RGB 320x200 / 384x240 4bpp
; with only the display window moved (HBB/HBE/VBB/VBE and syncs as TOS): n8 HDB/HDE +16 ticks, VDB/VDE +20
; half-lines (16 pixels right, 10 lines down of the TOS place); n9 TOS overscan HDB/HDE -16 ticks (16 pixels left).
        dc.w    1
        dc.l    n8
        dc.w    320,200,4
        dc.w    $0FE,$0CB,$027,$01C,$07D,$0D8
        dc.w    $271,$265,$02F,$093,$223,$26B
        dc.w    $181,$000,$0000,$0000
        dc.w    0,80
        dc.w    1
        dc.l    n9
        dc.w    384,240,4
        dc.w    $0FE,$0CB,$027,$2DC,$07D,$0D8
        dc.w    $271,$265,$02F,$057,$237,$26B
        dc.w    $181,$000,$0000,$0000
        dc.w    0,96
        dc.w    -1
n1:     dc.b    'VGA 640X480 16 COL',0
n2:     dc.b    'VGA 320X240 TC',0
n3:     dc.b    'RGB 640X400I 16 COL',0
n4:     dc.b    'RGB 320X200 TC',0
n5:     dc.b    'BLOWUP 416X276 4BPP',0
n6:     dc.b    'BLOWUP 384X240 TC',0
n7:     dc.b    'BLOWUP 768X480I 4BPP',0
n8:     dc.b    'POS 320X200 R16 D10',0
n9:     dc.b    'POS 384X240 L16',0
        even
        include "font8.inc"

        section bss
sav_ssp:  ds.l  1
buf_raw:  ds.l  1
scr:      ds.l  1
front:    ds.l  1
saved:    ds.b  8+17*2+32+1024
bpp:      ds.w  1
lbytes:   ds.w  1
wid:      ds.w  1
hgt:      ds.w  1
c_bg:     ds.w  1
c_fg:     ds.w  1
c_grid:   ds.w  1
c_corn:   ds.w  1
lbl_len:  ds.w  1
lbl:      ds.b  64
txt_x:    ds.w  1
blk_end:  ds.w  1
          ds.b  4096
stack_top:
