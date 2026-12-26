; kernel.s - @NAME@, the drive side: the code that runs on every drive. build.py assembles it for the
; 1541 family and for the 1581; model.py computes the same bytes, and test.py compares the two. The
; rules, the memory and the variables: Wulf64's docs/kernels.md.

        .include "wfkeasy.inc"

val     = WFK_ZP                ; the kernel's zero page starts here

; once, at the start: build tables here
k_init  rts

; once a frame, before its units: work that they all share
k_begin rts

; a unit (its number in A), here a screen column: 25 bytes, top to bottom
k_unit  asl                     ; val = unit * 5 + frame * 3
        asl
        clc
        adc wulf_unit
        clc
        adc wfn_frame           ; (the wfn_* variables are read-only)
        clc
        adc wfn_frame
        clc
        adc wfn_frame
        sta val
        ldy wfn_bytes           ; 25 rows
row     lda val
        lsr                     ; 16 steps of the ramp
        lsr
        lsr
        lsr
        tax
        lda ramp,x
        jsr wfn_emit            ; one result byte (keeps X and Y)
        lda val
        clc
        adc #9
        sta val
        dey
        bne row
        rts

; screen codes
ramp    .byte $20, $2e, $3a, $2d, $3d, $2b, $2a, $23, $a0, $23, $2a, $2b, $3d, $2d, $3a, $2e
