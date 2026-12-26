; kernel.s - the drive side of the hello example: a kernel that draws one screen column per unit.
;
; The job (hello.s) has 40 units of 25 bytes: unit u is screen column u, byte r is the character
; at row r. For frame f the character is
;
;     RAMP[(SIN[(u * 4 + f) & 63] + SIN[(r * 6 + f * 2) & 63] + SIN[(u + r + f * 3) & 63]) >> 4]
;
; three moving sine waves added up and turned into a shade. Every node computes the columns the
; framework gives it; which node computes which column does not change a byte (the workload
; contract, docs/concepts.md). model.py has the same formula in Python; run.py compares the screen
; with it.
;
; Built once per drive family (build.py): WF_TYPE = WF_1541 (also runs on the 1570 and 1571,
; which share the 1541's memory map) and WF_TYPE = WF_1581.

        .weak
WF_TYPE = WF_1541
        .endweak
        .include "wfkernel.inc"         ; the memory map and the wfn_* variables of WF_TYPE

; zero page: a kernel may use WFK_ZP .. WFK_ZPEND - 1 (and WFK_ZP2 .. $ff)
col     = WFK_ZP                ; the column being computed
row     = WFK_ZP + 1            ; the row
left    = WFK_ZP + 2            ; columns left in this run
fa      = WFK_ZP + 3            ; per frame: f, f * 2, f * 3 (mod 64)
fb      = WFK_ZP + 4
fc      = WFK_ZP + 5
ta      = WFK_ZP + 6            ; per column: SIN[(u * 4 + f) & 63]
tc      = WFK_ZP + 7            ; per column: (u + f * 3) & 63, the third wave's start
zt      = WFK_ZP + 8            ; the sum of the waves

; A kernel binary is its load address, then the three entries of the header (the kernel ABI).
        * = WFK_START - 2
        .word WFK_START
        jmp k_init              ; once, after the upload
        jmp k_frame             ; once per run of units (one or more times per frame)
        jmp k_begin             ; once per frame, before the first k_frame

; k_init: nothing to build here: the tables are part of the binary.
k_init  rts

; k_begin: the per-frame work, done once per frame rather than once per unit.
k_begin lda wfn_frame           ; the frame number (low byte is enough: everything is mod 64)
        and #63
        sta fa
        asl
        and #63
        sta fb                  ; f * 2
        clc
        adc fa
        and #63
        sta fc                  ; f * 3
        rts

; k_frame: units wfn_first .. wfn_first + wfn_count - 1. Each unit's 25 bytes go to wfn_emit in
; order; the C64 side puts them into the column (the job's WF_COLUMNS layout).
k_frame lda wfn_first
        sta col
        lda wfn_count
        sta left
k_col   lda col                 ; the first wave depends on the column only
        asl
        asl
        clc
        adc fa
        and #63
        tax
        lda sin,x
        sta ta
        lda col
        clc
        adc fc
        sta tc
        lda #0
        sta row
k_row   lda row                 ; second wave: (r * 6 + f * 2) & 63
        asl
        adc row                 ; (C is clear: row * 3 < 256)
        asl
        adc fb
        and #63
        tax
        lda sin,x
        clc
        adc ta
        sta zt
        lda row                 ; third wave: (u + r + f * 3) & 63
        clc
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
        jsr wfn_emit            ; one result byte; X and Y are kept
        inc row
        lda row
        cmp #25
        bne k_row
        inc col
        dec left
        bne k_col
        rts

; SIN[i] = round(31.5 + 31.5 * sin(2 pi i / 64)), 0 .. 63
sin     .byte 32, 35, 38, 41, 44, 46, 49, 51, 54, 56, 58, 59, 61, 62, 62, 63
        .byte 63, 63, 62, 62, 61, 59, 58, 56, 54, 51, 49, 46, 44, 41, 38, 35
        .byte 32, 28, 25, 22, 19, 17, 14, 12,  9,  7,  5,  4,  2,  1,  1,  0
        .byte  0,  0,  1,  1,  2,  4,  5,  7,  9, 12, 14, 17, 19, 22, 25, 28
; the shades, dark to light: hello.s's characters $40-$4f (model.py RAMP)
ramp    .byte $40, $40, $41, $43, $45, $47, $48, $4a, $4c, $4e, $4f, $4f

        .cerror * > WFK_END, "the kernel is larger than the 1541's window"
