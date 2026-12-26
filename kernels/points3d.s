; points3d.s - a ready-made drive program (docs/ready-made.md): up to 64 points in space, turned
; about three axes and seen in perspective. The C64 sends the object once (three signed bytes a
; point, at most 120 from the middle) and six parameters a frame; a point comes back as x, y and
; depth. models.py has the arithmetic.
;
; With SORT = 1 it is balls3d (balls3d.s): up to 32 points, from the front to the back, each with
; its number, for sprites that cover each other.
;
; 1541 family: the sine moves to the zero page and the object takes its place. 1581: the products
; come from a table of squares.

        .weak
SORT    = 0
        .endweak
        .include "wfkeasy.inc"

        .if SORT
MOST    = 32
        .else
MOST    = 64
        .endif

        .virtual WFK_ZP
v                               ; sines and cosines of the three angles, then products of two:
sx      .byte ?
cx      .byte ?
sy      .byte ?
cy      .byte ?
sz      .byte ?
cz      .byte ?
sxsy    .byte ?
cxsy    .byte ?
products .fill 12
m       = v + 1                 ; the rotation, row by row: two of the products are in their places
point   .fill 3                 ; the point's coordinates
acc     .word ?
ma      .byte ?                 ; the multiplication: the factors without their signs, the sign
mb      .byte ?
sign    .byte ?
t       .word ?
row     .byte ?
hidden  .byte ?
scale   .byte ?
unit    .byte ?
result  .fill 3
        .cerror * > wulf_unit, "too much zero page"
        .endvirtual
        .virtual WFK_ZP2
        .if WF_TYPE == WF_1581
plus    .fill 9 * 8             ; pointers into the tables of squares, eight bytes a number
quarters .fill 8                ; and into the tables for times8
        .else
sine    .fill 65                ; a quarter of the circle, 62 = 1.0
        .if SORT
order   .fill MOST              ; the points' numbers from front to back; kept from frame to frame
        .endif
        .endif
        .cerror * > $100, "too much zero page 2"
        .endvirtual

; the parameters
ax      = wfn_param             ; three angles, 256 = the full circle
large   = wfn_param + 3
x0      = wfn_param + 4         ; the middle of the object on the screen
y0      = wfn_param + 5
count   = wfn_param + 6         ; (SORT) the points, as many as units

; the frame's rotation
k_begin ldx #0                  ; the six sines and cosines
        ldy #0
-       lda ax,y
        sty t
        pha
        jsr sinus
        pla
        clc
        adc #64
        jsr sinus
        ldy t
        iny
        cpy #3
        bne -
        ldx #0                  ; the products, rounded down
-       stx row
        lda pairs,x
        and #15
        tay
        lda pairs,x
        lsr
        lsr
        lsr
        lsr
        tax
        lda v,x
        ldx v,y
        jsr product
        ldx row
        sta sxsy,x
        inx
        cpx #pairs_end - pairs
        bne -
        lda #0                  ; m + 7 and m + 8 are sx cy and cx cy
        sec
        sbc sy
        sta m + 6
        lda products + 2        ; cy cz
        sta m + 0
        sec
        lda products + 4        ; sxsy cz - cx sz
        sbc products + 5
        sta m + 1
        clc
        lda products + 6        ; cxsy cz + sx sz
        adc products + 7
        sta m + 2
        lda products + 3        ; cy sz
        sta m + 3
        clc
        lda products + 8        ; sxsy sz + cx cz
        adc products + 9
        sta m + 4
        sec
        lda products + 10       ; cxsy sz - sx cz
        sbc products + 11
        sta m + 5
        .if WF_TYPE == WF_1581
        jsr places
        .endif
        .if !SORT
        rts
        .else
; the points in order, the nearest first; of two at the same depth the lower number. order is
; still the last frame's: nearly right, so putting each point in its place takes little
        ldx #MOST - 1
-       stx unit
        lda #0                  ; (points that are not there: behind all others)
        cpx count
        bcs +
        txa
        jsr take
        #turn 6
        eor #$80                ; + 128
+       ldx unit
        sta depth,x
        dex
        bpl -
        ldx #1
next    stx unit
        ldy order,x
        sty t                   ; the point to put in its place, before those that are farther
        lda depth,y
        sta scale
-       ldy order - 1,x
        lda depth,y
        cmp scale
        bcc before              ; the one ahead is farther: it moves back
        bne here
        cpy t                   ; the same depth
        bcc here
before  tya
        sta order,x
        dex
        bne -
here    lda t
        sta order,x
        ldx unit
        inx
        cpx #MOST
        bne next
        rts
        .endif

; pairs of v's first eight, high and low nibble; the products go to sxsy on
pairs   .byte $02, $12, $03, $13, $35, $34, $65, $14, $75, $04, $64, $15, $74, $05
pairs_end

; v,x = sin A; X + 1
sinus   asl                     ; C: the negative half; bit 7: a quarter that falls
        php
        bpl +
        eor #$ff                ; (then from the other end: 64 - its place)
        clc
        adc #1
+       lsr
        tay
        lda sine,y
        plp
        bcc +
        eor #$ff
        adc #0                  ; (C = 1)
+       sta v,x
        inx
        rts

        .if WF_TYPE == WF_1581
; 4 a b = (a + b)^2 - (a - b)^2, out of tables: for each number of the matrix the places of
; (128 + m) and (128 - m) in them, to which the coordinate + 128 is added
places  ldx #8
        ldy #8 * 8
-       lda m,x
        eor #$80
        sta plus,y
        sta plus + 2,y
        eor #$ff
        clc
        adc #1
        sta plus + 4,y
        sta plus + 6,y
        lda #>squares_lo
        sta plus + 1,y
        sta plus + 5,y
        lda #>squares_hi
        sta plus + 3,y
        sta plus + 7,y
        tya
        sec
        sbc #8
        tay
        dex
        bpl -
        rts

; a row of the matrix times the point: A = the sum / 64
turn    .macro
        ldy point
        lda (plus + \1 * 8),y
        sec
        sbc (plus + \1 * 8 + 4),y
        sta acc
        lda (plus + \1 * 8 + 2),y
        sbc (plus + \1 * 8 + 6),y
        sta acc + 1
        .for i := 1, i < 3, i += 1
        ldy point + i
        clc
        lda acc
        adc (plus + (\1 + i) * 8),y
        sta acc
        lda acc + 1
        adc (plus + (\1 + i) * 8 + 2),y
        sta acc + 1
        sec
        lda acc
        sbc (plus + (\1 + i) * 8 + 4),y
        sta acc
        lda acc + 1
        sbc (plus + (\1 + i) * 8 + 6),y
        .if i == 1
        sta acc + 1
        .endif
        .endfor
        .endm

; acc + 1 = A X / 64, signed (the frame's own products)
product eor #$80
        tay
        txa
        eor #$80
        sta plus
        sta plus + 2
        eor #$ff
        clc
        adc #1
        sta plus + 4
        sta plus + 6
        sec
        lda (plus),y
        sbc (plus + 4),y
        lda (plus + 2),y
        sbc (plus + 6),y
        rts

; A = the high byte of A X, mb the low one: a b = (a + b)^2 / 4 - (a - b)^2 / 4
times8  sta quarters
        sta quarters + 2
        eor #$ff
        sta quarters + 4
        sta quarters + 6
        txa
        tay
        sec
        lda (quarters),y
        sbc (quarters + 4),y
        sta mb
        lda (quarters + 2),y
        sbc (quarters + 6),y
        rts

; the tables: n^2 for n = -256 to 255; n^2 / 4 for n = 0 to 511 and, 255 places on, n = -255 to 256
tables  lda #0
        sta acc                 ; n^2, n = 0 on (24 bits), and what is added next: 2 n + 1
        sta acc + 1
        sta t
        sta ma
        sta mb
        tay                     ; n, its high byte in row
        sta row
-       ldx acc
        lda row
        bne +
        txa                     ; 256 + n and 256 - n
        sta squares_lo + 256,y
        lda acc + 1
        sta squares_hi + 256,y
        tya
        eor #$ff
        tax
        inx                     ; -n
        beq +
        lda acc
        sta squares_lo,x
        lda acc + 1
        sta squares_hi,x
+       jsr quarter_of
        sec                     ; n^2 += 2 n + 1
        lda acc
        adc ma
        sta acc
        lda acc + 1
        adc mb
        sta acc + 1
        bcc +
        inc t
+       clc
        lda ma
        adc #2
        sta ma
        bcc +
        inc mb
+       iny
        bne -
        inc row
        lda row
        cmp #2
        bne -
        lda #0                  ; (-256)^2 = 65536: 0
        sta squares_lo
        sta squares_hi
        ldx #7                  ; the pointers' high bytes
-       lda pages,x
        sta quarters,x
        dex
        dex
        bpl -
        lda #>squares_lo
        sta plus + 1
        sta plus + 5
        lda #>squares_hi
        sta plus + 3
        sta plus + 7
        rts

; n^2 / 4 to its places
quarter_of
        lda t
        lsr
        sta t + 1
        lda acc + 1
        ror
        sta sign
        lda acc
        ror
        sta hidden
        lsr t + 1
        ror sign
        ror hidden
        ldx row
        bne +
        lda hidden
        sta sums_lo,y
        lda sign
        sta sums_hi,y
        lda hidden              ; 255 + n
        sta differences_lo + 255,y
        lda sign
        sta differences_hi + 255,y
        tya                     ; 255 - n
        eor #$ff
        tax
        lda hidden
        sta differences_lo,x
        lda sign
        sta differences_hi,x
        rts
+       lda hidden
        sta sums_lo + 256,y
        lda sign
        sta sums_hi + 256,y
        rts
pages   .byte 0, >sums_lo, 0, >sums_hi, 0, >differences_lo, 0, >differences_hi

        .else
; the row of the matrix from X on (0, 3, 6), times the point: A = the sum / 64
turned  lda #0
        sta acc
        sta acc + 1
        stx row
        ldy #0
-       sty t
        lda m,x
        tax
        lda point,y
        jsr muladd
        inc row
        ldx row
        ldy t
        iny
        cpy #3
        bne -
        lda acc + 1
        rts
turn    .macro
        ldx #\1
        jsr turned
        .endm

; A = A X / 64, signed
product ldy #0
        sty acc
        sty acc + 1
        jsr muladd
        lda acc + 1
        rts

; acc += 4 A X, signed, X from -63 to 63
muladd  sta ma
        txa
        eor ma
        sta sign
        txa
        bpl +
        eor #$ff
        clc
        adc #1
+       sta mb
        lda ma
        bpl +
        eor #$ff
        clc
        adc #1
        sta ma
+       lda #0
        lsr mb
        jsr six                 ; (C = 0)
        bit sign
        bpl +
        eor #$ff
        tax
        lda mb
        eor #$ff
        sec
        bcs add
+       tax
        lda mb
add     adc acc
        sta acc
        txa
        adc acc + 1
        sta acc + 1
        rts

; A and mb = ma * mb (8 x 8 bits, C and mb: the factor shifted right once); from six on: 4 ma mb of
; a factor of six bits
eight   .rept 2
        bcc +
        clc
        adc ma
+       ror
        ror mb
        .endrept
six     .rept 6
        bcc +
        clc
        adc ma
+       ror
        ror mb
        .endrept
        rts
        .endif

; unit A: a point
k_unit
        .if SORT
        tax
        lda order,x
        .endif
        jsr take
        #turn 6                 ; the depth
        eor #$80                ; + 128
        sta result + 2
        lsr                     ; the scale: (160 + z / 2) large / 256
        clc
        adc #160 - 64
        ldx large
        jsr times8
        sta scale
        #turn 0                 ; x
        ldx x0
        jsr place
        sta result
        ror hidden
        #turn 3                 ; y
        ldx y0
        jsr place
        bcs +
        bit hidden
        bpl ++
+       lda #$ff
+       sta result + 1
        lda result
        jsr wfn_emit
        lda result + 1
        jsr wfn_emit
        lda result + 2
        .if SORT
        jsr wfn_emit
        ldx wulf_unit
        lda order,x
        .endif
        jmp wfn_emit

; the coordinates of point A
take    sta t
        asl
        adc t                   ; (C = 0)
        tax
        ldy #0
-       lda object,x
        .if WF_TYPE == WF_1581
        eor #$80                ; (+ 128: the tables' index)
        .endif
        sta point,y
        inx
        iny
        cpy #3
        bne -
        rts

; A = X + A scale / 128, rounded towards X; C = 1: off the screen
place   stx t
        sta sign
        tax
        bpl +
        eor #$ff
        clc
        adc #1
+       ldx scale
        jsr times8
        asl mb
        rol
        bcs +
        bit sign
        bmi minus
        adc t
+       rts
minus   sta mb                  ; X - A = not (not X + A)
        lda t
        eor #$ff
        adc mb
        eor #$ff
        rts

        .if WF_TYPE != WF_1581
; A = the high byte of A X, mb the low one
times8  sta ma
        stx mb
        lda #0
        lsr mb
        jmp eight
        .endif

; from here on the object's place on the 1541 family: only k_init needs this
quarter .byte 0
        .for i := 1, i < 65, i += 1
        .byte round(62 * sin(i * pi / 128))
        .endfor

k_init
        .if WF_TYPE != WF_1581
        ldx #64
-       lda quarter,x
        sta sine,x
        dex
        bpl -
        .endif
        .if SORT
        ldx #MOST - 1
-       txa
        sta order,x
        dex
        bpl -
        .endif
        .if WF_TYPE == WF_1581
        jmp tables
        .else
        rts
        .endif

        .if WF_TYPE == WF_1581
        .cerror * > $1300, "too long"
squares_lo = $1300              ; k_init makes the tables
squares_hi = $1500
sums_lo = $1700
sums_hi = $1900
differences_lo = $1b00
differences_hi = $1d00
object  = $1f00
order   = $1f60                 ; (SORT)
depth   = $1f80
sine    = quarter
        .else
object  = WFK_END - 3 * MOST - SORT * MOST
depth   = object + 3 * MOST
        .cerror * > WFK_END, "too long by ", * - WFK_END
        .cerror quarter > object, "code in the object's place, by ", quarter - object
        .endif
