; tests/raster/host.s - the raster chain and the flip service (tools/raster.py) without drives:
; 25 splits write $d021 (row r's background), the colour RAM chase gives every row its own
; colour RAM value, 8 player calls per frame burn about 1,000 cycles each (an 8x tune's load). The
; part shows buffer 0, then 1 at frame 10, 0 at 20, 1 at 30, and stops at frame 50.
; Each row: columns 0-19 a reversed space (colour RAM), 20-39 a space (the background).
; Results at $c000: +0 $aa done, +1 frames (word), +3 player calls (word), +5 the buffer shown, +6
; calls of RC_POLL (word; chains with poll=True).

        .cpu "6502"
RES     = $c000
SCR0    = $8000                 ; VIC bank 2, characters from ROM at $9000
SCR1    = $8400
RC_ZP   = $f0
RC_VALS = vals
RC_PLAY = play
RC_POLL = poll

        * = $0801
        .word +, 2026
        .null $9e, format("%d", start)
+       .word 0

start   sei
        lda #$35
        sta $01
        lda #<nmi
        sta $fffa
        lda #>nmi
        sta $fffb
        lda #$7f
        sta $dc0d
        sta $dd0d
        lda $dc0d
        lda $dd0d
        lda #0
        sta RES
        lda #$95                ; VIC bank 2
        sta $dd00
        ldx #0                  ; both screens: each row 20 reversed spaces, then 20 spaces
fillrow lda #$a0
        cpx #20
        bcc +
        lda #$20
+       ldy #0
        sty pp
        .for r = 0, r < 25, r += 1
        sta SCR0 + 40 * r,x
        sta SCR1 + 40 * r,x
        .next
        inx
        cpx #40
        beq +
        jmp fillrow
+       lda #0
        jsr rc_show             ; buffer 0 from the first flip line
        jsr rc_init
        cli
        ldx #0
step    lda when,x              ; at frame when[x] show buffer which[x]
-       cmp rc_frames
        bne -
        lda which,x
        jsr rc_show
        inx
        cpx #4
        bne step
        sei                     ; the counts at frame 50
        lda rc_frames
        sta RES + 1
        lda rc_frames + 1
        sta RES + 2
        lda rc_ticks
        sta RES + 3
        lda rc_ticks + 1
        sta RES + 4
        lda rc_shown
        sta RES + 5
        lda npoll
        sta RES + 6
        lda npoll + 1
        sta RES + 7
        cli
        lda #$aa
        sta RES
-       jmp -

; the player's stand-in: about 1,000 cycles
play    ldx #200
-       dex
        bne -
        rts
poll    inc npoll               ; (wf_poll's stand-in)
        bne +
        inc npoll + 1
+       rts
nmi     rti

pp      .byte 0
npoll   .word 0
when    .byte 10, 20, 30, 50
which   .byte 1, 0, 1, 1
vals                            ; buffer 0, then buffer 1: $d018, 25 backgrounds, 25 colour RAM rows
        .byte $04
        .byte range(25) & 15
        .byte (range(25) + 3) & 15
        .byte $14
        .byte (range(25) + 5) & 15
        .byte (range(25) + 9) & 15
        .cerror * - vals != 2 * RC_BUFLEN, "the value table does not match the chain"
        .include CHAININC
        .cerror * > SCR0, "code runs into a screen"
