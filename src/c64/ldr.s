; ldr.s - the C64 side of the framework's loader (src/drive/ldr81.s on a 1581 at drive 8, which
; wf_park started with X/Y; on the 1541 family Krill's loader is faster: docs/loader.md): small
; and on its own, so that a part's exit can copy it where the next part does not load (LDR_AT) and
; load over everything else. The interrupts may stay on throughout:
; the drive waits for each of the C64's edges (ld_req's wait for the drive to take a request is
; timed: the interrupts are off there for its 360 cycles or so).
;
;   LDR_AT + 0  ld_load: X/Y = request: track, sector (logical: 1-80, 0-39), length (word),
;               destination (word). The bytes from that sector on, in logical order.
;   LDR_AT + 3  ld_park: drive 8 into the boot receiver (as wf_park leaves drives 9-11).
;   LDR_AT + 6  ld_unpack: X/Y = a TSCrunch file packed in place (tscrunch -i), loaded where its
;               load address says: unpacked to its destination (the interrupts on).
;   LDR_AT + 9  ld_lunp: X/Y = a request for such a file: loaded and unpacked at once.
;   With LDR_WAKE = 1 (about 150 bytes more):
;   LDR_AT + 12 ld_wake: X/Y = wf_park's descriptor for src/drive/ldr81.s (its address, its length):
;               a 1581 drive 8 parked in the boot receiver (ld_park) runs the loader again (about
;               0.5 s).
;   LDR_AT + 15 ld_dos: drive 8 back to its DOS: ATN is released at the end and the drive resets
;               (the DOS answers after about 1.5 s on a 1581).
;   With LDR_HOOK = 1 (11 bytes more; not with LDR_WAKE):
;   LDR_AT + 12 ld_hook: a word, a routine called before each block and each page the unpacker
;               takes (some 25 ms apart at most): a part's own work while it loads, a screen kept
;               going. It may change A, X and Y; it must leave the bus and LDR_ZP alone. Its
;               default: an rts.
;
; The bus as the framework leaves it: $DD00 bits 3-5 at 0, the lines through $DD02. The send and
; the receive are xfer.s's x_send (2 MHz nodes) and x_block (Krill's RECEIVE;
; for a 1581 whole blocks with the eor loop instead, 64 cycles a byte against 72).

        .cpu "6502i"
        .weak
LDR_AT  = $ca00
LDR_ZP  = $e0                   ; 12 bytes (not the tunes' $f8-$ff)
LDR_MINI = 0                    ; 1: ld_load, ld_park, ld_dos only (LDR_AT + 0, 3, 6), under 256
                                ; bytes
LDR_WAKE = 0                    ; 1: ld_wake and ld_dos
LDR_HOOK = 0                    ; 1: ld_hook (LDR_AT + 12)
        .endweak
CIA2_PRA     = $dd00
CIA2_DDRA    = $dd02
SER_ATN_OUT  = $08
SER_CLK_OUT  = $10
SER_DATA_OUT = $20
CLOCK_ATN_HI = $37              ; ATN asserted, CLK and DATA released
CLOCK_ATN_LO = $3f              ; all released
x_atnhi = LDR_ZP
rq      = LDR_ZP + 1            ; word: the request
eptr    = LDR_ZP + 10           ; word: the eor loop's store pointer (destination - $37)

        * = LDR_AT
        jmp ld_load
        .if LDR_MINI
        jmp ld_dos
req                             ; (LDR_MINI: the request here, LDR_AT + 6: ld_load takes it)
track   .byte 0
sector  .byte 0
len     .word 0
dst     .word 0
        .else
        jmp ld_park
        jmp ld_unpack
        jmp ld_lunp
        .endif
        .if LDR_HOOK
        .cerror LDR_WAKE || LDR_MINI, "LDR_HOOK: not with LDR_WAKE or LDR_MINI"
        .cerror (<*) == $ff, "ld_hook on a page's last byte: JMP ($xxff). Move LDR_AT"
ld_hook .word ld_hrts           ; +12
ld_hk   jmp (ld_hook)
ld_hrts rts
        .endif
        .if LDR_WAKE && !LDR_MINI
        jmp ld_wake
        jmp ld_dos
        .endif

        .if LDR_WAKE || LDR_MINI
; ld_dos: 'D', then ATN released
ld_dos  jsr ready
        lda #'D'
        jsr send
        .if !LDR_MINI
        ldx #0
-       dex
        bne -
        .endif
        lda #CLOCK_ATN_LO
        sta CIA2_DDRA
        clc
        rts
        .endif

        .if LDR_WAKE && !LDR_MINI
; ld_wake: the go to the boot receiver (src/drive/boot81.s: CLK alone for 75 ms, DATA alone for
; 75 ms, released), then minus the image's length, the image and its eor (a bit on DATA at each
; change of CLK): the loader's program at $0900-$0bff (zeros after it), then at $0c00 (the
; receiver's entry) a mover: $0900-$0bff to $0300, then into it (drives 9-11 parked in the same
; receiver go back into it)
ld_wake
        stx rq
        sty rq + 1
        ldy #0
        lda (rq),y
        sta wk_src
        iny
        lda (rq),y
        sta wk_src + 1
        iny
        lda (rq),y
        sta wk_n
        iny
        lda (rq),y
        sta wk_n + 1
        lda #$2f
        jsr wk_hold
        lda #$1f
        jsr wk_hold
        lda #CLOCK_ATN_LO
        sta CIA2_DDRA
        sta wk_clk
        ldy #20
        jsr wk_ms
        lda #<-WK_LEN
        jsr wk_byte
        lda #>-WK_LEN
        jsr wk_byte
        lda #0
        sta wk_sum
        sta wk_i
        sta wk_i + 1
wk_lp   lda wk_i + 1            ; byte i: the program's (768, then 256), the mover in between
        cmp #3                  ; ($0c00: 64 bytes)
        bne wk_pr
        lda wk_i
        cmp #64
        bcs wk_pr
        tax
        lda wk_mv,x             ; (past wk_mvn anything)
        jmp wk_out
wk_pr   lda wk_n                ; past the program's end 0
        ora wk_n + 1
        beq wk_out
        lda wk_n
        bne +
        dec wk_n + 1
+       dec wk_n
        ldy #0
        lda (wk_src),y
        inc wk_src
        bne wk_out
        inc wk_src + 1
wk_out  pha
        eor wk_sum
        sta wk_sum
        pla
        jsr wk_byte
        inc wk_i
        bne +
        inc wk_i + 1
+       lda wk_i
        cmp #<WK_LEN
        bne wk_lp
        lda wk_i + 1
        cmp #>WK_LEN
        bne wk_lp
        lda wk_sum
        jsr wk_byte
        lda #CLOCK_ATN_LO
        sta CIA2_DDRA
        ldy #10                 ; (the mover copies for about 5 ms, the lines released: a command
        jsr wk_ms               ; then would go nowhere)
        clc
        rts
wk_hold sta CIA2_DDRA
        ldy #75
wk_ms   ldx #197                ; Y milliseconds (more with interrupts: the receiver counts 61)
-       dex
        bne -
        dey
        bne wk_ms
        rts
wk_byte sta wk_val
        ldy #8
-       lsr wk_val
        lda wk_clk              ; (CLK as it is, DATA released)
        bcc +
        and #$df                ; a 1: DATA asserted
+       sta CIA2_DDRA           ; DATA first
        nop
        nop
        nop
        eor #$10
        sta CIA2_DDRA           ; then CLK changes
        ora #$20
        sta wk_clk
        dey
        bne -
        ldx #12                 ; (the receiver stores the byte)
-       dex
        bne -
        rts
wk_mv   .logical $0c00          ; the mover, in the drive
        lda $4000               ; (device number: bits 3-4) not drive 8: back into the receiver
        and #$18
        beq +
        jmp $0300
+       ldx #0
-       lda $0900,x
        sta $0300,x
        lda $0a00,x
        sta $0400,x
        lda $0b00,x
        sta $0500,x
        lda $0c40,x
        sta $0600,x
        inx
        bne -
        jmp $0300
        .endlogical
wk_mvn  = * - wk_mv
        .cerror wk_mvn > 64, "the mover is past its 64 bytes"
WK_LEN  = 768 + 64 + 256        ; $0900-$0bff, the mover at $0c00, $0c40-$0d3f: the program's
                                ; $0300-$06ff
wk_src  = eptr                  ; (word)
wk_n    .word 0
wk_i    .word 0
wk_sum  .byte 0
wk_val  .byte 0
wk_clk  .byte 0
        .endif

        .if !LDR_MINI
; ld_lunp: X/Y = a request for a file packed in place (its destination: where its load address
; says). Loaded and unpacked at once: the unpacker takes the blocks the drive has ready at each
; page of its input, and waits only when the next page has not come yet, so it unpacks while
; the drive reads the next side (the in-place packing keeps its output below its input)
ld_lunp jsr ld_req
        lda dst
        sta ustart
        ldx dst + 1
        stx ustart + 1
        inx
        txa
        jsr pump                ; (the header and the first page)
        lda #$80
        sta stream
        ldx ustart
        ldy ustart + 1
        jsr ld_unpack
        lda #0
        sta stream
        jmp ld_rest             ; (the rest, if the unpacking ended before it)

; pump: until page A is in (the frontier past it) or all is: then the blocks the drive has ready
pump    sta pneed
pm_lp
        lda len
        ora len + 1
        beq pm_out
        lda pneed
        cmp dst + 1
        bcs pm_blk              ; the frontier at or below page A: needed
        bit CIA2_PRA            ; a block ready (DATA released)? else the drive is reading
        bpl pm_out
pm_blk  jsr blk
        jmp pm_lp
pm_out  rts

; the unpacker's next input page (its three places): the page after it must be in
tsinc   php
        pha
        txa
        pha
        tya
        pha
        .if LDR_HOOK
        jsr ld_hk
        .endif
        inc tsget + 1
        bit stream
        bpl +
        ldx tsget + 1
        inx
        txa
        jsr pump
+       pla
        tay
        pla
        tax
        pla
        plp
        rts

        .endif

ld_load jsr ld_req
        .if LDR_MINI
ld_rest lda len                 ; (the block's code below, back here after each)
        ora len + 1
        bne blk
        rts
        .else
ld_rest
-
        lda len
        ora len + 1
        beq +
        jsr blk
        jmp -
+       rts
        .endif

; the request at X/Y to the drive; ready for the first block
        .if LDR_MINI
ld_req  lda #CLOCK_ATN_HI
        sta x_atnhi
        jsr ready
        php                     ; (no interrupt from here to the poll below: its time counts)
        sei
        lda #'L'
        jsr send
        ldy #0
-       lda req,y
        jsr send
        iny
        cpy #4
        bne -
        .else
ld_req  stx rq
        sty rq + 1
        ldy #5
-       lda (rq),y
        sta req,y
        dey
        bpl -
        lda #CLOCK_ATN_HI
        sta x_atnhi
        .if !LDR_MINI
        lda CIA2_PRA            ; the bus constant the eor loop takes off (xeor.s xe_bank): the VIC
        and #7                  ; bank's and the RS-232 output's bits, the ATN input at pairs 2, 4
        sta ebank
        lsr a
        lsr a
        eor ebank
        eor #8
        sta e_j0 + 1
        sta e_j1 + 1
        sta e_j2 + 1
        sta e_j3 + 1
        .endif
        jsr ready
        php                     ; (no interrupt from here to the poll below: its time counts)
        sei
        lda #'L'
        jsr send
        ldx #0
-       lda req,x
        jsr send
        inx
        cpx #4
        bne -
        .endif
        ldx #40                 ; the drive takes the request: DATA asserted while it reads, about
-       bit CIA2_PRA            ; 15 microseconds after the last bit. When the side is in its memory
        bpl +                   ; already, DATA is released again some 40 microseconds later, so the
        dex                     ; C64 may not see it: it waits about 360 cycles at most, then the
        bne -                   ; drive has taken the request either way (blk waits for its block)
+       plp
        rts

; blk: the next block (len > 0), waiting for it if the drive is still reading
blk
        .if LDR_HOOK
        jsr ld_hk
        .endif
        lda len + 1
        bne +
        lda len
        cmp #128
        bcc ++
+       lda #128
+       sta n
        clc                     ; the store address: destination + n - 256
        adc dst
        sta xb_store + 1
        lda dst + 1
        adc #$ff
        sta xb_store + 2
-       bit CIA2_PRA            ; DATA released: the drive has the block
        bpl -
        .if !LDR_MINI
        lda n
        cmp #128
        bne ld_slow
        lda dst                 ; a whole block: the eor loop (64 cycles a byte against 72)
        sec
        sbc #$37
        sta eptr
        lda dst + 1
        sbc #0
        sta eptr + 1
        lda #128 / 4
        sta ecnt
        lda #CLOCK_ATN_LO       ; the go edge
        sta CIA2_DDRA
        ldx #4                  ; (the node's first pair: xeor.s rb_eor's wait)
-       dex
        bne -
        ldx #CLOCK_ATN_LO
        ldy #CLOCK_ATN_HI
        lda CIA2_PRA            ; the first pair
        sty CIA2_DDRA           ; edge 1
        jsr e_c0
        jmp ld_next
        .endif
ld_slow lda #CLOCK_ATN_LO       ; the go edge
        sta CIA2_DDRA
        .if LDR_MINI
        lda n
        eor #$ff
        .else
        lda #$ff
        sec
        sbc n
        .endif
        tay                     ; Y = 255 - n
        jsr x_block
ld_next
        .if LDR_MINI
        lda xb_store + 1        ; destination += n: the receive's store address + 256
        sta dst
        ldx xb_store + 2
        inx
        stx dst + 1
        .else
        lda dst                 ; destination += n, length -= n
        clc
        adc n
        sta dst
        bcc +
        inc dst + 1
+
        .endif
        lda len
        sec
        sbc n
        sta len
        bcs +
        dec len + 1
+
        .if LDR_MINI
        jmp ld_rest
        .else
        rts
        .endif

        .if !LDR_MINI
ld_park jsr ready
        lda #'P'
        jmp send
        .endif

; ATN asserted, then until the drive listens (DATA released)
ready   lda #CLOCK_ATN_HI
        sta CIA2_DDRA
-       bit CIA2_PRA
        bpl -
        rts

; xfer.s x_send: A, CLK = bit, a DATA toggle per bit, LSB first. Keeps X and Y
send                            ; (LDR_MINI: A and X not kept)
        .if !LDR_MINI
        sta xsave
        .endif
        sta xbits
        .if !LDR_MINI
        txa
        pha
        ldx #4                  ; the node is back in its receive loop (LDR_MINI: ldr81.s, ready
-       dex                     ; some 19 cycles after a byte, the next one's first bit comes some
        bne -                   ; 50 after)
        .endif
        ldx #8
-       lda CIA2_DDRA
        and #255 - (SER_ATN_OUT + SER_CLK_OUT)
        lsr xbits
        bcs +
        ora #SER_CLK_OUT
+       eor #SER_DATA_OUT
        sta CIA2_DDRA
        dex
        bne -
        .if !LDR_MINI
        pla
        tax
        lda xsave
        .endif
        rts

        .if !LDR_MINI
; xeor.s's eor loop (xe_*), four bytes a round: samples shifted two places and xored into the
; last, the bus constant off with one eor; the pointer may cross a page (64 cycles a byte).
; Edges 12 cycles apart, each read 8 after its edge: the 1581's send loop answers within 6.5
; (src/drive/core1581.s). In: eptr = destination - $37,
; ecnt = rounds, X = CLOCK_ATN_LO, Y = CLOCK_ATN_HI, A = the first pair, edge 1 given. Out:
; after the final edge (ATN asserted).
e_b0    lda CIA2_PRA
        sty CIA2_DDRA
e_c0
        lsr a
        lsr a
        eor CIA2_PRA
        stx CIA2_DDRA
        lsr a
        lsr a
        eor CIA2_PRA
        sty CIA2_DDRA
        lsr a
        lsr a
        eor CIA2_PRA
        stx CIA2_DDRA
e_j0    eor #0
        sta (eptr),y
        inc eptr
        bne +
        inc eptr + 1
+
        lda CIA2_PRA
        sty CIA2_DDRA
        lsr a
        lsr a
        eor CIA2_PRA
        stx CIA2_DDRA
        lsr a
        lsr a
        eor CIA2_PRA
        sty CIA2_DDRA
        lsr a
        lsr a
        eor CIA2_PRA
        stx CIA2_DDRA
e_j1    eor #0
        sta (eptr),y
        inc eptr
        bne +
        inc eptr + 1
+
        lda CIA2_PRA
        sty CIA2_DDRA
        lsr a
        lsr a
        eor CIA2_PRA
        stx CIA2_DDRA
        lsr a
        lsr a
        eor CIA2_PRA
        sty CIA2_DDRA
        lsr a
        lsr a
        eor CIA2_PRA
        stx CIA2_DDRA
e_j2    eor #0
        sta (eptr),y
        inc eptr
        bne +
        inc eptr + 1
+
        lda CIA2_PRA
        sty CIA2_DDRA
        lsr a
        lsr a
        eor CIA2_PRA
        stx CIA2_DDRA
        lsr a
        lsr a
        eor CIA2_PRA
        sty CIA2_DDRA
        lsr a
        lsr a
        eor CIA2_PRA
        stx CIA2_DDRA
e_j3    eor #0
        sta (eptr),y
        inc eptr
        bne +
        inc eptr + 1
+
        dec ecnt
        beq +
        jmp e_b0
+
        lda CIA2_PRA
        sty CIA2_DDRA           ; the final edge
        rts

        .endif

; xfer.s x_block (Krill's RECEIVE): Y = 255 - n, xb_store + 1/2 = destination + n - 256, the go
; edge given
x_block sec
        bcs xb_entry
xb_loop lsr a
        lsr a
        ldx #CLOCK_ATN_HI
        ora CIA2_PRA - CLOCK_ATN_HI,x   ; (crosses a page: a cycle's delay)
        stx CIA2_DDRA
        ror a
        ror a
        ldx #CLOCK_ATN_LO
        sax xb_merge + 1
        and CIA2_PRA
        stx CIA2_DDRA
xb_merge ora #0
xb_store sta $ffff,y
xb_entry lax x_atnhi
        adc CIA2_PRA
        stx CIA2_DDRA
        iny
        beq xb_out
        lsr a
        lsr a
        ldx #CLOCK_ATN_LO
        ora CIA2_PRA
        stx CIA2_DDRA
        jmp xb_loop
xb_out  rts

        .if !LDR_MINI
req
track   .byte 0
sector  .byte 0
len     .word 0
dst     .word 0
        .endif
n       .byte 0
        .if !LDR_MINI
pneed   .byte 0
stream  .byte 0                 ; $80: ld_lunp's unpacking (tsinc pumps)
ustart  .word 0
ecnt    .byte 0
ebank   .byte 0
        .endif
xbits   .byte 0
        .if !LDR_MINI
xsave   .byte 0
        .else
        .cerror * > LDR_AT + 256, "LDR_MINI past its 256 bytes"
        .endif

        .if !LDR_MINI
; ---- TSCrunch's decruncher (decrunch.asm, by Antonio Savona; Krill's tools/tscrunch), the in-place
; variant, for 64tass, its zero page moved. Copyright Antonio Savona 2022, under the Apache License
; 2.0 (third_party/tscrunch) ----
tsget   = LDR_ZP + 3            ; 2 bytes
tstemp  = LDR_ZP + 5
tsput   = LDR_ZP + 6            ; 2 bytes
lzput   = LDR_ZP + 8            ; 2 bytes

ld_unpack
        stx tsget
        sty tsget + 1
        ldy #$ff
-       iny
        lda (tsget),y
        sta tsput,y             ; (the last one trashes lzput: no matter)
        cpy #3
        bne -
        pha
        lda lzput
        sta optrun + 1
        tya
        ldy #0
        beq ts_getonly
ts_entry
        lax (tsget),y
        bmi ts_rleorlz
        cmp #$20
        bcs ts_lz2
        inc tsget               ; literal
        beq ts_litovf
ts_litback
ts_lit  lda (tsget),y
        sta (tsput),y
        iny
        dex
        bne ts_lit
        tya
        tax
        ldy #0
ts_upd  adc tsput
        sta tsput
        bcs ts_puthi
ts_putok
        txa
ts_getonly
        adc tsget
        sta tsget
        bcc ts_entry
        jsr tsinc
        bcs ts_entry
ts_litovf
        jsr tsinc
        bcc ts_litback
ts_puthi
        inc tsput + 1
        clc
        bcc ts_putok
ts_rleorlz
        alr #$7f
        bcc ts_delz
        beq optrun              ; RLE
        ldx #2
        iny
        sta tstemp
        lda (tsget),y
        ldy tstemp
ts_runst
        sta (tsput),y
-       dey
        sta (tsput),y
        bne -
        lda tstemp
        bcs ts_upd
ts_done pla
        sta (tsput),y
        rts
ts_lz2  beq ts_done
        ora #$80
        adc tsput
        sta lzput
        lda tsput + 1
        sbc #0
        sta lzput + 1
        lda (lzput),y
        sta (tsput),y
        iny
        lda (lzput),y
        sta (tsput),y
        tya
        dey
        adc tsput
        sta tsput
        bcs ts_lz2hi
ts_skp  inc tsget
        bne ts_entry
        jsr tsinc
        jmp ts_entry
ts_lz2hi
        inc tsput + 1
        bcs ts_skp
ts_delz lsr a
        sta lzto + 1
        iny
        lda tsput
        bcc ts_long
        sbc (tsget),y
        sta lzput
        lda tsput + 1
        sbc #0
        ldx #2
ts_lzput
        sta lzput + 1
        ldy #0
        lda (lzput),y
        sta (tsput),y
        iny
        lda (lzput),y
        sta (tsput),y
-       iny
        lda (lzput),y
        sta (tsput),y
lzto    cpy #0
        bne -
        tya
        ldy #0
        jmp ts_upd
optrun  ldy #255
        sty tstemp
        ldx #1
        bne ts_runst
ts_long adc (tsget),y
        sta lzput
        iny
        lax (tsget),y
        ora #$80
        adc tsput + 1
        cpx #$80
        rol lzto + 1
        ldx #3
        bne ts_lzput

        .endif
