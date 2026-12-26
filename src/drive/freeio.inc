; freeio.inc - free mode byte transfers (see free.inc): fget, and with SAFE = 1 fsend

        .if SAFE
; fget: a byte from the C64, two bits per pair of ATN edges, read while ATN is asserted: DATA,
; then CLK, MSB first. Keeps Y
fget    ldx #4
-       bit PORT                ; ATN released
        bmi -
-       bit PORT                ; ATN asserted: the bits
        bpl -
        lda PORT
        lsr                     ; C = DATA
        rol fin
        lsr
        lsr                     ; C = CLK
        rol fin
        dex
        bne --
        lda fin
        rts

; fsend: Y = 0, fslot bytes from QBASE, two bits per pair of ATN edges, set while ATN is released
; for the C64 to read while it is asserted: DATA, then CLK, MSB first, a pulled line for a 1.
; Then the lines released on the next release, and back with ATN asserted
fsend   ldy #0
fs_byte lda QBASE,y
        sta fin
        ldx #4
fs_pair lda #BASE
        asl fin
        bcc +
        ora #DATA_OUT
+       asl fin
        bcc +
        ora #CLK_OUT
+
-       bit PORT                ; ATN released
        bmi -
        sta PORT
-       bit PORT                ; ATN asserted: the C64 reads
        bpl -
        dex
        bne fs_pair
        iny
        cpy fslot
        bne fs_byte
-       bit PORT                ; the end: lines released
        bmi -
        lda #BASE
        sta PORT
-       bit PORT
        bpl -
        rts
        .else
; fget: a byte from the C64, two bits per ATN edge (DATA, then CLK), LSB first; ends with ATN
; asserted. Keeps Y
fget    ldx #2
-       bit PORT                ; ATN released
        bmi -
        lda PORT
        lsr                     ; C = DATA
        ror fin
        lsr
        lsr                     ; C = CLK
        ror fin
-       bit PORT                ; ATN asserted
        bpl -
        lda PORT
        lsr
        ror fin
        lsr
        lsr
        ror fin
        dex
        bne --
        lda fin
        rts
        .endif
