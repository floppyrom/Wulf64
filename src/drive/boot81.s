; src/drive/boot81.s - the 1581's boot receiver: wf_install on a bus of 1581s only writes this
; (M-W, 5 pieces) and starts it (M-E) on every drive, then sends the node core once to all of
; them at speed (src/c64/setup.s bcast81), instead of the core's 1 KB with M-W into one drive after
; the other.
;
; The receiver is invisible on the bus (CLK and DATA released, the ATN acknowledge off), so the
; KERNAL can go on to the next drive, and waits for the go: with ATN released, CLK alone asserted
; for 61 ms, then DATA alone for 61 ms (setup.s bcast81 holds each 75); neither the DOS's nor
; Krill's transfers hold those states that long in that order. Then the image comes in: minus its
; length (a word), its bytes and their eor, a bit on DATA (asserted: 1, low bit first) at each
; change of CLK, the C64 at its own pace; the core starts at COREGO. A wrong eor: the drive resets
; into its DOS.
;
; It is also the park loop (wf_park, src/c64/resident.s): at a part's end the nodes other than
; drive 8 get it into the scratch page and stay in it while Krill's Loader loads the next part
; from drive 8; that part's wf_install finds them waiting (WF_F_PARKED) and writes only drive 8's.

        .cpu "6502"
        .weak
BOOTAT  = $0300
COREAT  = $0900
COREGO  = $0c00
        .endweak
PORT    = $4001                 ; DATA in 1, CLK in 4, ATN in $80 (1: asserted)

        * = BOOTAT
        sei
        lda #0
        sta PORT
        ; ld_wake's mover sends drives 9-11 back here without reloading the receiver.
        ; Start the next image at COREAT with a fresh checksum.
        sta b_sum + 1
        lda #<COREAT
        sta b_dst + 1
        lda #>COREAT
        sta b_dst + 2
b_1     ldx #0                  ; 8192 samples of CLK alone (about 61 ms)
        ldy #$20
-       lda PORT
        and #$85
        cmp #$04
        bne b_1
        dex
        bne -
        dey
        bne -
b_2     ldx #0                  ; then 8192 of DATA alone
        ldy #$20
-       lda PORT
        and #$85
        cmp #$01
        beq +
        and #$04
        bne b_2                 ; (CLK still, DATA with it while the lines change: wait)
        beq b_1
+       dex
        bne -
        dey
        bne -
        jsr b_get               ; (CLK is released now: its first change is the first bit)
        sta b_cnt
        jsr b_get
        sta b_cnt + 1
b_byte  jsr b_get
b_dst   sta COREAT
        eor b_sum + 1
        sta b_sum + 1
        inc b_dst + 1
        bne +
        inc b_dst + 2
+       inc b_cnt
        bne b_byte
        inc b_cnt + 1
        bne b_byte
        jsr b_get
b_sum   cmp #0
        bne +
        jmp COREGO
+       jmp ($fffc)

; b_get: a byte, a bit at each change of CLK
b_get   ldx #8
b_bit   lda PORT
b_last  eor #0                  ; (CLK as last seen)
        and #$04
        beq b_bit
        eor b_last + 1
        sta b_last + 1
        lda PORT                ; (DATA has settled: the C64 set it before CLK)
        lsr
        ror b_val
        dex
        bne b_bit
        lda b_val
        rts

b_val   .byte 0
b_cnt   .word 0
        .cerror * > BOOTAT + 160, "the boot receiver is more than 5 pieces"
        .fill BOOTAT + 160 - *, 0
