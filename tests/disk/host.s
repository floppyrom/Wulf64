; tests/disk/host.s - disk streams (docs/disk-streams.md), the drive package alone,
; driven by hand-written C64 code that calls the resident part's internals (their addresses come
; from resident.lbl, tests/disk/run.py). Installs the cluster, uploads wfdisk.bin, starts it on
; every node, gives each node its stream (START), then until every stream is in: a CENSUS, and a
; READ of every node that has pages waiting, into that stream's own area of C64 memory.
;
; Results at RES: +0 $aa done ($ee: an error, +1 its code), +2/3 PAL frames from the first START
; to the end, +4 nodes, +5 CENSUS rounds (word at +5/6), +8.. pages received per stream.

        .cpu "6502"
        .include "wulf64.inc"

        .weak
NODES   = 4
PAGES   = 18                    ; pages per stream
KMAX    = 20                    ; the most pages a READ asks for
        .endweak

RES     = $0400                 ; (the screen: watched by run.py, left alone otherwise)
DEST    = $8600                 ; stream s into DEST + s * PAGES pages (BASIC banked out)
FREEORG = $0220
XG_G1   = 16                    ; the go edge's delays, as the resident's (xfer.s)
XG_G2   = 4
CIA2_PRA = $dd00
CIA2_DDRA = $dd02
CLOCK_ATN_LO = $3f
CLOCK_ATN_HI = $37

zp      = $02                   ; 2: a pointer (the framework's zero page is WF_ZP: $f8-$ff)

        * = $0801
        .word +, 2026
        .null $9e, format("%d", start)
+       .word 0

start   lda #0
        ldx #39
-       sta RES,x
        dex
        bpl -
        jsr wf_detect
        jsr wf_install
        sta RES + 4
        bcc +
        lda #1
        jmp fail
+       lda #WF_D8_ALONE
        jsr wf_wake
        sei
        lda #$7f                ; no CIA interrupts; a raster interrupt counts PAL frames
        sta $dc0d
        lda $dc0d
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
        lda #$36                ; BASIC out: the streams' areas
        sta $01
        cli
        lda #0
        sta R_FSAFE             ; a cluster of 1581s: fast free mode transfers
        lda #CLOCK_ATN_HI
        sta WF_ZP               ; (x_atnhi, for x_block)
        lda #$ff                ; the package to every node (any role)
        sta R_NMROLE
        lda #1 << WF_1581
        jsr R_NODEMASK
        sta R_KMASK
        lda #<package
        ldx #>package
        jsr R_FUPNL
        jsr R_X_READY           ; and started: WFP_CALL FREEORG
        lda #WFP_CALL
        jsr R_X_SEND
        lda #<FREEORG
        jsr R_X_SEND
        lda #>FREEORG
        jsr R_X_SEND
        jsr R_X_END
        ldy #2
        jsr R_DELAYMS
        lda #0
        sta ticks
        sta ticks + 1
        lda #1
        sta RES + 1             ; phase 1: the STARTs

        ldx #0                  ; START on every node: its stream (stab: track, sector, pages)
st_node stx node
        lda wf_ndev,x
        sec
        sbc #8
        sta slot
        ora #$40
        jsr R_FMARK
        jsr R_FPOLL
        bcs +
        ldx node                ; no ack yet: again
        jmp st_node
+       lda node
        asl a
        asl a
        tax
        ldy #4
-       lda stab,x
        stx sx
        jsr R_FBYTE             ; (keeps Y)
        ldx sx
        inx
        dey
        bne -
        ldx node
        lda #0
        sta got,x
        inx
        cpx wf_nnodes
        bne st_node
        lda #2
        sta RES + 1             ; phase 2: the stream

loop    ldx #0                  ; all in?
-       lda got,x
        cmp #PAGES
        bcc census
        inx
        cpx wf_nnodes
        bne -
        jmp done

census  inc RES + 5
        bne +
        inc RES + 6
+       lda #$c0
        jsr R_FMARK
        lda #0
        sta slot
        sta ready
-       jsr R_FPOLL             ; slot by slot: C = 1, pages wait
        ror ready
        inc slot
        lda slot
        cmp #WFP_MAXNODES
        bne -
        lda ready               ; (slots in bits 4-7, slot 0 in bit 4)
        lsr a
        lsr a
        lsr a
        lsr a
        sta ready
        ldx #0
rd_node stx node
        lda wf_ndev,x
        sec
        sbc #8
        tay
        lda ready
-       dey
        bmi +
        lsr a
        jmp -
+       lsr a
        bcc rd_next
        jsr read                ; node X: its pages
rd_next ldx node
        inx
        cpx wf_nnodes
        bne rd_node
        jmp loop

; read: READ node `node`, its pages into its area
read    ldx node
        lda wf_ndev,x
        sec
        sbc #8
        ora #$80
        jsr R_FMARK
        jsr R_FPOLL
        bcs +
        rts                     ; (no pages after all: the next census)
+       lda #KMAX
        jsr R_FBYTE
        ldx #8                  ; the node sets DATA (busy) after the byte
-       dex
        bne -
        lda #<kcnt              ; the count: a block of one byte
        ldx #>kcnt
        ldy #1
        jsr block
        lda kcnt
        beq rd_bad
        cmp #KMAX + 1
        bcs rd_bad
        sta kleft
rd_page ldx node                ; its place: DEST + (node * PAGES + got) pages
        lda got,x
        cmp #PAGES
        bcs rd_bad              ; more pages than the stream has: wrong
        adc poff,x              ; (C = 0)
        adc #>DEST
        jsr page
        ldx node
        inc got,x
        inc RES + 8,x
        dec kleft
        bne rd_page
        rts
rd_bad  lda #3
        jmp fail

; page: a page (one 256-byte block) to page A, with the eor loop (as src/c64/disk.inc dk_page,
; a byte an iteration): the pointer is destination - $37, Y = CLOCK_ATN_HI = $37
page    sec
        sbc #1
        sta zp + 1
        lda #$100 - $37
        sta zp
        lda CIA2_PRA            ; the bus constant (the VIC bank's and RS-232's bits, ATN at pairs
                                ; 2, 4)
        and #7
        sta pgk
        lsr a
        lsr a
        eor pgk
        eor #8
        sta pg_k + 1
-       bit CIA2_PRA            ; DATA released
        bpl -
        ldx #XG_G1
-       dex
        bne -
        lda #CLOCK_ATN_LO       ; the go edge
        sta CIA2_DDRA
        ldx #4                  ; (the node's first pair)
-       dex
        bne -
        ldx #CLOCK_ATN_LO
        ldy #CLOCK_ATN_HI
        lda #0
        sta pgk                 ; (256 bytes)
        lda CIA2_PRA            ; the first pair
        sty CIA2_DDRA           ; edge 1
        jmp pg_c
pg_b    lda CIA2_PRA
        sty CIA2_DDRA
pg_c    lsr a
        lsr a
        eor CIA2_PRA
        stx CIA2_DDRA
        lsr a
        lsr a
        eor CIA2_PRA
        sty CIA2_DDRA
        lsr a
        lsr a
        eor CIA2_PRA
        stx CIA2_DDRA
pg_k    eor #0
        sta (zp),y
        inc zp
        bne +
        inc zp + 1
+       dec pgk
        bne pg_b
        lda CIA2_PRA
        sty CIA2_DDRA           ; the final edge
        rts
pgk     .byte 0

; block: Y bytes (1-128) to A/X: DATA released (the node's sender is ready), the go edge, x_block
block   sta zp
        stx zp + 1
        sty n
-       bit CIA2_PRA            ; DATA released
        bpl -
        ldx #XG_G1
-       dex
        bne -
        lda #CLOCK_ATN_LO       ; the go edge
        sta CIA2_DDRA
        ldx #XG_G2
-       dex
        bne -
        lda zp                  ; xb_store = dest + n - 256, Y = 255 - n
        clc
        adc n
        sta R_XB_STORE + 1
        lda zp + 1
        adc #0
        sec
        sbc #1
        sta R_XB_STORE + 2
        lda #255
        sec
        sbc n
        tay
        jmp R_X_BLOCK

done    lda ticks
        sta RES + 2
        lda ticks + 1
        sta RES + 3
        lda #$c4                ; EXIT: every node back in its core
        jsr R_FMARK
        ldy #2
        jsr R_DELAYMS
        lda #$37
        sta $01
        lda #$aa
        sta RES
-       jmp -
fail    sta RES + 1
        lda #$37
        sta $01
        lda #$ee
        sta RES
-       jmp -

rasirq  inc ticks
        bne +
        inc ticks + 1
+       lda #1
        sta $d019
        jmp $ea81

ticks   .word 0
node    .byte 0
slot    .byte 0
ready   .byte 0
sx      .byte 0
n       .byte 0
kcnt    .byte 0
kleft   .byte 0
got     .fill 4, 0
poff    .byte range(4) * PAGES   ; each stream's first page in DEST
stab    .byte STREAMS           ; per node: track, sector, pages (word)
package .binary DISKBIN
        .cerror * > WF_SETUP, "the host runs into the setup part"

        * = WF_SETUP
        .binary SETUPPRG, 2
        * = WF_RESIDENT
        .binary RESPRG, 2
        .cerror * > DEST, "the resident runs into the streams' areas"
