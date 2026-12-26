; tests/krill/krill.s - Krill's loader (third_party/krill_loader, its 1541 build; KDIR) on drive 8:
; install, then loadraw "data" timed with CIA 1's timers (as tests/loader times the framework's).
; RES ($c000): +0 $aa done ($ee install failed, $ef load failed), +1 1 on NTSC, +3..+6 the cycles.
; IRQ = 1: the raster interrupt of tests/loader/host.s (two calls a frame of about 3,000 cycles)
; during the loads.
        .weak
IRQ     = 0
KDIR    = "../../third_party/krill_loader"      ; the loader's build (1581: one with
                                                ; ONLY_1541_AND_COMPATIBLE = 0)
        .endweak
FA      = $ba
install = $1000
loadraw = $ca00
RES     = $c000

        * = $0801
        .word +, 2026
        .null $9e, format("%d", start)
+       .word 0

start   jsr krill_pick          ; the resident part for PAL or NTSC (src/c64/krill.inc)
        lda #0
        rol a
        sta RES + 1
        lda #0
        sta RES
        lda #8
        sta FA
        jsr install
        bcc +
        lda #$ee
        sta RES
-       jmp -
+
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
        ldx #<wname             ; (a small file first: the motor runs, the directory is read)
        ldy #>wname
        jsr loadraw
        lda #$7f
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
        ldx #<name
        ldy #>name
        jsr loadraw
        php
        lda #0
        sta $dc0e
        sta $dc0f
        ldx #3
-       lda $dc04,x
        sta RES + 3,x
        dex
        bpl -
        plp
        lda #$aa
        bcc +
        lda #$ef
+       sta RES
-       jmp -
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
name    .null "data"
wname   .null "warm"
KRILL_DIR = KDIR
        .include "../../src/c64/krill.inc"
        * = install
        .binary KDIR .. "/install-c64.prg", 2
