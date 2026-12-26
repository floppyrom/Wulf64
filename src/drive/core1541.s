; core1541.s - Wulf64 node core for the 1541 family: lockstep transport. Built twice
; (tools/build.py): WF_TYPE = WF_1541 for the 1541 and 1541-II, WF_TYPE = WF_1571 for the 1570 and
; 1571, which differ only where noted below.
;
; Started with M-E at `init`; never returns to DOS on its own (WFP_EXIT resets the drive).
;
; Commands (include/wfdefs.inc) come in while the C64 holds ATN asserted and every node holds
; ATNA = 1, with Krill's DRIVEGETBYTE. A node changes the bus only in answer to the C64: it goes
; busy (pulls DATA) after the C64's compute signal (CLK released, then asserted) and releases
; DATA when its part is done, so DATA released means every node is done.
;
; A frame follows a plan that the C64 sends with the job (job1541.s takes it in): the frame's
; blocks in order, up to 255 bytes each, grouped into passes. In a pass each node sends at most
; its queue's worth of blocks (one page per block); a node whose share needs more passes computes
; on after the C64's next compute signal. A block is Krill's 2bit+ATN transfer: the C64's go edge
; (ATN released), four ATN edges per byte, a final edge (ATN asserted). The sender answers every
; edge with the next bit pair; every other node follows ATN with ATNA through Krill's jmp ($1800)
; dispatch and counts the edges.
;
; On the 1570 and 1571, VIA1 port A carries drive functions (track 0 sensor, fast serial
; direction, side select, the 2 MHz switch), so it cannot hold dispatch pages. That core runs at
; 2 MHz and follows by polling ATN and copying it to ATNA, fast enough without the dispatch:
; within 13 drive cycles, 6.5 C64 cycles. Everything else, memory included, is the same, so job
; code and kernels built for the 1541 run on the 1570 and 1571 unchanged.
;
; The kernel (include/wfkernel.inc) computes this node's units of a frame and passes every result
; byte to wfn_emit, which encodes it into the queue. When the queue is full and more blocks
; follow, wfn_emit runs the pass's gather before it returns.
;
; Memory: zero page $00-$3f and the stack page up to $01cf hold the core's variables and part of
; its code, around the P0 dispatch handlers in zero page; page 2 the P1 handlers, the plan and
; more code; $0300 the queue, which the C64 also uses for job code between frames; WFK_START to
; WFK_END the kernel; WFK_END to $07ff the rest of the core. The dispatch pages are even (P0 =
; $00, P1 = $02): bit 0 of VIA1 port A reads 0 on a 1541-II (grounded) and is the track 0 sensor
; on a 1541-C (Krill's install.s).
;
; Transcribed or adapted from Krill's Loader r194 (drives/drivecode1541.s: sendloop, rawtoser;
; install.s: the jmp ($1800) silencing loop; drives/drivecode-common.inc: DRIVEGETBYTE),
; Copyright 2022 Gunnar Ruthenberg, used under its license (third_party/krill_loader/LICENSE.txt).

        .cpu "6502i"            ; Krill's send loop uses alr and sax

        .weak
WF_TYPE = WF_1541               ; or WF_1571
        .endweak
        .include "../../include/wfkernel.inc"
        .include "core1541.inc"

        .weak
SLOWF   = 0                     ; test only: C64 cycles of delay before a follower's ATNA store
                                ; (1541: every store, 0, 2 or 4; 1571: after edge 1, 0 to 8)
        .endweak

INITAT    = $0400               ; the uploaded image starts here, with init

VIA1_PRB  = $1800
VIA1_PRA  = $1801
VIA1_DDRB = $1802
VIA1_DDRA = $1803
VIA1_T1CL = $1804               ; timer 1: write the latch's low byte
VIA1_T1CH = $1805               ; timer 1: write starts it from the latch, read the high byte
VIA1_IER  = $180e
FSM_DIR   = $02                 ; 1571 VIA1 port A: fast serial direction (0: input)
TWO_MHZ   = $20                 ; 1571 VIA1 port A: 2 MHz
CIA_ICR71 = $400d               ; the 1571's CIA
CIA_TAL71 = $4004               ; (the kernel's timer on the 1570 and 1571: timer A every 256
                                ; cycles,
CIA_TAH71 = $4005               ; timer B counts its underflows)
CIA_TBL71 = $4006
CIA_TBH71 = $4007
CIA_CRA71 = $400e
CIA_CRB71 = $400f
VIA2_PRB  = $1c00
VIA2_IER  = $1c0e

DATA_IN   = $01
DATA_OUT  = $02
CLK_IN    = $04
CLK_OUT   = $08
ATNA_OUT  = $10
ATN_IN    = $80

DDRB_BUS    = ATNA_OUT | CLK_OUT | DATA_OUT ; bus inputs and jumpers readable
DDRB_FOLLOW = $7f                           ; only ATN in is an input
LATCH_A0    = CLK_IN                        ; following, ATNA = 0: $1800 reads $04 or $84
LATCH_A1    = ATN_IN | ATNA_OUT             ; following, ATNA = 1: $1800 reads $10 or $90
READY       = ATNA_OUT                      ; listening or done: DATA released
BUSY        = ATNA_OUT | DATA_OUT

P0        = $00                 ; dispatch pages
P1        = $02

; =================================================================================================
; init and the parts init copies, run once: afterwards this memory belongs to the kernel
        * = INITAT
init    sei
        cld
        ldx #$ff
        txs
        lda #$7f
        sta VIA1_IER            ; no interrupts from either VIA
        sta VIA2_IER
        lda VIA2_PRB
        and #%11110011          ; motor and LED off
        sta VIA2_PRB
        lda #READY
        sta VIA1_PRB
        lda #DDRB_BUS
        sta VIA1_DDRB
        .if WF_TYPE == WF_1541
        lda #$ff                ; port A holds the dispatch page
        sta VIA1_DDRA
        .else
        lda #$7f                ; no interrupts from the CIA either
        sta CIA_ICR71
        lda #0                  ; the kernel's timer: A stopped, latch 255 (256 cycles a count),
        sta CIA_CRA71           ; B stopped, latch $ffff
        sta CIA_CRB71
        sta CIA_TAH71
        lda #$ff
        sta CIA_TAL71
        sta CIA_TBL71
        sta CIA_TBH71
        lda VIA1_PRA            ; 2 MHz; the fast serial driver off the bus
        and #~FSM_DIR & $ff
        ora #TWO_MHZ
        sta VIA1_PRA
        .endif
        lda VIA1_PRB            ; device number jumpers, bits 5-6
        and #%01100000
        pha
        ora #ATN_IN | ATNA_OUT | CLK_IN
        sta cmpval + 1          ; getbyte's compare value includes the jumpers
        pla
        lsr
        lsr
        lsr
        lsr
        lsr
        sta myslot
        ora #8
        sta devno
        lda #$60                ; no kernel yet: k_init, k_frame and k_begin return at once
        sta WFK_START
        sta WFK_START + 3
        sta WFK_START + 6
        lda #0
        sta mynb
        sta nparam
        sta nplan

        ldx #0                  ; copy the handlers and the code parts into place
icopy   lda itab,x
        sta qptr
        lda itab + 1,x
        sta qptr + 1
        lda itab + 2,x
        sta cvec
        lda itab + 3,x
        sta cvec + 1
        ldy itab + 4,x
-       dey
        lda (cvec),y
        sta (qptr),y
        tya
        bne -
        txa
        clc
        adc #5
        tax
        cpx #itab_end - itab
        bne icopy

; prestart: follow ATN until the C64 takes the bus over (ATN asserted, CLK and DATA released for
; 256 samples in a row, about 8 ms)
prestart
        ldx #0
pre     lda VIA1_PRB
        and #ATN_IN
        lsr
        lsr
        lsr                     ; ATN in -> ATNA position
        sta VIA1_PRB            ; ATNA = ATN, CLK and DATA released
        lda VIA1_PRB
        and #ATN_IN | CLK_IN | DATA_IN
        cmp #ATN_IN
        bne prestart
        inx
        bne pre
        jmp listen

itab
        .if WF_TYPE == WF_1541
        .word P0 + LATCH_A0, h0_a0
        .byte h0_r1 - h0_a0
        .word P0 + (LATCH_A1 & $7f), h0_r1
        .byte h0_a0a - h0_r1
        .word P0 + (ATN_IN | LATCH_A0), h0_a0a
        .byte h0_a1 - h0_a0a
        .word P0 + LATCH_A1, h0_a1
        .byte h1_a0 - h0_a1
        .word P1 * 256 + LATCH_A0, h1_a0
        .byte h1_r1 - h1_a0
        .word P1 * 256 + (LATCH_A1 & $7f), h1_r1
        .byte h1_a0a - h1_r1
        .word P1 * 256 + (ATN_IN | LATCH_A0), h1_a0a
        .byte h1_end - h1_a0a
        .endif
        .word STKCODE, stk_img
        .byte stk_img_end - stk_img
        .word P2CODE, p2_img
        .byte p2_img_end - p2_img
        .word TSCODE, ts_img
        .byte ts_img_end - ts_img
        .word CPCODE, cp_img
        .byte cp_img_end - cp_img
        .if WF_TYPE != WF_1541
        .word $0210, fw_img
        .byte fw_img_end - fw_img
        .word $0282, fd_img
        .byte fd_img_end - fd_img
        .word TS71ORG, t71_img
        .byte t71_img_end - t71_img
        .word TP71ORG, t71p_img
        .byte t71p_img_end - t71p_img
        .endif
itab_end

        .if WF_TYPE == WF_1541
; ---- dispatch handlers: the low byte of every entry is what $1800 reads. The pages alternate
; on every ATN release; on P1 the handler for ATN asserted counts, once per byte plus once for
; the final edge, and leaves for blkend at the end of the block ----
h0_a0   .logical P0 + LATCH_A0
        jmp (VIA1_PRB)          ; ATN released, ATNA = 0: in step
        .endlogical
h0_r1   .logical P0 + (LATCH_A1 & $7f)
        .fill SLOWF / 2, $ea    ; ATN released, ATNA = 1
        stx VIA1_PRB            ; ATNA = 0
        lda #P1
        sta VIA1_PRA            ; next page
        jmp (VIA1_PRB)
        .cerror * > cnthi, "P0 handler runs into the core's variables"
        .endlogical
h0_a0a  .logical P0 + (ATN_IN | LATCH_A0)
        .fill SLOWF / 2, $ea    ; ATN asserted, ATNA = 0
        sty VIA1_PRB            ; ATNA = 1
        jmp (VIA1_PRB)
        .cerror * > P0 + LATCH_A1, "P0 handler too long"
        .endlogical
h0_a1   .logical P0 + LATCH_A1
        jmp (VIA1_PRB)          ; ATN asserted, ATNA = 1: in step
        .endlogical
h1_a0   .logical P1 * 256 + LATCH_A0
        jmp (VIA1_PRB)
        .endlogical
h1_r1   .logical P1 * 256 + (LATCH_A1 & $7f)
        .fill SLOWF / 2, $ea
        stx VIA1_PRB
        lda #P0
        sta VIA1_PRA
        jmp (VIA1_PRB)
        .cerror * > plen, "P1 handler runs into the plan"
        .endlogical
h1_a0a  .logical P1 * 256 + (ATN_IN | LATCH_A0)
        .fill SLOWF / 2, $ea
        sty VIA1_PRB
        dec cnt                 ; 5
        beq h1_done             ; 2: 7 cycles of work; the next ATN edge comes 18 after this one
        jmp (VIA1_PRB)
        .cerror * > P1 * 256 + LATCH_A1, "counting handler too long"
        .fill P1 * 256 + LATCH_A1 - *, 0
        jmp (VIA1_PRB)          ; P1 + LATCH_A1
h1_done jmp blkend
        .endlogical
h1_end
        .endif

; =================================================================================================
; core code in the stack page (the stack keeps $01d0-$01ff)
STKCODE = $0100
stk_img .logical STKCODE

; ---- command loop ----
listen  lda #READY
        sta VIA1_PRB
-       lda VIA1_PRB
        and #ATN_IN | DATA_IN
        cmp #ATN_IN             ; ATN asserted and DATA released by every node
        bne -
        jsr getbyte
        cmp #WFP_FRAME
        beq frame
        cmp #WFP_EXIT + 1       ; the others: all in page 2, by a table of low bytes
        bcs listen
        tax
        beq listen
        lda cmdlo - 1,x
        sta cvec
        lda #>P2CODE
        sta cvec + 1
        jmp (cvec)
cmdlo   .byte <upload, <call, <kinit, <listen, <exit
        .fill 4                 ; (FRAME stays at $0131: free41.s takes $0131-$01ce)
        .cerror WFP_UPLOAD != 1 || WFP_CALL != 2 || WFP_INIT != 3 || WFP_FRAME != 4 || WFP_EXIT != 5, "cmdlo's order"
        .cerror (>upload) != >P2CODE || (>call) != >P2CODE || (>kinit) != >P2CODE || (>exit) != >P2CODE, "a command outside page 2"

; ---- FRAME: SAFE frame number and parameters, compute signal, then this node's part ----
frame   jsr frameget
        sta wfn_frame
        jsr frameget
        sta wfn_frame + 1
        ldx #0
-       cpx nparam
        beq +
        jsr frameget
        sta wfn_param,x
        inx
        bne -
+       jsr waitsig
        lda #0
        sta pidx
        lda #BUSY
        sta VIA1_PRB
        lda mynb
        sta mybl
        beq +                   ; no units: k_begin only (a coordinator's work), then the plan
        jsr qreset
+       jsr compute             ; k_begin, k_frame per run
fin     jsr runpass             ; the current pass, with this node's last blocks
        lda pidx
        cmp nplan
        beq fdone
        jsr waitsig             ; the passes that follow carry other nodes' blocks
        jmp fin
fdone   bit mflags              ; WF_JF_IDLE: the kernel's k_wait (idle41.inc) before the next
        bpl listen              ; command
        jsr WFK_START + 9
        jmp listen

; the queue is full and more blocks follow: gather this pass, then compute on. The kernel's timer
; pauses meanwhile
qfull   jsr tstop
        jsr runpass
        jsr waitsig
        lda #BUSY
        sta VIA1_PRB
        jsr tstart
        ; fall through

; start filling the queue
qreset  lda #QPAGE
        sta qptr + 1
        lda #0
        sta qptr
        sta qoff
        lda #1                  ; blocks to fill in this pass: the queue's one page (myk is 1 on
        sta qkleft              ; the 1541 family; the units left are at least one block)
setqlen lda myfull
        ldy mybl
        dey
        bne +
        lda mylast
+       sta qlen
        rts

; release DATA and run the plan through the end of the current pass: send this node's blocks
; from the queue in order, follow the others
runpass lda #READY
        sta VIA1_PRB
rp_next ldx pidx
        lda pflg,x
        and #3
        cmp myslot
        bne +
        jsr sendblk
        bmi rp_end              ; (always: it returns after the final edge, ATN asserted)
+       jsr follow
rp_end  ldx pidx
        lda pflg - 1,x
        bpl rp_next             ; the pass goes on
        rts

; wait for the C64's compute signal: CLK released, then asserted. However late this node sees the
; others between C64 bus accesses (VICE runs its drives one after another), CLK asserted here
; comes from the C64.
waitsig jsr clkrel
-       bit VIA1_PRB
        beq -
        rts

        .cerror * > $01d0, format("stack page code too long: $%04x", *)
        .endlogical
stk_img_end

; =================================================================================================
; core code in page 2 behind the P1 handlers
P2CODE = WF_TYPE == WF_1541 ? $0296 : $0293
p2_img  .logical P2CODE

; UPLOAD: node mask (bit n: device 8 + n), address, length (low byte, then the pages counting a
; partial one), then the bytes; stored if the mask has this node
upload  jsr getbyte
        ldx myslot              ; bit 7 of et: this node's bit, device - 8
-       lsr
        dex
        bpl -
        ror et
        jsr getbyte
        sta qptr
        jsr getbyte
        sta qptr + 1
        .if WF_TYPE != WF_1541
        .byte $2c               ; bit abs: the 1570/1571 ROM's interrupt vector, ($02a9), for
ivec    .word 0                 ; idle41.inc (its idle_init looks for the $2c)
        .cerror ivec != $02a9, "the interrupt vector is not at $02a9"
        .else
        .cerror (>getbyte) == $2c, "idle41.inc would take $02a8 (getbyte's high byte) for the 1571 core's bit"
        .endif
        jsr getbyte
        tax
        jsr getbyte
        sta cnthi
-       jsr getbyte
        bit et                  ; for this node?
        bpl +
        ldy #0
        sta (qptr),y
+       inc qptr
        bne +
        inc qptr + 1
+       dex
        bne -
        dec cnthi
        bne -
        jmp listen

; CALL: address; the code may take more bytes with getbyte, then returns
call    jsr getbyte
        sta cvec
        jsr getbyte
        sta cvec + 1
        jsr +
        jmp listen
+       jmp (cvec)

; INIT: k_init after the compute signal. A short k_init ends before the C64's signal does: wait
; for its end, which the command loop would take for a bit.
kinit   jsr waitsig
        lda #BUSY
        sta VIA1_PRB
        jsr WFK_START
        jsr clkrel
        jmp listen

; EXIT: reset once the C64 has released ATN, so that the DOS starts on an idle bus
exit
-       bit VIA1_PRB
        bmi -
        lda #0
        sta VIA1_PRB
        jmp ($fffc)

        .cerror * > $0300, format("page 2 code too long: $%04x", *)
        .endlogical
p2_img_end

; ---- the kernel's timer and the start of the frame's computing, in page 2. The 1541: timer 1 of
; VIA1 counts down from $ffff, so a run longer than 65,536 cycles is counted short. The 1570 and
; 1571: the CIA's timer B counts timer A's underflows (one every 256 cycles), 16.7 million cycles
; a run; its code in zero page, where the 1541's dispatch handlers are (t71_img, t71p_img) ----
TSCODE = $0207
ts_img  .logical TSCODE
        .if WF_TYPE == WF_1541
tstart  lda #$ff
        sta VIA1_T1CL
        sta VIA1_T1CH
        rts
        .else
tstart  jmp t71s
        .endif
        .cerror * > $0210, "tstart runs into a P1 handler"
        .endlogical
ts_img_end

CPCODE = $0260
cp_img  .logical CPCODE
; the frame's computing: k_begin, then the runs (cp_run)
compute lda #0
        sta tsum
        sta tsum + 1
        jsr WFK_START + 6       ; k_begin
        lda mybl
        beq cp_out              ; no units
        lda myfirst
        jmp cp_run
        .if WF_TYPE == WF_1541
tstop   lda VIA1_T1CH           ; 256-cycle units elapsed: $ff minus the high byte
        eor #$ff
        clc
        adc tsum
        sta tsum
        bcc +
        inc tsum + 1
+
        .else
tstop   lda #0                  ; timer A stops, so B holds still for its two bytes
        sta CIA_CRA71
        lda tsum
        clc
        jmp t71p
        .endif
cp_out  rts
        .cerror * > $0284, "page 2 code runs into a P1 handler"
        .cerror tstop != WFP_TSTOP41 || tstart != WFP_TSTART41, "the timer's entries for idle41.inc moved"
        .endlogical
cp_img_end
        .if WF_TYPE != WF_1541
; The polling follower leaves these dispatch regions unused.
fw_img  .logical $0210
fw_release
-       bit VIA1_PRB
        bmi -
-       bit VIA1_PRB
        bpl -
        jmp fw_decode
        .cerror * > $021f, "SAFE wait runs into job flags"
        .endlogical
fw_img_end
fd_img  .logical $0282
fw_decode
        lda VIA1_PRB
        lsr
        rol et
        lsr
        lsr
        rol et
        bcc fw_release
        lda et
        rts
        .cerror * > P2CODE, "SAFE decode runs into upload"
        .endlogical
fd_img_end
; the kernel's timer (tstart, tstop): in zero page, the 1541's dispatch handlers' places
TS71ORG    = $10
t71_img .logical TS71ORG
t71s    lda #$51                ; timer B: force load, count timer A's underflows, start
        sta CIA_CRB71
        lda #$11                ; timer A: force load, continuous, start
        sta CIA_CRA71
        rts
        .cerror * > $1d, "t71s runs into the core's variables"
        .endlogical
t71_img_end
TP71ORG    = $84
t71p_img .logical TP71ORG
t71p    sbc CIA_TBL71           ; tsum + ($ffff - B), with C clear: tsum - B - 1
        sta tsum
        lda tsum + 1
        sbc CIA_TBH71
        sta tsum + 1
        rts
        .cerror * > WFK_ZP2, "t71p runs into the kernel's zero page"
        .endlogical
t71p_img_end
        .endif
        .cerror * > WFK_END, "init runs into the core"

; =================================================================================================
; the rest of the core, from WFK_END
        * = WFK_END

; ---- compute, continued: k_frame for each run of this node's units (myrun units from myfirst,
; then from myfirst + mystride and so on, up to the job's last unit), then the time the kernel
; took, in units of 256 cycles, after the last unit if the job asks for it. The kernel keeps
; wfn_first and wfn_count ----
        .if WF_TYPE == WF_1541
; wfn_emit's swap table (BitFire's): only entries 0, 1, 8 and 9 are read, so the six bytes between
; them are cp_run's first instructions, and a bit abs skips the last two entries (it reads $7f76,
; a VIA2 mirror's timer latch, which has no side effect)
swapt   .byte $7f, $76          ; entries 0, 1: bits 0 and 3 equal: eor $7f; differ: swap too
cp_run  sta wfn_first
        lda units               ; a run: myrun units, or as many as are left
        .byte $2c               ; bit abs over entries 8, 9
        .byte $76, $7f
        .cerror * - swapt != 10, "swapt: entries 8 and 9 are not at +8"
        .else
cp_run  sta wfn_first
        lda units               ; a run: myrun units, or as many as are left
        .endif
        sec
        sbc wfn_first
        cmp myrun
        bcc +
        lda myrun
+       sta wfn_count
        jsr tstart
        jsr WFK_START + 3       ; k_frame
        jsr tstop
        lda wfn_first
        clc
        adc mystride
        bcs +                   ; beyond unit 255
        cmp units
        bcc cp_run
+       bit mflags              ; WFP_JF_TIME (bit 6)
        bvc +
        lda tsum                ; both bytes now: a pass that the first one starts would
        ldx tsum + 1            ; count the timer again (wfn_emit keeps X)
        jsr wfn_emit
        txa
        jmp wfn_emit
+       rts
        .cerror * > wfn_emit, format("the block before wfn_emit runs into it: $%04x", *)
        .if WF_TYPE != WF_1541
frameget
        lda #1                  ; sentinel exits after four pairs; keeps X and Y
        sta et
        jmp fw_release
        .cerror * > wfn_emit, "SAFE entry runs into emit"
        .endif
        .fill wfn_emit - *, 0

; ---- the main block, from $0700 ----

; ---- wfn_emit: A = byte, X and Y kept. Encodes it (Krill's rawtoser: swap bits 0 and 3, eor
; $7f) into the queue; a full block moves on to the next page, a full queue sends the pass ----
        .cerror * != wfn_emit, "wfn_emit is not at its ABI address"
        sty ey                  ; 3
        sta et                  ; 3
        and #%00001001          ; 2
        tay                     ; 2
        lda et                  ; 3
        eor swapt,y             ; 4 - 17 in all, against 16, 20 or 21 by the bits
        ldy qoff
        sta (qptr),y
        iny
        cpy qlen
        beq +
        sty qoff
        ldy ey
        rts
+       lda #0                  ; the block is full
        sta qoff
        inc qptr + 1
        dec mybl
        beq +                   ; and it was the last: the core sends it after k_frame
        jsr setqlen
        dec qkleft
        bne +
        stx ex
        jsr qfull
        ldx ex
+       ldy ey
        rts

        .if WF_TYPE == WF_1541
; ---- follow one block from pidx with Krill's jmp ($1800) loop and counting handlers.
; runpass chooses the next block. Entered with ATN asserted and ATNA = 1 ----
follow  lda #LATCH_A1
        sta VIA1_PRB
        lda #DDRB_FOLLOW
        sta VIA1_DDRB
        lda #P0
        sta VIA1_PRA
        ldx pidx
        ldy plen,x
        iny
        sty cnt
        ldx #LATCH_A0
        ldy #LATCH_A1
        jmp (VIA1_PRB)

; end of a followed block: page P1, ATN asserted (the final edge), ATNA = 1
blkend  lda #P0
        sta VIA1_PRA
        inc pidx
        lda #DDRB_BUS           ; runpass chooses the next sender or follower
        sta VIA1_DDRB
        rts                     ; from follow

        .else
; ---- follow block pidx: poll ATN at 2 MHz and copy it to ATNA, so that the acknowledge never
; pulls DATA, and count the go edge, four edges per byte and the final edge. Entered between
; blocks (ATN asserted, ATNA = 1); runpass walks on to the next block ----
follow  ldx pidx
        lda plen,x
        sta cnt
        ldx #0                  ; ATNA = 0, for ATN released
        ldy #READY              ; ATNA = 1, for ATN asserted
fl_go
-       bit VIA1_PRB            ; go edge: ATN released
        bmi -
        stx VIA1_PRB
fl_byte
-       bit VIA1_PRB            ; edge 1: asserted
        bpl -
        .fill SLOWF, $ea        ; a nop is 1 C64 cycle at 2 MHz
        sty VIA1_PRB
-       bit VIA1_PRB            ; edge 2: released
        bmi -
        stx VIA1_PRB
-       bit VIA1_PRB            ; edge 3: asserted
        bpl -
        sty VIA1_PRB
-       bit VIA1_PRB            ; edge 4: released
        bmi -
        stx VIA1_PRB
        dec cnt
        bne fl_byte
-       bit VIA1_PRB            ; final edge: asserted
        bpl -
        sty VIA1_PRB
        .cerror (>fl_go) != (>*), "follow loop crosses a page"
        inc pidx
        rts
        .endif

; ---- send block pidx from queue page sendpg: Krill's 1541 sendloop, reading forward. Waits
; for the go edge (ATN released) and answers every ATN edge within 13 cycles; the C64 reads 14
; cycles after its edge. Bit pairs (s = serial format): P1 DATA = s1, CLK = s3; P2 DATA = s0,
; CLK = s2; P3 CLK = s4, DATA = s5 through ATNA; P4 CLK = s6, DATA = not s7 through ATNA. Returns
; after the final edge (ATN asserted) with ATNA = 1 ----
sendblk ldx pidx
        inc pidx
        ldy plen,x
        dey
        sty slast + 1           ; offset of the last byte
        lda #QPAGE              ; (a pass takes one block of the node's: its one queue page)
        sta sld0 + 2
        sta sld1 + 2
        ldy #0
        ldx #~ATNA_OUT & $ff
sld0    lda $ff00,y
-       bit VIA1_PRB            ; go edge: ATN released
        bmi -
        sax VIA1_PRB            ; P1, ATNA = 0
sendlp  asl                     ; 2
        ora #ATNA_OUT           ; 2
-       bit VIA1_PRB            ; 4
        bpl -                   ; 2
        sta VIA1_PRB            ; 4 - P2, ATN asserted
        ror                     ; 2
        alr #%11110000          ; 2
-       bit VIA1_PRB            ; 4
        bmi -                   ; 2
        sta VIA1_PRB            ; 4 - P3, ATN released
        lsr                     ; 2
        alr #%00110000          ; 2
slast   cpy #0                  ; 2 - C = 1: that was the last byte
-       bit VIA1_PRB            ; 4
        bpl -                   ; 2
        sta VIA1_PRB            ; 4 - P4, ATN asserted
        iny                     ; 2
sld1    lda $ff00,y             ; 4 - page aligned, never crosses
-       bit VIA1_PRB            ; 4
        bmi -                   ; 2
        sax VIA1_PRB            ; 4 - P1 of the next byte (after the last one: not read)
        bcc sendlp              ; 3
        .if WF_TYPE != WF_1541
; wfn_emit's swap table (entries 0, 1, 8 and 9 are read): a bit abs skips each pair (they read
; $767f and $7f76, CIA mirrors' control and timer registers, no side effect), the five bytes
; between them are this block's end
        .byte $2c
swapt   .byte $7f, $76          ; entries 0, 1: bits 0 and 3 equal: eor $7f; differ: swap too
        .endif
        lda #READY              ; ATNA = 1 before the final edge, CLK and DATA released
        sta VIA1_PRB
        .if WF_TYPE != WF_1541
        .byte $2c
        .byte $76, $7f          ; entries 8, 9
        .cerror * - swapt != 10, "swapt: entries 8 and 9 are not at +8"
        .endif
-       bit VIA1_PRB            ; final edge: ATN asserted
        bpl -
        rts
        .cerror (>sendlp) != (>*), "send loop crosses a page"

; wait for CLK released; returns A = CLK_IN
clkrel  lda #CLK_IN
-       bit VIA1_PRB
        bne -
        rts

        .if WF_TYPE == WF_1541
; SAFE frame byte: sample only with ATN asserted. DATA then CLK, MSB first.
; A one-bit sentinel replaces a pair counter. Keeps X and Y.
frameget
        lda #1
        sta et
fw_release
-       bit VIA1_PRB
        bmi -
-       bit VIA1_PRB
        bpl -
        lda VIA1_PRB
        lsr
        rol et
        lsr
        lsr
        rol et
        bcc fw_release
        lda et
        rts
        .endif

        .cerror (>swapt) != (>(swapt + 9)), "swapt crosses a page"
        .cerror * > getbyte, format("core runs into getbyte: $%04x", *)
        .fill getbyte - *, 0

; ---- Krill's DRIVEGETBYTE 1541: a byte from the C64, CLK = bit, a DATA toggle per bit. Keeps
; X; ends with Y = $1800's last value ----
        .cerror * != getbyte, "getbyte is not at its fixed address"
        ldy VIA1_PRB
        lda #%10000000
gb      cpy VIA1_PRB
        beq gb
        ldy VIA1_PRB
cmpval  cpy #ATN_IN | ATNA_OUT | CLK_IN   ; patched with the device number bits
        ror
        bcc gb
        rts
        .cerror * != $0800, format("core must end at $0800: $%04x", *)
