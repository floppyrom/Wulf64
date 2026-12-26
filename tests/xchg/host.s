; tests/xchg/host.s - the in-frame exchange (tests/xchg/xk.s) on the cluster: FRAMES lockstep frames
; of NODES units of NODES * LEN bytes (each node's whole buffer after the exchange), into two
; buffers by turns; every frame's bytes are copied to RECS + FB * (f - 1) for tests/xchg/run.py.
; A raster interrupt counts PAL frames.
;
; RES: +0 $aa done ($ee: error), +1 phase, +2/3 PAL frames from the first frame to the end, +13
; the error code.

        .include "wulf64.inc"

        .weak
FRAMES  = 40
NODES   = 4
LEN     = 24
TIMING  = WF_T_AUTO
XDEB    = 0                     ; 1: the 1581 kernel marked WF_KV_X2 (wf_kernel sets wf_xdeb)
IRQ     = 0                     ; n: the raster interrupt on five lines a frame, 5 n cycles each,
                                ; and eight sprites on (stolen cycles for wf_xdeb's check)
TIRQ    = 0                     ; n: also a CIA 1 timer A interrupt every n cycles (dense stress)
        .endweak
FB      = NODES * NODES * LEN

RES     = $0340
DEST0   = $4000
DEST1   = $4400
RECS    = $8000
ptr     = $a7
src     = $a9

        * = $0801
        .word +, 2026
        .null $9e, format("%d", start)
+       .word 0

start   lda #$36
        sta $01
        lda #0
        ldx #15
-       sta RES,x
        dex
        bpl -
        jsr wf_detect
        jsr wf_install
        bcc +
        jmp fail
+       sei
        lda #$7f
        sta $dc0d
        sta $dd0d
        lda $dc0d
        lda $dd0d
        lda #<rasirq
        sta $0314
        lda #>rasirq
        sta $0315
        lda #250
        sta $d012
        lda $d011
        and #$7f
        sta $d011
        lda #1
        sta $d01a
        sta $d019
        .if TIRQ
        lda #<TIRQ              ; CIA 1 timer A: continuous, its interrupt on
        sta $dc04
        lda #>TIRQ
        sta $dc05
        lda #$81
        sta $dc0d
        lda #%00010001
        sta $dc0e
        .endif
        .if IRQ
        lda #$ff                ; eight sprites, spread over the screen
        sta $d015
        ldx #14
-       txa
        asl a
        asl a
        asl a
        adc #50
        sta $d001,x
        sta $d000,x
        dex
        dex
        bpl -
        .endif
        cli
        lda #TIMING
        sta wf_timing
        lda #WF_D8_ALONE
        jsr wf_wake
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
+       lda #1
        sta RES + 1
        lda #<RECS
        sta ptr
        lda #>RECS
        sta ptr + 1
        lda ticks
        sta t0
        lda ticks + 1
        sta t0 + 1
        lda #1
        sta fblock
        lda #0
        sta fblock + 1

frame   lda fblock              ; frame f into DEST0 (odd) or DEST1 (even)
        lsr
        ldx #<DEST1
        ldy #>DEST1
        bcc +
        ldx #<DEST0
        ldy #>DEST0
+       stx src
        sty src + 1
        jsr wf_dest
        bcc +
        jmp fail
+       ldx #<fblock
        ldy #>fblock
        jsr wf_frame
        bcc +
        jmp fail
+       jsr wf_wait
        ldx #>(FB + 255)        ; keep the frame's bytes (whole pages; RECS advances by FB)
        ldy #0
-       lda (src),y
        sta (ptr),y
        iny
        bne -
        inc src + 1
        inc ptr + 1
        dex
        bne -
        lda ptr                 ; back to RECS + FB * f
        clc
        adc #<(FB - 256 * ((FB + 255) >> 8))
        sta ptr
        lda ptr + 1
        adc #>(FB - 256 * ((FB + 255) >> 8))
        sta ptr + 1
        inc fblock
        lda fblock
        cmp #FRAMES + 1
        beq +
        jmp frame
+       sec
        lda ticks
        sbc t0
        sta RES + 2
        lda ticks + 1
        sbc t0 + 1
        sta RES + 3
        lda #2
        sta RES + 1
        lda #$aa
        sta RES
-       jmp -

fail    sta RES + 13
        lda #$ee
        sta RES
-       jmp -

rasirq
        .if TIRQ
        lda $dc0d               ; the timer's: acknowledged, nothing more
        bpl +
        jmp $ea81
+
        .endif
        lda #$ff
        sta $d019
        .if IRQ
        ldx #IRQ                ; the load
-       dex
        bne -
        ldx irqi                ; the line that fired; the next one
        lda irql,x
        inx
        cpx #5
        bcc +
        ldx #0
+       stx irqi
        ldy irql,x
        sty $d012
        cmp #250
        bne +                   ; (ticks: line 250's only)
        .endif
        inc ticks
        bne +
        inc ticks + 1
+       jmp $ea81
        .if IRQ
irql    .byte 50, 100, 150, 200, 250
irqi    .byte 4
        .endif

ticks   .word 0
t0      .word 0
fblock  .word 0
kset    .byte 2
        .byte 1 << WF_1581 | (XDEB ? WF_KV_X2 : 0)    ; (the 2-bit exchange: wf_kernel sets wf_xdeb)
        .word kern81, kern81_end - kern81
        .byte 1 << WF_1541 | 1 << WF_1570 | 1 << WF_1571
        .word kern41, kern41_end - kern41
job     .byte NODES, NODES * LEN, 0, WF_LOCKSTEP, WF_LINEAR
        .word DEST0
        .byte 0, 0, WF_RANGES, 0, 0
        .byte 0
        .word 0
kern81  .binary KERNBIN
kern81_end
kern41  .binary KERN41BIN
kern41_end
        .cerror * > DEST0, "host program runs into the destination"
        .cerror FB > 1024, "a frame's bytes do not fit a buffer"
        .cerror FRAMES * FB > $4000 - 1024, "the records do not fit RECS"

        * = WF_SETUP
        .binary SETUPPRG, 2
        * = WF_RESIDENT
        .binary RESPRG, 2
