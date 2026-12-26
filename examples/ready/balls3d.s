; balls3d.s - eight balls at the corners of a cube, with the ready-made drive program balls3d. The
; drives turn them and put them in order, the nearest first: the C64 only sets its eight sprites,
; and the nearer ball covers the farther one. A key ends it.
;
;       python3 tools/easy.py examples/ready/balls3d.s balls3d

        .include "wfeasy.inc"
        .include "wfready.inc"

balls   = $5000                 ; as the drives send them: x, y, depth, number
IMAGES  = $3000                 ; four sizes of a ball
GETIN   = $ffe4                 ; KERNAL: a key (0: none)

        #wulf_basic start
start   jsr sprites_on
        #wulf_start                     ; find the drives, start them, send the drive program
        #balls3d_object cube, 8         ; three signed bytes a ball
        #balls3d balls, 8               ; a frame: eight balls
        lda #160
        sta balls3d_size
        lda #128                        ; the middle of the screen
        sta balls3d_x
        lda #100
        sta balls3d_y
loop    #wulf_frame
        #wulf_wait
shown   jsr show
        inc balls3d_turn                ; turn a little further
        lda balls3d_turn + 1
        clc
        adc #2
        sta balls3d_turn + 1
        inc balls3d_turn + 2
        jsr GETIN
        beq loop
        lda #0
        sta $d015
        #wulf_stop
        jmp $ff81

; the balls into the sprites, below the picture; sprite 0 covers all others
show    bit $d011
        bpl show
        ldx #7 * 4
        ldy #7
-       lda balls,x             ; x: ball x + 32 pixels, less half a sprite, + the border's 24
        clc
        adc #32 - 12 + 24
        sta place
        rol high                ; its ninth bit
        lda balls + 1,x
        cmp #200
        bcc +
        lda #-39                ; (off the screen)
+       clc
        adc #50 - 10
        sta place + 1
        lda balls + 2,x         ; the size: near ones are larger
        asl
        rol
        rol
        and #3
        ora #IMAGES / 64
        sta $07f8,y
        lda balls + 3,x         ; every ball its own colour
        tax
        lda colours,x
        sta $d027,y
        tya
        pha
        asl
        tax
        lda place
        sta $d000,x
        lda place + 1
        sta $d001,x
        pla
        tay
        asl
        asl
        tax
        dex
        dex
        dex
        dex
        dey
        bpl -
        lda high
        sta $d010
        rts
place   .word 0
high    .byte 0
colours .byte 6, 14, 3, 13, 2, 10, 7, 4

sprites_on
        ldx #0
        lda #$20                ; an empty black screen
-       sta $0400,x
        sta $0500,x
        sta $0600,x
        sta $06e8,x
        inx
        bne -
        stx $d020
        stx $d021
-       lda shapes,x
        sta IMAGES,x
        inx
        bne -
        stx $d017
        stx $d01c
        stx $d01d
        stx $d01b
        dex
        stx $d015
        rts

cube    .char -66, -66, -66,  66, -66, -66,  -66, 66, -66,  66, 66, -66
        .char -66, -66,  66,  66, -66,  66,  -66, 66,  66,  66, 66,  66

shapes
        .byte $00, $00, $00, $00, $00, $00, $00, $00, $00, $00, $00, $00, $00, $00, $00, $00
        .byte $7e, $00, $00, $9f, $00, $01, $3f, $80, $01, $7f, $80, $03, $fd, $c0, $03, $fe
        .byte $c0, $03, $f5, $c0, $01, $fe, $80, $01, $d5, $80, $00, $eb, $00, $00, $7e, $00
        .byte $00, $00, $00, $00, $00, $00, $00, $00, $00, $00, $00, $00, $00, $00, $00, $00
        .byte $00, $00, $00, $00, $00, $00, $00, $00, $00, $00, $3c, $00, $00, $ff, $00, $01
        .byte $3f, $80, $02, $3f, $c0, $06, $7f, $60, $07, $ff, $a0, $07, $fd, $60, $07, $ff
        .byte $a0, $07, $f5, $20, $07, $fe, $a0, $07, $d4, $60, $03, $aa, $40, $01, $91, $80
        .byte $00, $ef, $00, $00, $3c, $00, $00, $00, $00, $00, $00, $00, $00, $00, $00, $00
        .byte $00, $00, $00, $00, $00, $00, $00, $ff, $00, $01, $7f, $80, $00, $3f, $c0, $04
        .byte $3f, $e0, $0c, $7f, $f0, $0f, $ff, $50, $1f, $ff, $f8, $1f, $ff, $48, $1f, $ff
        .byte $a8, $1f, $f5, $08, $1f, $fe, $98, $0f, $d5, $10, $0f, $fa, $10, $05, $50, $20
        .byte $02, $a8, $40, $01, $81, $80, $00, $ff, $00, $00, $00, $00, $00, $00, $00, $00
        .byte $00, $7e, $00, $01, $ff, $80, $06, $7f, $e0, $08, $3f, $f0, $08, $7f, $f0, $10
        .byte $7f, $d8, $39, $ff, $ec, $3f, $ff, $54, $3f, $ff, $ec, $3f, $ff, $54, $3f, $ff
        .byte $a4, $3f, $f5, $44, $3f, $fe, $ac, $3f, $d5, $44, $3f, $fa, $ac, $15, $54, $08
        .byte $0e, $ea, $90, $0d, $40, $30, $06, $a0, $60, $01, $c3, $80, $00, $7e, $00, $00

        .include "wfend.inc"
