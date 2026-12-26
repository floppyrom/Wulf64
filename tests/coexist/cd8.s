; cd8.s - test custom drive code for drive 8 (Krill's custom drive code API)
; signals busy on DATA, burns about 0.6 s, writes a marker, then hands the
; drive back to the loader with Krill's RETURNTOLOADER41 macro.
__NO_LOADER_SYMBOLS_IMPORT = 1
__NOIMPORTVARS = 1
.include "loadersymbols-c64.inc"
.include "loader.inc"

.segment "CODE"
.org $0200
start:      lda #$12            ; ATNA_OUT | DATA_OUT: busy
            sta $1800
            inc runs            ; marker the harness can read while we run
            lda #2
            sta $f0
            ldx #0
            ldy #0
@loop:      dex
            bne @loop
            dey
            bne @loop
            dec $f0
            bne @loop
            RETURNTOLOADER41
runs:       .byte 0
