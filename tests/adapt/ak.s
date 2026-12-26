; tests/adapt/ak.s - the adapter test's kernel (tests/adapt/host.s, run.py). Frame f, unit u:
;   WF_CHARCOL (layout 3): n = (7 u + f) mod 26 fill rows ($80 + n when n > 0), then rows n .. 24
;     with the codes (3 u + r + f) & $7f
;   WF_RUNS (layout 4): (u + f) mod 3 records j: n = 1 + ((u + j) & 3), offset 20 u + 6 j (word),
;     then bytes (u + j + i + f) & 255, i = 0 .. n - 1
;   WF_LINEAR (layout 0, fixed length): u, then u ^ f
; BIG = 1 (1581, WF_KS_BIG81): k_frame runs from WFK_B3 and the rest of the big window holds
; uploaded bytes (address low ^ high) that k_begin checks every frame; a wrong one changes every
; result (kbad). Assembled non-linear, one kernel record per region (tests/adapt/run.py)

        .weak
WF_TYPE = WF_1541
BIG     = 0
        .endweak
        .include "wfkernel.inc"

ku      = WFK_ZP                ; unit
kn      = WFK_ZP + 1            ; units left in the run
kr      = WFK_ZP + 2
kt      = WFK_ZP + 3
kj      = WFK_ZP + 4
kk      = WFK_ZP + 5
ko      = WFK_ZP + 6            ; 2
kbad    = WFK_ZP + 8            ; 0, or 1 after a wrong byte in the big window
kp      = WFK_ZP + 9            ; 2
kce     = WFK_ZP + 11           ; 2

        .if BIG
        * = WFK_START
        .else
        * = WFK_START - 2
        .word WFK_START
        .endif
        jmp k_init
        jmp k_frame
        jmp k_begin

k_init  lda #0
        sta kbad
        rts
k_begin .if BIG
        #kcheck WFK_B1, WFK_B1_END
        #kcheck WFK_B2, WFK_B2_END
        #kcheck KB3, WFK_B3_END
        #kcheck WFK_B4, WFK_B4_END
        #kcheck WFK_B5, WFK_B5_END
        .endif
        rts

        .if BIG
kcheck  .macro start, end
        ldx #<\start
        ldy #>\start
        lda #<\end
        sta kce
        lda #>\end
        sta kce + 1
        jsr kchk
        .endm
; kchk: the bytes X/Y .. kce - 1 against their pattern
kchk    stx kp
        sty kp + 1
        ldy #0
-       lda kp
        eor kp + 1
        cmp (kp),y
        beq +
        lda #1
        sta kbad
+       inc kp
        bne +
        inc kp + 1
+       lda kp
        cmp kce
        bne -
        lda kp + 1
        cmp kce + 1
        bne -
        rts
        .cerror * > WFK_END, "kernel too long"

        * = WFK_B3              ; k_frame in the big window
        .endif

k_frame lda wfn_first
        sta ku
        lda wfn_count
        sta kn
kf_unit lda wfn_layout
        cmp #WF_RUNS
        beq runs
        cmp #WF_LINEAR
        bne +
        lda ku                  ; WF_LINEAR: u, u ^ f
        clc
        adc kbad
        jsr wfn_emit
        lda ku
        eor wfn_frame
        jsr wfn_emit
        jmp kf_next
+
        lda wfn_frame           ; n = (f + 7 u) mod 26, added up mod 26 (7 u passes 255)
-       cmp #26
        bcc +
        sbc #26
        bcs -
+       ldx ku
        beq kc_n
kc_add  clc
        adc #7
        cmp #26
        bcc +
        sbc #26
+       dex
        bne kc_add
kc_n    sta kr
        tax                     ; (Z from n)
        beq +
        ora #$80
        jsr wfn_emit
+       lda ku                  ; rows r = n .. 24: (3 u + r + f) & $7f
        asl
        adc ku
        adc wfn_frame
        adc kr
        adc kbad
        sta kt
-       lda kr
        cmp #25
        beq kf_nx
        lda kt
        and #$7f
        jsr wfn_emit
        inc kt
        inc kr
        bne -
kf_nx   jmp kf_next

runs    lda ku                  ; (u + f) mod 3 records
        clc
        adc wfn_frame
-       cmp #3
        bcc +
        sbc #3
        bcs -
+       sta kk
        lda #0
        sta kj
rs_rec  lda kj
        cmp kk
        beq kf_next
        clc                     ; n = 1 + ((u + j) & 3)
        adc ku
        and #3
        clc
        adc #1
        sta kr
        jsr wfn_emit
        lda ku                  ; offset 20 u + 6 j
        sta ko
        lda #0
        sta ko + 1
        asl ko                  ; 4 u
        rol ko + 1
        asl ko
        rol ko + 1
        lda ko
        ldx ko + 1
        asl ko                  ; 16 u
        rol ko + 1
        asl ko
        rol ko + 1
        clc
        adc ko
        sta ko
        txa
        adc ko + 1
        sta ko + 1
        lda kj                  ; + 6 j
        asl
        adc kj
        asl
        clc
        adc ko
        sta ko
        bcc +
        inc ko + 1
+       lda ko
        jsr wfn_emit
        lda ko + 1
        jsr wfn_emit
        lda ku                  ; bytes (u + j + i + f) & 255
        clc
        adc kj
        adc wfn_frame
        adc kbad
        sta kt
-       lda kt
        jsr wfn_emit
        inc kt
        dec kr
        bne -
        inc kj
        jmp rs_rec

kf_next inc ku
        dec kn
        beq +
        jmp kf_unit
+       rts
        .if BIG
        .cerror * > KB3, "k_frame runs into the checked bytes"
KB3     = WFK_B3 + $100
pattern .macro start, end
        * = \start
        .byte (range(\start, \end) & 255) ^ (range(\start, \end) >> 8)
        .endm
        #pattern WFK_B1, WFK_B1_END
        #pattern WFK_B2, WFK_B2_END
        #pattern KB3, WFK_B3_END
        #pattern WFK_B4, WFK_B4_END
        #pattern WFK_B5, WFK_B5_END
        .endif
