; kernel.s - the drive side of the screens example: one screen column per unit, 24 rows.
;
; Byte r of unit u in frame f, with the frame's two parameter bytes p0 and p1 (screens.s computes
; them; model.py has the same formula):
;
; RAMP[(SIN[(u * 4 + p0) & 63] + SIN[(r * 8 + p1) & 63] + SIN[(u * 2 - r * 2 + f * 3) & 63]) >> 4]
;
; The parameters show how the C64 steers the drives every frame: p0 is a sway the C64 computes, p1
; scrolls the rows.

        .weak
WF_TYPE = WF_1541
        .endweak
        .include "wfkernel.inc"

col     = WFK_ZP                ; the column
row     = WFK_ZP + 1
left    = WFK_ZP + 2            ; columns left in the run
ta      = WFK_ZP + 3            ; per column: SIN[(u * 4 + p0) & 63]
tc      = WFK_ZP + 4            ; per column: (u * 2 + f * 3) & 63
f3      = WFK_ZP + 5            ; per frame: f * 3 & 63
zt      = WFK_ZP + 6

        * = WFK_START - 2
        .word WFK_START
        jmp k_init
        jmp k_frame
        jmp k_begin

k_init  rts

k_begin lda wfn_frame           ; f * 3 & 63
        asl
        clc
        adc wfn_frame
        and #63
        sta f3
        rts

k_frame lda wfn_first
        sta col
        lda wfn_count
        sta left
k_col   lda col                 ; SIN[(u * 4 + p0) & 63]
        asl
        asl
        clc
        adc wfn_param           ; p0
        and #63
        tax
        lda sin,x
        sta ta
        lda col                 ; (u * 2 + f * 3)
        asl
        clc
        adc f3
        sta tc
        lda #0
        sta row
k_row   lda row                 ; SIN[(r * 8 + p1) & 63]
        asl
        asl
        asl
        clc
        adc wfn_param + 1       ; p1
        and #63
        tax
        lda sin,x
        clc
        adc ta
        sta zt
        lda row                 ; SIN[(u * 2 + f * 3 - r * 2) & 63]
        asl
        eor #$ff
        sec
        adc tc
        and #63
        tax
        lda sin,x
        clc
        adc zt
        lsr                     ; 0 .. 189 -> 0 .. 11
        lsr
        lsr
        lsr
        tax
        lda ramp,x
        jsr wfn_emit
        inc row
        lda row
        cmp #24
        bne k_row
        inc col
        dec left
        bne k_col
        rts

; SIN[i] = round(31.5 + 31.5 * sin(2 pi i / 64))
sin     .byte 32, 35, 38, 41, 44, 46, 49, 51, 54, 56, 58, 59, 61, 62, 62, 63
        .byte 63, 63, 62, 62, 61, 59, 58, 56, 54, 51, 49, 46, 44, 41, 38, 35
        .byte 32, 28, 25, 22, 19, 17, 14, 12,  9,  7,  5,  4,  2,  1,  1,  0
        .byte  0,  0,  1,  1,  2,  4,  5,  7,  9, 12, 14, 17, 19, 22, 25, 28
ramp    .byte $40, $40, $41, $43, $45, $47, $48, $4a, $4c, $4e, $4f, $4f    ; (model.py RAMP:
                                                                            ; shades)

        .cerror * > WFK_END, "the kernel is larger than the 1541's window"
