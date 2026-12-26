; particles.s - a ready-made drive program (docs/ready-made.md): a fountain of up to 255 particles.
; Parameters: where they come out (x, y), how fast they rise, how far they spread and gravity. A
; particle comes back as x, y and its age. No drive remembers a particle: where it is follows from
; its number and the frame, so any drive can compute any of them. models.py has the arithmetic.

        .include "wfkeasy.inc"

x0      = wfn_param
y0      = wfn_param + 1
power   = wfn_param + 2
spread  = wfn_param + 3
gravity = wfn_param + 4

        .virtual WFK_ZP
age     .byte ?                 ; 0-63
ma      .byte ?
mb      .byte ?
place_x .byte ?
place_y .word ?
hidden  .byte ?
        .endvirtual

; A = mix(A): a byte that looks random; uses mb
mix     .macro
        sta mb                  ; v ^= v << 3
        asl
        asl
        asl
        eor mb
        sta mb                  ; v ^= v >> 5
        lsr
        lsr
        lsr
        lsr
        lsr
        eor mb
        sta mb                  ; v ^= v << 4
        asl
        asl
        asl
        asl
        eor mb
        .endm

k_unit  tay                     ; the clock: frame + 37 * unit (its low byte)
        asl
        asl
        asl
        sta mb
        tya
        clc
        adc mb                  ; 9 units
        asl
        asl
        sta mb                  ; 36
        tya
        clc
        adc mb
        clc
        adc wfn_frame
        tax
        and #63
        sta age
        lda wfn_frame + 1
        adc #0
        sta ma                  ; the life: clock / 64
        txa
        asl
        rol ma
        asl
        rol ma
        lda ma                  ; seed = unit * 29 + life * 73 + 1
        asl
        asl
        asl
        clc
        adc ma                  ; 9 lives
        asl
        asl
        asl
        clc
        adc ma                  ; 73
        sta ma
        sty mb                  ; 29 units = 32 units - 3 units
        tya
        asl
        clc
        adc mb
        sta mb
        tya
        asl
        asl
        asl
        asl
        asl
        sec
        sbc mb
        sec                     ; (+ 1)
        adc ma
        #mix
        pha                     ; how far to the side
        clc
        adc #119
        #mix
        and #$1f                ; how much slower than the fastest
        sta mb
        lda power
        sec
        sbc mb
        bcs +
        lda #0
+       ldx age
        jsr times               ; the way up: (up * age) / 32
        asl mb
        rol
        asl mb
        rol
        asl mb
        rol
        tax
        lda #0
        rol
        sta hidden
        stx mb
        sec
        lda y0
        sbc mb
        sta place_y
        lda #0
        sbc hidden
        sta place_y + 1
        ldy age                 ; the way down: (age^2 / 64) * gravity / 32
        lda falls,y
        tax
        lda gravity
        jsr times
        asl mb
        rol
        asl mb
        rol
        asl mb
        rol
        tax
        lda #0
        rol
        sta hidden
        txa
        clc
        adc place_y
        sta place_y
        lda hidden
        adc place_y + 1
        sta hidden              ; (0: on the screen)
        pla                     ; to the side: (|side| * spread / 256) * age / 64
        pha
        bpl +
        eor #$ff
        clc
        adc #1
+       ldx spread
        jsr times
        ldx age
        jsr times
        asl mb
        rol
        asl mb
        rol
        sta mb
        pla
        bmi +
        lda x0
        clc
        adc mb
        jmp ++
+       lda x0                  ; x0 - A = not (not x0 + A)
        eor #$ff
        clc
        adc mb
        eor #$ff
+       bcc +
        ror hidden              ; (C = 1: off the screen)
+       jsr wfn_emit
        lda place_y
        ldx hidden
        beq +
        lda #$ff
+       jsr wfn_emit
        lda age
        jmp wfn_emit

; A = the high byte of A X, mb the low one
times   sta ma
        stx mb
        lda #0
        lsr mb
        .rept 8
        bcc +
        clc
        adc ma
+       ror
        ror mb
        .endrept
        rts

falls   .byte range(64) * range(64) / 64
        .cerror * > WFK_END, "too long"
