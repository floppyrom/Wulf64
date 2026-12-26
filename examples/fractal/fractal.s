; fractal.s - the C64 side of the fractal example: the drives compute the Mandelbrot set, one screen
; row per unit, with an iteration limit that grows each frame (4 to 35, then round again).
;
; Rows cost very different amounts (the middle ones about 8 times the top ones) and nobody knows
; which before computing them. MODE picks how the rows are shared out (build.py --mode):
;   0  WF_FREE: the C64 hands out runs of rows as nodes finish (feature 'free', the package below)
;   1  WF_LOCKSTEP, WF_RANGES: each node one range of rows, sized by its speed
;   2  WF_LOCKSTEP, WF_INTERLEAVED with chunk 1: row r to node r mod nodes
; wf_stats (feature 'stats') times every frame; run.py --compare puts the three side by side.
;
; For tests (run.py) a record at RES: +0 $aa when FRAMES frames are done, +1 the error code, +2
; nodes, +3/+4 frames completed, +5 the last frame's number (low byte); from RES + $40 each frame's
; C64 cycles (3 bytes, wf_stats), for the first 64 frames. With CHAIN, RES + $f8: the jiffy clock
; once the cluster is installed (examples/chain times the switch with it).

        .include "wulf64.inc"

        .weak
FRAMES  = 0                     ; frames to run before stopping (0: until a key)
MODE    = 0
CHAIN   = 0                     ; 1: the second part of examples/chain (the drives come parked)
        .endweak

RES     = $c000
SCREEN  = $0400
COLRAM  = $d800
CHARSET = $3800                 ; the shades' characters (VIC bank 0)
GETIN   = $ffe4
ptr     = $fb

        * = $0801
        .word +, 2026
        .null $9e, format("%d", start)
+       .word 0

start   lda #0
        ldx #$ff
-       sta RES,x
        dex
        cpx #$ff
        bne -
        lda #1
        sta $cc                 ; the cursor off
        jsr colours

        jsr wf_detect
        .if CHAIN
        #wf_adopt               ; the four drives the part before left parked (drive 8 by ld_park)
        .endif
        jsr wf_install
        bcs to_fail
        sta RES + 2
        .if CHAIN
        lda $a2                 ; the jiffy clock: installed
        sta RES + $f8
        lda $a1
        sta RES + $f9
        lda $a0
        sta RES + $fa
        .endif
        lda #WF_D8_ALONE
        jsr wf_wake
        ldx #<kset
        ldy #>kset
        jsr wf_kernel
        bcs to_err
        ldx #<job
        ldy #>job
        jsr wf_job
        bcc frame
to_err  jmp error               ; (the calls' errors: too far for a branch)
to_fail jmp fail

frame   lda fblock              ; the iteration limit: 4 + (frame & 31)
        and #31
        clc
        adc #4
        sta fblock + 2
        ldx #<fblock
        ldy #>fblock
        jsr wf_frame
        bcs to_err
-       jsr wf_service          ; (in free mode each call hands out a run or reads one)
        bcc -
        jsr wf_stats            ; this frame's cycles, for the comparison
        stx ptr
        sty ptr + 1
        lda RES + 4             ; the first 64 frames
        bne +
        lda RES + 3
        cmp #64
        bcs +
        sta ptr + 2
        asl
        adc ptr + 2
        tax
        ldy #0
        lda (ptr),y
        sta RES + $40,x
        iny
        lda (ptr),y
        sta RES + $41,x
        iny
        lda (ptr),y
        sta RES + $42,x
+       lda fblock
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

stop    jsr wf_uninstall
        lda #$aa
        sta RES
        .if FRAMES
-       jmp -
        .endif
        lda #0
        sta $cc
        jmp normal

error   jsr fail
        jmp wf_uninstall
fail    sta RES + 1
        lda #2
        sta $d020
        lda #0
        sta $cc
        rts

; colours: the shades' character set at CHARSET (codes $40-$50, build.py shades.bin), a black
; screen, multicolour characters: black, blue, light blue and white (colour RAM)
colours ldx #0
-       lda SHADES,x
        sta CHARSET + $40 * 8,x
        inx
        cpx #SHADES_END - SHADES
        bne -
        ldx #0
-       lda #$50                ; black
        sta SCREEN,x
        sta SCREEN + $100,x
        sta SCREEN + $200,x
        sta SCREEN + $2e8,x
        lda #8 | 1              ; multicolour, %11 white
        sta COLRAM,x
        sta COLRAM + $100,x
        sta COLRAM + $200,x
        sta COLRAM + $2e8,x
        inx
        bne -
        lda #0
        sta $d020
        sta $d021
        lda #6                  ; %01 blue
        sta $d022
        lda #14                 ; %10 light blue
        sta $d023
        lda #$18                ; multicolour
        sta $d016
        lda #$1e                ; screen $0400, characters $3800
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


kset    .byte 2
        .byte 1 << WF_1541 | 1 << WF_1570 | 1 << WF_1571
        .word k41, k41_end - k41
        .byte 1 << WF_1581
        .word k81, k81_end - k81

job     .byte 25                ; +0  units: the 25 rows
        .byte 40                ; +1  bytes per unit: a row's 40 characters
        .byte 1                 ; +2  parameter bytes: the iteration limit
        .if MODE == 0
        .byte WF_FREE           ; +3
        .else
        .byte WF_LOCKSTEP
        .endif
        .byte WF_LINEAR         ; +4  unit r to SCREEN + 40 r
        .word SCREEN            ; +5
        .byte 0, 0              ; +7, +8
        .if MODE == 2
        .byte WF_INTERLEAVED    ; +9
        .else
        .byte WF_RANGES         ;     (free mode ignores it)
        .endif
        .byte 1                 ; +10 interleaved: the chunk; free mode: the smallest run
        .byte 0, 0              ; +11 flags, +12 role mask
        .if MODE == 0
        .word package           ; +13 the free mode package
        .else
        .word 0
        .endif

fblock  .word 0                 ; the frame number
        .byte 0                 ; the iteration limit

k41     .binary K41BIN
k41_end
k81     .binary K81BIN
k81_end
        .if MODE == 0
package .binary FREEPKG         ; tools/build.py: wffree.bin (kept while free jobs run)
        .endif
SHADES  .binary SHADESBIN       ; build.py: 17 characters of 8 bytes
SHADES_END
        .cerror * > WF_SETUP, "the program runs into the setup part"

        * = WF_SETUP
        .binary SETUPPRG, 2
        * = WF_RESIDENT
        .binary RESPRG, 2
