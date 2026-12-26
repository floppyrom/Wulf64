; tests/adapt/host.s - the adapters in free mode with variable-length runs (tests/adapt/ak.s):
; FRAMES frames of WF_CHARCOL into two screens by turns (wf_dest), each copied to LOGC, then FRAMES
; frames of WF_RUNS into DESTR (cleared first), each copied to LOGR, then FRAMES frames of a
; fixed-length WF_LINEAR job into DESTL, each copied to LOGL. BIG = 1: the 1581 free mode core with
; a kernel in the big window (WF_KS_BIG81; the kernel set from KSETINC), and a lockstep job must
; be refused (WF_ERR_STATE) after it. Then FRAMES two-job frames (WF_LINEAR and WF_CHARCOL)
; with attempts to change both jobs while busy, and
; FRAMES more served only by wf_poll from a timer interrupt while the main program spins.
; Results at $C000: +0 done $aa ($ee: error), +7 phase, +8 nodes, +9 an error code, +10 the
; timer interrupts of the wf_poll phase (word).

        .cpu "6502"
        .include "wulf64.inc"

        .weak
FRAMES  = 3
BIG     = 0
        .endweak

RES     = $c000
SCR0    = $4000
SCR1    = $4400
DESTR   = $4800                 ; 800 bytes
LOGC    = $5000                 ; 1000 bytes per frame (below the setup part)
LOGR    = $c100                 ; 800 bytes per frame
UNITSR  = 40
DESTL   = $4c00                 ; 400 bytes
LOGL    = $cb00                 ; 400 bytes per frame
LOGTWO    = $5c00                 ; 400 bytes: the two-job frames' last WF_LINEAR
UNITSL  = 200

ps      = $02                   ; 2 (WF_ZP is $f8-$ff)
pd      = $04                   ; 2

        * = $0801
        .word +, 2026
        .null $9e, format("%d", start)
+       .word 0

start   lda #$36                ; BASIC out: the resident part with every feature reaches past $a000
        sta $01
        lda #0
        ldx #31
-       sta RES,x
        dex
        bpl -
        jsr wf_detect
        jsr wf_install
        bcc +
        jmp fail
+       sta RES + 8
        sei
        lda #$7f
        sta $dd0d
        sta $dc0d
        lda $dc0d
        lda #WF_D8_ALONE
        jsr wf_wake
        ldx #<kset
        ldy #>kset
        jsr wf_kernel
        bcc +
        jmp fail
+       lda #1
        sta RES + 7
        .if BIG
        ldx #<jobs              ; a lockstep job on the free mode core: refused
        ldy #>jobs
        jsr wf_job
        bcc +
        cmp #WF_ERR_STATE
        beq ++
+       lda #$f0
        jmp fail
+
        .endif
        ldx #<jobc
        ldy #>jobc
        jsr wf_job
        bcc +
        jmp fail
+       lda #2
        sta RES + 7
        lda #1
        sta frame
cloop   lda frame               ; odd frames into SCR0, even ones into SCR1
        lsr
        ldx #<SCR1
        ldy #>SCR1
        bcc +
        ldx #<SCR0
        ldy #>SCR0
+       stx ps
        sty ps + 1
        jsr wf_dest
        bcc +
        jmp fail
+       jsr run1
        lda frame               ; the screen to LOGC + 1000 (f - 1)
        sec
        sbc #1
        ldx #<LOGC
        ldy #>LOGC
        jsr logp
        ldx #<1000
        ldy #>1000
        jsr copy
        inc frame
        lda frame
        cmp #FRAMES + 1
        bne cloop

        ldx #0                  ; WF_RUNS: DESTR cleared
        txa
-       sta DESTR,x
        sta DESTR + $100,x
        sta DESTR + $200,x
        sta DESTR + $300,x
        inx
        bne -
        ldx #<jobr
        ldy #>jobr
        jsr wf_job
        bcc +
        jmp fail
+       lda #3
        sta RES + 7
        lda #1
        sta frame
rloop   jsr run1
        lda #<DESTR
        sta ps
        lda #>DESTR
        sta ps + 1
        lda frame
        sec
        sbc #1
        ldx #<LOGR
        ldy #>LOGR
        jsr logpr
        ldx #<800
        ldy #>800
        jsr copy
        inc frame
        lda frame
        cmp #FRAMES + 1
        bne rloop
        ldx #<jobl              ; WF_LINEAR, fixed length
        ldy #>jobl
        jsr wf_job
        bcc +
        jmp fail
+       lda #4
        sta RES + 7
        lda #1
        sta frame
lloop   jsr run1
        lda #<DESTL
        sta ps
        lda #>DESTL
        sta ps + 1
        lda frame
        sec
        sbc #1
        ldx #<LOGL
        ldy #>LOGL
        jsr logpl
        ldx #<400
        ldy #>400
        jsr copy
        inc frame
        lda frame
        cmp #FRAMES + 1
        bne lloop
        lda #5
        sta RES + 7
        ldx #<jobl              ; two jobs per frame: WF_LINEAR (frame f), then WF_CHARCOL into
        ldy #>jobl              ; SCR0 (frame f + 100)
        jsr wf_job
        bcc +
        jmp fail
+       ldx #<jobc
        ldy #>jobc
        jsr wf_job2
        bcc +
        jmp fail
+       lda #6
        sta RES + 7
        lda #1
        sta frame
dloop   lda frame
        sta fblock2
        clc
        adc #100
        sta fblock2 + 2
        ldx #<fblock2
        ldy #>fblock2
        jsr wf_frame
        bcc +
        jmp fail
+       ldx #<jobr              ; both original jobs must still finish after these refusals
        ldy #>jobr
        jsr wf_job
        bcc busy_error
        cmp #WF_ERR_STATE
        bne busy_error
        ldx #<jobr
        ldy #>jobr
        jsr wf_job2
        bcc busy_error
        cmp #WF_ERR_STATE
        beq +
busy_error jmp fail
+       jsr wf_wait
        lda wf_jdone
        cmp #3
        beq +
        lda #$f1
        jmp fail
+       inc frame
        lda frame
        cmp #FRAMES + 1
        bne dloop
        ldx #<DESTL             ; phase 6's last WF_LINEAR to LOGTWO
        ldy #>DESTL
        stx ps
        sty ps + 1
        ldx #<LOGTWO
        ldy #>LOGTWO
        stx pd
        sty pd + 1
        ldx #<400
        ldy #>400
        jsr copy
        lda #7                  ; the same two jobs, served only by wf_poll from a CIA 1 timer
        sta RES + 7             ; interrupt; the second into SCR1, frames f + 50 and f + 110 (ak.s:
                                ; below 114)
        ldx #<SCR1
        ldy #>SCR1
        jsr wf_dest2
        bcc +
        jmp fail
+       lda #<pirq
        sta $0314
        lda #>pirq
        sta $0315
        lda #<2500
        sta $dc04
        lda #>2500
        sta $dc05
        lda #3
        sta wf_pollcen
        lda #$81                ; timer A interrupts
        sta $dc0d
        lda #$11
        sta $dc0e
        lda #1
        sta frame
        cli
ploop   lda frame
        clc
        adc #50
        sta fblock2
        adc #60
        sta fblock2 + 2
        ldx #<fblock2
        ldy #>fblock2
        jsr wf_frame
        bcc +
        jmp fail
+       lda #0                  ; spin without wf_service, a count in zero page and in memory
        sta ps
        sta ps + 1
        sta spin
        sta spin + 1
-       inc ps
        bne +
        inc ps + 1
+       inc spin
        bne +
        inc spin + 1
+       lda wf_jdone
        cmp #3
        bne -
        lda ps                  ; the interrupt left the main program's zero page alone
        cmp spin
        bne pbad
        lda ps + 1
        cmp spin + 1
        bne pbad
        jsr wf_wait
        inc frame
        lda frame
        cmp #FRAMES + 1
        bne ploop
        sei
        lda #$7f
        sta $dc0d
        lda $dc0d
        lda npoll
        sta RES + 10
        lda npoll + 1
        sta RES + 11
        lda #8
        sta RES + 7
        jsr wf_uninstall
        lda #$aa
        sta RES
-       jmp -

pbad    lda #$f2
fail    sta RES + 9
        lda #$ee
        sta RES
-       jmp -

; the timer interrupt (through the KERNAL's $0314): one wf_poll with interrupts enabled
pirq    lda $dc0d
        inc npoll
        bne +
        inc npoll + 1
+       cli
        jsr wf_poll
        jmp $ea81               ; Y, X, A, rti

run1    lda frame
        sta fblock
        ldx #<fblock
        ldy #>fblock
        jsr wf_frame
        bcc +
        pla
        pla
        jmp fail
+       jmp wf_wait

; pd = X/Y + A * 1000 (logp) or A * 800 (logpr)
logp    stx pd
        sty pd + 1
        tax
        beq +
-       clc
        lda pd
        adc #<1000
        sta pd
        lda pd + 1
        adc #>1000
        sta pd + 1
        dex
        bne -
+       rts
logpr   stx pd
        sty pd + 1
        tax
        beq +
-       clc
        lda pd
        adc #<800
        sta pd
        lda pd + 1
        adc #>800
        sta pd + 1
        dex
        bne -
+       rts

logpl   stx pd
        sty pd + 1
        tax
        beq +
-       clc
        lda pd
        adc #<400
        sta pd
        lda pd + 1
        adc #>400
        sta pd + 1
        dex
        bne -
+       rts

; copy X/Y bytes from (ps) to (pd)
copy    stx cn
        sty cn + 1
        ldy #0
-       lda cn
        ora cn + 1
        beq cp_end
        lda (ps),y
        sta (pd),y
        inc ps
        bne +
        inc ps + 1
+       inc pd
        bne +
        inc pd + 1
+       lda cn
        bne +
        dec cn + 1
+       dec cn
        jmp -
cp_end  rts

frame   .byte 0
spin    .word 0
npoll   .word 0
cn      .word 0
fblock  .word 0
fblock2 .word 0, 0              ; two jobs: the first's frame number, then the second's
fill    .byte $c0 + range(25)   ; WF_CHARCOL's fill codes, one per row
jobc    .byte 40, 25, 0, WF_FREE, WF_CHARCOL
        .word SCR0
        .byte 40, 0, WF_DYNAMIC, 0, WF_JF_VARLEN, 0
        .word fpackage
        .word fill
jobr    .byte UNITSR, 14, 0, WF_FREE, WF_RUNS   ; a unit: at most 2 records of 3 + 4 bytes
        .word DESTR
        .byte 0, 0, WF_DYNAMIC, 0, WF_JF_VARLEN, 0
        .word fpackage
        .word 0
jobl    .byte UNITSL, 2, 0, WF_FREE, WF_LINEAR
        .word DESTL
        .byte 0, 0, WF_DYNAMIC, 0, 0, 0
        .word fpackage
        .word 0
        .if BIG
jobs    .byte UNITSL, 2, 0, WF_LOCKSTEP, WF_LINEAR
        .word DESTL
        .byte 0, 0, WF_INTERLEAVED, 0, 0, 0
        .word 0
        .word 0
        .include KSETINC        ; kset: WF_KS_BIG81, fpackage, a record per region
        .else
kset    .byte 2
        .byte 1 << WF_1541 | 1 << WF_1570 | 1 << WF_1571
        .word kern41, kern41_end - kern41
        .byte 1 << WF_1581
        .word kern81, kern81_end - kern81
kern41  .binary KERN41BIN
kern41_end
kern81  .binary KERN81BIN
kern81_end
        .endif
fpackage .binary FREEPKG
        .cerror * > SCR0, "host program runs into the screens"

        * = WF_SETUP
        .binary SETUPPRG, 2
        * = WF_RESIDENT
        .binary RESPRG, 2
