; xchg81blk.inc - the in-frame exchange's timed block code (src/drive/xchg81.inc has the rest and
; the description). Include it once in the kernel, after xchg81.inc's definitions are visible (any
; order works in 64tass); it may sit at another address than xchg81.inc, e.g. in a page of its own.

; ---- the timed block code: a listener's (after it is ready) and the talker's. Y: the offset.
; In this order both loops fit one page from a page start. Packed code (XG_PACKED, from
; tools/xchggen.py: no taken branch in its timed loops) only keeps the sync loops in a page ----
        .if XCHG_2BIT
; the 2-bit variant (1581 clusters): its block code from tools/xchggen.py write2(), its tables
        .fill ((<*) + (xve5 - xc_lblk) > 256) ? 256 - (<*) : 0
xc_lblk lda #4
-       bit PORT                ; every node ready: CLK high
        bne -
-       bit PORT                ; the sync edge: CLK low
        beq -
        .include XCHG_LIST2
        rts
        .cerror (>xc_lblk) != (>(xve5 - 1)), "the 2-bit listener's loop crosses a page"
        .fill ((<*) + (xue5 - xc_tblk) > 256) ? 256 - (<*) : 0
xc_tblk lda #XG_HOLD            ; the sync edge (xchg81.inc has waited for every node)
        sta PORT
        .include XCHG_TALK2
        rts
        .cerror (>xu5) != (>(xue5 - 1)), "the 2-bit talker's loop crosses a page"
        .fill ((<*) + 32 > 256) ? 256 - (<*) : 0
X2E0    .byte ((range(16) & 5) << 1)            ; (tools/peergen.py's: a nibble's two windows)
X2E1    .byte (((range(16) >> 1) & 5) << 1)
xd48    jsr xd12                ; the block code's delays (tools/xchggen.py _fill2): jsr xdN takes
xd36    jsr xd12                ; N cycles
xd24    jsr xd12
xd12    rts
hidx    .byte 0                 ; the talker's high nibble, a listener's second half (absolute: the
        .cerror hidx < $100, "hidx must be absolute (the block code counts 4 cycles)"   ; zero page
                                                                                        ; is full)
        .else
        .if XG_PACKED
        .fill ((<*) + 12 > 256) ? 256 - (<*) : 0
        .else
        .fill ((<*) + (xle5 - xc_lblk) > 256) ? 256 - (<*) : 0
        .endif
xc_lblk lda #4
-       bit PORT                ; every node ready: CLK high
        bne -
-       bit PORT                ; the sync edge: CLK low
        beq -
        .cerror (>xc_lblk) != (>(* - 1)), "the exchange's sync loops cross a page"
        .include XCHG_LIST
        rts
        .cerror !XG_PACKED && (>xl5) != (>(xle5 - 1)), "the exchange listener's loop crosses a page"

        .if !XG_PACKED
        .fill ((<*) + (xte5 - xc_tblk) > 256) ? 256 - (<*) : 0     ; (the loop in one page)
        .endif
xc_tblk lda #XG_HOLD            ; the sync edge (xchg81.inc has waited for every node)
        sta PORT
        .include XCHG_TALK
xgr5    rts                     ; (packed code's delays: jsr here, 12 cycles)

        .if XG_SLOW
; the 1581's block code at a 1541's timing (WFP_JF_SLOW), packed: only its sync loops in a page
        .fill ((<*) + 12 > 256) ? 256 - (<*) : 0
xc_lblks lda #4
-       bit PORT                ; every node ready: CLK high
        bne -
-       bit PORT                ; the sync edge: CLK low
        beq -
        .cerror (>xc_lblks) != (>(* - 1)), "the slow sync loops cross a page"
        .include XCHG_LISTS
        rts
xc_tblks lda #XG_HOLD
        sta PORT
        .include XCHG_TALKS
        rts
        .endif
        .cerror !XG_PACKED && (>xt5) != (>(xte5 - 1)), "the exchange talker's loop crosses a page"
        .endif
