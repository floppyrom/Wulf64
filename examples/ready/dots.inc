; dots.inc - dots in a bitmap, for points3d.s and particles.s. They are drawn with eor: drawing a
; dot again takes it away.

BITMAP  = $2000
COLOURS = $0400                 ; the bitmap's colours
LEFT    = 32                    ; pixels from the edge of the screen to x = 0
ptr     = $b2                   ; two bytes of zero page (the KERNAL's, for tapes)

; the bitmap on, black and empty; a dot's colour is that of its row (dot_colours)
dots_on lda #0
        sta $d020
        tay
        sta ptr
        lda #>BITMAP
        sta ptr + 1
        tya
        ldx #32
-       sta (ptr),y
        iny
        bne -
        inc ptr + 1
        dex
        bne -
        lda #<COLOURS
        sta ptr
        lda #>COLOURS
        sta ptr + 1
-       lda dot_colours,x
        ldy #39
-       sta (ptr),y
        dey
        bpl -
        clc
        lda ptr
        adc #40
        sta ptr
        bcc +
        inc ptr + 1
+       inx
        cpx #25
        bne --
        lda #$18                ; the colours at $0400, the bitmap at $2000
        sta $d018
        lda #$3b
        sta $d011
        rts

; A list of dots takes the place of the last one, dot by dot: x, y (199 or more: not shown) and a
; third byte; a dot that has near or more there is 2 x 2 pixels, any other one
dots    .macro new, old, count, near
        ldx #0
_next   stx _at + 1
        lda \old,x              ; take the old one away
        ldy \old + 1,x
        pha
        lda \old + 2,x
        cmp #\near
        pla
        jsr dot
        ldx _at + 1
        ldy \new + 1,x          ; the new one
        tya
        sta \old + 1,x
        lda \new,x
        sta \old,x
        pha
        lda \new + 2,x
        sta \old + 2,x
        cmp #\near
        pla
        jsr dot
_at     ldx #0
        inx
        inx
        inx
        cpx #3 * (\count)
        bne _next
        .endm

; the dot at x = A, y = Y; C = 1: a large one
dot     tax
        lda #0
        bcc dot_line
        cpy #199
        bcs dot_line            ; (not shown)
        lda #8                  ; two pixels wide, on two lines
        jsr dot_line
        iny
        lda #8
dot_line
        cpy #199
        bcs _off
        sta _wide + 1
        sty _line + 1
        lda rows_lo,y
        sta ptr
        lda rows_hi,y
        sta ptr + 1
        txa
        and #7
_wide   ora #0
        tay
        lda masks,y
        sta _mask + 1
        txa
        and #$f8
        tay
_mask   lda #0
        eor (ptr),y
        sta (ptr),y
_line   ldy #0
_off    rts

masks   .byte $80, $40, $20, $10, $08, $04, $02, $01
        .byte $c0, $60, $30, $18, $0c, $06, $03, $01
rows    = BITMAP + LEFT + (range(200) >> 3) * 320 + (range(200) & 7)
rows_lo .byte <rows
rows_hi .byte >rows
