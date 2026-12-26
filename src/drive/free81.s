; free81.s - free mode for the 1581 node core (docs/free-mode.md): the C64 hands
; out runs of units one node at a time and reads each node's results as soon as it is done, so
; the nodes compute while others send. The C64 uploads it to $0220-$03ff (the plan and the first
; queue page, which free mode does not use; the queue is then $0400-$06ff; and fjob at $0204) with
; a WF_FREE job and starts it with WFP_CALL $0220 at every wf_frame; it returns to the core's
; command loop on EXIT.
; SAFE = 0 for clusters of 1581s only, SAFE = 1 when 1541 family nodes take part (free.inc).
;
; Commands: a marker, three or more CLK release/assert pairs while ATN stays asserted (data never
; changes CLK twice in one asserted ATN phase), then a header byte and its complement (fget).
; Only nodes waiting in `ready` hear a marker; a computing node is invisible (acknowledge off,
; lines released) and waits for the next one. Headers, n = device - 8:
;   $40 | n  START: ack, then the run (first unit, count), the job (bytes per unit, layout,
;            parameter bytes, units and bytes in a full block), the frame number (word) and the
;            parameter bytes; k_begin, then k_frame on the run. The job comes with every node's
;            first START of each job of the frame, so a frame can hold two jobs (wf_job2)
;   $44 | n  START without the job, the frame and parameters (and without k_begin): the run only
;   $80 | n  READ: ack if the results wait, then the blocks (SAFE = 0: Krill's 2bit+ATN, the
;            core's sendblk; SAFE = 1: fsend, one block), then the next run: count (0: none),
;            first unit; k_frame on it
;   $c0      CENSUS: four poll slots; a node whose results wait answers in its slot n
;   $c4      EXIT: back to the core's command loop
; An ack: the C64 asserts CLK (a poll), the node pulls DATA, the C64 reads it and releases CLK.
;
; The marker, the addressed header and the poll come from the prototype in
; an earlier prototype of addressed jobs, validated in x64sc.

        .cpu "6502i"
WF_TYPE = WF_1581
        .weak
SAFE    = 0
        .endweak
        .include "../../include/wfkernel.inc"
        .include "core1581.inc"
        .include FREESYM                ; the core's qreset and sendblk (tools/build.py)

PORT    = $4001
BASE    = 0
FQPAGE  = $04                   ; the queue in free mode: $0400-$06ff
FQPAGES = 3
QBASE   = FQPAGE * 256

fq      = $10                   ; 1: a run's results wait
fcmd    = $11
fin     = $12
fslot   = $13
fjper   = $14                   ; units in a full block
fjfull  = $15                   ; bytes in a full block

; fjob: a START's job: bytes per unit, layout, parameter bytes, units and bytes in a full block
; (in the plan's unused part: free mode has no plan)
        * = $0204
fjob    jsr fget
        sta wfn_bytes
        jsr fget
        sta wfn_layout
        jsr fget
        sta nparam
        jsr fget
        sta fjper
        jsr fget
        sta fjfull
        rts
        .cerror * > mflags, "fjob runs into the job flags"

        * = $0220
; WFP_CALL's arguments: each slot's place in the job
fentry  ldx #0
-       jsr getbyte             ; (keeps X)
        cpx myslot
        bne +
        sta wfn_index
+       inx
        cpx #WFP_MAXNODES
        bne -
        lda #0
        sta fq
        jmp ready

fblen   .byte 0                 ; the block being sent, for sendblk (plen + pidx)
        .cerror fblen < plen || fblen - plen > 255, "fblen out of sendblk's reach"

        .include "free.inc"
        .include "freeio.inc"

; START: ack, the run, the job, the frame and its parameters, k_begin, then the run
f_start lda fq
        beq +
        jmp ready               ; results not read yet: no ack
+       sec
        jsr f_ack
        lda #BASE
        sta PORT
        jsr fget
        sta wfn_first
        jsr fget
        sta wfn_count
        lda fcmd
        and #4
        bne f_run               ; $44: this job's frame and parameters are here already
        jsr fjob
        jsr fget
        sta wfn_frame
        jsr fget
        sta wfn_frame + 1
        ldy #0
-       cpy nparam
        beq +
        jsr fget
        sta wfn_param,y
        iny
        bne -
+       jsr WFK_START + 6       ; k_begin

; the run wfn_first, wfn_count: its blocks, then k_frame into the queue. Variable-length runs
; (fjfull = 0): one block from byte 1, byte 0 gets the length
f_run   lda fjfull
        bne f_fix
        lda #1
        sta mynb
        sta mybl
        lda #255
        sta mylast
        sta myfull
        bne f_q
f_fix   lda wfn_count           ; blocks: count / per block, rounded up; A = units in the last
        ldy #0
-       iny
        sec
        sbc fjper
        beq +
        bcs -
        adc fjper
        bne ++
+       lda fjper
+       sty mynb
        sty mybl
        tax
        lda #0                  ; bytes in the last block
-       clc
        adc wfn_bytes
        dex
        bne -
        sta mylast
        lda fjfull
        sta myfull
f_q     lda #FQPAGES
        sta myk
        jsr qreset
        lda #FQPAGE             ; the queue without the page this code takes
        sta qptr + 1
        lda fjfull
        bne +
        inc qoff                ; variable length: from byte 1
+       jsr WFK_START + 3       ; k_frame
        lda #1
        sta fq
        jmp ready

; READ: ack if the results wait, DATA held until the sender is ready, the blocks, then the next
; run
f_read  lda fq
        bne +
        jmp ready
+       sec
        jsr f_ack               ; DATA stays asserted
        lda fjfull
        bne f_rfix
        ldx qoff                ; variable length: the run's bytes in front, one block
        stx mylast
        dex
        stx QBASE
f_rfix
        .if SAFE
        lda mylast              ; one block (the C64 hands out no more in this mode)
        sta fslot
        lda #BASE               ; ready
        sta PORT
        jsr fsend
        .else
        lda #FQPAGE
        sta sendpg
        ldx #0
f_blk   stx fslot               ; block x: its length (the last one may be shorter)
        lda myfull
        inx
        cpx mynb
        bne +
        lda mylast
+       sta fblen
        lda #fblen - plen       ; sendblk takes the length from plen + pidx
        sta pidx
        lda #BASE               ; ready for the go edge
        sta PORT
        jsr sendblk
        ldx fslot
        inx
        cpx mynb
        bne f_blk
        .endif
        lda #0
        sta fq
        jsr fget                ; the next run
        sta wfn_count
        bne +
        jmp ready               ; none
+       jsr fget
        sta wfn_first
        jmp f_run
free_end
        .cerror free_end > FQPAGE * 256, "free mode runs into its queue"
