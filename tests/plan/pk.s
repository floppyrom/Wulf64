; tests/plan/pk.s - the planner test's kernels (tests/plan/host.s). ROLE 0, the renderer: unit u
; of frame f is BYTES bytes (8u + r + f) & 255, after RN * 1,286 drive cycles of work. ROLE 1, the
; coordinator: no units; k_begin works CN * 1,286 drive cycles, a stand-in for setup and reduce.

        .weak
WF_TYPE = WF_1541
ROLE    = 0
RN      = 16
CN      = 188
        .endweak
        .include "wfkernel.inc"

ku      = WFK_ZP                ; unit
kn      = WFK_ZP + 1            ; units left in the run
kv      = WFK_ZP + 2

        * = WFK_START - 2
        .word WFK_START
        jmp k_init
        jmp k_frame
        jmp k_begin

k_init  rts

        .if ROLE == 0
k_begin rts

k_frame lda wfn_first
        sta ku
        lda wfn_count
        sta kn
kf_unit ldx #RN
        jsr burn
        lda ku
        asl
        asl
        asl
        clc
        adc wfn_frame
        sta kv
        ldy wfn_bytes
-       lda kv
        jsr wfn_emit
        inc kv
        dey
        bne -
        inc ku
        dec kn
        bne kf_unit
        rts
        .else
k_begin ldx #CN
        jmp burn

k_frame rts
        .endif

; X * 1,286 cycles
burn    ldy #0
-       dey
        bne -
        dex
        bne burn
        rts
