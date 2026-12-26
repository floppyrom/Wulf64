; options.s - the short form's other macros, for run.py: LAYOUT 0 wulf_linear, 1 wulf_table, 2
; wulf_columns; two destinations in turn, three parameter bytes, work between the results.

        .include "wfeasy.inc"

        .weak
LAYOUT  = 0
UNITS   = 24
        .endweak
BYTES   = 20
FIRST   = $4000                 ; the two destinations, $400 apart
SECOND  = $4400

        #wulf_basic start
start   #wulf_start
        .if LAYOUT == 0
        #wulf_linear FIRST, UNITS, BYTES, 3
        .elsif LAYOUT == 1
        #wulf_table table, UNITS, BYTES, 3
        .else
        #wulf_columns FIRST, UNITS, BYTES, 3
        .endif
loop    lda wulf_number         ; the parameters: any function of the coming frame's number
        clc
        adc #1
        sta wulf_param
        eor #$ff
        sta wulf_param + 1
        lda #$5a
        sta wulf_param + 2
        #wulf_frame
        #wulf_work work
shown   nop
        .if LAYOUT != 1
        lda wulf_number         ; the next frame to the other place
        lsr
        bcs +
        #wulf_dest SECOND
        jmp loop
+       #wulf_dest FIRST
        .endif
        jmp loop

work    inc count
        bne +
        inc count + 1
+       lda #$ff                ; (A, X and Y are the routine's)
        tax
        tay
        rts
count   .word 0

        .if LAYOUT == 1         ; every unit somewhere else, 32 bytes apart, backwards
table   .word FIRST + 32 * (UNITS - 1 - range(UNITS))
        .endif

        .include "wfend.inc"
