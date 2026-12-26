; wfkernel.inc - the Wulf64 kernel ABI for 64tass. Set WF_TYPE before including it:
;
;       WF_TYPE = WF_1541
;       .include "wfkernel.inc"
;       * = WFK_START
;       jmp k_init              ; once after the upload (WFP_INIT): build tables
;       jmp k_frame             ; once per run of units: one or more times per frame
;       jmp k_begin             ; once per frame, before its first k_frame; also on a node
;                               ; without units (a coordinator, WF_JF_ROLES)
;
; k_frame computes the units wfn_first .. wfn_first + wfn_count - 1 of frame wfn_frame (with the
; parameters at wfn_param) and passes every result byte to wfn_emit (A = byte, X and Y kept),
; unit by unit, wfn_bytes bytes each, whatever the job's layout (the C64 puts them in place).
; A node's units come in runs (interleaved jobs give it several per frame), so per-frame work
; belongs in k_begin. When the queue is full, wfn_emit sends a pass to the C64 before it returns.
;
; A kernel keeps to its memory below, never touches the bus port or the drive's interrupt setup,
; and uses at most 32 bytes of stack. The window differs per type, so a kernel is assembled once
; per type; one that fits the 1541's (704 bytes, WFK_ZP .. WFK_ZPEND - 1 and WFK_ZP2 .. $ff)
; fits every type.

        .include "wfdefs.inc"

        .if WF_TYPE == WF_1541 || WF_TYPE == WF_1570 || WF_TYPE == WF_1571
WFK_START = $0400               ; kernel code and tables: WFK_START .. WFK_END - 1
WFK_END   = $06c0
WFK_ZP    = $40                 ; kernel zero page: WFK_ZP .. WFK_ZPEND - 1 and WFK_ZP2 .. $ff
WFK_ZPEND = $84
WFK_ZP2   = $93
wfn_emit  = $0700
wfn_devno = $00                 ; device number
wfn_param = $20                 ; the frame's parameter bytes (up to 16)
wfn_frame = $30                 ; frame number (word)
wfn_first = $32                 ; first unit of the run
wfn_count = $33                 ; units of the run (at least 1)
wfn_index = $34                 ; place of this node in the job (unit order)
wfn_bytes = $35                 ; bytes per unit
wfn_layout = $36                ; WF_LINEAR, WF_COLUMNS, WF_TABLE
wfn_slot  = $37                 ; device - 8 (the core's myslot)
wfn_units = $0202               ; the job's units, the round (from one run of a node to its next),
wfn_stride = $0203              ; the job's flags (WFP_JF_*) and this node's blocks a frame (0: no
wfn_mflags = $021f              ; units; src/drive/idle41.inc)
wfn_nblocks = $38
wfn_pidx  = $02                 ; the plan's next block, the queue's offset, block length, blocks
wfn_qoff  = $09                 ; left before the queue is full and blocks of the frame not filled
wfn_qlen  = $0a                 ; (idle41.inc's idle_emit)
wfn_qkleft = $0b
wfn_mybl  = $0c
wfn_plen  = $0220               ; the plan: block lengths (a kernel may shorten them for
wfn_pflg  = $0240               ; WF_JF_VARLEN before the gather), flags (sender slot, WFP_PEND)
wfn_nplan = $3d
        .elsif WF_TYPE == WF_1581
WFK_START = $0c00               ; 5 KB
WFK_END   = $2000
WFK_TAB   = $0700               ; two more pages for the kernel's tables (k_init fills them; the
WFK_TAB_END = $0900             ; lockstep core sends with a 16-byte table); not with WF_KS_BIG81
wfn_pidx  = $02                 ; lockstep core (1581): the plan's next block, the next queue page
                                ; to
wfn_sendpg = $03                ; send, the plan (lengths, flags: sender slot, WFP_PEND), its blocks
wfn_plen  = $0220               ; (for idle81.inc's gather under interrupt; the core checks them)
wfn_pflg  = $0240
wfn_nplan = $3d
wfn_mflags = $021f              ; the job's flags: WFP_JF_* (WFP_JF_ONEPASS: the plan is one pass)
wfn_units = $0202               ; the job's units and the round (idle81.inc's idle_end)
wfn_stride = $0203
wfn_qkleft = $08                ; blocks left before the queue is full, blocks of the frame not
wfn_mybl  = $09                 ; filled (idle81.inc's idle_emit)
WFK_P2    = $0260               ; page 2 after the plan: the kernel's on the lockstep core (160
                                ; bytes)
WFK_P2_END = $0300
WFK_Q1R   = $0380               ; with WF_JF_Q1 blocks are at most 128 bytes: $0380-$03ff is the
                                ; kernel's too
WFK_Q1    = $0400               ; with WF_JF_Q1 (lockstep, one queue page at $0300): $0400-$08ff
WFK_Q1_END = $0700              ; is the kernel's, WFK_Q1 .. WFK_Q1_END - 1 joining WFK_TAB
WFK_ZP    = $40                 ; $40-$ff, split as two ranges so that WFK_ZP2 works as on the 1541
WFK_ZPEND = $84
WFK_ZP2   = $84
wfn_emit  = $0900
wfn_full  = $0910               ; wfk_put's full block
wfn_bkey  = WFP_BKEY81          ; the bus key: with the C64's wf_bkey the kernel xors every byte of
                                ; its blocks with it (0: none; wf_job sets it)
wfn_qptr  = $04                 ; wfk_put: the queue page being filled (word), the offset in it and
wfn_qoff  = $06                 ; the bytes in the block
wfn_qlen  = $07
wfn_devno = $00                 ; the wfn_* variables are where the 1541 has them
wfn_param = $20
wfn_frame = $30
wfn_first = $32
wfn_count = $33
wfn_index = $34
wfn_bytes = $35
wfn_layout = $36
wfn_slot  = $37                 ; device - 8 (the core's myslot)
wfn_busy  = $18                 ; 1581 lockstep core: the port value while computing (BUSY, DATA
                                ; low; src/drive/xchg81.inc sets CLK low too)
; with WF_KS_BIG81 (the kernel set's flag: the free mode core in place of the lockstep core,
; src/drive/freecore81.s; free mode jobs only) the kernel also has WFK_Bn .. WFK_Bn_END - 1:
WFK_B1    = $0100               ; the stack's free part: 48 bytes of stack for the core and the
WFK_B1_END = $01d0              ; kernel, as the lockstep core leaves
WFK_B2    = $0200
WFK_B2_END = $0300
WFK_B3    = $0400               ; up to the core
WFK_B3_END = $0900
WFK_B4    = $0b28               ; the gaps in the core
WFK_B4_END = WFP_BCAST81
WFK_B5    = $0bf7
WFK_B5_END = $0c00
        .else
        .error "wfkernel.inc: no memory map for this WF_TYPE yet"
        .endif

; wfk_put: wfn_emit inlined. A = the byte; X kept, Y not. On the 1581 (the lockstep core and its
; free mode) 20 drive cycles against about 37 for jsr wfn_emit; a full block calls the core,
; which may send the pass, as wfn_emit does. Elsewhere (the 1541 family, or a kernel for the free
; mode core that sets WFK_BIGWIN = 1 before the include) it is jsr wfn_emit.
        .weak
WFK_BIGWIN = 0
WFK_EMIT = wfn_emit             ; what kernels call for a byte, and wfk_put for a full block: the
        .endweak                ; core's, or a library's in front of it (idle81.inc, idle41.inc)
        .if WF_TYPE == WF_1581
        .weak
WFK_FULL = wfn_full
        .endweak
        .endif
wfk_put .macro
        .if WF_TYPE == WF_1581 && !WFK_BIGWIN
        ldy wfn_qoff            ; 3
        sta (wfn_qptr),y        ; 6
        iny                     ; 2
        cpy wfn_qlen            ; 3
        bne +                   ; 3
        jsr WFK_FULL            ; the block is full: the next one (or the pass); Y = 0
+       sty wfn_qoff            ; 3
        .else
        jsr WFK_EMIT
        .endif
        .endm

; wfk_slot: the address of version A's slot into the zero page word ZP, for a state area of SLOTS
; slots (1, 2 or 4) of SIZE bytes at BASE, as the part declared it with wf_state (version v in slot
; v mod SLOTS). Uses A and X. Example, the slot of this frame's version: lda wfn_frame, then
;       #wfk_slot kptr, $1800, 48, 2
wfk_slot .macro zp, base, size, slots
        and #\slots - 1
        tax
        lda #<\base
        sta \zp
        lda #>\base
        sta \zp + 1
-       dex
        bmi +
        clc
        lda \zp
        adc #<\size
        sta \zp
        lda \zp + 1
        adc #>\size
        sta \zp + 1
        jmp -
+
        .endm

