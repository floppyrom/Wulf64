; wfxloop.inc - a part's own gather loops (wf_xloop, docs/gather.md: the gather through unrolled
; loops), generated at run time: each block of the job's cached plan through its own routine,
; unrolled with absolute stores (52 cycles a byte with the eor of the bus constant, 50 without it
; when the nodes' bus key covers it, wf_bkey; the eor loop: about 61), in memory the part gives
; (free after wf_kernel, say: the kernels' images). A block's bytes go where the job puts them
; (with WF_JF_VARLEN after its length byte, which the resident receives). A shorter block than
; its routine's length: a jmp to the end is put in at its last byte's place for the call, and
; taken out after.
;
; The part sets before including it (64tass constants; lists by block, in the order of wf_xdest
; values the resident gives: the plan's blocks):
;   XL_N       the blocks (a routine each)
;   XL_DEST    their destinations as the job places them (the length byte's with WF_JF_VARLEN)
;   XL_MAX     their most bytes (WF_JF_VARLEN: the most after the length, 1-254; else the block's
;              bytes, 1-255)
;   XL_VARLEN  1 with WF_JF_VARLEN
;   XL_REG     the regions to write the routines to: starts, and XL_REGE their ends (exclusive);
;              (36 + 2 XLNOP) bytes a byte and 13 a block at most, and 3 a region for the jumps (one
;              without room for a byte's code and a jump stays unused)
;   XL_TAB     an area of 2 XL_TW bytes a block: the routines' places by byte (block u's low
;              bytes at + 2 u XL_TW, its high bytes XL_TW after them)
;   XL_FAST    (optional) 0: the eor kind only (about 90 bytes less; xl_make returns C = 1
;              for the fast kind)
;   XL_MAKESEC (optional) 1: xl_make and what only it uses go to the section xl_makesec, which
;              the part places (.dsection xl_makesec: memory needed only until xl_make returns);
;              0: they follow the rest
;   XL_TW      (optional) the width of those tables: 256 (the default), or at least the most
;              bytes + 1 of every block
;   XL_ZP      two bytes of zero page (xl_make only; wf_bghook must leave them alone)
;   XL_HOOK    (optional) 1: xl_make calls wf_bghook (the framework's feature 'hook') every byte
;   XL_NOP     nops before each byte's first read: 1 for 1581s when interrupts can come inside a
;              block. A 1581 puts out a byte's second pair up to 41 of its cycles (20.5 us) after
;              the byte before ends (core1581.s sendblk: it reaches its poll late when the edge
;              comes early); the read comes 20 C64 cycles after it, 22 with a nop. Without
;              interrupts inside blocks the two loops keep one phase, and x64sc runs exact with 0
;   XL_ATNZP   (optional) the resident's WF_ZP: a zero page byte that holds $37 while the cluster
;              runs, for the fast kind's lax (1 cycle a byte less); 0: an absolute byte of its own
;   XL_RIGHT   (optional, with XL_VARLEN) 1: a block's n bytes end at its data's place + its most
;              bytes (place + XL_MAX - n on), and the call enters its routine at byte XL_MAX - n:
;              nothing is put in or taken out (about 60 cycles a block less)
;   XL_LAZY    (optional, with XL_VARLEN, not XL_RIGHT or XL_HOOK) 1: a shorter block's jmp stays
;              in after the call, and is moved only when the block's length changes (a block's
;              length most often repeats: about 200 cycles a call less then)
;   XL_MAP     (optional) 1: every byte to a place of its own: byte i of block u to XL_MAPB[u] +
;              the i-th byte of the table at XL_MAPT[u] (its most bytes long; offsets 0-255), the
;              cost of a byte the same (a sprite's bytes in any order, say). The job's place then
;              only takes the length byte (XL_VARLEN), and XL_DEST still tells the blocks apart
; Then, after wf_job (and with the VIC bank the gather will have): jsr xl_make (C = 1: the
; regions are too small, or the gather takes neither loop), and wf_xloop = xl_ent. xl_make writes
; the kind wf_xtype names: the eor loop's (WF_T_EOR) or the fast loop's (WF_T_FAST: 2 MHz clusters,
; 46 bytes a byte, 64 C64 cycles, 63 with XL_ATNZP), and sets wf_xkind to match.

        .weak
XL_ATNZP = 0
XL_RIGHT = 0
XL_TW   = 256
XL_MAKESEC = 0
XL_FAST = 1
XL_MAP  = 0
XL_LAZY = 0
XL_HOOK = 0
XL_MAPT = [0]
XL_MAPB = [0]
        .endweak
        .cerror XL_RIGHT && !XL_VARLEN, "XL_RIGHT needs XL_VARLEN"
        .cerror XL_LAZY && (!XL_VARLEN || XL_RIGHT || XL_HOOK || XL_FAST), "XL_LAZY: with XL_VARLEN, the eor kind only, no XL_RIGHT or XL_HOOK"
xlf_lax .macro                  ; lax of the $37 byte (as bytes: for a part built as 6502)
        .if XL_ATNZP
        .byte $a7, XL_ATNZP
        .else
        .byte $af, <xlf_atn, >xlf_atn
        .endif
        .endm
XLL_ST  = 35 + XL_NOP           ; a byte's code with the eor (XLL_ST - 2 without it)

; xl_ent: the resident's call for a block (A: its first byte's first pair, edge 1 given)
xl_ent  sta xll_a
        ldx #XL_N - 1           ; the block by its destination
-       lda wf_xdest
        cmp xll_xd,x
        beq +
        dex
        bpl -
        .byte $02               ; (none of these: a block the part did not declare; jam)
+       stx xll_u
        .if XL_RIGHT
        lda xll_max,x           ; enter at byte most - n: its place, after the code the
        sec                     ; resident's first pair and edge 1 stand for
        sbc wf_xlen
        tay
        jsr xll_pl
        clc
        adc xll_eo
        sta xll_j + 1
        lda xll_e1
        adc #0
        sta xll_j + 2
        jmp xll_go
        .elsif XL_LAZY
        lda wf_xlen
        cmp xll_pn,x            ; the end put in last time: still in (or none, its most bytes)
        bne +
        jmp xll_run
+       pha
        lda xll_pn,x            ; the old one out: every byte's code starts with xll_t3's bytes
        cmp xll_max,x
        beq +
        tay
        jsr xll_pl
        sta xll_o1 + 1
        lda xll_e1
        sta xll_o1 + 2
        ldy #2
-       lda xll_t3,y
xll_o1  sta $ffff,y
        dey
        bpl -
+       pla
        sta xll_pn,x
        cmp xll_max,x
        bne +
        jmp xll_run             ; (its most bytes: the routine's own end)
+       tay                     ; the new one at byte n's place
        jsr xll_pl
        sta xll_o2 + 1
        lda xll_e1
        sta xll_o2 + 2
        ldy #2
-       lda xll_jf,y
xll_o2  sta $ffff,y
        dey
        bpl -
        ldx xll_u
        jmp xll_run
        .elsif XL_VARLEN
        lda wf_xlen
        .else
        lda xll_len,x
        .endif
        cmp xll_max,x
        beq xll_run             ; (its most bytes: the routine's own end)
        tay                     ; a shorter block: jmp xll_fin at byte n's place for the call
        jsr xll_pl
        sta xll_s0 + 1
        sta xll_w0 + 1
        sta xll_r0 + 1
        lda xll_e1
        sta xll_s0 + 2
        sta xll_w0 + 2
        sta xll_r0 + 2
        ldy #2
xll_s0  lda $ffff,y
        sta xll_sv,y
        lda xll_jf,y
xll_w0  sta $ffff,y
        dey
        bpl xll_s0
        ldx xll_u
        jsr xll_run
        pha                     ; (A: the next byte's first pair)
        ldy #2
-       lda xll_sv,y
xll_r0  sta $ffff,y
        dey
        bpl -
        pla
        rts
xll_run lda xll_el,x            ; block X's routine: X = CLOCK_ATN_LO, Y = CLOCK_ATN_HI, A the pair
        sta xll_j + 1
        lda xll_eh,x
        sta xll_j + 2
xll_go  ldx #$3f
        ldy #$37
        lda xll_a
        sec                     ; (the fast kind's first add carries; the eor kind ignores C)
xll_j   jmp $ffff
xll_fin .fill XL_NOP, $ea       ; a shorter block's end: the final edge (the eor kind)
        lda $dd00
        sty $dd02
        rts
        .if XL_FAST
xlf_fin #xlf_lax                ; ... the fast kind
        adc $dd00
        stx $dd02
        rts
        .endif
xll_jf  jmp xll_fin             ; (the three bytes put in; xl_make sets the target)
; xll_pl: A = low, xll_e1 = high byte of the place of byte Y of block X (XL_TAB)
xll_pl  lda xll_tal,x
        sta xll_pa + 1
        lda xll_tah,x
        sta xll_pa + 2
        lda xll_tbl,x
        sta xll_pb + 1
        lda xll_tbh,x
        sta xll_pb + 2
xll_pb  lda $ffff,y
        sta xll_e1
xll_pa  lda $ffff,y
        rts

        .section xl_makesec      ; (xl_make and what only it uses: XL_MAKESEC)
; xl_make: the routines and their places; C = 1 when the regions are too small
xl_make
        .if XL_LAZY
        ldx #XL_N - 1           ; (new code: no jmp put in)
-       lda xll_max,x
        sta xll_pn,x
        dex
        bpl -
        .endif
        lda #0
        sta xll_k
        lda #<xll_fin
        ldx #>xll_fin
        ldy wf_xtype
        cpy #WF_T_EOR
        beq xll_ke
        .if XL_FAST
        cpy #WF_T_FAST
        beq +
        .endif
        sec                     ; (neither loop: no routines)
        rts
        .if XL_FAST
+       lda #$80
        sta xll_k
        lda #<xlf_fin
        ldx #>xlf_fin
        .endif
xll_ke  sta xll_jf + 1
        stx xll_jf + 2
        lda xll_k
        sta wf_xkind
        lda $dd00               ; the bus constant (as the eor loop's xe_bank) less the nodes' key
        and #7
        sta xll_a
        lsr a
        lsr a
        eor xll_a
        eor #8
        eor wf_bkeyv
        sta xll_c
        lda #0                  ; region 0 has no room: the first jmp, to the first one, goes to
                                ; xll_sv
        sta xll_r
        sta xll_u
        lda #<xll_sv
        sta XL_ZP
        lda #>xll_sv
        sta XL_ZP + 1
xll_b   ldx xll_u               ; block u: byte i stores to its place + i
        .if XL_MAP
        lda xll_mbl,x           ; (XL_MAP: to its base + its map's byte i)
        sta xll_d
        lda xll_mbh,x
        sta xll_d + 1
        lda xll_mtl,x
        sta xll_mp + 1
        lda xll_mth,x
        sta xll_mp + 2
        .else
        lda xll_dl,x
        sta xll_d
        lda xll_dh,x
        sta xll_d + 1
        .endif
        lda xll_tal,x
        sta xll_t1 + 1
        lda xll_tah,x
        sta xll_t1 + 2
        lda xll_tbl,x
        sta xll_t2 + 1
        lda xll_tbh,x
        sta xll_t2 + 2
        lda #0
        sta xll_i
xll_byte
        .if XL_HOOK
        jsr wf_bgcall           ; (the part's own work, wf_bghook: it must leave XL_ZP alone)
        .endif
        lda #XLL_ST + 3         ; (room for a byte and a jmp)
        bit xll_k
        bpl +
        lda #XLF_LEN + 3
+       jsr xll_room
        bcc +
        rts                     ; (C = 1: out of room)
+       ldy xll_i               ; its place
        lda XL_ZP
xll_t1  sta $ffff,y
        lda XL_ZP + 1
xll_t2  sta $ffff,y
        ldx xll_u
        lda xll_max,x
        cmp xll_i
        beq xll_end             ; (the end: after the block's most bytes)
        bit xll_k
        bpl +
        jsr xlf_byte
        jmp xll_sp
+       ldx #0                  ; the code: pairs and edges
-       lda xll_tp,x
        jsr xll_put
        inx
        cpx #XLL_ST - 5
        bne -
        lda xll_c
        beq +
        lda #$49                ; eor #c
        jsr xll_put
        lda xll_c
        jsr xll_put
+
xll_sp  lda #$8d                ; sta its place
        jsr xll_put
        .if XL_MAP
        ldy xll_i
xll_mp  lda $ffff,y             ; (the map's byte i: XL_MAPB + it; xll_put keeps C)
        clc
        adc xll_d
        jsr xll_put
        lda xll_d + 1
        adc #0
        jsr xll_put
        .else
        lda xll_d
        jsr xll_put
        lda xll_d + 1
        jsr xll_put
        inc xll_d
        bne +
        inc xll_d + 1
+
        .endif
        inc xll_i
        bne xll_byte
xll_end ldx #0                  ; the final edge
        ldy #XL_NOP + 6
        bit xll_k
        bpl +
        ldy #XLF_E1
+       sty xll_c2
-       lda xll_tp,x
        bit xll_k
        bpl +
        lda xlf_tp,x
+       jsr xll_put
        inx
        cpx xll_c2
        bne -
        lda #$60
        jsr xll_put
        ldx xll_u               ; the entry: its first byte's code after its nops, lda and sty (the
        ldy #0                  ; fast kind: its start, or with XL_VARLEN after its edge 1)
        jsr xll_pl
        ldy #XL_NOP + 6
        bit xll_k
        bpl +
        ldy #XL_VARLEN ? XLF_E1 : 0
+       sty xll_c2
        sty xll_eo              ; (XL_RIGHT: the same offset for every byte's entry)
        clc
        adc xll_c2
        sta xll_el,x
        lda xll_e1
        adc #0
        sta xll_eh,x
        inc xll_u
        lda xll_u
        cmp #XL_N
        beq +
        jmp xll_b
+       clc
        rts
; xll_room: A bytes left in the region, else a jmp to the next one with as many; C = 1: there is
; none
xll_room sta xll_n
        ldx xll_r
        lda XL_ZP
        ldy XL_ZP + 1
xll_fit sta xll_e1              ; from Y/A (A: low) to region X's end
        sty xll_c2
        sec
        lda xll_el2,x
        sbc xll_e1
        sta xll_e1
        lda xll_eh2,x
        sbc xll_c2
        bcc +                   ; (it ends before)
        bne xll_fd
        lda xll_e1
        cmp xll_n
        bcs xll_fd
+       inx                     ; (too small: not a byte goes there)
        cpx #len(XL_REG) + 1
        bcs xll_out
        lda xll_rl,x
        ldy xll_rh,x
        bcc xll_fit             ; (always)
xll_fd  cpx xll_r
        beq +
        stx xll_r
        lda #$4c
        jsr xll_put
        lda xll_rl,x
        jsr xll_put
        lda xll_rh,x
        jsr xll_put
        lda xll_rl,x
        sta XL_ZP
        lda xll_rh,x
        sta XL_ZP + 1
+       clc
xll_out rts
xll_put ldy #0
        sta (XL_ZP),y
        inc XL_ZP
        bne +
        inc XL_ZP + 1
+       rts

        .if XL_FAST
; xlf_byte: the fast kind's code of a byte up to its sta: xlf_tp's edges, the sax to its own
; ora's operand, and, sta, ora
xlf_byte lda XL_ZP              ; (this byte's start: its ora's operand at + XLF_OR)
        clc
        adc #XLF_OR
        sta xll_c2
        lda XL_ZP + 1
        adc #0
        sta xll_e1
        ldx #0
-       lda xlf_tp,x
        jsr xll_put
        inx
        cpx #XLF_SX
        bne -
        lda #$8f                ; sax its ora's operand
        jsr xll_put
        lda xll_c2
        jsr xll_put
        lda xll_e1
        jsr xll_put
        ldx #0
-       lda xlf_t2,x            ; and $dd00, stx $dd02, ora #0
        jsr xll_put
        inx
        cpx #6 + 2
        bne -
        rts
        .else
xlf_byte = xll_out              ; (never called: xll_k stays 0)
        .endif

        .send xl_makesec
XLL_DA  = XL_DEST + XL_VARLEN   ; by block the data's place (the resident's wf_xdest: its low byte
xll_xd  .byte <(XLL_DA - $37)   ; - $37)
xll_dl  .byte <XLL_DA
xll_dh  .byte >XLL_DA
xll_max .byte XL_MAX
        .if XL_LAZY
xll_pn  .byte XL_MAX            ; by block: the byte its jmp is at (its most bytes: none)
xll_t3  .byte ([$ea] x XL_NOP .. [$ad, $00, $dd])[:3]
        .endif
        .if !XL_VARLEN
xll_len .byte XL_MAX
        .endif
        .section xl_makesec
        .if XL_MAP
xll_mbl .byte <XL_MAPB
xll_mbh .byte >XL_MAPB
xll_mtl .byte <XL_MAPT
xll_mth .byte >XL_MAPT
        .endif
xll_rl  .byte 0, <XL_REG        ; (from 1 on)
xll_rh  .byte 0, >XL_REG
xll_el2 .byte 0, <XL_REGE
xll_eh2 .byte 0, >XL_REGE
        .send xl_makesec
xll_el  .fill XL_N              ; the routines' entries
xll_eh  .fill XL_N
xll_a   .byte 0
xll_u   .byte 0
xll_i   .byte 0
xll_r   .byte 0
xll_n   .byte 0
xll_c   .byte 0
xll_e1  .byte 0
xll_d   .word 0
xll_sv  .fill 3
xll_k   .byte 0                 ; $80: the fast kind
xll_c2  .byte 0
xll_eo  .byte 0
xlf_atn .byte $37               ; (XL_ATNZP 0: the lax's byte)
        .section xl_makesec
        .if XL_FAST
xlf_tp  #xlf_lax                ; the fast kind (as the resident's xq loop): edge 1
        adc $dd00
        stx $dd02
xlf_p2  lsr                     ; edge 2
        lsr
        ldx #$3f
        ora $dd00
        stx $dd02
        lsr                     ; edge 3
        lsr
        ldx #$37
        ora $dd00
        stx $dd02
        ror                     ; edge 4 (the generator's sax after these)
        ror
        ldx #$3f
xlf_p4
xlf_t2  and $dd00
        stx $dd02
        ora #0
XLF_E1  = xlf_p2 - xlf_tp
XLF_SX  = xlf_p4 - xlf_tp
XLF_OR  = XLF_SX + 3 + 6 + 1    ; the ora's operand
XLF_LEN = XLF_SX + 3 + 8 + 3    ; a byte's code
        .else
xlf_tp  = xll_tp                ; (never read: xll_k stays 0)
XLF_E1  = 0
XLF_LEN = 0
        .endif
xll_tp  .fill XL_NOP, $ea       ; a byte's code up to its eor
        lda $dd00
        sty $dd02
        lsr a
        lsr a
        eor $dd00
        stx $dd02
        lsr a
        lsr a
        eor $dd00
        sty $dd02
        lsr a
        lsr a
        eor $dd00
        stx $dd02
        .cerror * - xll_tp != XLL_ST - 5
        .send xl_makesec
        .cerror len(XL_DEST) != XL_N || len(XL_MAX) != XL_N || len(XL_REG) != len(XL_REGE)
        .for xll_ci := 0, xll_ci < XL_N, xll_ci += 1    ; (the blocks are told apart by their data's
        .for xll_cj := xll_ci + 1, xll_cj < XL_N, xll_cj += 1   ; places' low bytes: wf_xdest)
        .cerror (<(XL_DEST[xll_ci] + XL_VARLEN)) == (<(XL_DEST[xll_cj] + XL_VARLEN)), "XL_DEST: two blocks' places with one low byte"
        .next
        .next
        .cerror XL_MAP && (len(XL_MAPT) != XL_N || len(XL_MAPB) != XL_N), "XL_MAP: XL_MAPT and XL_MAPB by block"
        .cerror XL_TW > 256, "XL_TW: at most 256"
        .for xll_ci := 0, xll_ci < XL_N, xll_ci += 1
        .cerror XL_MAX[xll_ci] >= XL_TW, "XL_TW: at least the most bytes + 1"
        .next
XLL_TA  = XL_TAB + range(XL_N) * 2 * XL_TW
xll_tal .byte <XLL_TA           ; by block: its low bytes' table, its high bytes'
xll_tah .byte >XLL_TA
xll_tbl .byte <(XLL_TA + XL_TW)
xll_tbh .byte >(XLL_TA + XL_TW)

        .if !XL_MAKESEC
        .dsection xl_makesec
        .endif