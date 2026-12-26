; core1581.s - Wulf64 node core for the 1581: lockstep transport.
;
; Started with M-E at `init`; never returns to DOS on its own (WFP_EXIT resets the drive).
;
; The same commands, plan, passes and kernel ABI as core1541.s. What differs is the bus port (CIA
; port B at $4001), the 2 MHz clock, the 8 KB of RAM and how a node keeps out of the way: the
; 1581's ATN acknowledge pulls DATA only while it is enabled and ATN is asserted, so with the
; acknowledge off and CLK and DATA released a node is invisible to the bus. A node that is not
; sending therefore only counts ATN edges to know where the gather is: four per byte between the
; C64's go edge and its final edge. A sending node drives CLK and DATA directly, with the bit pairs
; of each nibble from one 16-byte table (as the free mode core sends), so the queue keeps raw bytes
; and wfn_emit does not encode.
;
; Memory (include/wfkernel.inc gives the kernel its part):
;   $00-$3f     core and wfn_* variables
;   $40-$ff     kernel
;   $0100-$01df the UPLOAD and FRAMEF handlers (copied there by init; no kernel uses page 1)
;   $01e0-$01ff stack
;   $0200-$025f the plan and the JOB's records; $0260-$02ff the kernel's (WFK_P2)
;   $0300-$06ff the queue, four pages; the C64 also uses $0300 for job code between frames
;   $0700-$08ff kernel tables (WFK_TAB; Krill's two 256-byte send tables were here)
;   $0900-$0bff the core
;   $0c00-$1fff kernel; init runs here once
;
; Transcribed or adapted from Krill's Loader r194 (drives/drivecode1581.s: the 2bit+ATN send loop
; and the generator of its tables; drives/drivecode-common.inc: DRIVEGETBYTE 1581), Copyright
; 2022 Gunnar Ruthenberg, used under its license (third_party/krill_loader/LICENSE.txt).

        .cpu "6502i"

WF_TYPE = WF_1581
        .include "../../include/wfkernel.inc"
        .include "core1581.inc"

CIA_PRA   = $4000               ; bits 3-4: device number
MOTOR_OFF = $04                 ; CIA_PRA
DRIVE_LED = $40
CIA_PRB   = $4001               ; the bus
CIA_DDRB  = $4003
CIA_TALO  = $4004
CIA_TAHI  = $4005
CIA_TBLO  = $4006
CIA_TBHI  = $4007
CIA_ICR   = $400d
CIA_CRA   = $400e
CIA_CRB   = $400f

DATA_IN   = $01
DATA_OUT  = $02
CLK_IN    = $04
CLK_OUT   = $08
ATNA_EN   = $10                 ; ATN acknowledge enable
ATN_IN    = $80

DDRB_81   = $7a                 ; Krill's: DATA and CLK out, acknowledge enable, bus driver
                                ; direction and write protect as outputs, the inputs as inputs
READY     = 0                   ; CLK and DATA released, acknowledge off: invisible
BUSY      = DATA_OUT

; =================================================================================================
        * = $0900

; ---- wfn_emit: A = byte, X and Y kept. The byte goes into the queue as it is; a full block moves
; on to the next page, a full queue sends the pass ----
        .cerror * != wfn_emit, "wfn_emit is not at its ABI address"
        sty ey
        ldy qoff
        sta (qptr),y
        iny
        cpy qlen
        beq em_full
        sty qoff
        ldy ey
        rts
; ---- wfn_full: wfk_put's full block (include/wfkernel.inc); returns Y = 0 ----
        .cerror * != wfn_full, "wfn_full is not at its ABI address"
        ldy #0
        sty ey
em_full lda #0                  ; the block is full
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

; ---- command loop ----
listen  lda #READY
        sta CIA_PRB
-       lda CIA_PRB
        and #ATN_IN | DATA_IN
        cmp #ATN_IN             ; ATN asserted and DATA released by every node
        bne -
        jsr getbyte
        cmp #WFP_FRAME
        beq frame
        cmp #WFP_FRAMEF
        bne +
        jmp framef              ; (page 1)
+
        cmp #WFP_UPLOAD
        bne +
        jmp upload
+       cmp #WFP_CALL
        bne +
        jmp call
+       cmp #WFP_INIT
        bne +
        jmp kinit
+       cmp #WFP_EXIT
        bne listen
-       bit CIA_PRB             ; EXIT: reset once the C64 has released ATN, so that the DOS
        bmi -                   ; starts on an idle bus
        lda #READY
        sta CIA_PRB
        jmp ($fffc)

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
+
fr_sig  jsr wsclr                ; (page 1: waitsig, then FLAG cleared)
        lda #0
        sta pidx
        lda wfn_busy            ; BUSY, or with CLK too for a kernel that exchanges (xchg81.inc)
        sta CIA_PRB
        lda mynb
        sta mybl
        beq +                   ; no units: k_begin only (a coordinator's work), then the plan
        jsr qreset
+       jsr compute             ; k_begin, k_frame per run
fin     jsr p1pass              ; the current pass, with this node's last blocks (page 1: runpass
                                ; and the waits' k_wait)
        lda pidx
        cmp nplan
        beq listen
        jsr waitsig             ; the passes that follow carry other nodes' blocks
        jmp fin

; the queue is full and more blocks follow: gather this pass, then compute on. The kernel's timer
; pauses meanwhile
qfull   jsr tstop
        jsr runpass
        jsr waitsig
        lda wfn_busy
        sta CIA_PRB
        jsr tstart
        ; fall through

; start filling the queue
qreset  lda #QPAGE
        sta qptr + 1
        lda #0
        sta qptr
        sta qoff
        lda myk
        cmp mybl
        bcc +
        lda mybl
+       sta qkleft              ; blocks to fill in this pass: min(queue pages, blocks left)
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
        sta CIA_PRB
        lda #QPAGE
        sta sendpg
rp_next ldx pidx
        lda pflg,x
        and #3
        cmp myslot
        bne +
        jsr sendblk
        jmp rp_end
+       jsr follow
rp_end  ldx pidx
        lda pflg - 1,x
        bpl rp_next             ; the pass goes on
        rts

; ---- the frame's computing: k_begin, then k_frame for each run of this node's units (myrun units
; from myfirst, then from myfirst + mystride and so on, up to the job's last unit), then the time
; the kernel took, in units of 256 cycles, after the last unit if the job asks for it. The kernel
; keeps wfn_first and wfn_count ----
compute lda #0
        sta tsum
        sta tsum + 1
        jsr WFK_START + 6       ; k_begin
        lda mybl
        beq cp_out              ; no units
        lda myfirst
cp_run  sta wfn_first
        lda units               ; a run: myrun units, or as many as are left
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
+       lda mflags
        and #WFP_JF_TIME
        beq +
        lda tsum                ; both bytes now: a pass that the first one starts would
        ldx tsum + 1            ; count the timer again (wfn_emit keeps X)
        jsr wfn_emit
        txa
        jmp wfn_emit
+
cp_out  rts

; the kernel's timer: CIA timer A divides by 256, timer B counts its underflows down from $ffff
tstart  lda #$ff
        sta CIA_TBLO
        sta CIA_TBHI
        sta CIA_TALO            ; 255: a period of 256 cycles
        lda #0
        sta CIA_TAHI
        lda #%01010001          ; B: count A's underflows, load, start
        sta CIA_CRB
        lda #%00010001          ; A: load, continuous, start
        sta CIA_CRA
        rts
tstop   lda #0                  ; A stops, and B with it
        sta CIA_CRA
        lda CIA_TBLO            ; elapsed: $ffff minus B
        eor #$ff
        clc
        adc tsum
        sta tsum
        lda CIA_TBHI
        eor #$ff
        adc tsum + 1
        sta tsum + 1
        rts

; wait for the C64's compute signal: CLK released, then asserted
waitsig jsr clkrel
-       bit CIA_PRB
        beq -
        rts

; wait for CLK released; returns A = CLK_IN
clkrel  lda #CLK_IN
-       bit CIA_PRB
        bne -
        rts

; ---- follow blocks from pidx, until a pass ends or this node sends next: count the edges of
; each block. Invisible meanwhile; entered between blocks (ATN asserted) ----
follow  ldx pidx
        lda plen,x
        sta cnt
-       bit CIA_PRB             ; go edge: ATN released
        bmi -
fl_byte
-       bit CIA_PRB             ; edge 1: asserted
        bpl -
-       bit CIA_PRB             ; edge 2: released
        bmi -
-       bit CIA_PRB             ; edge 3: asserted
        bpl -
-       bit CIA_PRB             ; edge 4: released
        bmi -
        dec cnt
        bne fl_byte
-       bit CIA_PRB             ; final edge: asserted
        bpl -
        inc pidx
        lda pflg,x
        bmi +                   ; the pass ends here
        lda pflg + 1,x
        and #3
        cmp myslot
        bne follow              ; another node's block comes next
+       rts

; ---- send block pidx from queue page sendpg: Krill's 1581 send loop with one 16-byte table.
; Waits for the go edge (ATN released) and puts the next bit pair on CLK and DATA after every ATN
; edge. The work between pairs takes 18 cycles after the first (the C64 stores its byte before
; the next edge) and at most 14 after the others, so every answer comes within 6.5 C64 cycles
; even with edges 12 C64 cycles apart (WF_T_EOR). Returns after the
; final edge (ATN asserted) with the lines released ----
sendblk ldx pidx
        inc pidx
        ldy plen,x
        dey
        sty slast + 1           ; offset of the last byte
        lda sendpg
        inc sendpg
        sta sld + 2
        sta sld2 + 2
        sta sld3 + 2
        ldy #0
sld     lda $ff00,y             ; the first byte (page aligned, never crosses)
sendlp  and #$0f                ; 2
        tax                     ; 2
        lda STAB,x              ; 4
-       bit CIA_PRB             ; 4 - ATN released: the go edge, or the previous byte's last edge
        bmi -                   ; 3
        sta CIA_PRB             ; 4 - P1
        asl                     ; 2
        and #~ATNA_EN & $ff     ; 2
        tax                     ; 2 - P2
sld2    lda $ff00,y             ; 4
        lsr                     ; 8
        lsr
        lsr
        lsr
-       bit CIA_PRB             ; 4 - ATN asserted
        bpl -                   ; 3
        stx CIA_PRB             ; 4 - P2
        tax                     ; 2
        lda STAB,x              ; 4
-       bit CIA_PRB             ; 4 - ATN released
        bmi -                   ; 3
        sta CIA_PRB             ; 4 - P3
        asl                     ; 2
        and #~ATNA_EN & $ff     ; 2
        tax                     ; 2 - P4
slast   cpy #0                  ; 2 - C = 1: that was the last byte
        iny                     ; 2
sld3    lda $ff00,y             ; 4 - the next byte (C kept until bcc)
-       bit CIA_PRB             ; 4 - ATN asserted
        bpl -                   ; 3
        stx CIA_PRB             ; 4 - P4
        bcc sendlp              ; 3
-       bit CIA_PRB             ; the last byte's last edge: ATN released
        bmi -
        lda #READY
        sta CIA_PRB
-       bit CIA_PRB             ; final edge: ATN asserted
        bpl -
        rts

; Krill's bit pairs of a nibble n: the inverted nibble with bits 0 and 3 swapped
STAB    .byte ((range(16) & 1) << 3 | (range(16) & 8) >> 3 | (range(16) & 6)) ^ 15
        .cerror (>STAB) != (>(STAB + 15)), "the send table crosses a page"

; UPLOAD is in page 1 (p1img, below)

; ---- CALL: address; the code may take more bytes with getbyte, then returns ----
call    jsr getbyte
        sta cvec
        jsr getbyte
        sta cvec + 1
        jsr callv
        jmp listen

; ---- INIT: k_init after the compute signal, then wait until the signal is over ----
kinit   jsr waitsig
        lda #BUSY
        sta CIA_PRB
        sta wfn_busy            ; (k_init may change it)
        jsr WFK_START
        jsr clkrel
        jmp listen

        .cerror tstart != WFP_TSTART81 || tstop != WFP_TSTOP81, "the timer's entries for idle81.inc moved"
        .cerror * > WFP_SEND81, format("core runs into the send vector: $%04x", *)
        .fill WFP_SEND81 - *, 0
        jmp sendblk             ; for kernels: idle81.inc sends from its interrupt
        .cerror pidx != wfn_pidx || sendpg != wfn_sendpg || plen != wfn_plen || pflg != wfn_pflg || nplan != wfn_nplan || mflags != wfn_mflags, "wfn_* for idle81.inc"
        .cerror * > WFP_BCAST81, format("core runs into the broadcast receiver: $%04x", *)
        .fill WFP_BCAST81 - *, 0
bcast81 .block
PORT    = CIA_PRB
        .include "bcast81.inc"
        .bend
        .cerror * > getbyte, format("the broadcast receiver runs into getbyte: $%04x", *)
        .fill getbyte - *, 0

; ---- Krill's DRIVEGETBYTE 1581: a byte from the C64, CLK = bit, a DATA toggle per bit. Keeps X
; and Y ----
        .cerror * != getbyte, "getbyte is not at its fixed address"
        lda #%10000000
gb      pha
        lda CIA_PRB
-       cmp CIA_PRB
        beq -
        lda CIA_PRB
        and #CLK_IN
        cmp #CLK_IN
        pla
        ror
        bcc gb
        rts
        .cerror (>gb) != (>*), "getbyte loop crosses a page"
callv   jmp (cvec)              ; CALL's vector (here for room)
        .cerror * > WFK_START, "core runs into the kernel"
        .fill WFK_START - *, 0

; =================================================================================================
; init, run once from the kernel's memory
        * = WFK_START
init    sei
        cld
        ldx #$ff
        txs
        lda #$7f                ; no CIA interrupts
        sta CIA_ICR
        lda CIA_ICR
        lda #READY
        sta CIA_PRB
        lda #DDRB_81
        sta CIA_DDRB
        lda CIA_PRA             ; motor and drive LED off
        ora #MOTOR_OFF
        and #~DRIVE_LED & $ff
        sta CIA_PRA
        lsr                     ; device number, bits 3-4
        lsr
        lsr
        and #3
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
        lda #BUSY
        sta wfn_busy

; prestart: invisible with the acknowledge off; wait until the C64 takes the bus over (ATN
; asserted, CLK and DATA released for 256 samples in a row)
        ldx #p1img_end - p1img  ; page 1's code
-       lda p1img - 1,x
        sta @w $0100 - 1,x      ; (absolute: $00ff,x would wrap in zero page)
        dex
        bne -
prestart
        ldx #0
pre     lda CIA_PRB
        and #ATN_IN | CLK_IN | DATA_IN
        cmp #ATN_IN
        bne prestart
        inx
        bne pre
        jmp listen

; ---- page 1 ($0100-$01df, below the 32 bytes of stack; no kernel uses it): code the core has no
; room for, copied there by init ----
p1img
        .logical $0100
; ---- UPLOAD: node mask (bit n: device 8 + n), address, length (low byte, then the pages counting
; a partial one), then the bytes; stored if the mask has this node ----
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


; ---- FRAMEF: consecutive low-to-high bit pairs on four ATN edges per byte.
; Decode during reception. The sender leaves 20/21/20 C64 cycles between
; edges and 33 before the next byte. No queue scratch or final decode pass.
framef  jsr ff_getbyte
        sta wfn_frame
        jsr ff_getbyte
        sta wfn_frame + 1
        ldx #0
ff_param
        cpx nparam
        beq ff_done
        jsr ff_getbyte
        sta wfn_param,x
        inx
        bne ff_param
ff_done lda CIA_ICR             ; (clears FLAG: the ATN edges of this command; WF_JF_IDLE)
        jmp fr_sig
; Keeps X and Y. The sentinel leaves carry clear after the first pair
; of edges and set after the second, independently of payload bits.
ff_getbyte
        lda #$80
        sta et
ff_pair
-       bit CIA_PRB
        bmi -
        lda CIA_PRB
        lsr
        ror et
        lsr
        lsr
        ror et
-       bit CIA_PRB
        bpl -
        lda CIA_PRB
        lsr
        ror et
        lsr
        lsr
        ror et
        bcc ff_pair
        lda et
        rts
        .cerror * - framef != 69, "compact FRAMEF size changed"
        .cerror * > $0192, format("page 1 code runs into the IRQ vector: $%04x", *)
        .fill $0192 - *, 0
        .word 0                 ; the ROM's IRQ vector ($ff03: jmp ($0192)); a WF_JF_IDLE kernel
                                ; sets it

; the current pass (runpass) and, with WFP_JF_IDLE, the waits: k_wait (WFK_START + 9) before the
; frame's first pass (A = 0, DATA still low) and after its last (A = 1, DATA pulled low again); it
; returns once the C64's ATN pulse woke the node, with C = 1 if it also did the gather and the
; wait after it (idle81.inc: the gather under interrupt)
p1pass  bit mflags
        bpl p1run
        lda pidx
        bne +
        jsr WFK_START + 9       ; A = 0: before the gather. C = 1: the kernel's library did the
        bcs p1out               ; gather (under interrupt) and the wait after it too
+       jsr runpass
        lda pidx
        cmp nplan
        bne p1out
        lda CIA_ICR             ; clears FLAG: the gather's edges
        lda wfn_busy            ; DATA low while the node works in the background (idle81.inc:
        sta CIA_PRB             ; released on a cluster with 1541-family nodes)
        lda #1
        jmp WFK_START + 9       ; before the next command
p1run   jmp runpass
p1out   rts

; SAFE frame byte for clusters containing a 1541-family node. Keeps X and Y.
frameget
        lda #1
        sta et
sf_release
-       bit CIA_PRB
        bmi -
-       bit CIA_PRB
        bpl -
        lda CIA_PRB
        lsr
        rol et
        lsr
        lsr
        rol et
        bcc sf_release
        lda et
        rts

; the compute signal, then FLAG cleared (WF_JF_IDLE): the command's ATN edges. ff_done clears
; them too, but the last one (ATN asserted again) can come after that when an interrupt delays
; the C64; ATN is asserted by the compute signal, and the gather's pulse only comes after it
wsclr   jsr waitsig
        lda CIA_ICR
        rts
p1code_end
        .cerror p1code_end > $01e0, format("page 1 code runs into the stack: $%04x", p1code_end)
        .endlogical
p1img_end
init_end
        .fill (32 - (* - $0900) % 32) % 32, 0   ; the C64 writes the image in pieces of 32 bytes
        .cerror * > WFK_START + $200, "init longer than the uploaded image"
