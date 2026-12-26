; tests/stream/host.s - the streaming frame loop (docs/streaming.md): FRAMES frames of
; a lockstep or stream job, one unit per node of BYTES bytes (tests/api/testk.s: the node burns
; about DELAY * 1,280 drive cycles first), into two buffers by turns (wf_dest). While the nodes
; compute, the main program does MAINW * 1,280 cycles of its own work (a stand-in for the
; multiplexer and the merge) and calls wf_service between slices. A raster interrupt at 50 Hz counts
; PAL frames and burns IRQW * 1,280 cycles (a stand-in for music and sprites). PACE > 0: a new frame
; starts at most every PACE PAL frames (2: 25 fps), and a frame that ends later than that is a miss.
;
; Results at $C000: +0 done $aa ($ee: error), +1 phase, +2/3 PAL frames from the first frame to
; the end, +4/5 frames, +6/7 misses, +12 nodes, +13 an error code, +16..27 C64 cycles inside
; wf_dest, wf_frame and wf_service (4 bytes each, all frames; the wf_service time includes the
; calls that only find the nodes still computing). The last two frames stay in DEST0 and DEST1.

        .cpu "6502"
        .include "wulf64.inc"

        .weak
NODES   = 4
EXPECTJOB = 0
PARAMSTEP = 0
REPRIME = 0
GUARDS = 0
AUTODRAIN = 0
UNINSTALL = 0
RX_LIMIT = 0
JOBLAYOUT = WF_LINEAR
JOBASSIGN = WF_RANGES
JOBFLAGS = 0
BKEY    = 0                     ; 1: wf_bkey (testk.s xors every byte with wfn_bkey)
TEOR    = 0                     ; 1: WF_T_EOR (the build has the eor feature)
JOBUNITS = NODES
JOBBYTES = BYTES
MODE    = WF_LOCKSTEP
TRACE   = 1
FRAMES  = 50
BYTES   = 32
DELAY   = 0
MAINW   = 0
IRQW    = 0
PACE    = 0
SLICE   = 1                     ; main work slices between wf_service calls (of 1,280 cycles)
BOUNDED = 0                     ; finish through the timeout entry
STATS   = 0                     ; 1: a build with feature 'stats': wf_stats's record to RES + 32
        .endweak

RES     = $c000
DEST0   = $4000
DEST1   = $4400
PARAM0  = $5a

        * = $0801
        .word +, 2026
        .null $9e, format("%d", start)
+       .word 0

start   lda #0
        ldx #31
-       sta RES,x
        dex
        bpl -
        jsr wf_detect
        jsr wf_install
        sta RES + 12
        bcc +
        jmp fail
+       sei
        lda #$7f                ; no CIA interrupts: CIA 1's timers measure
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
        cli
        .if TEOR
        lda #WF_T_EOR
        sta wf_timing
        .endif
        lda #WF_D8_ALONE
        jsr wf_wake
        ldx #<kset
        ldy #>kset
        jsr wf_kernel
        bcc +
        jmp fail
+       .if BKEY
        lda #1
        sta wf_bkey
        .endif
        ldx #<job
        ldy #>job
        jsr wf_job
        .if EXPECTJOB
        bcc fail_job
        cmp #WF_ERR_JOB
        bne fail_job
        lda #$aa
        sta RES
-       jmp -
fail_job
        jmp fail
        .endif
        bcc +
        jmp fail
+       .if TRACE
        lda #$80
        sta RES
-       lda RES
        bne -
        .endif
        lda #1
        sta RES + 1
        jsr tstart
        lda ticks
        sta t0
        sta tlast
        lda ticks + 1
        sta t0 + 1
        lda #RX_LIMIT
        sta wf_rxlimit
        lda #1
        sta fblock
        .if MODE == WF_STREAM
        jsr tin
        ldx #<fblock
        ldy #>fblock
        jsr wf_frame
        ldy #4
        jsr tout
        bcc +
        jmp fail
+
        .endif

frame
        .if MODE == WF_STREAM && REPRIME
        lda fblock
        cmp #2
        bne +
        ldx #<fblock
        ldy #>fblock
        jsr wf_frame
        bcc +
        jmp fail
+
        .endif
        lda fblock              ; frame f into DEST0 (odd) or DEST1 (even)
        lsr
        ldx #<DEST1
        ldy #>DEST1
        bcc +
        ldx #<DEST0
        ldy #>DEST0
+       jsr tin
        jsr wf_dest
        ldy #0
        jsr tout
        bcc +
        jmp fail
+       jsr tin
        .if MODE == WF_STREAM
        .if GUARDS
        ldx #<fblock
        ldy #>fblock
        jsr wf_frame
        jsr must_state
        ldx #<job
        ldy #>job
        jsr wf_job
        jsr must_state
        ldx #<kset
        ldy #>kset
        jsr wf_kernel
        jsr must_state
        .endif
        lda fblock + 2
        clc
        adc #PARAMSTEP
        sta nextblock + 2
        lda fblock
        clc
        adc #1
        sta nextblock
        ldx #<nextblock
        ldy #>nextblock
        .if REPRIME
        cmp #2
        beq drain_next
        .endif
        cmp #FRAMES + 1
        bne +
        .if AUTODRAIN
        jsr wf_uninstall
        jmp frame_started
        .endif
drain_next
        ldx #0
        ldy #0
+       jsr wf_stream_next
        .if GUARDS
        bcc +
        jmp fail
+       inc nextblock + 2       ; the runtime must own its copied parameters
        ldx #<DEST0
        ldy #>DEST0
        jsr wf_dest
        jsr must_state
        ldx #0
        ldy #0
        jsr wf_stream_next
        jsr must_state
        clc
        .endif
frame_started
        .else
        ldx #<fblock
        ldy #>fblock
        jsr wf_frame
        .endif
        ldy #4
        jsr tout
        bcc +
        jmp fail
+       lda #MAINW              ; the main program's own work, in slices, serving between them
        sta wleft
work    lda wleft
        beq wdone
        ldx #SLICE
-       jsr burn
        dec wleft
        beq wdone
        dex
        bne -
        jsr tin
        jsr wf_service
        ldy #8
        jsr tout
        jmp work
wdone
        .if BOUNDED
        jsr tin
        ldx #$ff
        ldy #$ff
        jsr wf_wait_for
        ldy #8
        jsr tout
        bcc frame_done
        jmp fail
        .else
-       jsr tin                 ; then the rest of the frame
        jsr wf_service
        ldy #8
        jsr tout
        bcc -
        .endif
frame_done
        inc RES + 4
        bne +
        inc RES + 5
+       .if PACE
        sec                     ; late: more than PACE PAL frames since the last frame started
        lda ticks
        sbc tlast
        cmp #PACE + 1
        bcc +
        inc RES + 6
        bne +
        inc RES + 7
+
-       sec                     ; wait for the next slot
        lda ticks
        sbc tlast
        cmp #PACE
        bcc -
        lda ticks
        sta tlast
        .endif
        lda fblock + 2
        clc
        adc #PARAMSTEP
        sta fblock + 2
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
        ldx #11
-       lda tsum,x
        sta RES + 16,x
        dex
        bpl -
        .if STATS
        jsr wf_stats            ; the last frame's timing record (15 bytes)
        stx st_rec + 1
        sty st_rec + 2
        ldx #14
st_rec  lda $ffff,x
        sta RES + 32,x
        dex
        bpl st_rec
        .endif
        .if UNINSTALL && !AUTODRAIN
        jsr wf_uninstall
        .endif
        lda #$aa
        sta RES
-       jmp -

must_state
        bcc fail_state
        cmp #WF_ERR_STATE
        bne fail_state
        rts
fail_state
        lda #$fe
        jmp fail

fail    sta RES + 13
        lda #$ee
        sta RES
-       jmp -

; 1,280 cycles of work (keeps X)
burn    ldy #0
-       dey
        bne -
        rts

; the 50 Hz interrupt: count, then IRQW * 1,280 cycles
rasirq  lda #$ff
        sta $d019
        inc ticks
        bne +
        inc ticks + 1
+       .if IRQW
        ldx #IRQW
-       jsr burn
        dex
        bne -
        .endif
        jmp $ea81

; CIA 1 timer A and B as a 32-bit cycle counter (counting down); tin/tout add the time between
; them to tsum + Y (tin keeps A, X, Y; tout keeps A, X and C)
tstart  lda #0
        sta $dc0e
        sta $dc0f
        lda #$ff
        sta $dc04
        sta $dc05
        sta $dc06
        sta $dc07
        lda #%01010001
        sta $dc0f
        lda #%00010001
        sta $dc0e
        rts
tin     pha                     ; B, then A, then B again: a borrow between them reads again
-       lda $dc06
        sta tt + 2
        lda $dc07
        sta tt + 3
        lda $dc05
        sta tt + 1
        lda $dc04
        sta tt
        lda $dc06
        cmp tt + 2
        bne -
        pla
        rts
tout    php
        pha
-       lda $dc06               ; tsum += tt - now (the counter counts down; as tin)
        sta tn + 2
        lda $dc07
        sta tn + 3
        lda $dc05
        sta tn + 1
        lda $dc04
        sta tn
        lda $dc06
        cmp tn + 2
        bne -
        sec
        lda tt
        sbc tn
        sta tn
        lda tt + 1
        sbc tn + 1
        sta tn + 1
        lda tt + 2
        sbc tn + 2
        sta tn + 2
        lda tt + 3
        sbc tn + 3
        sta tn + 3
        clc                     ; Y = the accumulator: 0 wf_dest, 4 wf_frame, 8 wf_service
        lda tsum,y
        adc tn
        sta tsum,y
        lda tsum + 1,y
        adc tn + 1
        sta tsum + 1,y
        lda tsum + 2,y
        adc tn + 2
        sta tsum + 2,y
        lda tsum + 3,y
        adc tn + 3
        sta tsum + 3,y
        pla
        plp
        rts

ticks   .word 0
t0      .word 0
tlast   .byte 0
wleft   .byte 0
tt      .fill 4
tn      .fill 4
tsum    .fill 12
fblock  .word 0
        .byte PARAM0, DELAY, 0
nextblock .word 0
        .byte PARAM0, DELAY, 0
kset    .byte 1
        .byte 1 << WF_1581
        .word kern81, kern81_end - kern81
job     .byte JOBUNITS, JOBBYTES, 3, MODE, JOBLAYOUT
        .word DEST0
        .byte 0, 0, JOBASSIGN, 0, JOBFLAGS
        .byte 0
        .word spackage
        .word 0
spackage
        .if MODE == WF_STREAM
        .binary STREAMBIN
        .endif
kern81  .binary KERN1581BIN
kern81_end
        .cerror * > DEST0, "host program runs into the destination"

        * = WF_SETUP
        .binary SETUPPRG, 2
        * = WF_RESIDENT
        .binary RESPRG, 2
