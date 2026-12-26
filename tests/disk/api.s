; tests/disk/api.s - disk streams through the C64 API (feature 'disk', docs/disk-streams.md): a
; WF_DISK job, wf_frame, then wf_service until it returns C = 1, the program emptying each
; stream's ring into that stream's own area (DEST + s * PAGES pages) as a program would.
; IRQ: a raster interrupt with a tune's load. THROTTLE > 1: stream 0's ring is emptied only every
; THROTTLE-th pass, so it fills and is skipped while the others go on. MEASURE: the pages are not
; copied (long streams, for timing). POLL: wf_poll in the interrupt serves the streams, steps of
; POLL pages (job +4); the main program only empties the rings.
; At the end wf_uninstall or wf_park. CANCEL stops before the first read or with a full ring.
;
; Results at RES: +0 $aa done ($ee: an error, +1 its code), +4 nodes, +5/6/7 minutes, seconds,
; tenths (BCD) from wf_frame to the last page, +8.. pages emptied per stream (+24.. high bytes),
; +12.. each stream's status, +16/17 stream 0's pages still to come when the others were all done
; ($ffff: they were not done first), +20/21/22 the time at the first page; IDLE: +0 $bb, then +31
; set by the test. CANCEL: +32.. the write indices immediately before stopping.

        .cpu "6502"
        .include "wulf64.inc"

        .weak
NODES   = 4
PAGES   = 17
RLEN    = 4                     ; ring pages
THROTTLE = 1
MEASURE = 0
IDLE    = 0                     ; 1: WF_JF_IDLE (the package runs tests/disk/idle.inc in its waits):
                                ; before wf_uninstall RES = $bb until the test sets RES + 31
IDLEFLAG = IDLE                 ; (0 with IDLE: api.py --no-flag, the job without WF_JF_IDLE)
DISKONLY = 0                    ; 1: the framework built with diskonly (api.py --diskonly)
PARK    = 0                     ; 1: wf_park at the end instead of wf_uninstall (feature park81,
                                ; api.py --park)
CANCEL  = 0                     ; 1: cancel at spin-up, 2: cancel with the first ring full
RXBUF   = 0                     ; not 0: the unrolled page receiver there (job +15, WF_DK_RXLEN
                                ; bytes)
POLL    = 0                     ; 1-20: wf_poll from the raster interrupt (IRQ), steps of POLL pages
NMI     = 0                     ; not 0: from wf_frame on, a CIA 2 timer NMI every NMI cycles, its
                                ; handler like DRIVE BY's film's: a $d418 write (at $0334, through
                                ; the KERNAL's vector: $a0-$a2 is its jiffy clock)
IRQ     = 0                     ; 1: a raster interrupt twice a frame, about 3,000 cycles each (a
                                ; tune's load, as tests/loader/host.s)
MAPS    = 0                     ; bit s: stream s asks for the nodes' map (WF_DK_MAP; feature
                                ; diskmap)
        .endweak

RES     = $0400
RING    = $2000                 ; stream s's ring: RING + s * RLEN pages

zp      = $02                   ; 2: a source pointer
zq      = $04                   ; 2: a destination pointer

        * = $0801
        .word +, 2026
        .null $9e, format("%d", start)
+       .word 0

start   lda #0
        ldx #39
-       sta RES,x
        dex
        bpl -
        lda #$ff
        sta RES + 16
        sta RES + 17
        jsr wf_detect
        jsr wf_install
        sta RES + 4
        bcc +
        lda #1
        jmp fail
+       lda #WF_D8_ALONE
        jsr wf_wake
        sei
        lda #$36                ; BASIC out: the streams' areas
        sta $01
        .if IRQ
        lda #$7f
        sta $dc0d
        lda $dc0d
        lda #<rasirq
        sta $0314
        lda #>rasirq
        sta $0315
        lda #60
        sta $d012
        lda $d011
        and #$7f
        sta $d011
        lda #1
        sta $d01a
        sta $d019
        .endif
        cli
        .if DISKONLY            ; the streams-only build refuses the rest with WF_ERR_JOB
        ldx #<lsjob             ; a lockstep job
        ldy #>lsjob
        jsr wf_job
        bcc +
        cmp #WF_ERR_JOB
        beq ++
+       lda #4
        jmp fail
+       ldx #<lsjob             ; a call that is left out
        ldy #>lsjob
        jsr wf_kernel
        bcc +
        cmp #WF_ERR_JOB
        beq ++
+       lda #5
        jmp fail
+       ldx #WF_DK_TRACK        ; fail at wf_job, before a drive can start on a bad address
        lda #0
        jsr reject
        ldx #WF_DK_TRACK
        lda #81
        jsr reject
        ldx #WF_DK_SECTOR
        lda #40
        jsr reject
        ldx #WF_DK_RING         ; length >= 2 here would wrap into zero page
        lda #$ff
        jsr reject
        .endif
        ldx #<job
        ldy #>job
        jsr wf_job
        bcc +
        lda #2
        jmp fail
+       lda $dc0e               ; the time of day clock from 0:00:00.0 (50 Hz)
        ora #$80
        sta $dc0e
        lda $dc0f
        and #$7f
        sta $dc0f
        lda #0
        sta $dc0b
        sta $dc0a
        sta $dc09
        sta $dc08
        ldx #<fblock
        ldy #>fblock
        jsr wf_frame
        bcc +
        lda #3
        jmp fail
+
        .if CANCEL == 1
        jmp finish
        .elsif CANCEL == 2
-       jsr wf_service          ; no consumer to make room during teardown
        bcs cancel_fail
        lda table + 1 + WF_DK_WRITE
        cmp #RLEN - 1
        bne -
        jmp finish
cancel_fail
        lda #6
        jmp fail
        .endif
        .if NMI
        ldx #nmiend - nmicode - 1
-       lda nmicode,x
        sta $0334,x
        dex
        bpl -
        lda #<$0334
        sta $0318
        lda #>$0334
        sta $0319
        lda #<(NMI - 1)
        sta $dd04
        lda #>(NMI - 1)
        sta $dd05
        lda #%00010001
        sta $dd0e
        lda #$81
        sta $dd0d
        .endif
        .if POLL
ploop   inc pass                ; the interrupt serves the streams; the program only empties
        jsr drain               ; the rings, until every stream has its status
        jsr watch
        ldx #NODES - 1
-       ldy recoff,x
        lda table + 1 + WF_DK_STAT,y
        beq ploop
        dex
        bpl -
        jsr wf_wait             ; (the EXIT, if wf_poll has not sent it)
        .else
loop    jsr wf_service
        php
        inc pass
        jsr drain
        jsr watch
        plp
        bcc loop
        .endif
        lda $dc0b               ; every page in a ring: the time (BCD minutes, seconds, tenths)
        lda $dc0a
        sta RES + 5
        lda $dc09
        sta RES + 6
        lda $dc08
        sta RES + 7
        lda #1                  ; what is left in the rings
        sta pass
        lda #1
        sta last
        jsr drain
        ldx #NODES - 1          ; the statuses
-       ldy recoff,x
        lda table + 1 + WF_DK_STAT,y
        sta RES + 12,x
        dex
        bpl -
        .if IDLE
        lda #$bb                ; the test reads the nodes' results now (they are in their cores)
        sta RES
-       lda RES + 31
        beq -
        .endif
        .if NMI
        lda #$7f                ; the NMI off
        sta $dd0d
        lda #0
        sta $dd0e
        .endif
finish
        .if CANCEL
        ldx #NODES - 1
-       ldy recoff,x
        lda table + 1 + WF_DK_WRITE,y
        sta RES + 32,x          ; teardown must not fetch another page
        dex
        bpl -
        .endif
        .if PARK
        ldx #0                  ; (api.py --park) wf_park: drive 8 to its DOS, the others parked
        ldy #0                  ; in the boot receiver
        jsr wf_park
        .else
        jsr wf_uninstall
        .endif
        lda #$37
        sta $01
        lda #$aa
        sta RES
-       jmp -
        .if IRQ
rasirq  lda #$ff
        sta $d019
        lda $d012
        bmi +
        lda #216
        .byte $2c
+       lda #60
        sta $d012
        ldx #0                  ; about 3,000 cycles: a tune's call
        ldy #3
-       dex
        bne -
        dey
        bne -
        .if POLL
        jsr wf_poll
        .endif
        jmp $ea81
        .endif
        .cerror POLL && !IRQ, "POLL needs IRQ"

        .if NMI
nmicode .logical $0334
        sta nsv + 1
        lda #$0f
        sta $d418
        bit $dd0d
nsv     lda #0
        rti
        .endlogical
nmiend
        .endif

        .if DISKONLY
; reject: test one bad field (offset X, value A), then restore the valid stream table.
reject  ldy table + 1,x
        sta table + 1,x
        txa
        pha
        tya
        pha
        ldx #<job
        ldy #>job
        jsr wf_job
        bcc +
        cmp #WF_ERR_JOB
        bne +
        pla
        tay
        pla
        tax
        tya
        sta table + 1,x
        rts
+       lda #7
        jmp fail
        .endif

fail    sta RES + 1
        lda #$37
        sta $01
        lda #$ee
        sta RES
-       jmp -

; drain: each stream's full pages to its area (stream 0's only every THROTTLE-th pass, all at the
; end)
drain   ldx #0
dr_s    stx s
        txa
        bne +
        lda last
        bne +
        lda pass
-       cmp #THROTTLE
        bcc dr_next
        sbc #THROTTLE
        bne -
+       ldy recoff,x
dr_page lda table + 1 + WF_DK_READ,y
        cmp table + 1 + WF_DK_WRITE,y
        beq dr_next
        clc                     ; source: ring page
        adc ringpg,x
        sta zp + 1
        lda #0
        sta zp
        lda got,x               ; destination: DEST + (s * PAGES + got) pages
        clc
        adc destpg,x
        sta zq + 1
        lda #0
        sta zq
        .if !MEASURE
        sty sy
        ldy #0
-       lda (zp),y
        sta (zq),y
        iny
        bne -
        ldy sy
        .endif
        lda first               ; the first page: the time
        bne +
        inc first
        lda $dc0b
        lda $dc0a
        sta RES + 20
        lda $dc09
        sta RES + 21
        lda $dc08
        sta RES + 22
+       inc got,x
        inc RES + 8,x
        bne +
        inc RES + 24,x
+
        lda table + 1 + WF_DK_READ,y    ; the page free again: read + 1, around the ring
        clc
        adc #1
        cmp #RLEN
        bcc +
        lda #0
+       sta table + 1 + WF_DK_READ,y
        jmp dr_page
dr_next ldx s
        inx
        cpx #NODES
        beq +
        jmp dr_s
+       rts

; watch: once every stream but 0 is done, stream 0's pages still to come (once)
watch   lda RES + 17
        cmp #$ff
        bne w_out
        ldx #NODES - 1
-       beq +
        ldy recoff,x
        lda table + 1 + WF_DK_STAT,y
        beq w_out
        dex
        bne -
+       lda table + 1 + WF_DK_LEFT
        sta RES + 16
        lda table + 1 + WF_DK_LEFT + 1
        sta RES + 17
w_out   rts

pass    .byte 0
last    .byte 0
first   .byte 0
s       .byte 0
sy      .byte 0
got     .fill 4, 0
recoff  .byte range(NODES) * WF_DK_LEN
ringpg  .byte (>RING) + range(NODES) * RLEN
        .if MEASURE
destpg  .fill NODES, 0
        .else
destpg  .byte (>DEST) + range(NODES) * PAGES
        .endif
fblock  .word 1
lsjob   .byte 4, 1, 0, WF_LOCKSTEP, 0
        .word $c000
        .fill 10, 0
job     .byte 0, 0, 0           ; units, bytes, parameters: unused
        .byte WF_DISK           ; +3
        .byte POLL              ; +4 the most pages a step (0: 20)
        .word table             ; +5 the stream table
        .byte 0, 0, 0, 0        ; +7 .. +10
        .byte IDLEFLAG ? WF_JF_IDLE : 0 ; +11 flags
        .byte 0                 ; +12
        .word package           ; +13
        .word RXBUF             ; +15 the unrolled receiver (0: none)
table   .byte NODES
        .for i := 0, i < NODES, i += 1
        .byte 8 + i, STARTS[2 * i] | ((MAPS >> i) & 1) * WF_DK_MAP, STARTS[2 * i + 1]
        .word PAGES
        .byte (>RING) + i * RLEN, RLEN
        .byte 0, 0, 0
        .word 0
        .endfor
package .binary DISKBIN
        .cerror * > RING, "the host runs into the rings"
        .cerror RING + NODES * RLEN * 256 > WF_SETUP, "the rings run into the setup part"
        .cerror RXBUF != 0 && RXBUF < DEST && (RING + NODES * RLEN * 256 > RXBUF || RXBUF + WF_DK_RXLEN > WF_RESIDENT), "the unrolled receiver overlaps"

        * = WF_SETUP
        .binary SETUPPRG, 2
        * = WF_RESIDENT
        .binary RESPRG, 2
        .cerror * > DEST, "the resident runs into the streams' areas"
