; kernel.s - the drive side of hello.s: one screen column per call. For frame f, column u and row r
; three moving sine waves are added up and turned into a shade:
;
;     ramp[(sin[u * 4 + f] + sin[r * 6 + f * 2] + sin[u + r + f * 3]) / 16]

        .include "wfkeasy.inc"

fa      = WFK_ZP                ; per frame: f, f * 2 and f * 3
fb      = WFK_ZP + 1
fc      = WFK_ZP + 2
wa      = WFK_ZP + 3            ; per column: the first wave
tb      = WFK_ZP + 4            ; where the second and the third wave are, row by row
tc      = WFK_ZP + 5
sum     = WFK_ZP + 6

; once a frame: what all columns share
k_begin lda wfn_frame
        sta fa
        asl
        sta fb
        clc
        adc fa
        sta fc
        rts

; column A: 25 bytes, top to bottom
k_unit  pha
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
row     lda tb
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
        jsr wfn_emit            ; one result byte
        lda tb                  ; the next row
        clc
        adc #6
        sta tb
        inc tc
        dey
        bne row
        rts

sin     .byte 32, 35, 38, 41, 44, 46, 49, 51, 54, 56, 58, 59, 61, 62, 62, 63
        .byte 63, 63, 62, 62, 61, 59, 58, 56, 54, 51, 49, 46, 44, 41, 38, 35
        .byte 32, 28, 25, 22, 19, 17, 14, 12,  9,  7,  5,  4,  2,  1,  1,  0
        .byte  0,  0,  1,  1,  2,  4,  5,  7,  9, 12, 14, 17, 19, 22, 25, 28
ramp    .byte $40, $40, $41, $43, $45, $47, $48, $4a, $4c, $4e, $4f, $4f
