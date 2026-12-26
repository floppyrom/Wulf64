; tests/xchg/xk.s - test kernel for the in-frame exchange (src/drive/xchg81.inc), built for the
; 1581 and for the 1541 family (WF_TYPE): in k_begin every
; node fills its LEN bytes of the buffer with byte j = (f * 7 + s * 37 + j * 13 + 5) & 255 (f the
; frame's low byte, s its slot), exchanges (USEX=1), then k_frame emits the whole buffer of
; NODES * LEN bytes as this node holds it, for each of its units. VLEN=1: slot s talks Ls bytes
; (L0-L3, 0: none) after the slots below it (xchg with A = 0 and xc_lens); the buffer is their sum.

        .weak
NODES   = 4
LEN     = 24
USEX    = 1
WF_TYPE = WF_1581
VLEN    = 0
ZERO    = 0                     ; 1: every byte 0 (both lines released in every window: the worst
                                ; case for the C64's wf_xdeb check)
L0      = 0
L1      = 0
L2      = 0
L3      = 0
        .endweak
TOTAL   = VLEN ? L0 + L1 + L2 + L3 : NODES * LEN
        .include "wfkernel.inc"

BUF     = WF_TYPE == WF_1581 ? $1000 : $0600    ; (one page; on the 1541 family the kernel's last)
kj      = WFK_ZP
kv      = WFK_ZP + 1
kn      = WFK_ZP + 2

        * = WFK_START - 2
        .word WFK_START
        jmp k_init
        jmp k_frame
        jmp k_begin

k_init
        .if USEX
        jmp xchg_init
        .else
        rts
        .endif

k_begin
        .if USEX
        jsr xchg_begin          ; (the 1541 family: CLK held from here)
        .endif
        lda wfn_frame           ; f * 7 + s * 37 + 5
        asl a
        asl a
        asl a
        sec
        sbc wfn_frame
        sta kv
        ldx wfn_slot
        beq +
-       clc
        lda kv
        adc #37
        sta kv
        dex
        bne -
+       lda kv
        clc
        adc #5
        sta kv
        .if VLEN
        ldx wfn_slot            ; X: this node's offset, the lengths below it; Y its length
        lda #0
-       cpx #0
        beq +
        dex
        clc
        adc vlens,x
        jmp -
+       tax
        ldy wfn_slot
        lda vlens,y
        tay
        beq kb_x                ; (no bytes)
        .else
        ldx wfn_slot            ; X: this node's offset, s * LEN
        lda #0
-       cpx #0
        beq +
        clc
        adc #LEN
        dex
        jmp -
+       tax
        ldy #LEN
        .endif
-       lda kv
        .if ZERO
        lda #0
        .endif
        sta BUF,x
        clc
        adc #13
        sta kv
        inx
        dey
        bne -
kb_x
        .if USEX
        lda #<BUF
        sta xc_buf
        lda #>BUF
        sta xc_buf + 1
        .if VLEN
        ldx #3
-       lda vlens,x
        sta xc_lens,x
        dex
        bpl -
        lda #0
        .else
        lda #LEN
        .endif
        ldx #NODES
        jmp xchg
        .else
        rts
        .endif

k_frame lda wfn_count
        sta kn
kf_unit ldx #0
kf_byte lda BUF,x
        jsr wfn_emit
        inx
        cpx #TOTAL
        bne kf_byte
        dec kn
        bne kf_unit
        rts

        .if VLEN
vlens   .byte L0, L1, L2, L3
XCHG_VLEN = 1
        .endif
        .if USEX
        .include "xchg81.inc"
        .include "xchg81blk.inc"
        .endif
        .cerror WF_TYPE != WF_1581 && (* > BUF || BUF + NODES * LEN > WFK_END), "the 1541 family: the kernel or BUF does not fit"

