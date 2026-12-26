; tests/state/sk.s - the versioned state test kernel: a frame mixes two versions, as a pipeline
; does (render picture f, map picture f + 1). Unit u of frame f reads version f + (u & 1): byte r
; is slot[r] ^ u. The state area: SLOTS slots of SIZE bytes at STBASE (run.py, as wf_state).

        .weak
WF_TYPE = WF_1541
STBASE  = $0600
SIZE    = 48
SLOTS   = 2
        .endweak
        .include "wfkernel.inc"

ku      = WFK_ZP                ; unit
kn      = WFK_ZP + 1            ; units left in the run
kp      = WFK_ZP + 2            ; 2 bytes: the slot

        * = WFK_START - 2
        .word WFK_START
        jmp k_init
        jmp k_frame
        jmp k_begin

k_init
k_begin rts

k_frame lda wfn_first
        sta ku
        lda wfn_count
        sta kn
kf_unit lda ku                  ; version: the frame, + 1 for odd units
        and #1
        clc
        adc wfn_frame
        #wfk_slot kp, STBASE, SIZE, SLOTS
        ldy #0
-       lda (kp),y
        eor ku
        jsr wfn_emit
        iny
        cpy wfn_bytes
        bne -
        inc ku
        dec kn
        bne kf_unit
        rts
