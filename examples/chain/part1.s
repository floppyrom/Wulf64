; part1.s - the first part of the chain example, and its exit: four 1581s draw hello's pattern for
; a while, then the part parks drives 9-11, hands drive 8 the framework's loader, loads and unpacks
; the second part (examples/fractal, built with CHAIN = 1) from raw sectors, parks drive 8 too and
; jumps to it. The second part takes all four drives back with wf_adopt: no DOS, no M-W uploads.
;
; Memory in the exit: the loader's C64 side at LDR_AT ($CA00) and this part's last steps (exit
; below, at EXITAT) are copied above $C800, where the second part does not load; everything from
; $0801 to $BFFF may be overwritten while it loads.
;
; For tests (run.py) a record at PRES ($C100): +0 $aa when the second part has been started, +1 the
; error code, +2 nodes, +3/+4 frames, +8..+10 the jiffy clock when wf_park was called, +15 $5a once
; the part has started.

        .include "wulf64.inc"

        .weak
FRAMES  = 100                   ; frames of hello before the switch (0: until a key)
        .endweak

PRES    = $c100
SCREEN  = $0400
COLRAM  = $d800
GETIN   = $ffe4
LDR_AT  = $ca00                 ; (src/c64/ldr.s's default)
EXITAT    = $c900

        * = $0801
        .word +, 2026
        .null $9e, format("%d", start)
+       .word 0

start   lda #0
        ldx #15
-       sta PRES,x
        dex
        bpl -
        lda #$5a                ; (the record is valid)
        sta PRES + 15
        lda #1
        sta $cc
        ldx #0                  ; hello's shades and colours (examples/hello/hello.s colours)
-       lda SHADES,x
        sta $3800 + $40 * 8,x
        inx
        cpx #128
        bne -
        ldx #0
-       lda #$40
        sta SCREEN,x
        sta SCREEN + $100,x
        sta SCREEN + $200,x
        sta SCREEN + $2e8,x
        lda #8 | 7
        sta COLRAM,x
        sta COLRAM + $100,x
        sta COLRAM + $200,x
        sta COLRAM + $2e8,x
        inx
        bne -
        lda #0
        sta $d020
        sta $d021
        lda #4
        sta $d022
        lda #10
        sta $d023
        lda #$18
        sta $d016
        lda #$1e
        sta $d018

        jsr wf_detect
        jsr wf_install
        bcc +
        jmp fail
+
        sta PRES + 2
        lda #WF_D8_ALONE
        jsr wf_wake
        ldx #<kset
        ldy #>kset
        jsr wf_kernel
        bcs error
        ldx #<job
        ldy #>job
        jsr wf_job
        bcs error

frame   ldx #<fblock            ; hello's frames
        ldy #>fblock
        jsr wf_frame
        bcs error
-       jsr wf_service
        bcc -
        inc PRES + 3
        bne +
        inc PRES + 4
+       inc fblock
        bne +
        inc fblock + 1
+       .if FRAMES
        lda PRES + 3
        cmp #<FRAMES
        bne +
        lda PRES + 4
        cmp #>FRAMES
        beq switch
+
        .endif
        jsr GETIN
        beq frame

switch  ldx #0                  ; the loader's C64 side and the exit above $C800
-       lda ldrc64,x
        sta LDR_AT,x
        lda ldrc64 + $100,x
        sta LDR_AT + $100,x
        lda ldrc64 + $200,x
        sta LDR_AT + $200,x
        lda ldrc64 + $300,x
        sta LDR_AT + $300,x
        lda exitc,x
        sta EXITAT,x
        inx
        bne -
        lda $a2                 ; the jiffy clock: the switch starts
        sta PRES + 8
        lda $a1
        sta PRES + 9
        lda $a0
        sta PRES + 10
        ldx #<desc              ; drives 9-11 into the boot receiver, drive 8 runs the loader
        ldy #>desc
        jsr wf_park
        jmp exit

error   jsr fail
        jmp wf_uninstall
fail    sta PRES + 1
        lda #2
        sta $d020
        lda #0
        sta $cc
        rts

; hello's kernel set and job (examples/hello/hello.s explains them)
kset    .byte 2
        .byte 1 << WF_1541 | 1 << WF_1570 | 1 << WF_1571
        .word k41, k41_end - k41
        .byte 1 << WF_1581
        .word k81, k81_end - k81
job     .byte 40, 25, 0, WF_LOCKSTEP, WF_COLUMNS
        .word SCREEN
        .byte 40, 0, WF_RANGES, 0, 0, 0
        .word 0
fblock  .word 0

desc    .word ldr81, ldr81_end - ldr81  ; wf_park: drive 8's program

; the exit, run at EXITAT: load and unpack the second part, park drive 8, start the part
exitc
        .logical EXITAT
exit    ldx #<rq
        ldy #>rq
        jsr LDR_AT + 9          ; ld_lunp: loaded and unpacked at once
        jsr LDR_AT + 3          ; ld_park: drive 8 into the boot receiver too
        lda #WF_PARKMARK8       ; for wf_adopt: all four drives wait
        sta WF_PARKFLAG
        lda #$aa
        sta PRES
        jmp P2START
rq      .byte P2TRACK, 0        ; the request: track, sector, length, where (build.py)
        .word P2LEN, P2AT
        .here
        .cerror * - exitc > 256, "the exit is longer than a page"

k41     .binary K41BIN
k41_end
k81     .binary K81BIN
k81_end
SHADES  .binary SHADESBIN       ; examples/hello/build.py shades
ldr81   .binary LDR81BIN        ; src/drive/ldr81.s
ldr81_end
ldrc64  .binary LDRPRG, 2       ; src/c64/ldr.s, built for LDR_AT
        .fill 1024 - (* - ldrc64), 0
        .cerror * > WF_SETUP, "the part runs into the setup part"

        * = WF_SETUP
        .binary SETUPPRG, 2
        * = WF_RESIDENT
        .binary RESPRG, 2
