; rotozoom.s - a ready-made drive program (docs/ready-made.md): a texture of 16 x 16 points, turned
; and scaled, as 80 x 50 points in four colours: a unit is a column of the screen, a character has
; 2 x 2 points of two bits. The C64 sends the texture once (256 bytes, a point is $00, $55, $aa or
; $ff) and four parameters a frame: the angle, the zoom (64: a texture point is about a character)
; and the texture's point in the middle of the screen. models.py has the arithmetic.
;
; A place in the texture is a word: 4 bits for the point, 12 below it. A step across the screen adds
; (step, side) to it, a step down (-side, step). Rows and columns are added up from tables of their
; high bytes.

        .cpu "6502i"
        .include "wfkeasy.inc"

angle   = wfn_param
zoom    = wfn_param + 1
middle  = wfn_param + 2         ; x and y

ROWS    = 25

        .virtual WFK_ZP
u       .word ?                 ; a place in the texture
v       .word ?
edge    .fill 4                 ; the left edge of the screen's middle line
moves   .fill 10                ; step, side, -step, -side, step: two in a row are a direction
column_u .fill 4                ; the column's four points: top left, top right, bottom left ...
column_v .fill 4
next    .byte ?                 ; the unit that u and v are for ($ff: none)
bits    .byte ?
t       .byte ?
mb      .byte ?
        .if WF_TYPE != WF_1581
row_u   .fill ROWS
        .endif
        .cerror * > wulf_unit, "too much zero page"
        .endvirtual
ACROSS  = 0                     ; the directions, places in moves
UP      = 2
BACK    = 4
DOWN    = 6

        .virtual WFK_ZP2
        .if WF_TYPE == WF_1581
row_u   .fill ROWS
        .else
sine    .fill 65                ; a quarter of the circle, 62 = 1.0
        .endif
row_v   .fill ROWS
        .cerror * > $100, "too much zero page 2"
        .endvirtual

; (u, v) += the direction X
move    clc
        lda u
        adc moves,x
        sta u
        lda u + 1
        adc moves + 1,x
        sta u + 1
        clc
        lda v
        adc moves + 2,x
        sta v
        lda v + 1
        adc moves + 3,x
        sta v + 1
        rts

; moves,x = sin A * zoom, a word
vector  asl                     ; C: the negative half; bit 7: a quarter that falls
        php
        bpl +
        eor #$ff
        clc
        adc #1
+       lsr
        tay
        lda sine,y
        sta mb
        lda #0
        ldy #8
        lsr mb
-       bcc +
        clc
        adc zoom
+       ror
        ror mb
        dey
        bne -
        plp
        bcc +
        eor #$ff
        sta moves + 1,x
        sec
        tya                     ; (0)
        sbc mb
        sta moves,x
        bcc ++                  ; (C = 1: mb was 0, and the high byte takes one more)
        inc moves + 1,x
        rts
+       sta moves + 1,x
        lda mb
        sta moves,x
+       rts

k_begin lda angle
        clc
        adc #64
        ldx #0
        jsr vector              ; step
        lda angle
        ldx #2
        jsr vector              ; side
        ldx #0                  ; and their negatives
-       sec
        lda #0
        sbc moves,x
        sta moves + 4,x
        lda #0
        sbc moves + 1,x
        sta moves + 5,x
        inx
        inx
        cpx #4
        bne -
        lda moves
        sta moves + 8
        lda moves + 1
        sta moves + 9
        lda #0                  ; the rows: line 2 r - 25 from the middle
        sta u
        sta u + 1
        sta v
        sta v + 1
        ldx #UP
        ldy #25
-       jsr move
        dey
        bne -
        ldx #DOWN
-       lda u + 1
        sta row_u,y
        lda v + 1
        sta row_v,y
        jsr move
        jsr move
        iny
        cpy #ROWS
        bne -
        lda #0                  ; the edge: 40 points left of the middle
        sta u
        sta v
        lda middle
        sta u + 1
        lda middle + 1
        sta v + 1
        ldx #BACK
        ldy #40
-       jsr move
        dey
        bne -
        ldx #3
-       lda u,x
        sta edge,x
        dex
        bpl -
        stx next                ; ($ff)
        rts

k_unit  cmp next                ; u, v: this column's place on the middle line
        beq there
        asl
        tay
        ldx #3
-       lda edge,x
        sta u,x
        dex
        bpl -
        inx                     ; (ACROSS)
        tya
        beq there
-       jsr move
        dey
        bne -
there   ldy wulf_unit
        iny
        sty next
        ldy #0                  ; its four points, and on to the next column
-       ldx slots,y
        lda u + 1
        sta column_u,x
        lda v + 1
        sta column_v,x
        ldx path,y
        jsr move
        iny
        cpy #4
        bne -
        ldx #ACROSS
        jsr move
        jsr move

        ldx #0
row     .for i := 0, i < 4, i += 1
        lda row_u,x
        clc
        adc column_u + i
        alr #$f0                ; (undocumented: and, then lsr; C = 0)
        lsr
        lsr
        lsr
        sta t
        lda row_v,x
        adc column_v + i
        and #$f0
        ora t
        tay
        lda texture,y
        and #$c0 >> 2 * i
        .if i > 0
        ora bits
        .endif
        .if i < 3
        sta bits
        .endif
        .endfor
        #wfk_put
        inx
        cpx #ROWS
        beq +
        jmp row
+       rts

slots   .byte 0, 1, 3, 2
path    .byte ACROSS, DOWN, BACK, UP

; from here on the texture's place on the 1541 family: only k_init needs this
quarter .byte 0
        .for i := 1, i < 65, i += 1
        .byte round(62 * sin(i * pi / 128))
        .endfor
        .if WF_TYPE == WF_1581
k_init  = wulf_rts
sine    = quarter
texture = $1f00
        .cerror * > texture, "too long"
        .else
k_init  ldx #64
-       lda quarter,x
        sta sine,x
        dex
        bpl -
        rts
texture = WFK_END - 256
        .cerror quarter > texture, "code in the texture's place, by ", quarter - texture
        .endif
