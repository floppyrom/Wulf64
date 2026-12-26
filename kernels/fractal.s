; fractal.s - a ready-made drive program (docs/ready-made.md): the Mandelbrot set, a column of the
; screen per unit. A byte says how many steps its point took to get out; 0: it stays in. The
; parameters are the left and the top edge and the distance from one character to the next, words
; with 12 bits after the point ($1000 = 1.0), then the most steps (1-255). models.py has the
; arithmetic.
;
; z = z^2 + c needs three squares: 2 |x| |y| = x^2 + y^2 - (|x| - |y|)^2. A square is one from a
; table (the high 7 bits) and one product (those times the low 6). The 1581 has room for more: that
; product out of a table too, and a test for two circles inside the set, whose points never get out.

        .include "wfkeasy.inc"

left    = wfn_param
top     = wfn_param + 2
step    = wfn_param + 4
limit   = wfn_param + 6

        .virtual WFK_ZP
cx      .word ?                 ; the point c, this column's and this row's
cy      .word ?
x       .word ?
y       .word ?
ax      .word ?                 ; |x|, |y|, then |x| - |y|
ay      .word ?
x2      .word ?
y2      .word ?
d2      .word ?
high    .byte ?
low     .byte ?
mb      .byte ?
steps   .byte ?
rows    .byte ?
        .if WF_TYPE == WF_1581
room    .word ?                 ; the column through a circle: how large cy^2 may be (0: none)
        .endif
        .cerror * > wulf_unit, "too much zero page"
        .endvirtual

; A = the high byte of |\1|, X and \2 its low one
size_of .macro
        ldx \1
        lda \1 + 1
        bpl +
        lda #0
        sec
        sbc \1
        tax
        lda #0
        sbc \1 + 1
+       stx \2
        .endm

k_unit  tax                     ; c's x: left + unit * step
        lda left
        sta cx
        lda left + 1
        sta cx + 1
        cpx #0
        beq +
-       clc
        lda cx
        adc step
        sta cx
        lda cx + 1
        adc step + 1
        sta cx + 1
        dex
        bne -
+
        .if WF_TYPE == WF_1581
        lda #0
        sta room
        sta room + 1
        lda #<983               ; 0.49 round -0.25 (0.49^2 = 983 / 4096)
        ldx #>983
        ldy #$04
        jsr circle
        lda #235                ; 0.24 round -1
        ldx #0
        ldy #$10
        jsr circle
        .endif
        lda top
        sta cy
        lda top + 1
        sta cy + 1
        lda wfn_bytes
        sta rows

next
        .if WF_TYPE == WF_1581
        lda room
        ora room + 1
        beq +
        #size_of cy, ay
        cmp #$08
        bcs +
        jsr square
        cmp room + 1
        bne room_left
        cpx room
room_left
        bcs +
        jmp inside              ; in the circle
+
        .endif
        lda #0                  ; a point: z = 0
        sta x
        sta x + 1
        sta y
        sta y + 1
        sta steps
turn    lda steps
        cmp limit
        beq inside
        inc steps
        #size_of x, ax
        cmp #$20                ; 2.0 or more: out
        bcs far
        sta ax + 1
        #size_of y, ay
        cmp #$20
        bcs far
        sta ay + 1
        sec                     ; | |x| - |y| |
        lda ax
        sbc ay
        sta d2
        lda ax + 1
        sbc ay + 1
        sta d2 + 1
        lda ax + 1
        ldx ax
        jsr square
        stx x2
        sta x2 + 1
        lda ay + 1
        ldx ay
        jsr square
        stx y2
        sta y2 + 1
        clc
        txa
        adc x2
        sta ay
        lda x2 + 1
        adc y2 + 1
        sta ay + 1
        cmp #$40                ; |z| is 2 or more: out
        bcc on
far     lda steps
        .byte $2c               ; (bit: skips the next instruction)
inside  lda #0
        jsr wfn_emit
        clc                     ; the next row
        lda cy
        adc step
        sta cy
        lda cy + 1
        adc step + 1
        sta cy + 1
        dec rows
        beq +
        jmp next
+       rts

on      #size_of d2, d2
        jsr square
        stx d2
        sta d2 + 1
        sec                     ; 2 |x| |y|
        lda ay
        sbc d2
        tax
        lda ay + 1
        sbc d2 + 1
        tay
        lda x + 1               ; its sign
        eor y + 1
        bmi +
        txa                     ; y = 2 x y + cy
        clc
        adc cy
        sta y
        tya
        adc cy + 1
        sta y + 1
        jmp ++
+       stx d2
        sty d2 + 1
        sec
        lda cy
        sbc d2
        sta y
        lda cy + 1
        sbc d2 + 1
        sta y + 1
+       sec                     ; x = x^2 - y^2 + cx
        lda x2
        sbc y2
        tax
        lda x2 + 1
        sbc y2 + 1
        tay
        txa
        clc
        adc cx
        sta x
        tya
        adc cx + 1
        sta x + 1
        jmp turn

        .if WF_TYPE == WF_1581
; room = X A - (cx + Y / 16)^2, if that is not below 0
circle  sta d2
        stx d2 + 1
        lda cx
        sta ax
        tya
        clc
        adc cx + 1
        sta ax + 1
        #size_of ax, ax
        cmp #$20
        bcs +
        jsr square
        stx x2
        sta x2 + 1
        sec
        lda d2
        sbc x2
        tax
        lda d2 + 1
        sbc x2 + 1
        bcc +
        stx room
        sta room + 1
+       rts
        .endif

; A (high), X (low) = that number squared, below 2.0 ($2000)
square  stx low
        sta high
        txa                     ; high: the high 7 bits of 13; mb: the low 6
        asl
        rol high
        asl
        rol high
        txa
        and #63
        .if WF_TYPE != WF_1581
        lsr
        .endif
        sta mb
        .if WF_TYPE == WF_1581
        clc                     ; high * low / 32 = ((high + low)^2 - (high - low)^2) / 4 / 32
        lda high
        adc mb
        tay
        sec
        lda high
        sbc mb
        bcs +
        eor #$ff
        adc #1
+       tax
        sec
        lda quarters_lo,y
        sbc quarters_lo,x
        lda quarters_hi,y
        sbc quarters_hi,x
        clc
        .else
        lda #0
        .rept 6
        bcc +
        clc
        adc high
+       ror
        ror mb
        .endrept
        asl mb
        rol
        .endif
        ldx high
        adc squares_lo,x        ; (C = 0)
        sta low
        lda squares_hi,x
        adc #0
        ldx low
        rts

squares_lo .byte <(range(128) * range(128))
squares_hi .byte >(range(128) * range(128))
        .if WF_TYPE == WF_1581
quarters_lo .byte <(range(191) * range(191) / 4 * 8)
quarters_hi .byte >(range(191) * range(191) / 4 * 8)
        .endif
        .cerror * > WFK_END, "too long by ", * - WFK_END
