; stream81.s - the WF_STREAM overlay for the 1581 core (docs/streaming.md, src/c64/stream.inc):
; wf_job uploads it to $0220-$04ff (nonlinear: wfstream.bin) with a stream job; its result queue is
; the page at $0500. Each node computes its fixed run, waits for its read header, sends its block
; and takes the next frame block (or only the parameters, or nothing: WFP_S_PARAMS, WFP_S_REPEAT)
; in the same exchange, then starts the next frame at once.
;
; stream81.s - fixed runs on 1581 nodes. Read and restart in one exchange.
; The core job sets the run once. The overlay leaves its first four bytes intact.
; Stream headers use the free mode marker and addressed poll. There is no census.
        .cpu "6502i"
WF_TYPE = WF_1581
SAFE = 0
STREAM = 1
        .include "../../include/wfkernel.inc"
        .include "core1581.inc"
        .include FREESYM
PORT = $4001
BASE = 0
FQPAGE = $05
fq = $10
fcmd = $11
fin = $12
fslot = $13

        * = $0220
fentry  lda #0
        sta fq
        jmp ready
fblen   .byte 0
        .cerror fblen - plen > 255, "stream length outside sendblk's reach"
        .include "free.inc"
        .include "freeio.inc"

f_start lda fq
        beq +
        jmp ready
+       sec
        jsr f_ack
        lda #BASE
        sta PORT
s_frame jsr fget
        sta wfn_frame
        jsr fget
        sta wfn_frame + 1
s_params
        ldy #0
-       cpy nparam
        beq +
        jsr fget
        sta wfn_param,y
        iny
        bne -
s_compute
+       jsr WFK_START + 6
        lda myfirst
        sta wfn_first
        lda units
        sec
        sbc myfirst
        cmp myrun
        bcc +
        lda myrun
+       sta wfn_count
        lda #1
        sta mynb
        sta mybl
        sta myk
        jsr qreset
        lda #FQPAGE
        sta qptr + 1
        jsr WFK_START + 3
s_done  lda #1
        sta fq
        jmp ready

f_read  lda fq
        bne +
        jmp ready
+       sec
        jsr f_ack
        lda #FQPAGE
        sta sendpg
        lda mflags
        lsr a                   ; WFP_JF_VARLEN: the block's first byte n, then n bytes
        lda mylast
        bcc +
        lda FQPAGE * 256
        eor WFP_BKEY81          ; (the bus key: the C64 sends 0 when there is none)
        adc #0                  ; (C = 1: 1 + n)
+       sta fblen
        lda #fblen - plen
        sta pidx
        lda #BASE
        sta PORT
        jsr sendblk
        lda #0
        sta fq
        lda fcmd
        and #4
        bne s_drained
        lda fcmd
        and #WFP_S_REPEAT | WFP_S_PARAMS
        bne +
        jmp s_frame
+       inc wfn_frame
        bne +
        inc wfn_frame + 1
+       lda fcmd
        and #WFP_S_REPEAT
        bne s_compute
        jmp s_params
s_drained
        jmp ready
stream_end
        .cerror * > FQPAGE * 256, "stream code runs into its queue"
