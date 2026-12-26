; tests/detect/host.s - wf_detect on whatever drives the harness attaches. Results at $C000: +0
; done $aa, +1 devices that answered, +2 carry after the call, +4..+19 wf_devices.
;
; PORTLOW=1 drives the user port low first: with VICE's parallel cable on a drive, that drive's
; VIA1 port A then reads 0 whatever it writes, as on a 1541 that does not read port A back.

        .cpu "6502"

        .include "wulf64.inc"

RES     = $c000

        .weak
PORTLOW = 0
        .endweak

        * = $0801
        .word +, 2026
        .null $9e, format("%d", start)
+       .word 0

start   lda #0
        ldx #19
-       sta RES,x
        dex
        bpl -
        .if PORTLOW
        lda #$ff
        sta $dd03               ; CIA2 port B (the user port) all outputs, all low
        lda #0
        sta $dd01
        .endif
        jsr wf_detect
        sta RES + 1
        lda #0
        rol
        sta RES + 2
        ldx #15
-       lda wf_devices,x
        sta RES + 4,x
        dex
        bpl -
        lda #$aa
        sta RES
-       jmp -

        * = WF_SETUP
        .binary SETUPPRG, 2
