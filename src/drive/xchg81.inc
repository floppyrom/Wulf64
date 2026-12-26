; xchg81.inc - the in-frame exchange for lockstep kernels on the 1581 and the 1541 family: drive to
; drive during a frame, invisible to the C64. Include it in the kernel with XCHG_TALK and XCHG_LIST
; set to tools/xchggen.py's block code for the type (tools/build.py xchg(), family '81' or '41').
; The C64 needs nothing: it sees the frame computing until every node has also finished
; exchanging. On a cluster with a 1541 (the job's WFP_JF_SLOW) every node keeps a 1541's timing:
; a 1570 or 1571 runs at 1 MHz for the exchange (the same code), a 1581 runs block code made for it
; (tools/build.py xchg(..., slow=True): XCHG_TALKS, XCHG_LISTS; without them it cannot exchange
; beside a 1541).
;
;   xchg_init   from k_init: on the 1581, while a frame computes the core holds CLK low as well
;               as DATA (wfn_busy), so a node still computing never looks ready to the others
;   xchg_begin  the 1541 family: first in k_begin (its core's busy value leaves CLK released: this
;               holds it); the exchange must come some 200 cycles into the frame or later, when
;               every node has done so (on the 1581 it does nothing)
;   xchg        in k_begin or k_frame, on every node of the job, once per frame:
;               xc_buf (zero page $10, 2 bytes) = the buffer, A = bytes per node (1-255), X =
;               nodes (2-4). Node s talks its bytes at xc_buf + s * A; every other node stores
;               them at the same place; nodes take turns in slot order (s = device - 8: devices
;               8 .. 8 + X - 1). The buffer must lie in one page (the timed loops index it).
;               With XCHG_VLEN = 1, A = 0: slot s talks xc_lens + s bytes (0-255; 0: none),
;               each after the one before (slot s at xc_buf + the lengths of the slots below
;               it); the same lengths on every node (about 15 bytes more code). Returns with CLK
;               released and DATA still low (busy)
;
; The job must send its results in one pass (the core's queue holds a frame's output): a pass
; inside the frame would release DATA while another node waits to exchange.
;
; Protocol (tools/xchggen.py): DATA stays low; per block of XCHGB bytes every node releases CLK when
; ready, the talker waits until the line is high (every node ready) and XG_D cycles more (so every
; listener has seen it), then pulls CLK low (the sync edge); per byte eight windows, one bit on CLK
; each, MSB first (low: 1); after the block each listener pulls CLK low (busy) and the talker
; holds it low until every listener's busy write is past.

XCHGB   = 32                    ; bytes per block
XG_D    = WF_TYPE == WF_1581 ? 40 : 20  ; the talker's wait after "all ready", for the listeners to
                                ; see it (in microseconds at least 20: a 1541 polls every 7)
        .weak
XCHG_VLEN = 0                   ; 1: A = 0 takes the bytes by slot from xc_lens
XCHG_TALKS = ""                 ; the 1581's slow block code (WFP_JF_SLOW), if any
XCHG_LISTS = ""
XCHG_2BIT = 0                   ; 1 (1581 clusters only): 2 bits a window on CLK and DATA, the block
XCHG_TALK2 = ""                 ; code from tools/build.py xchg2() (the C64 needs wf_xdeb set)
XCHG_LIST2 = ""
        .endweak
        .cerror XCHG_2BIT && (WF_TYPE != WF_1581 || XCHG_TALKS != ""), "the 2-bit exchange is for 1581 clusters only"
XG_SLOW = WF_TYPE == WF_1581 && XCHG_TALKS != ""
        .if WF_TYPE == WF_1581
XG_PORT = $4001                 ; CIA port B
XG_REL  = 2                     ; DATA low, CLK released
XG_HOLD = 10                    ; DATA and CLK low
        .else
XG_PORT = $1800                 ; VIA1 port B
XG_REL  = $12                   ; the same with ATNA = 1 (the C64 holds ATN while a frame computes)
XG_HOLD = $1a
        .endif

; The timed block code is in xchg81blk.inc, included separately (it may go elsewhere, e.g. at a page
; start): each block loop is moved to the next page when it would cross one (its branch timing).
; About 90 bytes here and 250 there.

; zero page: on the 1581 $10-$17 (free beside its core, as the peer library); on the 1541 family
; XG_ZP .. XG_ZP + 7, the kernel's (by default below idle41.inc's)
        .weak
XG_ZP   = WF_TYPE == WF_1581 ? $10 : WFK_ZPEND - 16
        .endweak
ptr     = XG_ZP                 ; 2: the buffer (the caller's xc_buf)
xc_buf  = ptr
xlen    = XG_ZP + 2             ; bytes per node
xn      = XG_ZP + 3             ; nodes
xt      = XG_ZP + 4             ; the talker's slot
wend    = XG_ZP + 5             ; this block's end
t       = XG_ZP + 6             ; the byte being sent or received
xend    = XG_ZP + 7             ; the talker's end
PORT    = XG_PORT

xchg_init
        .if WF_TYPE == WF_1581
        lda #XG_HOLD            ; DATA and CLK low
        sta wfn_busy
        .endif
        rts

xchg_begin
        .if WF_TYPE != WF_1581
        lda #XG_HOLD
        sta PORT
        .endif
        rts

xchg    sta xlen
        stx xn
        .if WF_TYPE == WF_1581
        .if XG_SLOW
        ldx #0                  ; the block code: a 1541's timing on a cluster with one
        lda wfn_mflags
        and #WFP_JF_SLOW
        beq +
        ldx #4
+       ldy #3
-       lda xc_vecs,x
        sta xc_lv,y
        inx
        dey
        bpl -
        .endif
        .else
        lda $180f               ; (port A without its handshake: CA1 stays latched)
        pha
        lda wfn_mflags          ; on a cluster with a 1541 a 2 MHz drive runs at 1 MHz here
        and #WFP_JF_SLOW
        beq +
        pla
        pha
        and #~$20 & $ff         ; (a 1541: bit 5 is the dispatch page's, already 0)
        sta $180f
+
        .endif
        lda #0
        sta xt
        tay                     ; Y: offset of the talker's bytes
        .if XCHG_VLEN
xc_tk   lda xlen                ; this talker's bytes: A, or xc_lens + its slot
        bne +
        ldx xt
        lda xc_lens,x
        beq xc_next             ; (none)
+       sty xend
        clc
        adc xend
        sta xend
        .else
xc_tk   tya
        clc
        adc xlen
        sta xend
        .endif
        lda xt
        cmp wfn_slot
        beq xc_talk
xc_lb   jsr xc_wend             ; a listener: ready, then the block
        lda #XG_REL
        sta PORT
        jsr xc_lgo
        cpy xend
        bne xc_lb
        beq xc_next
xc_talk jsr xc_wend             ; the talker: the first byte, ready, then the block
        .if XCHG_2BIT
        .byte $b3, ptr          ; lax (ptr),y: the first byte, its nibbles (high in hidx, low in X)
        lsr a
        lsr a
        lsr a
        lsr a
        sta hidx
        lda #$0f
        .byte $cb, 0            ; sbx #0
        .else
        lda (ptr),y
        sta t
        .endif
        lda #XG_REL
        sta PORT
        lda #4                  ; (the port reads a line pulled low as 1)
-       bit PORT                ; every node ready: CLK high
        bne -
        .if XCHG_2BIT
        lda #(XG_D - 2) / 5 + 1 ; long enough for every listener to see it (X keeps the nibble)
        sec
-       sbc #1
        bne -
        .else
        ldx #(XG_D - 2) / 5     ; long enough for every listener to see it (5 cycles a loop)
-       dex
        bne -
        .endif
        jsr xc_tgo
        cpy xend
        bne xc_talk
xc_next inc xt                  ; the next node talks
        lda xt
        cmp xn
        bne xc_tk
        lda #XG_REL             ; done: CLK released, DATA low
        sta PORT
        .if WF_TYPE != WF_1581
        pla                     ; the clock as it was
        sta $180f
        .endif
        rts

        .if XCHG_VLEN
xc_lens .fill 4                 ; A = 0: bytes by slot
        .endif

        .if XG_SLOW
xc_lgo = xc_lcall
xc_tgo = xc_tcall
xc_lcall jmp (xc_lv)
xc_tcall jmp (xc_tv)
        .fill ((<*) == $ff || (<*) == $fd) ? 1 : 0     ; (no vector at a page's last byte)
xc_lv   .word xc_lblk           ; (xchg sets them, the four bytes of xc_vecs + 0 or 4 backwards)
xc_tv   .word xc_tblk
xc_vecs .byte >xc_tblk, <xc_tblk, >xc_lblk, <xc_lblk
        .byte >xc_tblks, <xc_tblks, >xc_lblks, <xc_lblks
        .cerror (<xc_lv) == $ff || (<xc_tv) == $ff, "jmp (vector) at a page's last byte"
        .else
xc_lgo = xc_lblk
xc_tgo = xc_tblk
        .endif

; wend = Y + this block's length: XCHGB, or what is left to xend
xc_wend sty t
        lda xend
        sec
        sbc t
        cmp #XCHGB
        bcc +
        lda #XCHGB
+       clc
        adc t
        sta wend
        rts
