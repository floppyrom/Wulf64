// options.asm - options.s and options_kernel.s for KickAssembler (:layout=0, 1 or 2)

#import "wfeasy.asm"

.const LAYOUT = cmdLineVars.get("layout").asNumber()
.const UNITS = 24
.const BYTES = 20
.const FIRST = $4000                    // the two destinations, $400 apart
.const SECOND = $4400

        BasicUpstart2(start)
start:  wulf_start()
.eval wulf_params = 3
.if (LAYOUT == 0) {
        wulf_linear(FIRST, UNITS, BYTES)
} else .if (LAYOUT == 1) {
        wulf_table(table, UNITS, BYTES)
} else {
        wulf_columns(FIRST, UNITS, BYTES)
}
loop:   lda wulf_number                 // the parameters: any function of the coming frame's number
        clc
        adc #1
        sta wulf_param
        eor #$ff
        sta wulf_param + 1
        lda #$5a
        sta wulf_param + 2
        wulf_frame()
        wulf_work(work)
shown:  nop
.if (LAYOUT != 1) {
        lda wulf_number                 // the next frame to the other place
        lsr
        bcs even
        wulf_dest(SECOND)
        jmp loop
even:   wulf_dest(FIRST)
}
        jmp loop

work:   inc count
        bne !+
        inc count + 1
!:      lda #$ff                        // (A, X and Y are the routine's)
        tax
        tay
        rts
count:  .word 0
table:  .fillword UNITS, FIRST + 32 * (UNITS - 1 - i)

.macro wulf_kernel(wfn_emit) {
.const val = WFK_ZP
.const key = WFK_ZP + 1

k_init: ldx #0
        txa
        clc
!:      sta products,x
        adc #3
        inx
        cpx #32
        bne !-
k_begin:
        rts

k_unit: tax
        asl
        asl
        asl
        sta val
        lda products,x
        eor wfn_param
        eor wfn_param + 1
        eor wfn_param + 2
        sta key
        ldy wfn_bytes
!:      lda val
        eor key
        jsr wfn_emit
        inc val
        dey
        bne !-
        rts
products:
        .fill 32, 0
}

#import "wfend.asm"
