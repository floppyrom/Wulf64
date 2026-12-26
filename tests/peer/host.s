; tests/peer/host.s - peer windows and the broadcast through the framework: wf_install, wf_kernel
; (tests/peer/pk.s and the peer library src/drive/peer81.s),
; wf_bcast of BLEN bytes, one wf_peer window per node (node t sends its page
; WBASE + 256 (device - 8) to the others), then a frame in which every node sends the sums of its
; four pages (4 bytes), ROUNDS times, then wf_uninstall.
;
; Results at $C000: +0 done $aa ($ee: install error), +7 phase (at 3 the program waits for the
; harness to write 4), +8 nodes, +9 wf_job's error,
; +16 + 2 t: window t's C64 cycles from wf_peer's return to wf_peer_wait's (CIA 2 timer A),
; +24 + 2 t: wf_peer's own cycles, +12..15 wf_bcast's (timer A, B) (BLEN bytes to BADDR on every
; node).

        .cpu "6502"
        .include "wulf64.inc"

        .weak
PEERORG = $1e00
KBIG    = 2048                  ; filler bytes in the kernel set
BLEN    = 600                   ; broadcast length (up to $1e00 - BADDR)
NN      = 4
ROUNDS  = 1                     ; rounds of one window per node, each followed by a frame (1-16)
IRQ     = 0                     ; 1: a raster IRQ burns about 1,300 cycles per frame and flips the
                                ; VIC bank through $DD00 the whole time; 2: the same without $DD00
        .endweak

RES     = $c000
KTIME   = $c0f0                 ; wf_kernel's cycles (timer A, B)
SUMS    = $c100                 ; per round 16 bytes: per node the sums of the four pages
DEST    = $4000
WBASE   = $1000
BADDR   = $1400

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
        lda #$ee
        sta RES
-       jmp -
+       sta RES + 8
        lda #1
        sta RES + 7
        sei
        lda #$7f
        sta $dd0d
        .if IRQ
        sta $dc0d
        lda $dc0d
        lda #<rasirq
        sta $0314
        lda #>rasirq
        sta $0315
        lda #$40
        sta $d012
        lda $d011
        and #$7f
        sta $d011
        lda #1
        sta $d01a
        sta $d019
        lda $dd00
        sta bankv
        cli
        .endif
        lda #WF_D8_ALONE
        jsr wf_wake
        lda #$ff                ; wf_kernel timed: CIA 2 timer B counts timer A underflows
        sta $dd04
        sta $dd05
        sta $dd06
        sta $dd07
        lda #$51
        sta $dd0f
        lda #$11
        sta $dd0e
        ldx #<kset
        ldy #>kset
        jsr wf_kernel
        lda #0
        sta $dd0e
        sta $dd0f
        ldx #3
-       lda $dd04,x
        sta KTIME,x
        dex
        bpl -
        lda #2
        sta RES + 7

        lda #$ff                ; a broadcast of BLEN bytes to BADDR on every node, timed with
        sta $dd04               ; CIA 2 timer B counting timer A underflows
        sta $dd05
        sta $dd06
        sta $dd07
        lda #$51
        sta $dd0f
        lda #$11
        sta $dd0e
        ldx #<bc
        ldy #>bc
        jsr wf_bcast
        lda #0
        sta $dd0e
        sta $dd0f
        ldx #3
-       lda $dd04,x
        sta RES + 12,x
        dex
        bpl -

        lda wf_nnodes           ; the job: a unit of 4 bytes (the page sums) per node
        sta job
        ldx #<job
        ldy #>job
        jsr wf_job
        bcc +
        sta RES + 9
        jmp finish
+
        lda #0
        sta round
rloop   lda round               ; a delay that differs per round, so that the windows start at
        and #15                 ; other phases of the drives' loops
        tax
        inx
-       dex
        bne -
        lda round
        and #1
        beq +
        bit $00
+       lda #0
        sta talker
wloop   ldx talker              ; the window: library, talker, its page, 256 bytes
        stx win + 2
        lda wf_ndev,x
        sec
        sbc #8
        clc
        adc #>WBASE
        sta win + 4
        lda #$ff
        sta $dd04
        sta $dd05
        lda #$11
        sta $dd0e
        ldx #<win
        ldy #>win
        jsr wf_peer
        lda $dd04               ; wf_peer's cycles
        ldx $dd05
        pha
        lda talker
        asl
        tay
        pla
        sta RES + 24,y
        txa
        sta RES + 25,y
        lda #$ff
        sta $dd04
        sta $dd05
        lda #$11
        sta $dd0e
        jsr wf_peer_wait
        lda $dd04
        ldx $dd05
        sta RES + 16,y
        txa
        sta RES + 17,y
        inc talker
        lda talker
        cmp wf_nnodes
        bne wloop
        lda #3
        sta RES + 7
        lda round
        bne +
-       lda RES + 7             ; round 0: the harness checks the nodes' pages, then writes 4
        cmp #4
        bne -
+       inc fblock
        ldx #<fblock
        ldy #>fblock
        jsr wf_frame
        jsr wf_wait
        lda round               ; the sums to SUMS + 16 round
        asl
        asl
        asl
        asl
        tay
        ldx #0
-       lda DEST,x
        sta SUMS,y
        iny
        inx
        cpx #16
        bne -
        inc round
        lda round
        cmp #ROUNDS
        beq +
        jmp rloop
        .cerror ROUNDS > 16, "16 rounds at most (SUMS)"
+       lda #4
        sta RES + 7
finish  jsr wf_uninstall
        lda #5
        sta RES + 7
        lda #$aa
        sta RES
-       jmp -

        .if IRQ
rasirq  lda #$ff
        sta $d019
        ldx #0
-       dex
        bne -
        lda bankv
        eor #1
        and #3
        sta bankv
        .if IRQ == 1
        sta $dd00
        .endif
        jmp $ea81
bankv   .byte 0
        .endif

talker  .byte 0
round   .byte 0
win     .word PEERORG
        .byte 0
        .word WBASE
        .byte 0
kset    .byte 3
        .byte 1 << WF_1581      ; KBIG bytes of filler to BADDR (wf_kernel's speed)
        .word big, big_end - big
        .byte 1 << WF_1581
        .word kern, kern_end - kern
        .byte 1 << WF_1581
        .word peer, peer_end - peer
bc      .word BADDR, bdata, BLEN
        .byte $ff               ; every node
bdata   .byte (range(BLEN) * 7 + range(BLEN) / 256 * 3 + 11) & 255
job     .byte 4, 4, 0, WF_LOCKSTEP, WF_LINEAR
        .word DEST
        .byte 0, 0, WF_RANGES, 0, 0
fblock  .word 1
kern    .binary KERNBIN
kern_end
peer    .binary PEERBIN
peer_end
big     .word BADDR
        .byte (range(KBIG) * 5 + 3) & 255
big_end
        .cerror * > DEST, "host program runs into the destination"

        * = WF_SETUP
        .binary SETUPPRG, 2
        * = WF_RESIDENT
        .binary RESPRG, 2
