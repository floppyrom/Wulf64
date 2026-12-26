; screens.s - the C64 side of the screens example: double buffering, a tune, and wf_stats.
;
; The drives fill one screen (rows 0-23) while the C64 shows the other. A raster interrupt plays a
; small tune once a frame and flips to the new screen at the bottom of the picture, so nothing is
; ever drawn into the screen on view. Row 24 shows the last frame's numbers from wf_stats:
;
;     FRAME ffffff  READY rrrrrr  WAITS ww     (hex: C64 cycles; calls that found the drives busy)
;
; What it shows (docs/getting-started.md covers the basics, hello.s the plain version):
;   - wf_dest between frames: the next frame goes into the hidden screen
;   - two parameter bytes per frame: the C64 steers the drives (a sway it computes, a scroll)
;   - interrupts during the transfer: allowed, with the $DD00 rules (this one never touches $DD00)
;   - wf_stats (build feature 'stats'): where each frame's time goes
;
; For tests (run.py) a record at RES: +0 $aa when FRAMES frames are done, +1 the error code,
; +2 nodes, +3/+4 frames completed, +5 the last frame's number (low byte), +6/+7 tune ticks, +8 the
; screen on view (0: $0400, 1: $0c00), +16..+30 wf_stats's record of the last frame.

        .include "wulf64.inc"

        .weak
FRAMES  = 0                     ; frames to run before stopping (0: until a key)
        .endweak

RES     = $c000
SCREEN0 = $0400                 ; $d018 = $1e
SCREEN1 = $0c00                 ; $d018 = $3e
CHARSET = $3800                 ; the ROM's font, with 16 shades at $40-$4f (build.py shades.bin)
COLRAM  = $d800
GETIN   = $ffe4
SID     = $d400
ptr     = $fb                   ; 2 bytes of zero page (the resident's are $f8-$ff by default:
                                ; build.py moves them to $f0)

        * = $0801
        .word +, 2026
        .null $9e, format("%d", start)
+       .word 0

        * = $1000               ; (the gap before it holds the second screen, $0c00)
start   lda #0
        ldx #31
-       sta RES,x
        dex
        bpl -
        lda #1
        sta $cc                 ; the KERNAL's cursor off
        jsr setup_screens

        jsr wf_detect
        jsr wf_install
        bcc +
        jmp fail
+       sta RES + 2
        lda #WF_D8_ALONE
        jsr wf_wake
        ldx #<kset
        ldy #>kset
        jsr wf_kernel
        bcc +
        jmp error
+       ldx #<job
        ldy #>job
        jsr wf_job
        bcc +
        jmp error
+       jsr irq_on              ; the tune and the flips, from now on

frame   lda fblock              ; this frame's screen: the hidden one (frame f -> screen f & 1)
        and #1
        tax
        lda scrlo,x
        ldy scrhi,x
        tax
        jsr wf_dest
        bcs to_err
        ldx fblock              ; the parameters: p0 = SIN[f & 63] / 4, p1 = f * 2 & 63
        txa
        and #63
        tax
        lda sin,x
        lsr
        lsr
        sta fblock + 2
        lda fblock
        asl
        and #63
        sta fblock + 3
        ldx #<fblock
        ldy #>fblock
        jsr wf_frame
        bcs to_err
-       jsr wf_service          ; (a real program does its own work between the calls)
        bcc -
        jsr show_stats          ; row 24 of the new screen
        lda fblock              ; show it at the next flip, and wait for it: the next frame
        and #1                  ; goes into the screen on view now
        tax
        lda d018v,x
        sta want
-       lda want
        bne -
        lda fblock
        sta RES + 5
        inc RES + 3
        bne +
        inc RES + 4
+       inc fblock
        bne +
        inc fblock + 1
+       .if FRAMES
        lda RES + 3
        cmp #<FRAMES
        bne +
        lda RES + 4
        cmp #>FRAMES
        beq stop
+
        .endif
        jsr GETIN
        beq frame

to_err  jmp error
stop    jsr wf_stats            ; (the record of the last frame, for the test)
        stx ptr
        sty ptr + 1
        ldy #14
-       lda (ptr),y
        sta RES + 16,y
        dey
        bpl -
        jsr wf_uninstall
        lda #$aa
        sta RES
        .if FRAMES
-       jmp -                   ; (the test: keep everything as it is)
        .endif
        jsr irq_off
        lda #0
        sta $cc
        jmp normal

error   jsr fail
        jsr irq_off
        jmp wf_uninstall
fail    sta RES + 1
        lda #2
        sta $d020
        rts

; ---- the raster interrupt: the tune once a frame, and the flip at line 250 ----
irq_on  sei
        lda #$7f                ; the CIA 1 interrupts off (the KERNAL's timer): only the raster's
        sta $dc0d
        lda $dc0d
        lda #<irq
        sta $0314
        lda #>irq
        sta $0315
        lda #250
        sta $d012
        lda #$1b
        sta $d011
        lda #1
        sta $d01a
        lda #$0f                ; the SID: volume up, voice 1 a soft triangle
        sta SID + 24
        lda #$09
        sta SID + 5
        lda #$a0
        sta SID + 6
        cli
        rts
irq_off sei
        lda #0
        sta $d01a
        sta SID + 4
        lda #$31
        sta $0314
        lda #$ea
        sta $0315
        lda #$81
        sta $dc0d
        cli
        rts

irq     lda want                ; a screen waiting: show it now, below the picture
        beq +
        sta $d018
        and #$20
        lsr
        lsr
        lsr
        lsr
        lsr
        sta RES + 8
        lda #0
        sta want
+       inc RES + 6             ; the tune: a note every 8 frames
        bne +
        inc RES + 7
+       lda RES + 6
        and #7
        bne +
        lda #$10                ; gate off
        sta SID + 4
        lda RES + 6
        lsr
        lsr
        lsr
        and #31
        tax
        lda notelo,x
        sta SID + 0
        lda notehi,x
        sta SID + 1
        lda #$11                ; triangle, gate on
        sta SID + 4
+       asl $d019
        jmp $ea31               ; the KERNAL's keyboard scan (GETIN), then the return

; ---- row 24: the last frame's numbers, in hex ----
show_stats
        lda fblock              ; the new screen's row 24
        and #1
        tax
        lda scrlo,x
        clc
        adc #<(24 * 40)
        sta ptr
        lda scrhi,x
        adc #>(24 * 40)
        sta ptr + 1
        ldy #39
-       lda text,y
        sta (ptr),y
        dey
        bpl -
        jsr wf_stats
        stx st
        sty st + 1
        ldy #2                  ; frame: +0..+2, at column 6
        ldx #6
        jsr hex24
        ldy #12                 ; ready: +10..+12, at column 20
        ldx #20
        jsr hex24
        ldy #8                  ; waits: +8 (low byte), at column 34
        ldx #34
        lda #1
        sta hn
        jmp hexn
hex24   lda #3
        sta hn
hexn    stx hx
-       jsr st_byte
        pha
        lsr
        lsr
        lsr
        lsr
        jsr digit
        pla
        and #15
        jsr digit
        dey
        dec hn
        bne -
        rts
st_byte lda st                  ; the record's byte Y
        sta stp + 1
        lda st + 1
        sta stp + 2
stp     lda $ffff,y
        rts
digit   tax
        lda hexd,x
        ldx hx
        stx hy
        sty hs
        ldy hy
        sta (ptr),y
        ldy hs
        inc hx
        rts
st      .word 0
hn      .byte 0
hx      .byte 0
hy      .byte 0
hs      .byte 0
hexd    .text "0123456789"
        .byte 1, 2, 3, 4, 5, 6  ; (screen codes of A-F)
text    .byte 6, 18, 1, 13, 5, 32, 0, 0, 0, 0, 0, 0, 32, 32, 18, 5, 1, 4, 25, 32
        .byte 0, 0, 0, 0, 0, 0, 32, 32, 23, 1, 9, 20, 19, 32, 0, 0, 32, 32, 32, 32
                                ; "FRAME ......  READY ......  WAITS .."

setup_screens
        sei                     ; the font from the character ROM to CHARSET (for row 24's text)
        lda #$33
        sta $01
        ldx #0
-       .for k := 0, k < 8, k += 1
        lda $d000 + k * $100,x
        sta CHARSET + k * $100,x
        .endfor
        inx
        bne -
        lda #$37
        sta $01
        cli
-       lda SHADES,x            ; the shades over codes $40-$4f
        sta CHARSET + $40 * 8,x
        inx
        cpx #128
        bne -
        lda #0
        sta $d020
        sta $d021
        lda #6                  ; multicolour characters: black, blue, light blue, white
        sta $d022
        lda #14
        sta $d023
        lda #$18
        sta $d016
        ldx #0
-       lda #$40                ; both screens black
        sta SCREEN0,x
        sta SCREEN0 + $100,x
        sta SCREEN0 + $200,x
        sta SCREEN0 + $2e8,x
        sta SCREEN1,x
        sta SCREEN1 + $100,x
        sta SCREEN1 + $200,x
        sta SCREEN1 + $2e8,x
        lda #8 | 1              ; colour RAM: multicolour, %11 white
        sta COLRAM,x
        sta COLRAM + $100,x
        sta COLRAM + $200,x
        sta COLRAM + $2e8,x
        inx
        bne -
        lda #1                  ; row 24: hires text (a colour below 8), white
        ldx #39
-       sta COLRAM + 24 * 40,x
        dex
        bpl -
        lda #$1e
        sta $d018
        rts

; the C64's screen as BASIC wants it back
normal  lda #$08
        sta $d016
        lda #$15
        sta $d018
        lda #14
        sta $d020
        lda #6
        sta $d021
        lda #147                ; (clear)
        jmp $ffd2

scrlo   .byte <SCREEN0, <SCREEN1
scrhi   .byte >SCREEN0, >SCREEN1
d018v   .byte $1e, $3e
want    .byte 0                 ; a $d018 value for the next flip (0: none)

; a little tune: 32 notes of a minor arpeggio (SID frequencies, PAL)
notelo  .byte $9c, $3b, $3c, $0f, $9c, $3b, $3c, $0f, $e1, $3d, $b2, $52, $e1, $3d, $b2, $52
        .byte $ef, $c3, $9c, $77, $ef, $c3, $9c, $77, $3d, $52, $3b, $a3, $3d, $52, $3b, $a3
notehi  .byte $11, $15, $1a, $23, $11, $15, $1a, $23, $0f, $13, $17, $1f, $0f, $13, $17, $1f
        .byte $0e, $11, $15, $1c, $0e, $11, $15, $1c, $13, $17, $1a, $1e, $13, $17, $1a, $1e

; the same sine as the kernel's (the C64 computes p0 from it)
sin     .byte 32, 35, 38, 41, 44, 46, 49, 51, 54, 56, 58, 59, 61, 62, 62, 63
        .byte 63, 63, 62, 62, 61, 59, 58, 56, 54, 51, 49, 46, 44, 41, 38, 35
        .byte 32, 28, 25, 22, 19, 17, 14, 12,  9,  7,  5,  4,  2,  1,  1,  0
        .byte  0,  0,  1,  1,  2,  4,  5,  7,  9, 12, 14, 17, 19, 22, 25, 28

kset    .byte 2
        .byte 1 << WF_1541 | 1 << WF_1570 | 1 << WF_1571
        .word k41, k41_end - k41
        .byte 1 << WF_1581
        .word k81, k81_end - k81

job     .byte 40, 24, 2         ; 40 columns of 24 rows, 2 parameter bytes
        .byte WF_LOCKSTEP, WF_COLUMNS
        .word SCREEN0           ; (wf_dest sets each frame's)
        .byte 40, 0, WF_RANGES, 0, 0, 0
        .word 0

fblock  .word 0                 ; frame number
        .byte 0, 0              ; p0, p1

k41     .binary K41BIN
k41_end
k81     .binary K81BIN
k81_end
SHADES  .binary SHADESBIN       ; build.py: 16 multicolour shades
        .cerror * > WF_SETUP, "the program runs into the setup part"

        * = WF_SETUP
        .binary SETUPPRG, 2
        * = WF_RESIDENT
        .binary RESPRG, 2
