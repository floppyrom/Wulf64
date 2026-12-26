; tests/loader/host.s - the framework's loader (src/drive/ldr81.s, src/c64/ldr.s) in x64sc:
; wf_detect, wf_install, wf_wake, then wf_park with drive 8's program; two loads from the raw
; tracks (run.py fills them), timed; then ld_park. IRQ = 1: a raster interrupt with a tune's load
; (two calls a frame of about 3,000 cycles) runs throughout.
;
; RES ($c000): +0 $aa done ($ee: install or stream failed), +3..+6 the first load's cycles (CIA 1
; timers A/B counted down from $ffffffff), +7 phase

        .weak
WF_RESIDENT = $6000
WF_SETUP = $5000
DISKONLY = 0                    ; 1: park in the middle of a disk stream from drive 8
IRQ     = 0
BOOT    = 0                     ; 1: no cluster: the loader started from drive 8's DOS (ld_boot,
                                ; src/c64/ldboot.s), drives 9-11 parked first (M-W, M-E)
WAKE    = 0                     ; 1: after ld_park ld_wake, a load again (rq4), then ld_dos
PASSBY  = 0                     ; 1: ld_wake's go and image to drives 9-11 (parked) while drive 8
                                ; keeps the loader (it waits for ATN between commands), the loads on
HOOK    = 0                     ; 1: wf_bghook and ld_hook (LDR_HOOK) count their calls at RES + 16
                                ; and + 18, and change A, X and Y
T1      = 61                    ; the first request: track, sector, bytes, destination
S1      = 0
N1      = 12000
D1      = $1000
T2      = 63
S2      = 17
N2      = 9000
D2      = $8000
T3      = 70                    ; a TSCrunch file packed in place (run.py), loaded where it says,
                                ; then
N3      = 0                     ; unpacked (ld_unpack)
A3      = $4000
        .endweak
        .include "wulf64.inc"
RES     = $c000
LDR_AT  = $ca00

        * = $0801
        .word +, 2026
        .null $9e, format("%d", start)
+       .word 0

start   lda #0
        ldx #31
-       sta RES,x
        dex
        bpl -
        .if BOOT
        jmp bootst
        .endif
        .if HOOK
        lda #<hkdc
        sta wf_bghook
        lda #>hkdc
        sta wf_bghook + 1
        lda #<hkld
        sta LDR_AT + 12
        lda #>hkld
        sta LDR_AT + 13
        .endif
        jsr wf_detect
        jsr wf_install
        bcc +
        lda #$ee
        sta RES
-       jmp -
+       lda #1
        sta RES + 7
        .if IRQ
        sei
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
        cli
        .endif
        lda #WF_T_EOR
        sta wf_timing
        lda #WF_D8_ALONE
        jsr wf_wake
        .if DISKONLY
        ldx #<job
        ldy #>job
        jsr wf_job
        bcs stream_fail
        ldx #<frame
        ldy #>frame
        jsr wf_frame
        bcs stream_fail
-       jsr wf_service
        bcs stream_fail
        lda record + WF_DK_WRITE
        beq -
        cmp #2                  ; the ring is full. Drive 8 is now reading track 62
        beq +
stream_fail
        lda #$ee
        sta RES
-       jmp -
+
        .endif
        ldx #<desc
        ldy #>desc
        jsr wf_park
tstart0
        lda #2
        sta RES + 7
        ldx #<rq0               ; (a sector first, as tests/krill/krill.s: the drive set up,
        ldy #>rq0               ; its motor running)
        jsr LDR_AT
        lda #$7f                ; CIA 1 timers A and B: a 32-bit count of cycles
        sta $dc0d
        lda #$ff
        sta $dc04
        sta $dc05
        sta $dc06
        sta $dc07
        lda #$51
        sta $dc0f
        lda #$11
        sta $dc0e
        ldx #<rq1
        ldy #>rq1
        jsr LDR_AT
        lda #0
        sta $dc0e
        sta $dc0f
        ldx #3
-       lda $dc04,x
        sta RES + 3,x
        dex
        bpl -
        lda #3
        sta RES + 7
        ldx #<rq2
        ldy #>rq2
        jsr LDR_AT
        .if PASSBY
        lda #8
        sta RES + 7
        ldx #<passdesc          ; (drives 9-11 take it and go back into the receiver; drive 8, in
        ldy #>passdesc          ; the loader, must let it pass)
        jsr LDR_AT + 12
        .endif
        lda #4
        sta RES + 7
        ldx #<rq3               ; (loaded and unpacked at once: ld_lunp)
        ldy #>rq3
        jsr LDR_AT + 9
        lda #5
        sta RES + 7
        jsr LDR_AT + 3
        .if WAKE
        ldx #<desc
        ldy #>desc
        jsr LDR_AT + 12
        lda #6
        sta RES + 7
        ldx #<rq4
        ldy #>rq4
        jsr LDR_AT
        lda #7
        sta RES + 7
        jsr LDR_AT + 15
        .endif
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
        jmp $ea81
        .endif

        .if BOOT
bootst  lda #1
        sta RES + 7
        lda #9                  ; drives 9-11: the boot receiver
        sta lb_dev
-       lda #<b81
        sta lb_src
        lda #>b81
        sta lb_src + 1
        lda #<(b81_end - b81)
        sta lb_left
        lda #>(b81_end - b81)
        sta lb_left + 1
        lda #>$0300
        jsr ld_mw
        lda #>$0300
        jsr ld_me
        inc lb_dev
        lda lb_dev
        cmp #12
        bne -
        ldx #<desc
        ldy #>desc
        jsr ld_boot
        jmp tstart0
        .include "ldboot.s"
b81     .binary BOOT81BIN
b81_end
        .endif
        .if HOOK
hkdc    inc RES + 16
        bne +
        inc RES + 17
+       jmp hkclob
hkld    inc RES + 18
        bne hkclob
        inc RES + 19
hkclob  lda #$5a
        ldx #$a5
        ldy #$c3
        rts
        .endif

desc    .word ldr81, ldr81_end - ldr81
rq0     .byte 80, 0
        .word 256, $c100
rq1     .byte T1, S1
        .word N1, D1
rq2     .byte T2, S2
        .word N2, D2
rq3     .byte T3, 0
        .word N3, A3
rq4     .byte T2, S2
        .word 4000, $b000
ldr81   .binary LDR81BIN
ldr81_end
        .if PASSBY && WAKE
        ; Mark the first image so the second must overwrite it with zero padding.
        .byte $a5
passdesc .word ldr81, ldr81_end - ldr81 + 1
        .cerror ldr81_end - ldr81 >= 1024, "no room for the first image's marker"
        .else
passdesc = desc
        .endif
        .if DISKONLY
frame   .word 0
job     .byte 0, 0, 0, WF_DISK, 0
        .word streams
        .fill 6, 0
        .word package, 0
streams .byte 1                 ; drives 9-11 have no streams but must take the boot receiver
record  .byte 8, 61, 38
        .word 3
        .byte $c4, 3
        .fill 5, 0
package .binary DISKBIN
        .endif
        .cerror * > $5000, "the host runs into the framework"

        * = WF_SETUP
        .binary SETUPPRG, 2
        * = WF_RESIDENT
        .binary RESPRG, 2
        * = LDR_AT
        .binary LDRPRG, 2
