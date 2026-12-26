; kernel.s - the drive side of the fractal example: the Mandelbrot set, one screen row per unit.
;
; Unit r is screen row r, 40 characters. Character u of row r is the point c = (cx + i cy) / 32
; with cx = 3u - 84 and cy = 3r - 36 (square steps, as the characters are square), iterated
; z = z^2 + c in integers with 5 fraction bits until |z| leaves 2.0 or the frame's iteration limit
; (its one parameter byte) is reached. The character is a shade of fractal.s's character set: $40 +
; min(2 (n - 1), 15), or $50 (black) inside: dark far out, bright near the set. model.py has the
; same arithmetic. Squares come from a table; 2xy is (x + y)^2 - x^2 - y^2, so no multiply.
;
; The cost of a row depends on how many of its points lie in the set: the middle rows cost about 8
; times the top ones, and nobody knows which before computing them. That is what free mode is for.

        .weak
WF_TYPE = WF_1541
        .endweak
        .include "wfkernel.inc"

row     = WFK_ZP                ; the row (unit)
left    = WFK_ZP + 1            ; rows left in the run
col     = WFK_ZP + 2
n       = WFK_ZP + 3            ; iterations
cx      = WFK_ZP + 4            ; word
cy      = WFK_ZP + 6            ; word
zx      = WFK_ZP + 8            ; word: x
zy      = WFK_ZP + 10           ; word: y
x2      = WFK_ZP + 12           ; word: x^2
y2      = WFK_ZP + 14           ; word: y^2
t       = WFK_ZP + 16           ; word
ax      = WFK_ZP + 18           ; |x|

        * = WFK_START - 2
        .word WFK_START
        jmp k_init
        jmp k_frame
        jmp k_begin

k_init
k_begin rts

k_frame lda wfn_first
        sta row
        lda wfn_count
        sta left
k_row   lda row                 ; cy = 3r - 36, sign-extended
        asl
        clc
        adc row
        sec
        sbc #36
        sta cy
        lda #0
        sbc #0                  ; (C = 0 when 3r < 36: $ff)
        sta cy + 1
        lda #<-84               ; cx = -84
        sta cx
        lda #>-84
        sta cx + 1
        lda #0
        sta col
k_col   lda #0
        sta zx
        sta zx + 1
        sta zy
        sta zy + 1
        sta n
        beq iter                ; (always)

inside  lda #$50                ; reached the limit: inside the set (black)
        bne emit
out     lda n                   ; escaped after n iterations: shade min(2 (n - 1), 15)
        asl
        sec
        sbc #2
        cmp #15
        bcc +
        lda #15
+       ora #$40
emit    jsr wfn_emit
        clc                     ; cx += 3
        lda cx
        adc #3
        sta cx
        bcc +
        inc cx + 1
+       inc col
        lda col
        cmp #40
        beq +
        jmp k_col
+       inc row
        dec left
        beq +
        jmp k_row
+       rts

iter    lda n
        cmp wfn_param           ; the limit
        bcs inside
        lda zx                  ; |x| <= 64, else out
        ldy zx + 1
        jsr absv
        bcs out
        sta ax
        lda zy                  ; |y| <= 64, else out
        ldy zy + 1
        jsr absv
        bcs out
        tay
        lda sql,y               ; y^2
        sta y2
        lda sqh,y
        sta y2 + 1
        ldy ax                  ; x^2
        lda sql,y
        sta x2
        lda sqh,y
        sta x2 + 1
        clc                     ; x^2 + y^2 <= 128 (4.0), else out
        lda x2
        adc y2
        tax
        lda x2 + 1
        adc y2 + 1
        bne out
        cpx #129
        bcs out
        clc                     ; |x + y| (at most 128)
        lda zx
        adc zy
        tay
        lda zx + 1
        adc zy + 1
        bpl +
        tya
        eor #$ff
        tay
        iny
+       sec                     ; y = (x + y)^2 - x^2 - y^2 + cy
        lda sql,y
        sbc x2
        sta t
        lda sqh,y
        sbc x2 + 1
        sta t + 1
        sec
        lda t
        sbc y2
        sta t
        lda t + 1
        sbc y2 + 1
        sta t + 1
        clc
        lda t
        adc cy
        sta zy
        lda t + 1
        adc cy + 1
        sta zy + 1
        sec                     ; x = x^2 - y^2 + cx
        lda x2
        sbc y2
        sta t
        lda x2 + 1
        sbc y2 + 1
        sta t + 1
        clc
        lda t
        adc cx
        sta zx
        lda t + 1
        adc cx + 1
        sta zx + 1
        inc n
        jmp iter

; A = |the word in A (low), Y (high)| and C = 0 when it is at most 64; C = 1 when it is more
absv    cpy #0
        beq pos
        iny
        bne big                 ; (neither $00 nor $ff: far out)
        cmp #0
        beq big                 ; -256
        eor #$ff
        clc
        adc #1
pos     cmp #65
        rts
big     sec
        rts

; n * n >> 5 for n = 0 .. 128 (model.py's SQ)
sql
        .for i := 0, i < 129, i += 1
        .byte <(i * i >> 5)
        .endfor
sqh
        .for i := 0, i < 129, i += 1
        .byte >(i * i >> 5)
        .endfor

        .cerror * > WFK_END, "the kernel is larger than the 1541's window"
