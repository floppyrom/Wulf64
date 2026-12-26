; free.inc - the free mode protocol, shared by the 1581 (free81.s) and the 1541 family
; (free41.s): the marker, the header, CENSUS and the ack (freeio.inc has the byte transfers). The
; including file sets PORT, BASE (its port value with CLK and DATA released: ATNA = 1 on the 1541
; family), SAFE and the zero page bytes fq, fcmd, fin, fslot, and has f_start and f_read.
;
; Bytes from the C64: with SAFE = 0 (1581 clusters) two bits per ATN edge, DATA and CLK, LSB
; first. With SAFE = 1 (a cluster with a 1541, 1570 or 1571) two bits per pair of ATN edges, on
; DATA and CLK while ATN is asserted, MSB first: a 1541 family node that computes holds ATNA = 1,
; and its acknowledge pulls DATA whenever ATN is released, so DATA means nothing then.

.weak
STREAM = 0
FIDLE  = 0                      ; 1 (disk81.s IDLE): ready calls idle_step between its looks at the
                                ; bus
.endweak
CLK_IN  = $04
DATA_OUT = $02
CLK_OUT = $08

; wait for a marker: three CLK release/assert pairs in one asserted ATN phase, then the header
        .if FIDLE
; With FIDLE the node computes between its looks (idle_step, at most 100 drive cycles), so it
; sees the bus only every ~140 cycles: the C64 holds each of the marker's phases longer
; (WF_JF_IDLE, disk.inc dk_mark), and the CIA's FLAG latch (an ATN assertion) tells that ATN went
; released and back between two looks, a new phase: the count starts again (so other nodes'
; transfers, ATN edges 12 cycles apart, never add up to a marker)
ready   lda $400d               ; (an older assertion forgotten)
f_rst   lda #3
        sta fslot               ; idle_step can clobber X. CENSUS initializes fslot again
f_rel   jsr idle_step
        lda $400d               ; ICR: FLAG, an ATN assertion since the last look
        and #$10
        bne f_rst
        lda PORT
        bpl f_rst               ; ATN released: count again
        and #CLK_IN
        bne f_rel               ; until CLK is released
f_asr   jsr idle_step
        lda $400d
        and #$10
        bne f_rst
        lda PORT
        bpl f_rst
        and #CLK_IN
        beq f_asr               ; until CLK is asserted
        dec fslot
        bne f_rel
        .else
ready   lda #CLK_IN
f_rst   ldx #3
f_rel   bit PORT                ; N: ATN asserted, Z: CLK released
        bpl f_rst               ; ATN released: count again
        bne f_rel               ; until CLK is released
f_asr   bit PORT
        bpl f_rst
        beq f_asr               ; until CLK is asserted
        dex
        bne f_rel
        .endif
        jsr fget                ; the header and its complement
        sta fcmd
        jsr fget
        eor fcmd
        cmp #$ff
        bne ready
        lda fcmd
        cmp #$c0
        beq f_census
        cmp #$c4
        bne +
        rts                     ; EXIT
+       and #3
        cmp myslot
        bne ready
        lda fcmd
        .if STREAM
        and #$e0
        .else
        and #$f8
        .endif
                                ; $40 START, $44 START without frame and parameters
        cmp #$40
        bne +
        jmp f_start
+       cmp #$80
        bne ready
        jmp f_read

; CENSUS: poll slots 0-3, an answer in this node's slot if its results wait
f_census
        lda #0
        sta fslot
-       lda fslot
        cmp myslot
        clc
        bne +
        lda fq
        cmp #1                  ; C = results wait
+       jsr f_ack
        lda #BASE
        sta PORT
        inc fslot
        lda fslot
        cmp #WFP_MAXNODES
        bne -
        jmp ready

; f_ack: wait for a poll (CLK released, then asserted), then pull DATA if C = 1; returns once
; the C64 has released CLK. The caller releases DATA
f_ack   lda #CLK_IN
-       bit PORT
        bne -
-       bit PORT
        beq -
        lda #BASE
        bcc +
        lda #BASE | DATA_OUT
+       sta PORT
        lda #CLK_IN
-       bit PORT
        bne -
        rts

