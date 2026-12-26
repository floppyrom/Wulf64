; hello.s - the hello example in the short form: the drives draw an animated pattern into the
; screen, the C64 only shows it. A key ends it.
;
;       python3 tools/easy.py examples/short/hello.s examples/short/kernel.s

        .include "wfeasy.inc"

SCREEN  = $0400
COLRAM  = $d800
CHARSET = $3800
GETIN   = $ffe4                 ; KERNAL: a key (0: none)

        #wulf_basic start
start   jsr colours
        #wulf_start                     ; find the drives, start them, send the kernel
        #wulf_columns SCREEN, 40, 25    ; a frame: 40 columns of 25 rows, into the screen
loop    #wulf_frame                     ; the drives compute the next frame
        #wulf_wait                      ; it is on the screen
shown   jsr GETIN
        beq loop
        #wulf_stop                      ; the drives back to their DOS
        jmp $ff81                       ; the usual screen, then back to BASIC

; colours: a character set of 16 shades, black through purple and pink to yellow
colours ldx #0
-       lda shades,x
        sta CHARSET + $40 * 8,x
        inx
        bpl -
        ldx #0
-       lda #$40                ; a black screen first
        sta SCREEN,x
        sta SCREEN + $100,x
        sta SCREEN + $200,x
        sta SCREEN + $2e8,x
        lda #8 | 7              ; multicolour, %11 yellow
        sta COLRAM,x
        sta COLRAM + $100,x
        sta COLRAM + $200,x
        sta COLRAM + $2e8,x
        inx
        bne -
        lda #0                  ; %00 black, and the border
        sta $d020
        sta $d021
        lda #4                  ; %01 purple
        sta $d022
        lda #10                 ; %10 pink
        sta $d023
        lda #$18                ; multicolour characters
        sta $d016
        lda #$1e                ; screen $0400, characters at CHARSET
        sta $d018
        rts

shades  .byte $00, $00, $00, $00, $00, $00, $00, $00, $44, $00, $04, $00, $44, $00, $04, $00
        .byte $44, $10, $44, $01, $44, $10, $44, $01, $54, $11, $44, $11, $54, $11, $44, $11
        .byte $55, $11, $55, $11, $55, $11, $55, $11, $55, $55, $55, $55, $55, $55, $55, $55
        .byte $99, $55, $59, $55, $99, $55, $59, $55, $99, $65, $99, $56, $99, $65, $99, $56
        .byte $a9, $66, $99, $66, $a9, $66, $99, $66, $aa, $66, $aa, $66, $aa, $66, $aa, $66
        .byte $aa, $aa, $aa, $aa, $aa, $aa, $aa, $aa, $ee, $aa, $ae, $aa, $ee, $aa, $ae, $aa
        .byte $ee, $ba, $ee, $ab, $ee, $ba, $ee, $ab, $fe, $bb, $ee, $bb, $fe, $bb, $ee, $bb
        .byte $ff, $bb, $ff, $bb, $ff, $bb, $ff, $bb, $ff, $ff, $ff, $ff, $ff, $ff, $ff, $ff

        .include "wfend.inc"
