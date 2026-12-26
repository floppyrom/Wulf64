; src/c64/isntsc.inc - which C64 is this? setup.s (wf_install), krill.inc and tools/raster.py use
; it.
;
; isntsc: C = 1 on an NTSC C64 (262 or 263 raster lines), C = 0 as soon as a line past 263 is seen
; (PAL: 312). It looks for about four frames at most. The interrupts may be on: a handler that hides
; every line from 264 on makes a PAL C64 look like NTSC. Uses A, X, Y
isntsc  .proc
        ldx #0
        ldy #14                 ; (14 * 256 looks, 23 cycles each)
look    lda $d011               ; bit 7: bit 8 of the line, before and after the low byte
        bpl next
        lda $d012
        cmp #8
        bcc next
        bit $d011
        bpl next
        clc
        rts
next    dex
        bne look
        dey
        bne look
        sec
        rts
        .endproc
