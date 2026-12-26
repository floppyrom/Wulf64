; wfkeasy.inc - the short form of a kernel, the drive side of a program with wfeasy.inc, for 64tass
; (docs/short-form.md). The kernel is then one routine:
;
;               .include "wfkeasy.inc"
;       k_unit  ...                     ; A = the unit: compute its bytes in order, each into A and
;               jsr wfn_emit            ; out with wfn_emit (which keeps X and Y)
;               rts
;
; and, if it needs them:
;
;       k_begin ...                     ; once a frame, before its units: what they all share
;       k_init  ...                     ; once, at the start: tables
;
; Its zero page is WFK_ZP .. wulf_unit - 1. The rules and the variables: docs/kernels.md.

        .weak
WF_TYPE = WF_1541               ; tools/easy.py assembles the kernel for each drive family
        .endweak
        .include "wfkernel.inc"

wulf_unit = WFK_ZPEND - 2       ; the unit being computed (k_unit gets it in A too)
wulf_left = WFK_ZPEND - 1       ; units left in this run

        * = WFK_START - 2
        .word WFK_START         ; the load address
        jmp k_init
        jmp k_frame
        jmp k_begin

k_frame lda wfn_first
        sta wulf_unit
        lda wfn_count
        sta wulf_left
wulf_next
        lda wulf_unit
        jsr k_unit
        inc wulf_unit
        dec wulf_left
        bne wulf_next
wulf_rts
        rts

        .weak
k_begin = wulf_rts
k_init  = wulf_rts
        .endweak
