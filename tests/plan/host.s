; tests/plan/host.s - the planner (wf_budget, wf_plan) on a part with two placements:
;   0, reduce on the C64: every node renders, the C64 works C0 units of 255 cycles per picture;
;   1, reduce on a node: a coordinator (k_begin works, no units), the others render, the C64
;      works C1 units.
; With LOAD = 1 a raster IRQ chain of eight handlers per frame stands in for an 8x tune (measured
; in x64sc: the main program's budget falls from 18,584 to 12,467 cycles per frame). The C64
; measures its budget, wf_plan picks the placement (or takes FORCE), then FRAMES pictures run:
; wf_frame, the C64's work, wf_wait, every byte checked.
;
; Results at $C000: +0 done $aa ($ee: error), +7 phase, +8 nodes, +9 an error code, +10 the
; placement, +11 the budget (word), +13 wf_pest (4 words), +21 wf_nrole (4), +25 wf_nunits (4),
; +29 the frames' cycles (CIA 2 timers A, B: 4 bytes), +33 wrong bytes.

        .cpu "6502"
        .include "wulf64.inc"

        .weak
FRAMES  = 4
LOAD    = 0
FORCE   = $ff
C0      = 390                   ; C64 work per picture, units of 255 cycles
C1      = 39
P0C64   = 390                   ; the plan: units of 256 cycles
P1C64   = 39
XFER    = 120
REND    = 3215                  ; 40 units * 16 * 1,286 / 256
COORD   = 944                   ; 188 * 1,286 / 256
CTYPES  = 1 << WF_1581
        .endweak

RES     = $c000
DEST    = $4000
UNITS   = 40
BYTES   = 8
BURN    = 228                   ; an IRQ handler's loop: 5 cycles each

        * = $0801
        .word +, 2026
        .null $9e, format("%d", start)
+       .word 0

start   lda #0
        ldx #63
-       sta RES,x
        dex
        bpl -
        jsr wf_detect
        jsr wf_install
        bcc +
        jmp fail
+       sta RES + 8
        sei
        lda #$7f
        sta $dd0d
        sta $dc0d
        lda $dc0d
        .if LOAD
        lda #<rasirq
        sta $0314
        lda #>rasirq
        sta $0315
        lda #4
        sta $d012
        lda $d011
        and #$7f
        sta $d011
        lda #1
        sta $d01a
        sta $d019
        cli
        .endif
        lda #WF_D8_ALONE
        jsr wf_wake
        lda #1
        sta RES + 7
        lda #WF_BUDGET_MEASURE
        jsr wf_budget
        stx RES + 11
        sty RES + 12
        ldx #<plan
        ldy #>plan
        jsr wf_plan
        bcc +
        jmp fail
+       sta RES + 10
        ldx #7
-       lda wf_pest,x
        sta RES + 13,x
        dex
        bpl -
        ldx #3
-       lda wf_nrole,x
        sta RES + 21,x
        dex
        bpl -
        lda #2
        sta RES + 7
        ldx #<kset
        ldy #>kset
        jsr wf_kernel
        bcc +
        jmp fail
+       ldx #<job
        ldy #>job
        jsr wf_job
        bcc +
        jmp fail
+       ldx #3
-       lda wf_nunits,x
        sta RES + 25,x
        dex
        bpl -
        lda RES + 10            ; the C64's work per picture for this placement
        asl
        tax
        lda wtab,x
        sta wlen
        lda wtab + 1,x
        sta wlen + 1
        lda #3
        sta RES + 7
        lda #$ff                ; the frames timed: timer B counts timer A underflows
        sta $dd04
        sta $dd05
        sta $dd06
        sta $dd07
        lda #$10
        sta $dd0e
        sta $dd0f
        lda #$51
        sta $dd0f
        lda #$11
        sta $dd0e
        lda #1
        sta frame
floop   lda frame
        sta fblock
        ldx #<fblock
        ldy #>fblock
        jsr wf_frame
        bcc +
        jmp fail
+       lda wlen                ; the C64's stage while the nodes compute
        sta wcnt
        lda wlen + 1
        sta wcnt + 1
        jsr work
        jsr wf_wait
        inc frame
        lda frame
        cmp #FRAMES + 1
        bne floop
        lda #0
        sta $dd0e
        ldx #3
-       lda $dd04,x
        sta RES + 29,x
        dex
        bpl -
        lda #4
        sta RES + 7
        jsr check               ; the last picture's bytes
        sei
        jsr wf_uninstall
        lda #5
        sta RES + 7
        lda #$aa
        sta RES
-       jmp -

fail    sta RES + 9
        lda #$ee
        sta RES
-       jmp -

; work: wcnt units of about 255 cycles
work    ldx #46                 ; 2
-       dex                     ; 46 * 5 - 1
        bne -
        lda wcnt                ; 4
        bne +                   ; 3
        dec wcnt + 1
+       dec wcnt                ; 6
        lda wcnt                ; 4
        ora wcnt + 1            ; 4
        bne work                ; 3
        rts

; check: byte i of DEST is (i + FRAMES) & 255; wrong ones counted in RES + 33
check   ldx #0
-       txa
        clc
        adc #FRAMES
        cmp DEST,x
        beq +
        inc RES + 33
+       inx
        bne -
-       txa
        clc
        adc #FRAMES
        cmp DEST + 256,x
        beq +
        inc RES + 33
+       inx
        cpx #UNITS * BYTES - 256
        bne -
        rts

        .if LOAD
; eight handlers per frame, 35 lines apart from line 4
rasirq  lda #$ff
        sta $d019
        ldx #BURN
-       dex
        bne -
        lda $d012
        clc
        adc #35                 ; after line 249: line 4 again
        bcc +
        lda #4
+       sta $d012
        jmp $ea81
        .endif

frame   .byte 0
wlen    .word 0
wcnt    .word 0
wtab    .word C0, C1
fblock  .word 0
plan    .byte 2, FORCE
        .word P0C64, XFER, REND, 0
        .byte 0, 0
        .word P1C64, XFER, REND, COORD
        .byte 1, CTYPES
job     .byte UNITS, BYTES, 0, WF_LOCKSTEP, WF_LINEAR
        .word DEST
        .byte 0, 0, WF_RANGES, 0, WF_JF_ROLES, 1 << WF_ROLE_RENDER
kset    .byte WF_KSET_ROLES | 4
        .byte 1 << WF_1541 | 1 << WF_1570 | 1 << WF_1571
        .word r41, r41_end - r41
        .byte 1 << WF_ROLE_RENDER
        .byte 1 << WF_1581
        .word r81, r81_end - r81
        .byte 1 << WF_ROLE_RENDER
        .byte 1 << WF_1541 | 1 << WF_1570 | 1 << WF_1571
        .word c41, c41_end - c41
        .byte 1 << WF_ROLE_COORD
        .byte 1 << WF_1581
        .word c81, c81_end - c81
        .byte 1 << WF_ROLE_COORD
r41     .binary R41BIN
r41_end
r81     .binary R81BIN
r81_end
c41     .binary C41BIN
c41_end
c81     .binary C81BIN
c81_end
        .cerror * > DEST, "host program runs into the destination"

        * = WF_SETUP
        .binary SETUPPRG, 2
        * = WF_RESIDENT
        .binary RESPRG, 2
