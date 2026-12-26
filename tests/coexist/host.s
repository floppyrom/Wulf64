; tests/coexist/host.s - Krill's loader on drive 8 with cluster drives parked on 9-11.
;
; 1. KERNAL M-W puts the park code ($0500-$06FF) into drives 9, 10, 11 and M-E starts it
; 2. Krill's loader installs on drive 8
; 3. loadraw "data1" ($3000), optionally two swapdrvcod/restoreldr cycles of drive 8,
;    then loadraw "data2" ($5000)
; Only the KERNAL and Krill's code touch the bus. Results at $C000 for the harness.
;
; Flags (64tass -D): NOUPLOAD=1 leaves 9-11 in DOS (Krill parks them itself),
; SWAP=1 adds the swap cycles, PARKBIN="file" picks the park code binary.

        .weak
NOUPLOAD = 0
SWAP    = 0
        .endweak

FA      = $ba
install = $1000
loadraw = $ca00
swapdrvcod = $c400
restoreldr = $c487
JIFFY   = $a2
RES     = $c000         ; +0 done $aa, +1/2/3 install C/A/X, +4/5 load1 C/A, +6/7 load2 C/A,
                        ; +8/9/10 upload STATUS per drive, +$10 + 8*cycle: swap results and jiffies

        * = $0801
        .word +, 2026
        .null $9e, format("%d", start)
+       .word 0

start   jsr krill_pick          ; the resident part for PAL or NTSC (src/c64/krill.inc)
        ldx #0
-       lda plugin,x
        sta swapdrvcod,x
        lda plugin + $100,x
        sta swapdrvcod + $100,x
        lda plugin + $200,x
        sta swapdrvcod + $200,x
        inx
        bne -
        lda #0
        ldx #$1f
-       sta RES,x
        dex
        bpl -

.if NOUPLOAD == 0
        lda #9
        sta up_dev
-       lda #<park
        sta up_src
        lda #>park
        sta up_src + 1
        lda #<$0500
        sta up_dst
        lda #>$0500
        sta up_dst + 1
        lda #16
        sta up_n
        jsr up_write
        ldx up_dev
        sta RES + 8 - 9,x
        lda #<$0500
        ldx #>$0500
        jsr up_exec
        inc up_dev
        lda up_dev
        cmp #12
        bne -
.endif

        lda #8
        sta FA
        jsr install
        php
        sta RES + 2
        stx RES + 3
        pla
        and #1
        sta RES + 1
        bne fin                 ; install failed: stop here

        ldx #<name1
        ldy #>name1
        jsr loadraw
        php
        sta RES + 5
        pla
        and #1
        sta RES + 4

.if SWAP
        lda #0
        sta cycle
swaploop
        jsr resoff
        lda JIFFY
        sta RES + $10 + 0,y
        ldx #<swapparams
        ldy #>swapparams
        jsr swapdrvcod
        php
        pha
        jsr resoff
        pla
        sta RES + $10 + 2,y
        pla
        and #1
        sta RES + $10 + 1,y
        lda JIFFY
        sta RES + $10 + 3,y
-       bit $dd00               ; the custom code holds DATA while busy
        bpl -
        lda JIFFY
        sta RES + $10 + 4,y
        jsr restoreldr
        jsr resoff
        lda JIFFY
        sta RES + $10 + 5,y
        inc cycle
        lda cycle
        cmp #2
        bne swaploop
.endif

        ldx #<name2
        ldy #>name2
        jsr loadraw
        php
        sta RES + 7
        pla
        and #1
        sta RES + 6

fin     lda #$aa
        sta RES
-       inc $d020
        jmp -

resoff  lda cycle               ; y = 8 * cycle
        asl
        asl
        asl
        tay
        rts

cycle   .byte 0
name1   .null "data1"
name2   .null "data2"
swapparams
        .word $7000             ; buffer for the loader's drive code
        .word $0200             ; entry
        .word $0200             ; to
        .word cd8_end - cd8     ; length
        .word cd8               ; from

        .include "kernal_upload.s"

        * = install
        .binary "../../third_party/krill_loader/install-c64.prg", 2

        .align 256
park    .binary PARKBIN
        .include "../../src/c64/krill.inc"
plugin  .binary "../../third_party/krill_loader/customdrivecode-c64.prg", 2
        .fill 3 * 256 - (* - plugin), 0
cd8     .binary CD8BIN
cd8_end
        .cerror * > $3000, "test program runs into the load area"
