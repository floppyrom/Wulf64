; tests/peer/pk.s - the peer test kernel (1581): k_init fills this node's page of WBASE (page
; device - 8) with block(device - 8) and clears the other pages; peer windows then copy each page
; to every node. A frame's unit is 4 bytes, the sums of the four pages as this node has them.

WF_TYPE = WF_1581
        .include "wfkernel.inc"
WBASE   = $1000
ku      = WFK_ZP
kn      = WFK_ZP + 1
kp      = WFK_ZP + 2            ; 2 bytes
ks      = WFK_ZP + 4

        * = WFK_START - 2
        .word WFK_START
        jmp k_init
        jmp k_frame
        jmp k_begin

; block(s), byte i = ((i * 13 + s * 71 + 5) ^ (s * $35)) & 255, as run.py
k_init  ldx #0
        txa
-       sta WBASE,x
        sta WBASE + $100,x
        sta WBASE + $200,x
        sta WBASE + $300,x
        inx
        bne -
        lda wfn_devno
        sec
        sbc #8
        sta ks
        clc
        adc #>WBASE
        sta kp + 1
        lda #0
        sta kp
        lda ks                  ; s * 71 + 5
        ldx #71
        jsr mul
        clc
        adc #5
        sta kn
        lda ks
        ldx #$35
        jsr mul
        sta ku                  ; s * $35
        ldy #0
-       lda kn
        eor ku
        sta (kp),y
        clc
        lda kn
        adc #13
        sta kn
        iny
        bne -
k_begin rts

; A = A * X & 255
mul     sta ks + 1
        lda #0
-       cpx #0
        beq +
        clc
        adc ks + 1
        dex
        jmp -
+       rts

; k_frame: per unit 4 bytes: each page's sum s = s * 2 + byte (the carry of the shift added in)
k_frame lda wfn_count
        sta kn
kf_unit lda #>WBASE
        sta kp + 1
-       lda #0
        sta ku
        ldy #0
        lda kp + 1
        sta kfr + 2
kfr     lda WBASE,y             ; (patched page)
        asl ku
        adc ku
        sta ku
        iny
        bne kfr
        lda ku
        jsr wfn_emit
        inc kp + 1
        lda kp + 1
        cmp #(>WBASE) + 4
        bne -
        dec kn
        bne kf_unit
        rts
