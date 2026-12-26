; free41.s - free mode for the 1541 family node core (WF_TYPE = WF_1541 for the 1541 and
; 1541-II, WF_1571 for the 1570 and 1571): the same protocol as free81.s with SAFE = 1 (free.inc).
; The 1541 has no free memory, so this code takes the core's lockstep code and keeps its command
; loop, UPLOAD, CALL and getbyte:
;   $0220-$025f  the plan (rewritten by every lockstep job): the entry, WFP_CALL $0220
;   $0131-$01ce  FRAME, qfull, qreset, runpass and waitsig in the stack page
;   $0700-$07ec  wfn_emit, the follow and send loops
; Assembled as a non-linear file (tools/build.py: length, address, bytes per region). The C64
; uploads it with a WF_FREE job and puts the core's own two code regions back before the next
; lockstep job or wf_kernel. Here wfn_emit stores the bytes as they are into the queue (one page
; at $0300): a run is at most one block.

        .cpu "6502i"
        .weak
WF_TYPE = WF_1541
        .endweak
SAFE    = 1
        .include "../../include/wfkernel.inc"
        .include "core1541.inc"

PORT    = $1800
BASE    = $10                   ; ATNA = 1: the acknowledge leaves DATA alone while ATN is asserted
QBASE   = $0300

fq      = $01                   ; zero page of the core's follow and send loops (not the P0
fcmd    = $02                   ; handlers at $04-$06): 1 = a run's results wait
fin     = $03
fslot   = $0b
fvar    = $0c                   ; 0: variable-length runs (the C64 sent 0 bytes per full block)

; ---- $0220: WFP_CALL's arguments: each slot's place in the job ----
        * = $0220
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

; fjob: a START's job: bytes per unit, layout, parameter bytes, units (unused here) and bytes in a
; full block (0: variable-length runs)
fjob    jsr fget
        sta wfn_bytes
        jsr fget
        sta wfn_layout
        jsr fget
        sta nparam
        jsr fget
        jsr fget
        sta fvar
        rts
        .cerror * > $0260, "the entry runs past the plan"

; ---- $0131: the marker, the header, CENSUS and the ack ----
        * = $0131
        .include "free.inc"
        .cerror * > $01cf, "free mode runs into the stack"

; ---- $0700: wfn_emit, the transfers, START and READ ----
        * = wfn_emit
; wfn_emit: A = byte into the queue as it is; X and Y kept
        sty ey
        ldy qoff
        sta QBASE,y
        iny
        sty qoff
        ldy ey
        rts

        .include "freeio.inc"

; START: ack, the run, the job, the frame and its parameters, k_begin, then the run
f_start lda fq
        bne f_no                ; results not read yet: no ack
        sec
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
f_run   ldx #0                  ; the run into the queue; with variable-length runs from byte
        lda fvar                ; 1 (byte 0 gets the length)
        bne +
        inx
+       stx qoff
        jsr WFK_START + 3       ; k_frame
        lda #1
        sta fq
f_no    jmp ready

; READ: ack if the results wait, DATA held until the sender is ready, the bytes, the next run
f_read  lda fq
        beq f_no
        sec
        jsr f_ack
        ldx qoff
        stx fslot
        lda fvar
        bne +
        dex                     ; variable length: the run's bytes in front
        stx QBASE
+
        lda #BASE
        sta PORT
        jsr fsend
        lda #0
        sta fq
        jsr fget                ; the next run
        sta wfn_count
        beq f_no
        jsr fget
        sta wfn_first
        jmp f_run
        .cerror * > getbyte, format("free mode runs into getbyte: $%04x", *)
