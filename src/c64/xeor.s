; xeor.s - the WF_T_EOR gather (docs/gather.md, the eor loop): the C64 loop, its bus constant,
; rb_eor and the runs it takes. After the resident part's other code, so that adding it moves
; none of it (WFF_EOR, tools/build.py feature 'eor').

; xe_*: the eor-chain loop for WF_T_EOR, about 59 cycles per byte: four $dd00 samples per byte,
; each shifted two places and xored into the last, so every bit lands in place with no per-pair
; masking; the other $dd00 bits only add a constant that one eor removes (xe_bank). X and Y hold
; the two ATN states, so the store goes through zptr2 with Y = $37; four bytes per round. Edges
; come 12 cycles apart and every read 8 cycles after its edge: for 1581 nodes only, whose send
; loop answers within 6.5 (src/drive/core1581.s). Used for cached plans (rb_eor); everything
; else takes the xq loop.
; In: zptr2 = the destination - $37, no page crossing in zptr2's low byte before the last byte;
; xecnt = rounds, xev = the entry for the first round (xe_c0 .. xe_c3); X = CLOCK_ATN_LO,
; Y = CLOCK_ATN_HI; A = the first byte's first sample, edge 1 given (as x_cont).
; Out: as x_block: after the final edge (ATN asserted), A = the next byte's first sample.
xe_jmp  jmp (xev)
; the loop as a macro: \1 its labels, \2 1 with the eor of the bus constant (xe_*), 0 without
; (xn_*: the nodes xored their blocks with it, wf_bkey)
xeloop  .segment
\1b0   lda CIA2_PRA                    ; 4 - pair 1
        sty CIA2_DDRA                   ; 4 - edge 1: ATN asserted
\1c0
        lsr                             ; 2
        lsr                             ; 2
        eor CIA2_PRA                    ; 4 - pair 2, 8 cycles after its edge
        stx CIA2_DDRA                   ; 4 - edge 2: ATN released
        lsr                             ; 2
        lsr                             ; 2
        eor CIA2_PRA                    ; 4 - pair 3
        sty CIA2_DDRA                   ; 4 - edge 3: ATN asserted
        lsr                             ; 2
        lsr                             ; 2
        eor CIA2_PRA                    ; 4 - pair 4
        stx CIA2_DDRA                   ; 4 - edge 4: ATN released
        .if \2
\1j0   eor #0                          ; 2 - the bus bits (xe_bank)
        .endif
        sta (zptr2),y                   ; 6
        inc zptr2                       ; 5
        lda CIA2_PRA                    ; 4
        sty CIA2_DDRA                   ; 4
\1c1
        lsr                             ; 2
        lsr                             ; 2
        eor CIA2_PRA                    ; 4 - pair 2, 8 cycles after its edge
        stx CIA2_DDRA                   ; 4 - edge 2: ATN released
        lsr                             ; 2
        lsr                             ; 2
        eor CIA2_PRA                    ; 4 - pair 3
        sty CIA2_DDRA                   ; 4 - edge 3: ATN asserted
        lsr                             ; 2
        lsr                             ; 2
        eor CIA2_PRA                    ; 4 - pair 4
        stx CIA2_DDRA                   ; 4 - edge 4: ATN released
        .if \2
\1j1   eor #0                          ; 2 - the bus bits (xe_bank)
        .endif
        sta (zptr2),y                   ; 6
        inc zptr2                       ; 5
        lda CIA2_PRA                    ; 4
        sty CIA2_DDRA                   ; 4
\1c2
        lsr                             ; 2
        lsr                             ; 2
        eor CIA2_PRA                    ; 4 - pair 2, 8 cycles after its edge
        stx CIA2_DDRA                   ; 4 - edge 2: ATN released
        lsr                             ; 2
        lsr                             ; 2
        eor CIA2_PRA                    ; 4 - pair 3
        sty CIA2_DDRA                   ; 4 - edge 3: ATN asserted
        lsr                             ; 2
        lsr                             ; 2
        eor CIA2_PRA                    ; 4 - pair 4
        stx CIA2_DDRA                   ; 4 - edge 4: ATN released
        .if \2
\1j2   eor #0                          ; 2 - the bus bits (xe_bank)
        .endif
        sta (zptr2),y                   ; 6
        inc zptr2                       ; 5
        lda CIA2_PRA                    ; 4
        sty CIA2_DDRA                   ; 4
\1c3
        lsr                             ; 2
        lsr                             ; 2
        eor CIA2_PRA                    ; 4 - pair 2, 8 cycles after its edge
        stx CIA2_DDRA                   ; 4 - edge 2: ATN released
        lsr                             ; 2
        lsr                             ; 2
        eor CIA2_PRA                    ; 4 - pair 3
        sty CIA2_DDRA                   ; 4 - edge 3: ATN asserted
        lsr                             ; 2
        lsr                             ; 2
        eor CIA2_PRA                    ; 4 - pair 4
        stx CIA2_DDRA                   ; 4 - edge 4: ATN released
        .if \2
\1j3   eor #0                          ; 2 - the bus bits (xe_bank)
        .endif
        sta (zptr2),y                   ; 6
        inc zptr2                       ; 5
        dec xecnt                       ; 5
        beq +                           ; 2
        jmp \1b0                       ; 3
+       lda CIA2_PRA
        sty CIA2_DDRA                   ; the final edge, or the next byte's edge 1
        rts
\1ent0  .word \1c0, \1c1, \1c2, \1c3
        .endm
        #xeloop xe_, 1
        #xeloop xn_, 0
xe_ent  .word xe_c0, xe_c1, xe_c2, xe_c3   ; the entries in use (xe_bank: xe_* or xn_*)
        .if (<*) == $ff         ; NMOS JMP ($xxff) reads its high byte from $xx00
        .byte 0
        .endif
xev     .word 0

; xe_bank: A = $dd00 & 7 (the VIC bank and the RS-232 output): set the constant xe_* removes. The
; samples carry these bits and the ATN input (asserted at pairs 2 and 4)
xe_bank stx xe_x
        sta xe_c
        lsr
        lsr
        eor xe_c
        eor #8
        eor wf_bkeyv            ; (the nodes' bus key, wf_bkey: what they xored in already)
        beq +
        sta xe_j0 + 1
        sta xe_j1 + 1
        sta xe_j2 + 1
        sta xe_j3 + 1
        ldx #7                  ; the loop with the eor
-       lda xe_ent0,x
        sta xe_ent,x
        dex
        bpl -
        ldx xe_x
        rts
+       ldx #7                  ; nothing left to remove: the loop without it, 2 cycles a byte less
-       lda xn_ent0,x
        sta xe_ent,x
        dex
        bpl -
        ldx xe_x
        rts
xe_c    .byte $ff                       ; the bits set for, $ff: none yet (wf_job: anew)
xe_x    .byte 0

; rb_eor: block X of a cached plan with the eor loop (WF_T_EOR): one or two runs (xe_prep)
rb_eor  lda CIA2_PRA            ; the VIC bank may have changed
        and #7
        cmp xe_c
        beq +
        jsr xe_bank
+       lda jflags              ; WF_JF_VARLEN: a length byte, then that many bytes
        and #WF_JF_VARLEN
        beq +
        jmp rb_vl
+       lda pelo,x
        sta zptr2
        lda pehi,x
        sta zptr2 + 1
        lda pc1,x
        sta xecnt
        ldy pk1,x
        lda xe_ent,y
        sta xev
        lda xe_ent + 1,y
        sta xev + 1
        lda wf_xloop + 1        ; the part's own loop for the whole block (wf_xloop)
        beq +
        sta xev + 1
        lda wf_xloop
        sta xev
        lda zptr2
        sta wf_xdest
+       ldx #4                  ; (as rb_start: 1581s only)
-       dex
        bne -
        jsr x_pggo              ; (WF_JF_IDLE, one pass: the block's pulse), the go edge
        ldx #XG_G2
-       dex
        bne -
        ldx #CLOCK_ATN_LO
        ldy #CLOCK_ATN_HI
        lda CIA2_PRA            ; the first pair
        sty CIA2_DDRA
        jsr xe_jmp
        ldy wf_xloop + 1        ; the part's own loop takes the whole block
        bne +
        ldx fidx
        ldy pc2,x               ; a second run, after zptr2's page
        beq +
        sty xecnt
        inc zptr2 + 1
        sta rsave
        ldy pk2,x
        lda xe_ent,y
        sta xev
        lda xe_ent + 1,y
        sta xev + 1
        lda rsave
        ldx #CLOCK_ATN_LO
        ldy #CLOCK_ATN_HI
        jsr xe_jmp
+       rts

; rb_eor with WF_JF_VARLEN (lockstep): the block's first byte is the number n of bytes after it
; (the sender's wfn_plen is 1 + n); it is stored as the block's first byte, the n bytes after it,
; and the rest of the block's place is left as it was. The same go edge and timing as rb_eor; the
; C64 paces every edge, so the pause after the length byte only delays the sender
rb_vl   lda pelo,x
        sta zptr2
        lda pehi,x
        sta zptr2 + 1
        lda #1                  ; the length: one round entered at its last byte
        sta xecnt
        lda xe_ent + 6
        sta xev
        lda xe_ent + 7
        sta xev + 1
        ldx #4                  ; (as rb_eor)
-       dex
        bne -
        jsr x_pggo              ; (WF_JF_IDLE, one pass: the block's pulse), the go edge
        ldx #XG_G2
-       dex
        bne -
        ldx #CLOCK_ATN_LO
        ldy #CLOCK_ATN_HI
        lda CIA2_PRA            ; the first pair
        sty CIA2_DDRA
        jsr xe_jmp              ; out: edge 1 of the next byte given (or the final edge), A its pair
        sta rsave
        ldy #$36                ; n: at zptr2 - 1 + $37
        lda (zptr2),y
        beq vl_out              ; none: that edge was the final one
        sta zt0                 ; n
        lda wf_xloop + 1        ; the part's own loop: n bytes from here
        beq vl_runs
        sta xev + 1
        lda wf_xloop
        sta xev
        lda zptr2
        sta wf_xdest
        lda zt0
        sta wf_xlen
        jmp vl_go
vl_runs lda zptr2               ; what fits before zptr2's low byte wraps: 256 - low (low > 0)
        eor #$ff
        clc
        adc #1                  ; (low 0: 0, as 256)
        beq vl_one
        cmp zt0
        bcs vl_one
        sta zt1                 ; two runs: zt1 bytes, then n - zt1 after the wrap
        lda zt0
        sec
        sbc zt1
        sta zt0
        lda zt1
        jsr vl_set
        lda rsave
        ldx #CLOCK_ATN_LO
        ldy #CLOCK_ATN_HI
        jsr xe_jmp
        sta rsave
        inc zptr2 + 1
vl_one  lda zt0
        jsr vl_set
vl_go   lda rsave
        ldx #CLOCK_ATN_LO
        ldy #CLOCK_ATN_HI
        jmp xe_jmp
vl_out  rts
; A = a run's bytes (1-255): xecnt, xev
vl_set  sec
        sbc #1
        jsr xp_run
        sta xecnt
        lda xe_ent,x
        sta xev
        lda xe_ent + 1,x
        sta xev + 1
        rts

; xe_prep: rb_eor's runs for the cached plan's blocks, from pdlo, pdhi and pstart: zptr2 starts at
; the destination - $37; a run ends where zptr2's low byte wraps. Per run the rounds of four
; bytes and the entry (xe_ent offset) that leaves (-bytes) & 3 of the first round out
xe_prep bit xeor                ; only for WF_T_EOR, and never past the tables (a cached plan
        bpl xp_out              ; has one block per node)
        ldy #0
-       cpy nplan
        beq xp_out
        cpy #WFP_MAXNODES
        beq xp_out
        clc
        lda pdlo,y
        adc pstart,y
        sta zt0
        lda pdhi,y
        adc #0
        sta zt1                 ; the destination - 1
        sec
        lda zt0
        sbc #$36
        sta pelo,y
        lda zt1
        sbc #0
        sta pehi,y
        lda pstart,y            ; n - 1 = 254 - pstart
        eor #$ff
        sec
        sbc #1
        sta zt0
        lda pelo,y              ; m - 1 = 255 - low byte: what fits before the wrap
        eor #$ff
        cmp zt0
        bcc +
        lda zt0                 ; all of it
        jsr xp_run
        sta pc1,y
        txa
        sta pk1,y
        lda #0
        sta pc2,y
        beq xp_next
+       sta zt1                 ; two runs
        jsr xp_run
        sta pc1,y
        txa
        sta pk1,y
        lda zt0
        clc
        sbc zt1                 ; (n - 1) - (m - 1) - 1: the second run's length - 1
        jsr xp_run
        sta pc2,y
        txa
        sta pk2,y
xp_next iny
        bne -
xp_out  rts
; A = run length - 1: A = rounds, X = entry offset
xp_run  pha
        eor #$ff
        and #3
        asl
        tax
        pla
        lsr
        lsr
        clc
        adc #1
        rts

; xe_prep's results, per block of the cached plan
pelo    .fill WFP_MAXNODES      ; xe_prep: per block zptr2, then per run rounds and entry
pehi    .fill WFP_MAXNODES
pc1     .fill WFP_MAXNODES
pk1     .fill WFP_MAXNODES
pc2     .fill WFP_MAXNODES      ; 0: one run
pk2     .fill WFP_MAXNODES
