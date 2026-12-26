; tests/disk/idle.inc - the disk streams test's idle work (docs/disk-streams.md, computing while
; waiting): exact unsigned 8 x 8 multiplications, a bit a step, their sum and count, as DRIVE
; BY's film drives do in their waits. idle_step takes at most about 90 drive cycles with its call.
; Zero page $60-$6c (api.py reads it):
;   $60 a (each new product: a = 5a + 1), $61 bits left (0: start a new product)
;   $62/$63 the multiplicand, shifted left a bit a step; $64 the multiplier (a eor $a7)
;   $65/$66 the product so far; $67/$68 the products' sum, modulo 65536
;   $69-$6c the count of finished products (32 bits)
idle_init
        lda #0
        ldx #12
-       sta $60,x
        dex
        bpl -
        rts
idle_step
        ldx #$ff                ; the hook owns X too, including between marker phases
        lda $61
        bne is_bit
        lda $60                 ; a new product
        asl a
        asl a
        clc
        adc $60
        clc
        adc #1
        sta $60
        sta $62
        eor #$a7
        sta $64
        lda #0
        sta $63
        sta $65
        sta $66
        lda #8
        sta $61
        rts
is_bit  lsr $64                 ; a bit of the multiplier: add, shift
        bcc +
        clc
        lda $65
        adc $62
        sta $65
        lda $66
        adc $63
        sta $66
+       asl $62
        rol $63
        dec $61
        bne is_out
        clc                     ; done: into the sum, counted
        lda $67
        adc $65
        sta $67
        lda $68
        adc $66
        sta $68
        inc $69
        bne is_out
        inc $6a
        bne is_out
        inc $6b
        bne is_out
        inc $6c
is_out  rts
