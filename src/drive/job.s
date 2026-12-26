; job.s - JOB for the node cores, one build for every type. wf_job uploads it to WFP_SCRATCH (the
; queue, free between frames), with the core's getbyte address patched into its first jmp, and
; calls it at JOBENTRY; it takes in the job and returns to the core's command loop.
;
; In: bytes per unit, layout, parameter bytes per frame, plan entries, units, round, flags, a
; record per device 8-11 (include/wfdefs.inc, WFP_R_*), then the plan: per block its length and
; its sender's slot (device - 8), WFP_PEND on the last block of a pass.

        .cpu "6502"

WF_TYPE = WF_1541               ; the wfn_* variables are at the same addresses on every type
        .include "../../include/wfkernel.inc"
        .include "corejob.inc"

        * = WFP_SCRATCH
getbyte jmp $ffff               ; the C64 puts the core's getbyte here
        .cerror * != WFP_JOBENTRY, "the job does not start at WFP_JOBENTRY"
        jsr getbyte
        sta wfn_bytes
        jsr getbyte
        sta wfn_layout
        jsr getbyte
        sta nparam
        jsr getbyte
        sta nplan
        jsr getbyte
        sta units
        jsr getbyte
        sta mystride
        jsr getbyte
        sta mflags
        lda myslot              ; the records, a slot each: only this node's is kept (the job
        asl a                   ; code and its data stay below $0380, WFK_Q1R): offset slot * 7
        asl a
        asl a
        sec
        sbc myslot
        sta jr_base + 1
        ldx #0
jr_byte jsr getbyte             ; (keeps X, not Y on every type)
        pha
        txa
        sec
jr_base sbc #0
        tay
        pla
        cpy #WFP_NREC
        bcs +
        sta rec,y
+       inx
        cpx #WFP_MAXNODES * WFP_NREC
        bne jr_byte
        ldx #0
-       cpx nplan
        beq +
        jsr getbyte
        sta plen,x
        jsr getbyte
        sta pflg,x
        inx
        bne -
+
        lda rec + WFP_R_INDEX
        sta wfn_index
        lda rec + WFP_R_FIRST
        sta myfirst
        lda rec + WFP_R_RUN
        sta myrun
        ldx #3                  ; NB, FULL, LAST, K: mynb .. myk
-       lda rec + WFP_R_NB,x
        sta mynb,x
        dex
        bpl -
        rts
        .cerror mynb + 3 != myk || myfull != mynb + 1 || mylast != mynb + 2 || WFP_R_K != WFP_R_NB + 3, "the record's order

rec     = WFP_JOBENTRY          ; this node's record, over the first instructions (they have run by
                                ; then; wf_job uploads the job code afresh each time)
        .cerror (rec + WFP_NREC) > jr_byte - 13, "the record overlays code still to run"
        .cerror * > WFP_SCRATCH + 128, "job code and its record reach $0380 (WFK_Q1R)"
