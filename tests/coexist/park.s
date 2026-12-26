; park.s - cluster drive code for a 1541, park mode only (cluster test 1A)
;
; Started with M-E $0500. Takes the drive over for good (never returns to DOS)
; and keeps it invisible on the serial bus: ATNA always equals ATN IN, so the
; drive's ATN acknowledge hardware never pulls DATA, and CLK OUT / DATA OUT
; stay released. Fast enough to sit on the bus while Krill's loader runs its
; 2bit+ATN transfers with drive 8 (same idea as the loader's own parking code
; for passive drives, written from scratch here).
;
; Fills $0300-$04FF and $0700-$07FF with a per-device pattern so the test can
; prove nothing else wrote into this drive.
;
; SLOW=1 builds a deliberately late variant for the negative control.

VIA1_PRB  = $1800       ; serial port: 7 ATN IN, 4 ATNA, 3 CLK OUT, 2 CLK IN, 1 DATA OUT, 0 DATA IN
VIA1_PRA  = $1801
VIA1_DDRB = $1802
VIA1_DDRA = $1803
VIA1_IER  = $180e
VIA2_PRB  = $1c00
VIA2_IER  = $1c0e

ATNA_OUT  = $10
PAGE      = $06         ; handlers live at PAGE*256 + port B value

        .weak
SLOW    = 0
        .endweak

        * = $0500
init    sei
        lda #$7f
        sta VIA1_IER    ; no interrupts from either VIA
        sta VIA2_IER
        lda VIA2_PRB
        and #%11110011  ; motor and LED off
        sta VIA2_PRB

        lda VIA1_PRB    ; device number from the jumpers: bits 5-6
        lsr
        lsr
        lsr
        lsr
        lsr
        and #3
        ora #8
        sta devno

        ; pattern: byte i of page p = (i * 7 + p * 13 + dev * 29) & 255
        ldx #0
fill    txa
        sta tmp
        asl
        asl
        asl
        sec
        sbc tmp         ; i * 7
        sta tmp
        lda devno
        asl
        asl
        asl
        asl
        asl             ; dev * 32
        sec
        sbc devno
        sbc devno
        sbc devno       ; dev * 29
        clc
        adc tmp
        sta tmp
        clc
        adc #3 * 13
        sta $0300,x
        lda tmp
        clc
        adc #4 * 13
        sta $0400,x
        lda tmp
        clc
        adc #7 * 13
        sta $0700,x
        inx
        bne fill

        ldx #$00        ; port B latch: everything released, ATNA clear
        ldy #ATNA_OUT   ; port B latch: ATNA set
        stx VIA1_PRB
        lda #%01111111  ; only ATN IN stays an input: reads give ATN + our latch
        sta VIA1_DDRB
        lda #$ff
        sta VIA1_DDRA
        lda #PAGE
        sta VIA1_PRA
        cmp VIA1_PRA    ; does port A read back? then dispatch through it
        bne slowpark
        jmp (VIA1_PRB)

        ; fallback when port A does not read back the latch
slowpark
        lda #0
        sta VIA1_DDRA
-       bit VIA1_PRB
        bpl -           ; ATN released, ATNA clear: wait
        sty VIA1_PRB    ; ATN asserted: ATNA set
-       bit VIA1_PRB
        bmi -
        stx VIA1_PRB    ; ATN released: ATNA clear
        jmp slowpark + 5

devno   .byte 0
tmp     .byte 0

        ; jmp ($1800) lands on PAGE*256 + port B: $00/$90 matched, $10/$80 not
        * = PAGE * 256 + $00    ; ATN released, ATNA clear
        jmp (VIA1_PRB)

        * = PAGE * 256 + $10    ; ATN released, ATNA set: clear it
.if SLOW
        .fill SLOW, $ea         ; 2 cycles each
.endif
        stx VIA1_PRB
        jmp (VIA1_PRB)

        * = PAGE * 256 + $80    ; ATN asserted, ATNA clear: set it
.if SLOW
        .fill SLOW, $ea
.endif
        sty VIA1_PRB
        jmp (VIA1_PRB)

        * = PAGE * 256 + $90    ; ATN asserted, ATNA set
        jmp (VIA1_PRB)

        * = PAGE * 256 + $ff
        .byte 0
