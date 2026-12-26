; tests/state/host.s - versioned state (wf_state, wf_data): a pipeline of FRAMES frames in which
; frame f reads versions f and f + 1 (tests/state/sk.s). Each version is sent once, one frame
; ahead: versions 1 and 2 before frame 1, version f + 2 after frame f. With 2 slots no version is
; overwritten while a frame still needs it; with 1 slot the even units read the wrong version.
;
; Results at $C000: +0 done $aa ($ee: error), +7 phase, +8 nodes, +9 an error code, +16..19
; wf_data's cycles in all (CIA 2 timer A, B; with PEER the windows too), +20 versions
; sent, +21 of them passed on in peer windows. LOG + 128 (f - 1): frame f's
; DEST (UNITS x BYTES).

        .cpu "6502"
        .include "wulf64.inc"

        .weak
FRAMES  = 6
SLOTS   = 2
SIZE    = 48
ST41    = $0600
ST81    = $1800
PEER    = 0                     ; 1 (1581s, SIZE 256): from version 3 on the C64 sends a version to
                                ; the first node only, which passes it on in a peer window
PEERORG = $1e00
        .endweak

RES     = $c000
LOG     = $c100
DEST    = $4000
UNITS   = 8
BYTES   = 16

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
        bcc +
        jmp fail
+       sta RES + 8
        sei
        lda #$7f
        sta $dd0d
        lda #WF_D8_ALONE
        jsr wf_wake
        ldx #<kset
        ldy #>kset
        jsr wf_kernel
        ldx #<state
        ldy #>state
        jsr wf_state
        bcc +
        jmp fail
+       ldx #<job
        ldy #>job
        jsr wf_job
        bcc +
        jmp fail
+       lda #2
        sta RES + 7
        lda #$ff                ; wf_data timed in all: timer B counts timer A underflows
        sta $dd04
        sta $dd05
        sta $dd06
        sta $dd07
        lda #$10                ; load both, stopped
        sta $dd0e
        sta $dd0f
        lda #1
        jsr send                ; versions 1 and 2
        lda #2
        jsr send
        lda #1
        sta frame
floop   lda frame
        sta fblock
        ldx #<fblock
        ldy #>fblock
        jsr wf_frame
        jsr wf_wait
        lda frame               ; DEST to LOG + 128 (f - 1)
        sec
        sbc #1
        lsr
        sta lp + 2
        lda #0
        ror
        sta lp + 1
        clc
        lda lp + 2
        adc #>LOG
        sta lp + 2
        ldx #0
-       lda DEST,x
lp      sta LOG,x
        inx
        cpx #UNITS * BYTES
        bne -
        lda frame               ; version f + 2 for the next frame's odd units
        clc
        adc #2
        jsr send
        inc frame
        lda frame
        cmp #FRAMES + 1
        bne floop
        ldx #3
-       lda $dd04,x
        sta RES + 16,x
        dex
        bpl -
        lda #4
        sta RES + 7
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

; send: version A's state, byte r = (r * 7 + A * 13 + 5) & 255, with wf_data (timed)
send    sta dblock
        sta zt
        asl                     ; A * 13 + 5 = 8A + 4A + A + 5
        asl
        sta zt4
        asl
        clc
        adc zt4
        clc
        adc zt
        clc
        adc #5
        ldx #0
-       sta sbuf,x
        clc
        adc #7
        inx
        cpx #<SIZE               ; (256: 0)
        bne -
        lda #$41                ; timers on while wf_data runs (B counts A's underflows)
        sta $dd0f
        lda #$01
        sta $dd0e
        .if PEER
        lda #$ff                ; versions 1 and 2 to every node, later ones to the first node
        sta dblock + 7
        lda dblock
        cmp #3
        bcc +
        lda wf_ndev
        sec
        sbc #8
        tax
        lda #0
        sec
-       rol a
        dex
        bpl -
        sta dblock + 7
+
        .endif
        ldx #<dblock
        ldy #>dblock
        jsr wf_data
        bcc +
        jmp fail
+
        .if PEER
        lda dblock
        cmp #3
        bcc +
        ldx #WF_1581            ; the slot's address, then a window from the first node into it
        jsr wf_slot
        stx win + 3
        sty win + 4
        ldx #<win
        ldy #>win
        jsr wf_peer
        jsr wf_peer_wait
        inc RES + 21
+
        .endif
        lda #0
        sta $dd0e
        sta $dd0f
        inc RES + 20
        rts

frame   .byte 0
zt      .byte 0
zt4     .byte 0
dblock  .byte 0                 ; version
        .word 0                 ; offset in the slot
        .word sbuf, SIZE
        .byte $ff               ; every node
state   .word ST41, ST81, SIZE
        .byte SLOTS
        .if PEER
win     .word PEERORG
        .byte 0                 ; the talker: the first node
        .word 0                 ; the slot
        .byte <SIZE
kset    .byte 3
        .byte 1 << WF_1581
        .word peerlib, peerlib_end - peerlib
        .else
kset    .byte 2
        .endif
        .byte 1 << WF_1541 | 1 << WF_1570 | 1 << WF_1571
        .word kern41, kern41_end - kern41
        .byte 1 << WF_1581
        .word kern81, kern81_end - kern81
job     .byte UNITS, BYTES, 0, WF_LOCKSTEP, WF_LINEAR
        .word DEST
        .byte 0, 0, WF_RANGES, 0, 0
fblock  .word 0
sbuf    .fill SIZE
kern41  .binary KERN41BIN
kern41_end
kern81  .binary KERN81BIN
kern81_end
        .if PEER
peerlib .binary PEERBIN
peerlib_end
        .endif
        .cerror * > DEST, "host program runs into the destination"

        * = WF_SETUP
        .binary SETUPPRG, 2
        * = WF_RESIDENT
        .binary RESPRG, 2
