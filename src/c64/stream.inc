; stream.inc - WF_STREAM, the C64 side (feature 'stream', docs/streaming.md): fixed runs on 1581
; nodes, each node read and restarted with the next frame block in one exchange, so the nodes
; compute while the C64 gathers. ss_job checks and installs a stream job (with the overlay,
; src/drive/stream81.s, from the job's package address), wf_frame primes, wf_stream_next (gd_snext)
; starts a gather and copies the next frame block, wf_service reads one ready node per call,
; ss_uninstall drains. Included by resident.s.
;
; Fixed-run streaming. The free mode wire helpers keep computing nodes invisible.
; A pending frame can exist between gathers. sactive records that distinction.
ss_job  lda jflags              ; WF_JF_VARLEN is the only flag a stream takes
        and #255 - WF_JF_VARLEN
        ora jlayout
        ora jassign
        ora fbigk
        bne ss_bad
        lda jfpkg
        ora jfpkg + 1
        beq ss_bad
        ldx wf_nnodes
-       lda wf_ntype - 1,x
        cmp #WF_1581
        bne ss_bad
        dex
        bne -
        lda #0
        sta jfree
        sta jtime
        sta fsafe
        jsr nominal
        jsr jroles
        bcs ss_bad
        jsr place
        bcs ss_bad
        lda pfast
        beq ss_bad
        lda nplan
        cmp wf_nnodes
        bne ss_bad
        jsr sendjob
        jsr bkset               ; the bus key (wf_bkey; $021e stays below the overlay)
        lda wf_bkey             ; WF_JF_VARLEN: the nodes read their length byte through the
        bne +                   ; key, so they get one even when the part has none (0)
        lda jflags
        and #WF_JF_VARLEN
        beq +
        jsr bk_up
+        lda #$ff
        sta nmrole
        lda #1 << WF_1581
        jsr nodemask
        sta kmask
        lda jfpkg
        ldx jfpkg + 1
        jsr fupnl
        clc
        rts
ss_bad  jmp jb_bad

ss_prime
        lda sactive
        bne ss_state
        ldx fblock
        ldy fblock + 1
        jsr ss_copy
        jsr x_ready
        lda #WFP_CALL
        jsr x_send
        lda #<FREEORG
        jsr x_send
        lda #>FREEORG
        jsr x_send
        jsr x_end
        ldy #2
        jsr delayms
        lda #0
        sta scursor
ss_start
        ldx scursor
        lda wf_ndev,x
        sec
        sbc #8
        ora #FC_START
        jsr ss_mark
        jsr fpoll
        bcc ss_start            ; an idle node must acknowledge before its frame block
        jsr ss_send
        inc scursor
        lda scursor
        cmp wf_nnodes
        bne ss_start
        lda #1
        sta sactive
        clc
        rts
ss_state
        lda #WF_ERR_STATE
        sec
        rts

; X/Y = next frame block, copied before returning. Null selects the drain.
ss_next lda jmode
        cmp #WF_STREAM
        bne ss_state
        lda sactive
        beq ss_state
        lda fstate
        bne ss_state
        sta sdrain
        txa
        bne +
        tya
        bne +
        inc sdrain
        bne ss_arm
+       jsr ss_copy
ss_arm  lda #0
        sta scursor
        sta sgot
        sta sdone
        sta wf_jdone
        sta fpwait
        lda #FS_STREAM
        sta fstate
        clc
        rts

; Copy X/Y. Clobbers A, X and Y. sparam remains stable for the whole gather.
ss_copy stx zptr
        sty zptr + 1
        lda #0
        sta srepeat
        ldy #0
        lda sparam
        clc
        adc #1
        cmp (zptr),y
        bne ss_fullcopy
        iny
        lda sparam + 1
        ; CMP replaced carry: reconstruct carry from the old low byte.
        ldx sparam
        inx
        bne +
        clc
        adc #1
+       cmp (zptr),y
        bne ss_fullcopy
        lda #WFP_S_PARAMS
        sta srepeat
        lda jparams
        clc
        adc #1
        tay
ss_same cpy #2
        bcc ss_repeat
        lda (zptr),y
        cmp sparam,y
        bne ss_fullcopy
        dey
        bne ss_same
ss_repeat
        lda #WFP_S_REPEAT
        sta srepeat
ss_fullcopy
        lda jparams
        clc
        adc #2
        sta slen
        tay
-       dey
        lda (zptr),y
        sta sparam,y
        tya
        bne -
        rts

; Send the copied frame block. Clobbers A, X and Y.
; Inline ss_byte: the same edges 16 cycles apart within a nibble, 22 between the nibbles and 37
; from a byte's last edge to the next byte's first (a 1581's fget, the store and its loop take at
; most about 32), 91 cycles a byte against 115 through ss_byte.
ss_send ldy #0
ss_send_loop
-       .fill 6, $ea            ; 12
        lda sparam,y            ; 4
        and #$0f                ; 2
        tax                     ; 2
        lda bce0,x              ; 4
        sta CIA2_DDRA           ; 4 - ATN released, bits 0-1 (37 after the last edge)
        lda bce1,x              ; 4
        .fill 4, $ea            ; 8
        sta CIA2_DDRA           ; 4 - ATN asserted, bits 2-3
        lda sparam,y            ; 4
        lsr                     ; 8
        lsr
        lsr
        lsr
        tax                     ; 2
        lda bce0,x              ; 4
        sta CIA2_DDRA           ; 4
        lda bce1,x              ; 4
        .fill 4, $ea            ; 8
        sta CIA2_DDRA           ; 4
        iny                     ; 2
        cpy slen                ; 4
        bne -                   ; 3
        .fill 4, $ea
        lda #DDRA_CLEAR
        sta CIA2_DDRA
        rts

; One unfinished node per call, one entire block at most.
ss_step
        .if WFF_TIMEOUT
        lda w_pending           ; preserve fidx and scursor across a delayed sender
        bne ss_resume
        .endif
        ldx scursor
-       lda tbit,x
        and sdone
        beq ss_poll
        inx
        cpx nplan
        bcc -
        ldx #0
        beq -
ss_poll stx scursor
        stx fidx
        lda pnode,x
        tax
        lda wf_ndev,x
        sec
        sbc #8
        ora #FC_READ
        ora srepeat
        ldx sdrain
        beq +
        ora #4
+       jsr ss_mark
        jsr fpoll
        bcc ss_more
        .if WFF_TIMEOUT
ss_resume
        jsr w_sender
        bcs +
        rts
+
        .else
-       bit CIA2_PRA            ; DATA released: the node reached its send loop
        bpl -
        .endif
        lda #CLOCK_ATN_HI
        sta x_atnhi
        jsr rblock
        lda sdrain
        bne +
        lda srepeat
        and #WFP_S_REPEAT
        bne +
        ldy #0
        lda srepeat
        and #WFP_S_PARAMS
        beq ss_payload
        ldy #2
ss_payload
        jsr ss_send_loop             ; next computation overlaps the other nodes' reads
+       ldx scursor
        lda tbit,x
        ora sdone
        sta sdone
        inc sgot
        lda sgot
        cmp nplan
        bne ss_more
        lda #FS_IDLE
        sta fstate
        lda #1
        sta wf_jdone
        lda sdrain
        beq ss_complete
        lda #FC_EXIT
        jsr ss_mark
        ldy #2
        jsr delayms
        lda #0
        sta sactive
ss_complete
        sec
        rts
ss_more inc scursor
        lda scursor
        cmp nplan
        bcc +
        lda #0
        sta scursor
+       clc
        rts

; Finish any active gather, then drain the remaining pending frame.
ss_uninstall
        jsr wf_wait_
        lda sactive
        beq +
        ldx #0
        ldy #0
        jsr ss_next
        jsr wf_wait_
+       rts
srepeat .byte 0
sactive .byte 0
sdrain  .byte 0
scursor .byte 0
sgot    .byte 0
sdone   .byte 0
slen    .byte 0
sparam  .fill WFP_MAXPARAM + 2

; Stream-only wire send. The existing broadcast tables encode the same bit order.
; Keeps Y. Edges are at least 16 C64 cycles apart.
ss_byte sta fbits
        and #$0f
        tax
        lda bce0,x
        sta CIA2_DDRA
        lda bce1,x
        .fill 4, $ea
        sta CIA2_DDRA
        lda fbits
        lsr
        lsr
        lsr
        lsr
        tax
        lda bce0,x
        sta CIA2_DDRA
        lda bce1,x
        .fill 4, $ea
        sta CIA2_DDRA
        .fill 4, $ea
        lda #DDRA_CLEAR
        sta CIA2_DDRA
        rts

; The same marker and complemented header as free mode. Clobbers A and X.
ss_mark sta fhdr
        lda #DDRA_CLEAR
        sta CIA2_DDRA
        ldx #6
-       lda #DDRA_CLEAR & ~SER_CLK_OUT
        sta CIA2_DDRA
        .fill FNOPS, $ea
        lda #DDRA_CLEAR
        sta CIA2_DDRA
        .fill FNOPS, $ea
        dex
        bne -
        lda fhdr
        jsr ss_byte
        lda fhdr
        eor #$ff
        jsr ss_byte
        ldx #12
-       dex
        bne -
        rts
