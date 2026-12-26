; src/c64/krill.inc - Krill's Loader for the C64 the program runs on, PAL or NTSC.
;
; The part that stays in memory (loadraw, 225 bytes) has its reads counted in C64 cycles, so there
; are two: loader-c64.prg for PAL, at full speed, and loader-ntsc-c64.prg, which is a little slower.
; The installer (install-c64.prg, $1000) and the custom drive code API (customdrivecode-c64.prg,
; $c400) fit both.
;
; Include this file anywhere in your program (it holds both parts, about 530 bytes, free after the
; call):
;
;       jsr krill_pick          ; the right one to KRILL_AT. Out: C = 1 on an NTSC C64
;       jsr $1000               ; Krill's install, then $ca00 loadraw, as ever
;
; krill_pick looks at the raster line (isntsc.inc) and does not touch the bus. Uses A, X, Y.
; Loader by Krill: credit it in your release (third_party/krill_loader/LICENSE.txt).

        .weak
KRILL_AT  = $ca00               ; where the parts were built for (tools/build_krill.sh:
                                ; KRILL_RESIDENT)
KRILL_DIR = "../../third_party/krill_loader"
        .endweak

krill_pick .proc
        jsr isntsc
        ldx #0
        bcs on_ntsc
-       lda pal,x
        sta KRILL_AT,x
        inx
        cpx #pal_end - pal
        bne -
        clc
        rts
on_ntsc
-       lda ntsc,x
        sta KRILL_AT,x
        inx
        cpx #ntsc_end - ntsc
        bne -
        sec
        rts
pal     .binary KRILL_DIR .. "/loader-c64.prg", 2
pal_end
ntsc    .binary KRILL_DIR .. "/loader-ntsc-c64.prg", 2
ntsc_end
        .cerror pal_end - pal > 255 || ntsc_end - ntsc > 255, "a resident part longer than a page"
        .endproc

        .include "isntsc.inc"
