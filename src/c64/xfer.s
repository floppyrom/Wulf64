; xfer.s - C64 side of the transport with the node cores.
;
; Transcribed from Krill's Loader r194: src/hal/hal-c64-c128.inc (SENDBYTE, RECEIVE) and
; src/customdrivecode.s (the sendbyte wrapper). Copyright 2022 Gunnar Ruthenberg, used under its
; license (third_party/krill_loader/LICENSE.txt). No delays for a C128 at 2 MHz
; handling.
;
; Bus state: Krill's convention. $DD00 latch bits 3-5 stay 0, lines are switched with $DD02.
; DDRA_CLEAR: ATN asserted (pin an input, pulled up), CLK and DATA released. Needs x_atnhi, a
; zero page byte, set to CLOCK_ATN_HI before x_block.

CIA2_PRA     = $dd00
CIA2_DDRA    = $dd02
SER_ATN_OUT  = $08
SER_CLK_OUT  = $10
SER_DATA_OUT = $20
SER_CLK_IN   = $40
SER_DATA_IN  = $80
DDRA_CLEAR   = $37
DDRA_KERNAL  = $3f
CLOCK_ATN_HI = $37              ; ATN asserted, CLK and DATA released (= DDRA_CLEAR)
CLOCK_ATN_LO = $3f              ; all released

        .weak
XG_G1   = 16                    ; delay before a go edge, about 5 * XG_G1 cycles
XG_G2   = 4                     ; delay after it, before the first read
XG_PG   = 20                    ; delay after a block's pulse (x_pggo), about 5 * XG_PG cycles
XM_LEN  = 1400                  ; the marker: ATN released, CLK held low this long (cycles)
XM_POST = 150                   ; then CLK released, ATN still released, this long
        .endweak

; x_ready: wait until every node listens (DATA released), then long enough for each to start
; receiving. Call it before every command.
x_ready lda xmarkp              ; a marker still open: ended first. Its last assertion wakes every
        pha                     ; node (all wait for it in idle81.inc mode 2): no pulse then
        jsr x_mark1
        pla
        bmi xr_wait
        bit xidle               ; WF_JF_IDLE: wake the nodes' background work first, if they hold
        bpl xr_wait             ; DATA (a node that listens waits in getbyte, which an ATN change
        bit x81                 ; would disturb: so no pulse while DATA is released). A 1541-family
        bmi +                   ; node pulls DATA for its wait some 80 of its cycles after the
        ldx #50                 ; pass (idle41.inc): look after that
-       dex
        bne -
+       php                     ; (the check and the pulse with no interrupt between: a node
        sei                     ; that listens by the pulse would take it for a bit)
        bit CIA2_PRA
        bmi +
        jsr x_wake
+       plp
xr_wait
-       bit CIA2_PRA
        bpl -
        ldx #20
        bit x2mhz               ; 2 MHz clusters: a quarter of the waits
        bpl +
        ldx #5
+
-       dex
        bne -
        rts

; x_wake: an ATN pulse (released, then asserted again): a 1581 node's FLAG interrupt ends its
; background work (WF_JF_IDLE, src/drive/idle81.inc). Call it with ATN asserted, CLK and DATA
; released (CLEAR), only while every node holds DATA (in background work, or computing): a node
; that listens for a command sits in getbyte, which takes an ATN change for a bit
x_wake  php                     ; (no interrupt between the edges: a pulse stretched past the
        sei                     ; nodes' wake would reach them listening, as a bit)
        lda #CLOCK_ATN_LO
        sta CIA2_DDRA
        nop
        nop
        nop
        lda #CLOCK_ATN_HI
        sta CIA2_DDRA
        plp
        rts
xidle   .byte 0                 ; $80: a WF_JF_IDLE job ran (wf_job), so x_ready pulses

; x_mark0, x_mark1: WFP_JF_MARK (a one-pass WF_JF_IDLE job with a node that sends no block: it
; does not count the gather's edges, src/drive/idle81.inc ig_skip). After the gather's last block
; the marker: ATN released and CLK held low for XM_LEN cycles, then CLK released with ATN still
; released for XM_POST, then ATN asserted. A block's sender changes the lines only after an ATN
; edge, so CLK changing while ATN stays released is the C64's alone: such a node, polling every
; 0.4 ms, needs two polls with CLK low (at most 1.2 ms after x_mark0, the first may still see the
; block's final edge), then polls every 50 microseconds and sees the release. The assertion at
; the end is every node's next-command wake (they all wait in idle81.inc mode 2), so x_ready
; sends no pulse after a marker. x_mark0 starts it (a CIA timer, one-shot, no interrupt:
; wf_mtimer's, CIA 2 timer A by default); the C64 is free meanwhile; x_mark1 (x_ready) waits
; for what is left, ends it
xmark   .byte 0                 ; $80: the job's frames end with a marker (wf_job)
xmarkp  .byte 0                 ; $80: a marker is open
x_mark0 bit xmark
        bpl +
        lda #CLOCK_ATN_LO & ~SER_CLK_OUT        ; ATN released, CLK asserted (one write)
        sta CIA2_DDRA
        lda #<XM_LEN
        ldx #>XM_LEN
        jsr xm_t
        lda #$80
        sta xmarkp
+       rts
x_mark1 bit xmarkp
        bpl +
xm_c1
-       lda $dd0e               ; the rest of XM_LEN (the timer's control register: xm_set)
        lsr a
        bcs -
        lda #CLOCK_ATN_LO       ; CLK released, ATN still released: the marker's end
        sta CIA2_DDRA
        lda #<XM_POST
        ldx #>XM_POST
        jsr xm_t
xm_c2
-       lda $dd0e
        lsr a
        bcs -
        lda #CLOCK_ATN_HI       ; ATN asserted: every node's wake for the next command
        sta CIA2_DDRA
        lda #0
        sta xmarkp
+       rts
xm_t
xm_t1   sta $dd04               ; the timer (CIA 2 timer A by default): one-shot, force load, start
xm_t2   stx $dd05
        lda #%00011001          ; (bits 5-6 0: timer B counts cycles too)
xm_c3   sta $dd0e
        rts
; xm_set: the marker's timer from wf_mtimer (0 CIA 2 timer A, 1 CIA 2 timer B, 2 CIA 1 timer A,
; 3 CIA 1 timer B; wf_job, with no marker open)
        .if !WFF_DISKONLY       ; (feature diskonly: not for disk streams; tools/build.py)
xm_set  lda wf_mtimer
        and #3
        tax
        .if WFF_STATS
        cpx #2                  ; (feature 'stats': CIA 2's timers are wf_stats's, so CIA 2 timer
        bcs +                   ; A or B means CIA 1 timer B)
        ldx #3
+
        .endif
        lda xmlo,x
        sta xm_t1 + 1
        clc
        adc #1
        sta xm_t2 + 1
        lda xmct,x
        sta xm_c1 + 1
        sta xm_c2 + 1
        sta xm_c3 + 1
        lda xmhi,x
        sta xm_t1 + 2
        sta xm_t2 + 2
        sta xm_c1 + 2
        sta xm_c2 + 2
        sta xm_c3 + 2
        sta xd_tl + 2           ; (and wf_xdeb's check: dsv_step fw_db)
        sta xd_th + 2
        sta xd_c + 2
        sta xd_rl + 2
        sta xd_rh + 2
        lda xmlo,x
        sta xd_tl + 1
        sta xd_rl + 1
        clc
        adc #1
        sta xd_th + 1
        sta xd_rh + 1
        lda xmct,x
        sta xd_c + 1
        rts
xd_v    .byte 0                 ; wf_xdeb's check: the timer's low byte at its last full read
XD_N    = 9                     ; the reads
        .weak
XD_MIN  = $c8 - 6                ; the least low byte: $c8 undisturbed (x64sc: 55 cycles from the
                                 ; start
                                ; to the read), less 6 cycles of slack. So no two accepted reads are
                                ; more than 12 cycles apart (a guard is at least 19 microseconds)
                                ; and the 9 span at least 48 (DATA is released for at most 35 in a
                                ; byte; tests: 0, no time limit, a negative control)
        .endweak
xmlo    .byte $04, $06, $04, $06        ; the latch's low byte
xmct    .byte $0e, $0f, $0e, $0f        ; the control register
xmhi    .byte $dd, $dd, $dc, $dc

; x_pggo: in a WF_JF_IDLE job's one-pass frame, an ATN pulse before every block's go edge: the
; block's sender waits for it in its background work (src/drive/idle81.inc) instead of in its send
; loop, so a pause of the C64's between blocks costs it nothing. Then time for it to reach the
; send loop (about 150 drive cycles), then the go edge (ATN released). No interrupt in the pulse
; (a pulse stretched past the sender's return to its send loop would read there as the go edge);
; from the pulse's end on an interrupt only delays the go edge, which the sender waits for, and
; every edge after it is the C64's (a raster interrupt is not held off for the delay). Keeps Y
x_pggo  bit xpg
        bpl +
        php
        sei
        lda #CLOCK_ATN_LO
        sta CIA2_DDRA
        nop
        nop
        nop
        lda #CLOCK_ATN_HI
        sta CIA2_DDRA
        plp
        ldx #XG_PG
-       dex
        bne -
+       lda #CLOCK_ATN_LO       ; go edge: ATN released
        sta CIA2_DDRA
        rts
xpg     .byte 0                 ; $80: the job's frames are one pass with WF_JF_IDLE (wf_job)

; x_signal: the compute signal, a CLK pulse. Nodes that compute pull DATA (busy) only after it
; and release DATA when done; returns once every busy node has pulled DATA. Call it with ATN
; asserted, CLK and DATA released (CLEAR). With x2mhz the waits are 8, 5 and 10 loops.
; The 1570/1571 and 1581 command receivers run at 2 MHz.
x_signal
        ldy #0
        bit x2mhz
        bpl +
        iny
+       ldx xs_d0,y             ; every node has the whole command
-       dex
        bne -
        php                     ; (no interrupt in the pulse: a pulse stretched past the nodes'
        sei                     ; start would reach a kernel that uses CLK, xchg81.inc's
        lda #DDRA_CLEAR & ~SER_CLK_OUT  ; exchange)
        sta CIA2_DDRA           ; CLK asserted
        ldx xs_d1,y
-       dex
        bne -
        lda #DDRA_CLEAR
        sta CIA2_DDRA           ; CLK released
        plp
        ldx xs_d2,y             ; every computing node has pulled DATA
-       dex
        bne -
        rts
xs_d0   .byte 20, 8
xs_d1   .byte 20, 5
xs_d2   .byte 40, 10

; x_send: A to every listening node. CLK = bit, DATA toggles per bit, LSB first. Keeps A and Y.
; Waits first, so that a node that stores the previous byte is back in its receive loop. With
; x2mhz set (only 1570, 1571 and 1581 nodes), bits take at most 27 cycles instead of 37.
        .endif                  ; (!WFF_DISKONLY)
x_send  bit x2mhz
        bmi xs_81
        ldx #8
-       dex
        bne -
        pha
        nop                     ; delay
        ldx #7
-       lsr
        pha
        pha                     ; delay
        lda CIA2_DDRA
        and #255 - (SER_ATN_OUT + SER_CLK_OUT)
        bcs +
        ora #SER_CLK_OUT
+       eor #SER_DATA_OUT
        sta CIA2_DDRA
        pla                     ; delay
        pla
        dex
        bpl -
        pla
        rts

; x_block: the start of a block from the sending node with the 2bit+ATN protocol, 72 cycles per
; byte. Every ATN edge asks for the next bit pair; the node answers within 13 cycles, the read
; comes 14 cycles after the edge. Krill's RECEIVE macro, with the store address patched by the
; caller.
; In: x_atnhi = CLOCK_ATN_HI, xb_store + 1/2 = destination + n - 256, Y = 255 - n (n = 1..255),
; the go edge (ATN released) already given.
; Out: after n bytes, the edge that asks for the next byte (ATN asserted): the block's final
; edge if no byte follows. A holds that byte's first bit pair: to go on with the same block,
; patch the store address for the next n bytes (destination + n - 256), set Y = 256 - n and call
; x_cont with that A. Uses A, X, Y.
x_block sec                             ; the add at xb_entry must carry into bit 8
        bcs xb_entry
xb_loop lsr                             ; 2
        lsr                             ; 2
        ldx #CLOCK_ATN_HI               ; 2
        ora CIA2_PRA - CLOCK_ATN_HI,x   ; 5 - crosses a page: delay
        stx CIA2_DDRA                   ; 4 - edge 3: ATN asserted
        ror                             ; 2
        ror                             ; 2
        ldx #CLOCK_ATN_LO               ; 2
        sax xb_merge + 1                ; 4
        and CIA2_PRA                    ; 4
        stx CIA2_DDRA                   ; 4 - edge 4: ATN released
xb_merge ora #0                         ; 2
xb_store sta $ffff,y                    ; 5
xb_entry lax x_atnhi                    ; 3
        adc CIA2_PRA                    ; 4
        stx CIA2_DDRA                   ; 4 - edge 1: ATN asserted
        iny                             ; 2
        beq xb_out                      ; 2
x_cont  lsr                             ; 2
        lsr                             ; 2
        ldx #CLOCK_ATN_LO               ; 2
        ora CIA2_PRA                    ; 4
        stx CIA2_DDRA                   ; 4 - edge 2: ATN released
        jmp xb_loop                     ; 3
xb_out  rts

; a 1581 takes a bit of getbyte about 16 cycles after the change before it; 27 here
xs_81   sta xsave
        sta xbits
        ldx #4                  ; the node is back in its receive loop
-       dex
        bne -
        ldx #8
-       lda CIA2_DDRA           ; 4
        and #255 - (SER_ATN_OUT + SER_CLK_OUT) ; 2
        lsr xbits               ; 6 - C = the bit
        bcs +                   ; 2/3
        ora #SER_CLK_OUT        ; 2
+       eor #SER_DATA_OUT       ; 2
        sta CIA2_DDRA           ; 4 - the change
        dex                     ; 2
        bne -                   ; 3
        lda xsave
        rts
x2mhz   .byte 0                 ; $80: every node runs at 2 MHz (wf_wake)
x81     .byte 0                 ; $80: every node a 1581 (wf_wake)
xbits   .byte 0
xsave   .byte 0

; x_framebyte: SAFE frame byte. Keeps Y, clobbers X. The nibble tables
; encode DATA then CLK, MSB first. ATN release lets family acknowledge settle.
xf_body .macro hold
        lda xsave
        lsr
        lsr
        lsr
        lsr
        tax
        lda #CLOCK_ATN_LO
        sta CIA2_DDRA
        lda xf_hi,x
        nop
        nop
        sta CIA2_DDRA
        .fill \hold, $ea
        lda #CLOCK_ATN_LO
        sta CIA2_DDRA
        lda xf_lo,x
        nop
        nop
        sta CIA2_DDRA
        .fill \hold, $ea
        lda xsave
        and #$0f
        tax
        lda #CLOCK_ATN_LO
        sta CIA2_DDRA
        lda xf_hi,x
        nop
        nop
        sta CIA2_DDRA
        .fill \hold, $ea
        lda #CLOCK_ATN_LO
        sta CIA2_DDRA
        lda xf_lo,x
        nop
        nop
        sta CIA2_DDRA
        .fill \hold, $ea
        rts
        .endm
        .if !WFF_DISKONLY       ; (feature diskonly: not for disk streams; tools/build.py)
x_framebyte
        sta xsave
        bit x2mhz
        bmi xf_fast
        #xf_body 12
xf_fast #xf_body 4
xf_hi   .byte $37 & ~(((range(16) & 8) << 2) | ((range(16) & 4) << 2))
xf_lo   .byte $37 & ~(((range(16) & 2) << 4) | ((range(16) & 1) << 4))

; The same receive loop at two more timings, chosen by x_timing: wf_wake patches the first three
; bytes of x_block and x_cont into jumps to one of them (the timing is chosen once, at install,
; as Spindle and BitFire patch theirs). Both copy the caller's store address from xb_store first.
;
; xq_*: 69 cycles per byte, for clusters where every drive on the bus is a 1581. Krill's loop,
; turned so that one branch ends a byte (as BitFire and BoozeLoader end theirs), without the
; page-crossing delay. The reads come 15, 10, 14 and 14 cycles after their edges; a 1581 sender
; answers within 6.5.
        .endif                  ; (!WFF_DISKONLY)
        .fill (<*) > 256 - (xq_end - xq_block) ? 256 - (<*) : 0 ; one page: a crossing branch costs
                                                                ; 1
xq_block ldx xb_store + 1
        stx xq_store + 1
        ldx xb_store + 2
        stx xq_store + 2
        sec
        bcs xq_entry
xq_cont ldx xb_store + 1
        stx xq_store + 1
        ldx xb_store + 2
        stx xq_store + 2
xq_loop lsr                             ; 2
        lsr                             ; 2
        ldx #CLOCK_ATN_LO               ; 2
        ora CIA2_PRA                    ; 4
        stx CIA2_DDRA                   ; 4 - edge 2: ATN released
        lsr                             ; 2
        lsr                             ; 2
        ldx #CLOCK_ATN_HI               ; 2
        ora CIA2_PRA                    ; 4
        stx CIA2_DDRA                   ; 4 - edge 3: ATN asserted
        ror                             ; 2
        ror                             ; 2
        ldx #CLOCK_ATN_LO               ; 2
        sax xq_merge + 1                ; 4
        and CIA2_PRA                    ; 4
        stx CIA2_DDRA                   ; 4 - edge 4: ATN released
xq_merge ora #0                         ; 2
xq_store sta $ffff,y                    ; 5
xq_entry lax x_atnhi                    ; 3
        adc CIA2_PRA                    ; 4
        stx CIA2_DDRA                   ; 4 - edge 1: ATN asserted
        iny                             ; 2
        bne xq_loop                     ; 3
        .cerror (>xq_loop) != (>*), "xq_loop: the branch crosses a page"
        rts
xq_end

; x_timing: patch x_block and x_cont for timing A (WF_T_FAST, WF_T_NORMAL or WF_T_SAFE)
; It stands before the safe loop or after it: before where the loop, which must stay in one page,
; would otherwise have to skip to the next one
x_timingcode .segment
x_timing ldx #0
        cmp #WF_T_EOR                   ; xq for everything but cached plans
        bne +
        .if WFF_EOR
        ldx #$80
        .endif
        lda #WF_T_FAST
+       stx xeor
        sta wf_xtype                    ; (the loop a cached plan takes)
        bit xeor
        bpl +
        lda #WF_T_EOR
        sta wf_xtype
        lda #WF_T_FAST
+
        asl
        sta xt_t
        asl
        adc xt_t                        ; 6 bytes per timing
        tay
        ldx #0
-       lda xt_bytes - 6,y
        sta x_block,x
        lda xt_bytes - 3,y
        sta x_cont,x
        iny
        inx
        cpx #3
        bne -
        rts
xt_t    .byte 0
xeor    .byte 0                         ; $80: WF_T_EOR (with WFF_EOR: rb_eor)
xt_bytes
        .byte $4c, <xq_block, >xq_block, $4c, <xq_cont, >xq_cont ; WF_T_FAST
        .byte $38, $b0, xb_entry - xb_loop, $4a, $4a, $a2       ; WF_T_NORMAL: as assembled
        .byte $4c, <xz_block, >xz_block, $4c, <xz_cont, >xz_cont ; WF_T_SAFE
        .cerror xb_loop != x_block + 3, "x_block: the patched bytes are not sec, bcs"
        .endsegment
XZ_FITS = (<*) <= 256 - (xz_end - xz_block)     ; (right here)
        .if !XZ_FITS
        #x_timingcode
        .endif

; xz_*: 88 cycles per byte, for real setups that fail at the normal timing (BitFire's notes: a
; long unshielded cable broke its 72-cycle transfer). Every read comes 18 cycles after its edge,
; 4 more than in x_block.
        .fill (<*) > 256 - (xz_end - xz_block) ? 256 - (<*) : 0
xz_block ldx xb_store + 1
        stx xz_store + 1
        ldx xb_store + 2
        stx xz_store + 2
        sec
        bcs xz_entry
xz_cont ldx xb_store + 1
        stx xz_store + 1
        ldx xb_store + 2
        stx xz_store + 2
xz_loop lsr                             ; 2
        lsr                             ; 2
        ldx #CLOCK_ATN_LO               ; 2
        nop                             ; 2
        ora CIA2_PRA - CLOCK_ATN_LO,x   ; 5 - crosses a page: delay
        stx CIA2_DDRA                   ; 4 - edge 2: ATN released
        lsr                             ; 2
        lsr                             ; 2
        ldx #CLOCK_ATN_HI               ; 2
        nop                             ; 2
        nop                             ; 2
        nop                             ; 2
        nop                             ; 2
        ora CIA2_PRA                    ; 4
        stx CIA2_DDRA                   ; 4 - edge 3: ATN asserted
        ror                             ; 2
        ror                             ; 2
        ldx #CLOCK_ATN_LO               ; 2
        sax xz_merge + 1                ; 4
        nop                             ; 2
        nop                             ; 2
        and CIA2_PRA                    ; 4
        stx CIA2_DDRA                   ; 4 - edge 4: ATN released
xz_merge ora #0                         ; 2
xz_store sta $ffff,y                    ; 5
xz_entry lax x_atnhi                    ; 3
        nop                             ; 2
        nop                             ; 2
        adc CIA2_PRA                    ; 4
        stx CIA2_DDRA                   ; 4 - edge 1: ATN asserted
        iny                             ; 2
        bne xz_loop                     ; 3
        .cerror (>xz_loop) != (>*), "xz_loop: the branch crosses a page"
        rts
xz_end
        .if XZ_FITS
        #x_timingcode
        .endif

