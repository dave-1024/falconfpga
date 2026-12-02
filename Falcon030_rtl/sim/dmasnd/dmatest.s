; DMATEST.PRG (AUTO) for DMA1: Falcon DMA sound through the crossbar DMA play -> DAC.
; 16-bit stereo, 25.175 MHz / 256 / 2 = 49170 Hz, loop. Left = 1024 Hz sine, right = 2049 Hz sine,
; amplitude 16000 (-6.2 dBFS). 10 s DMA only, 1 s silence, then 5 s YM channel A 440 Hz (volume 12)
; so one capture shows both levels, then silence and exit. Registers poked directly (Supexec).
        section text
start:  pea     dmaon(pc)
        move.w  #38,-(sp)
        trap    #14
        addq.l  #6,sp
        move.w  #499,d5             ; ~10 s at 50 Hz
        bsr     vwait
        pea     dmaoff(pc)
        move.w  #38,-(sp)
        trap    #14
        addq.l  #6,sp
        moveq   #49,d5              ; ~1 s silence
        bsr     vwait
        move.w  #$1c,d0             ; period 284 = $11C: 2 MHz / 16 / 284 = 440 Hz
        moveq   #0,d1
        bsr     wr
        moveq   #1,d0
        moveq   #1,d1
        bsr     wr
        moveq   #$3e,d0
        moveq   #7,d1
        bsr     wr
        moveq   #12,d0
        moveq   #8,d1
        bsr     wr
        move.w  #249,d5             ; ~5 s
        bsr     vwait
        moveq   #0,d0
        moveq   #8,d1
        bsr     wr
        moveq   #$3f,d0
        moveq   #7,d1
        bsr     wr
        clr.w   -(sp)
        trap    #1
vwait:  move.w  #37,-(sp)
        trap    #14
        addq.l  #2,sp
        dbf     d5,vwait
        rts
wr:     or.w    #$80,d1             ; Giaccess(data=d0, reg|0x80=d1)
        move.w  d1,-(sp)
        move.w  d0,-(sp)
        move.w  #28,-(sp)
        trap    #14
        addq.l  #6,sp
        rts
; supervisor routines
dmaon:  clr.b   $ffff8901.w         ; stop
        lea     buf,a0
        move.l  a0,d0
        swap    d0
        move.b  d0,$ffff8903.w
        swap    d0
        move.w  d0,d1
        lsr.w   #8,d1
        move.b  d1,$ffff8905.w
        move.b  d0,$ffff8907.w
        lea     bufend,a0
        move.l  a0,d0
        swap    d0
        move.b  d0,$ffff890f.w
        swap    d0
        move.w  d0,d1
        lsr.w   #8,d1
        move.b  d1,$ffff8911.w
        move.b  d0,$ffff8913.w
        clr.b   $ffff8920.w         ; 1 track, monitor track 0
        move.b  #$40,$ffff8921.w    ; 16-bit stereo
        move.w  #$0009,$ffff8930.w  ; DMA play: 25.175 MHz, no handshake, not to DSP
        move.w  #$0000,$ffff8932.w  ; DAC <- DMA play
        move.b  #1,$ffff8935.w      ; prescale 1 -> 49170 Hz
        move.b  #3,$ffff8937.w      ; adder: ADC (PSG) + crossbar
        clr.w   $ffff893a.w         ; no attenuation
        move.b  #3,$ffff8901.w      ; play + loop
        rts
dmaoff: clr.b   $ffff8901.w
        rts
        section data
        even
buf:
        dc.w    0,0
        dc.w    2088,4141
        dc.w    4141,8000
        dc.w    6123,11314
        dc.w    8000,13856
        dc.w    9740,15455
        dc.w    11314,16000
        dc.w    12694,15455
        dc.w    13856,13856
        dc.w    14782,11314
        dc.w    15455,8000
        dc.w    15863,4141
        dc.w    16000,0
        dc.w    15863,-4141
        dc.w    15455,-8000
        dc.w    14782,-11314
        dc.w    13856,-13856
        dc.w    12694,-15455
        dc.w    11314,-16000
        dc.w    9740,-15455
        dc.w    8000,-13856
        dc.w    6123,-11314
        dc.w    4141,-8000
        dc.w    2088,-4141
        dc.w    0,0
        dc.w    -2088,4141
        dc.w    -4141,8000
        dc.w    -6123,11314
        dc.w    -8000,13856
        dc.w    -9740,15455
        dc.w    -11314,16000
        dc.w    -12694,15455
        dc.w    -13856,13856
        dc.w    -14782,11314
        dc.w    -15455,8000
        dc.w    -15863,4141
        dc.w    -16000,0
        dc.w    -15863,-4141
        dc.w    -15455,-8000
        dc.w    -14782,-11314
        dc.w    -13856,-13856
        dc.w    -12694,-15455
        dc.w    -11314,-16000
        dc.w    -9740,-15455
        dc.w    -8000,-13856
        dc.w    -6123,-11314
        dc.w    -4141,-8000
        dc.w    -2088,-4141
        dc.w    0,0
        dc.w    2088,4141
        dc.w    4141,8000
        dc.w    6123,11314
        dc.w    8000,13856
        dc.w    9740,15455
        dc.w    11314,16000
        dc.w    12694,15455
        dc.w    13856,13856
        dc.w    14782,11314
        dc.w    15455,8000
        dc.w    15863,4141
        dc.w    16000,0
        dc.w    15863,-4141
        dc.w    15455,-8000
        dc.w    14782,-11314
        dc.w    13856,-13856
        dc.w    12694,-15455
        dc.w    11314,-16000
        dc.w    9740,-15455
        dc.w    8000,-13856
        dc.w    6123,-11314
        dc.w    4141,-8000
        dc.w    2088,-4141
        dc.w    0,0
        dc.w    -2088,4141
        dc.w    -4141,8000
        dc.w    -6123,11314
        dc.w    -8000,13856
        dc.w    -9740,15455
        dc.w    -11314,16000
        dc.w    -12694,15455
        dc.w    -13856,13856
        dc.w    -14782,11314
        dc.w    -15455,8000
        dc.w    -15863,4141
        dc.w    -16000,0
        dc.w    -15863,-4141
        dc.w    -15455,-8000
        dc.w    -14782,-11314
        dc.w    -13856,-13856
        dc.w    -12694,-15455
        dc.w    -11314,-16000
        dc.w    -9740,-15455
        dc.w    -8000,-13856
        dc.w    -6123,-11314
        dc.w    -4141,-8000
        dc.w    -2088,-4141
bufend:
