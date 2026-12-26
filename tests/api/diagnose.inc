; Timing scan for tools/diagnose.py. Use a single-pass job and keep every result
; after DEST for the independent x64sc check. The fifth set ends at $4f7f.
        .cerror UNITS * BYTES != 128 || ROUNDS != 30, "diagnostic buffer layout"
di_mode = RES + 32
di_best = RES + 33              ; winning timing, $ff if none passed directly
di_prev = RES + 34              ; cumulative error count at the previous mode change
di_dev  = RES + 40              ; device numbers and types, in unit order
di_rows = RES + 64              ; per request: used, frames, bad (word), worst cycles (dword)
di_head .text 13, "DEVICE/TYPE ", 0
di_cols .text 13, "REQ USED BAD  WORST CYCLES", 0
di_pick .text 13, "BEST TIMING $", 0

di_init lda #$ff
        sta di_best
        ldx #7
-       lda wf_ndev,x
        sta di_dev,x
        dex
        bpl -
        rts

di_sample
        ldx #127
-       lda DEST,x
di_save sta DEST + 128,x
        dex
        bpl -
        lda di_save + 1
        eor #$80
        sta di_save + 1
        bne +
        inc di_save + 2
+       lda di_mode
        asl
        asl
        asl
        tax
        lda wf_xtype
        sta di_rows,x
        inc di_rows + 1,x
        ldy #3                  ; maximum elapsed cycles, from the CIA down counter
        inx
        inx
        inx
-       lda RES + 3,y
        eor #$ff
        cmp di_rows + 4,x
        bcc di_keep
        bne di_set
        dex
        dey
        bpl -
        bmi di_keep
di_set  sta di_rows + 4,x
        dex
        dey
        bmi di_keep
        lda RES + 3,y
        eor #$ff
        jmp di_set
di_keep lda di_mode
        asl
        asl
        asl
        tax
        lda di_rows + 1,x
        cmp #6
        beq +
        clc
        rts
+       sec
        lda RES + 1
        sbc di_prev
        sta di_rows + 2,x
        lda RES + 2
        sbc di_prev + 1
        sta di_rows + 3,x
        lda RES + 1
        sta di_prev
        lda RES + 2
        sta di_prev + 1
        lda di_rows + 3,x
        ora di_rows + 2,x
        bne di_next
        lda di_mode             ; don't credit a request that fell back to another loop
        cmp di_rows,x
        bne di_next
        lda di_best
        bmi di_win
        asl
        asl
        asl
        tay
        lda di_rows + 7,x
        cmp di_rows + 7,y
        bne di_cmp
        lda di_rows + 6,x
        cmp di_rows + 6,y
        bne di_cmp
        lda di_rows + 5,x
        cmp di_rows + 5,y
        bne di_cmp
        lda di_rows + 4,x
        cmp di_rows + 4,y
di_cmp  bcs di_next
di_win  lda di_mode
        sta di_best
di_next inc di_mode
        lda di_mode
        cmp #5
        bcs +
        sec
        rts
+       clc
        rts

di_out  rts
di_show lda RES
        cmp #$aa
        bne di_out
        lda RES + 9
        bne di_out
        lda #di_head - sh_txt
        jsr sh_str
        ldx #0
-       lda di_dev,x
        jsr sh_hex
        lda #47
        jsr $ffd2
        lda di_dev + 4,x
        jsr sh_hex
        jsr di_space
        inx
        cpx RES + 8
        bcc -
        lda #di_cols - sh_txt
        jsr sh_str
        ldx #0
-       lda #13
        jsr $ffd2
        txa
        lsr
        lsr
        lsr
        jsr sh_hex
        jsr di_space
        jsr di_space
        lda di_rows,x
        jsr sh_hex
        jsr di_space
        jsr di_space
        lda di_rows + 3,x
        jsr sh_hex
        lda di_rows + 2,x
        jsr sh_hex
        jsr di_space
        lda di_rows + 7,x
        jsr sh_hex
        lda di_rows + 6,x
        jsr sh_hex
        lda di_rows + 5,x
        jsr sh_hex
        lda di_rows + 4,x
        jsr sh_hex
        txa
        clc
        adc #8
        tax
        cpx #40
        bcc -
        lda #di_pick - sh_txt
        jsr sh_str
        lda di_best
        jmp sh_hex
di_space
        lda #32
        jmp $ffd2
