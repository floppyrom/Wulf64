; options_kernel.s - options.s's drive side: byte r of unit u of frame f is
; (u * 8 + r) ^ p0 ^ p1 ^ p2 ^ table[u], with table[u] = 3 u from k_init and no k_begin.

        .include "wfkeasy.inc"

val     = WFK_ZP
key     = WFK_ZP + 1

k_init  ldx #0
        txa
        clc
-       sta table,x
        adc #3
        inx
        cpx #32
        bne -
        rts

k_unit  tax
        asl
        asl
        asl
        sta val
        lda table,x
        eor wfn_param
        eor wfn_param + 1
        eor wfn_param + 2
        sta key
        ldy wfn_bytes
-       lda val
        eor key
        jsr wfn_emit
        inc val
        dey
        bne -
        rts

table   = *                     ; 32 bytes after the program
        .cerror table + 32 > WFK_END, "no room for the table"
