; freecore81.s - the 1581's free mode core for big kernels (docs/free-mode.md, the big kernel
; window): the command loop (CALL, INIT, EXIT), the free mode protocol of free81.s with one-block
; runs and a one-page queue, the broadcast receiver and getbyte at their fixed addresses, and
; nothing of lockstep: no FRAME, no plan, no passes, no send tables. A kernel set with WF_KS_BIG81
; has the C64 put it in place of the lockstep core (wf_kernel), and the kernel then gets the memory
; the lockstep core keeps for itself (include/wfkernel.inc, WFK_BIG). After it only free mode jobs
; run (WF_FREE, WF_DYNAMIC); a WFP_EXIT resets the drive as before.
;
; Memory:
;   $00-$3f     core and wfn_* variables, as in the lockstep core
;   $0300-$03ff the queue: one block per run
;   $01d0-$01ff stack
;   $0900-$0bff this core (WFP_BCAST81 and WFP_GETBYTE81 where the lockstep core has them); the
;               rest of the page range is the kernel's
;
; The sender is Krill's 1581 2bit+ATN loop (core1581.s sendblk) with one 16-byte table in place
; of his two 256-byte ones: his encoding works on each nibble alone (the inverted nibble with
; bits 0 and 3 swapped), so the high nibble's bit pairs come from the same table.
;
; The C64 uploads the image to $0400 with a copier behind it at $0700 (the lockstep core's
; queue and send tables) and starts the copier with WFP_CALL; it moves the image to $0900 and
; enters the new command loop.
;
; Transcribed or adapted from Krill's Loader r194 (drives/drivecode1581.s: the 2bit+ATN send loop
; and its encoding; drives/drivecode-common.inc: DRIVEGETBYTE 1581), Copyright 2022 Gunnar
; Ruthenberg, used under its license (third_party/krill_loader/LICENSE.txt).

        .cpu "6502i"
WF_TYPE = WF_1581
SAFE    = 0
        .include "../../include/wfkernel.inc"
        .include "core1581.inc"

PORT    = $4001
BASE    = 0
BUSY    = DATA_OUT
DATA_IN = $01
ATN_IN  = $80
ATNA_EN = $10
QBASE   = $0300

fq      = $10                   ; 1: a run's results wait
fcmd    = $11
fin     = $12
fslot   = $13
fjfull  = $15                   ; 0: variable-length runs

STAGE   = $0400                 ; where the C64 puts the image, and the copier
COPIER  = STAGE + $0300

; =================================================================================================
        * = STAGE                ; the image as the C64 sends it, the copier behind it
        .logical $0900
; ---- wfn_emit: A = byte into the queue, X and Y kept ----
        .cerror * != wfn_emit, "wfn_emit is not at its ABI address"
        stx ex
        ldx qoff
        sta QBASE,x
        inc qoff
        ldx ex
        rts

; ---- free mode's entry (WFP_CALL WFP_FREE81): each slot's place in the job ----
        .cerror * != WFP_FREE81, "free mode's entry is not at WFP_FREE81"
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

        .include "free.inc"
        .include "freeio.inc"

; START: ack, the run, the job (bytes per unit, layout, parameter bytes, units in a full block:
; unused, one block per run; bytes in a full block: 0 for variable length), the frame and its
; parameters, k_begin, then the run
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
        jsr fget
        sta wfn_bytes
        jsr fget
        sta wfn_layout
        jsr fget
        sta nparam
        jsr fget
        jsr fget
        sta fjfull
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

; the run: k_frame into the queue, from byte 1 for variable-length runs (byte 0: the length)
f_run   lda #0
        ldx fjfull
        bne +
        lda #1
+       sta qoff
        jsr WFK_START + 3       ; k_frame
        lda #1
        sta fq
        jmp ready

; READ: ack if the results wait, DATA held until the sender is ready, the block, then the next run
f_read  lda fq
        bne +
        jmp ready
+       sec
        jsr f_ack               ; DATA stays asserted
        ldy qoff
        lda fjfull
        bne +
        dey                     ; variable length: the run's bytes in front
        sty QBASE
        iny
+       dey
        sty fs_last + 1         ; offset of the last byte
        lda #BASE               ; ready for the go edge
        sta PORT
        ldy #0
fs_lp   lda QBASE,y             ; 4
        and #$0f                ; 2
        tax                     ; 2
        lda STAB,x              ; 4
-       bit PORT                ; ATN released: the go edge, or the previous byte's last edge
        bmi -
        sta PORT                ; P1
        asl
        and #~ATNA_EN & $ff
-       bit PORT                ; ATN asserted
        bpl -
        sta PORT                ; P2
        lda QBASE,y             ; 4
        lsr                     ; 8
        lsr
        lsr
        lsr
        tax                     ; 2
        lda STAB,x              ; 4
-       bit PORT                ; ATN released
        bmi -
        sta PORT                ; P3
        asl
        and #~ATNA_EN & $ff
fs_last cpy #0                  ; C = 1: that was the last byte
        iny
-       bit PORT                ; ATN asserted
        bpl -
        sta PORT                ; P4
        bcc fs_lp
-       bit PORT                ; the last byte's last edge: ATN released
        bmi -
        lda #BASE
        sta PORT
-       bit PORT                ; final edge: ATN asserted
        bpl -
        lda #0
        sta fq
        jsr fget                ; the next run
        sta wfn_count
        bne +
        jmp ready               ; none
+       jsr fget
        sta wfn_first
        jmp f_run

; Krill's bit pairs of a nibble n: the inverted nibble with bits 0 and 3 swapped
STAB    .byte ((range(16) & 1) << 3 | (range(16) & 8) >> 3 | (range(16) & 6)) ^ 15
        .cerror (>STAB) != (>(STAB + 15)), "the send table crosses a page"

; ---- command loop: no UPLOAD (the C64 sends everything through the broadcast receiver on a
; cluster of 1581s) and no FRAME ----
listen  lda #BASE
        sta PORT
-       lda PORT
        and #ATN_IN | DATA_IN
        cmp #ATN_IN             ; ATN asserted and DATA released by every node
        bne -
        jsr getbyte
        cmp #WFP_CALL
        beq call
        cmp #WFP_INIT
        beq kinit
        cmp #WFP_EXIT
        bne listen
-       bit PORT                ; EXIT: reset once the C64 has released ATN
        bmi -
        lda #BASE
        sta PORT
        jmp ($fffc)

; ---- CALL: address; the code may take more bytes with getbyte, then returns ----
call    jsr getbyte
        sta cvec
        jsr getbyte
        sta cvec + 1
        jsr callv
        jmp listen

; ---- INIT: k_init after the compute signal (CLK released, then asserted), then wait until the
; signal is over ----
kinit   lda #CLK_IN
-       bit PORT
        bne -
-       bit PORT
        beq -
        lda #BUSY
        sta PORT
        jsr WFK_START
        lda #CLK_IN
-       bit PORT
        bne -
        jmp listen

callv   jmp (cvec)
core_end
        .cerror * > WFK_B4, format("core runs into the kernel's gap: $%04x", *)
        .cerror * > WFP_BCAST81, format("core runs into the broadcast receiver: $%04x", *)
        .fill WFP_BCAST81 - *, 0
bcast81 .block
        .include "bcast81.inc"
        .bend
        .fill getbyte - *, 0

; ---- Krill's DRIVEGETBYTE 1581 (as in core1581.s) ----
        .cerror * != getbyte, "getbyte is not at its fixed address"
        lda #%10000000
gb      pha
        lda PORT
-       cmp PORT
        beq -
        lda PORT
        and #CLK_IN
        cmp #CLK_IN
        pla
        ror
        bcc gb
        rts
        .cerror (>gb) != (>*), "getbyte loop crosses a page"
image_end
        .cerror * > WFK_B5, "getbyte runs into the kernel's gap"
        .fill $0c00 - *, 0
        .endlogical

; =================================================================================================
; the copier, run once from the stage: the image to $0900, then the new command loop
        .cerror * != COPIER, "the copier is not behind the image"
copy    lda #BUSY               ; DATA pulled while the core is not there
        sta PORT
        ldx #0
-       lda STAGE,x
        sta $0900,x
        lda STAGE + $100,x
        sta $0a00,x
        lda STAGE + $200,x
        sta $0b00,x
        inx
        bne -
        ldx #$ff
        txs
        jmp listen
copy_end
