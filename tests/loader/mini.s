; tests/loader/mini.s - the loader's small build (src/c64/ldr.s with LDR_MINI = 1, 256 bytes at
; LDR_AT) in x64sc: drive 8 alone, in its DOS; ld_boot (src/c64/ldboot.s) starts src/drive/ldr81.s,
; a sector first (the motor on), then two loads (the first timed), each its request put at
; LDR_AT + 6; then ld_dos. IRQ = 1: the raster interrupt of host.s throughout.
;
; RES ($c000): +0 $aa done, +3..+6 the first load's cycles (CIA 1 timers A/B from $ffffffff)

        .weak
IRQ     = 0
LDR_AT  = $8100
T1      = 61
S1      = 0
N1      = 12000
D1      = $1000
T2      = 63
S2      = 17
N2      = 9000
D2      = $4000
        .endweak
RES     = $c000

        * = $0801
        .word +, 2026
        .null $9e, format("%d", start)
+       .word 0

start   lda #0
        sta RES
        ldx #0                  ; the loader to LDR_AT
-       lda ldrimg,x
        sta LDR_AT,x
        inx
        bne -
        .if IRQ
        sei
        lda #$7f
        sta $dc0d
        lda $dc0d
        lda #<rasirq
        sta $0314
        lda #>rasirq
        sta $0315
        lda #60
        sta $d012
        lda $d011
        and #$7f
        sta $d011
        lda #1
        sta $d01a
        sta $d019
        cli
        .endif
        ldx #<desc
        ldy #>desc
        jsr ld_boot
        ldx #<rq0
        jsr request
        lda #$7f                ; CIA 1 timers A and B: a 32-bit count of cycles
        sta $dc0d
        lda #$ff
        sta $dc04
        sta $dc05
        sta $dc06
        sta $dc07
        lda #$51
        sta $dc0f
        lda #$11
        sta $dc0e
        ldx #<rq1
        jsr request
        lda #0
        sta $dc0e
        sta $dc0f
        ldx #3
-       lda $dc04,x
        sta RES + 3,x
        dex
        bpl -
        ldx #<rq2
        jsr request
        jsr LDR_AT + 3          ; ld_dos
        lda #$aa
        sta RES
-       jmp -

; request: the six bytes at rq0 + (X - <rq0) into LDR_AT + 6, then ld_load
request ldy #0
-       lda rqs - <rq0,x
        sta LDR_AT + 6,y
        inx
        iny
        cpy #6
        bne -
        jmp LDR_AT

        .if IRQ
rasirq  lda #$ff
        sta $d019
        lda $d012
        bmi +
        lda #216
        .byte $2c
+       lda #60
        sta $d012
        ldx #0                  ; about 3,000 cycles: a tune's call
        ldy #3
-       dex
        bne -
        dey
        bne -
        jmp $ea81
        .endif

        .include "ldboot.s"
desc    .word ldr81, ldr81_end - ldr81
rqs
rq0     = <*
        .byte 80, 0
        .word 256, $c100
rq1     = <*
        .byte T1, S1
        .word N1, D1
rq2     = <*
        .byte T2, S2
        .word N2, D2
ldr81   .binary LDR81BIN
ldr81_end
ldrimg  .binary LDRBIN, 2
        .fill 256 - (* - ldrimg), 0
