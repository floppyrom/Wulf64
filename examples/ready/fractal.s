; fractal.s - a flight into the Mandelbrot set, with the ready-made drive program fractal. A key
; ends it.
;
;       python3 tools/easy.py examples/ready/fractal.s fractal

        .include "wfeasy.inc"
        .include "wfready.inc"

SCREENS = $3000                 ; two of them, $3000 and $3400: one is shown, one is drawn
CHARSET = $3800                 ; 32 shades
GETIN   = $ffe4                 ; KERNAL: a key (0: none)
STEPS   = 31                    ; the most steps a point may take: the last character

        #wulf_basic start
start   jsr screen_on
        #wulf_start                     ; find the drives, start them, send the drive program
        #fractal SCREENS                ; a frame: a screen of characters
        lda #STEPS
        sta fractal_limit
loop    ldy place                       ; the next view on the way: left, top, step
        ldx #0
-       lda way,y
        sta fractal_left,x
        iny
        inx
        cpx #6
        bne -
        #wulf_frame
        #wulf_wait
shown   lda wulf_number                 ; show it, and draw into the other one next
        and #1
        bne +
        lda #$ce                        ; the screen at $3000, the characters at $3800
        sta $d018
        #wulf_dest SCREENS + $400
        jmp ++
+       lda #$de
        sta $d018
        #wulf_dest SCREENS
+       lda place                       ; there and back
        clc
        adc #6
        cmp #way_end - way
        bne +
        lda #0
+       sta place
        jsr GETIN
        bne +
        jmp loop
+       #wulf_stop
        jmp $ff81
place   .byte 0

screen_on
        ldx #0
-       lda shades,x
        sta CHARSET,x
        lda #0
        sta SCREENS,x
        sta SCREENS + $100,x
        sta SCREENS + $200,x
        sta SCREENS + $300,x
        lda #8 | 1              ; multicolour, %11 white
        sta $d800,x
        sta $d900,x
        sta $da00,x
        sta $dae8,x
        inx
        bne -
        stx $d020
        stx $d021               ; %00 black
        lda #6                  ; %01 blue
        sta $d022
        lda #3                  ; %10 cyan
        sta $d023
        lda #$18                ; multicolour characters
        sta $d016
        lda #$ce
        sta $d018
        rts

; the way: 21 views from the whole set down to its coast, and back. Numbers have 12 bits after the
; point
way     .for i := 0, i < 42, i += 1
distance := 348 * exp(-0.153 * (i < 21 ? i : 41 - i))
step    := round(distance)
        .sint round(4096 * (-1.0829 + 0.46 * distance / 348)) - 20 * step
        .sint round(4096 * 0.3026 * (1 - distance / 348)) - 12 * step
        .sint step
        .endfor
way_end .cerror way_end - way > 255, "the way is too long"

; the characters: 0 black, the others dithered from black through blue and cyan to white and back
bayer   = [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5]
shades  .for i := 0, i < 32, i += 1
level   := i * 3
level   := level > 47 ? 94 - level : level
        .for y := 0, y < 8, y += 1
row     := 0
        .for x := 0, x < 4, x += 1
pixel   := (level >> 4) + ((level & 15) > bayer[(y & 3) * 4 + x] ? 1 : 0)
row     := row << 2 | (pixel > 3 ? 3 : pixel)
        .endfor
        .byte row
        .endfor
        .endfor

        .include "wfend.inc"
