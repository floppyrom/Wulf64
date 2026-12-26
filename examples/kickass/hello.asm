// hello.asm - the hello example for KickAssembler, in the short form (docs/short-form.md): the
// drives draw an animated pattern into the screen, the C64 only shows it. A key ends it. Both sides
// are in this file, and one command makes hello.prg and hello.d64:
//
//      java -jar KickAss.jar hello.asm -libdir ../../include/kickass -libdir ../../prebuilt

#import "wfeasy.asm"

.disk [filename="hello.d64", name="WULF64 HELLO", id="64"] {
        [name="HELLO", type="prg", segments="Default"]
}

.const SCREEN = $0400
.const COLRAM = $d800
.const CHARSET = $3800
.const GETIN = $ffe4                    // KERNAL: a key (0: none)

        BasicUpstart2(start)
start:  jsr colours
        wulf_start()                    // find the drives, start them, send the kernel
        wulf_columns(SCREEN, 40, 25)    // a frame: 40 columns of 25 rows, into the screen
loop:   wulf_frame()                    // the drives compute the next frame
        wulf_wait()                     // it is on the screen
shown:  jsr GETIN
        beq loop
        wulf_stop()                     // the drives back to their DOS
        jmp $ff81                       // the usual screen, then back to BASIC

// colours: a character set of 16 shades, black through purple and pink to yellow
colours:
        ldx #0
!:      lda shades,x
        sta CHARSET + $40 * 8,x
        inx
        bpl !-
        ldx #0
!:      lda #$40                        // a black screen first
        sta SCREEN,x
        sta SCREEN + $100,x
        sta SCREEN + $200,x
        sta SCREEN + $2e8,x
        lda #8 | 7                      // multicolour, %11 yellow
        sta COLRAM,x
        sta COLRAM + $100,x
        sta COLRAM + $200,x
        sta COLRAM + $2e8,x
        inx
        bne !-
        lda #0                          // %00 black, and the border
        sta $d020
        sta $d021
        lda #4                          // %01 purple
        sta $d022
        lda #10                         // %10 pink
        sta $d023
        lda #$18                        // multicolour characters
        sta $d016
        lda #$1e                        // screen $0400, characters at CHARSET
        sta $d018
        rts

shades: .byte $00, $00, $00, $00, $00, $00, $00, $00, $44, $00, $04, $00, $44, $00, $04, $00
        .byte $44, $10, $44, $01, $44, $10, $44, $01, $54, $11, $44, $11, $54, $11, $44, $11
        .byte $55, $11, $55, $11, $55, $11, $55, $11, $55, $55, $55, $55, $55, $55, $55, $55
        .byte $99, $55, $59, $55, $99, $55, $59, $55, $99, $65, $99, $56, $99, $65, $99, $56
        .byte $a9, $66, $99, $66, $a9, $66, $99, $66, $aa, $66, $aa, $66, $aa, $66, $aa, $66
        .byte $aa, $aa, $aa, $aa, $aa, $aa, $aa, $aa, $ee, $aa, $ae, $aa, $ee, $aa, $ae, $aa
        .byte $ee, $ba, $ee, $ab, $ee, $ba, $ee, $ab, $fe, $bb, $ee, $bb, $fe, $bb, $ee, $bb
        .byte $ff, $bb, $ff, $bb, $ff, $bb, $ff, $bb, $ff, $ff, $ff, $ff, $ff, $ff, $ff, $ff

// The drive side: one screen column per call. For frame f, column u and row r three moving sine
// waves are added up and turned into a shade:
//
//     ramp[(sin[u * 4 + f] + sin[r * 6 + f * 2] + sin[u + r + f * 3]) / 16]
.macro wulf_kernel(wfn_emit) {
.const fa = WFK_ZP                      // per frame: f, f * 2 and f * 3
.const fb = WFK_ZP + 1
.const fc = WFK_ZP + 2
.const wa = WFK_ZP + 3                  // per column: the first wave
.const tb = WFK_ZP + 4                  // the second and the third wave, row by row
.const tc = WFK_ZP + 5
.const sum = WFK_ZP + 6

// once a frame: what all columns share
k_begin:
        lda wfn_frame
        sta fa
        asl
        sta fb
        clc
        adc fa
        sta fc
        rts

// once, at the start: the tables are in the program
k_init: rts

// column A: 25 bytes, top to bottom
k_unit: pha
        clc
        adc fc
        sta tc
        pla
        asl
        asl
        clc
        adc fa
        and #63
        tax
        lda sin,x
        sta wa
        lda fb
        sta tb
        ldy #25
row:    lda tb
        and #63
        tax
        lda sin,x
        clc
        adc wa
        sta sum
        lda tc
        and #63
        tax
        lda sin,x
        clc
        adc sum
        lsr
        lsr
        lsr
        lsr
        tax
        lda ramp,x
        jsr wfn_emit                    // one result byte
        lda tb                          // the next row
        clc
        adc #6
        sta tb
        inc tc
        dey
        bne row
        rts

sin:    .byte 32, 35, 38, 41, 44, 46, 49, 51, 54, 56, 58, 59, 61, 62, 62, 63
        .byte 63, 63, 62, 62, 61, 59, 58, 56, 54, 51, 49, 46, 44, 41, 38, 35
        .byte 32, 28, 25, 22, 19, 17, 14, 12,  9,  7,  5,  4,  2,  1,  1,  0
        .byte  0,  0,  1,  1,  2,  4,  5,  7,  9, 12, 14, 17, 19, 22, 25, 28
ramp:   .byte $40, $40, $41, $43, $45, $47, $48, $4a, $4c, $4e, $4f, $4f
}

#import "wfend.asm"
