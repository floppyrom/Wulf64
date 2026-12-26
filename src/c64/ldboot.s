; ldboot.s - starts the framework's loader on a drive 8 that is still in its DOS (a production's
; boot, no cluster yet): the drive gets a small receiver with the DOS's M-W and M-E, then the
; loader's program (src/drive/ldr81.s) streamed into it at $0300
; (a bit with each change of CLK or DATA, ATN released), about 4 KB a second where M-W takes
; about 1. Include it in the part (it uses the KERNAL's LISTEN, SECOND, CIOUT, UNLISTEN; the
; interrupts may stay on except during the stream).
;
;   ld_boot: X/Y = the program's descriptor (+0 its address in C64 memory, +2 its length, as
;   wf_park's). Returns when the drive runs it (it waits for the C64's first command), the bus
;   as the framework and src/c64/ldr.s want it: $DD00 bits 3-5 at 0, the lines through $DD02.
;
; Drives 9-11 must not be in their DOS on the same bus once the loader runs (a DOS answers ATN on
; DATA): park them first (the boot receiver, src/drive/boot81.s, also with ld_mw and ld_me).
; x64sc-validated only.

        .weak
LB_ZP   = $fb                   ; 2 bytes of zero page
        .endweak
LB_AT   = $0700                 ; the receiver in the drive (clear of the loader at $0300-$06ff)
LB_PORT = $4001                 ; DATA in 1, DATA out 2, CLK in 4

lb_src  = LB_ZP

ld_boot stx lb_d
        sty lb_d + 1
        lda #8
        sta lb_dev
        lda #<lb_rcv            ; the receiver: M-W, M-E
        sta lb_src
        lda #>lb_rcv
        sta lb_src + 1
        lda #<(lb_rcv_end - lb_rcv)
        sta lb_left
        lda #0
        sta lb_left + 1
        lda #>LB_AT
        jsr ld_mw
        lda #>LB_AT
        jsr ld_me
        ldx lb_d                ; the program's address and length
        ldy lb_d + 1
        stx lb_src
        sty lb_src + 1
        ldy #3
-       lda (lb_src),y
        sta lb_left - 2,y
        dey
        cpy #1
        bne -
        lda (lb_src),y
        tax
        dey
        lda (lb_src),y
        sta lb_src
        stx lb_src + 1
        ldy #8                  ; (the DOS's own acknowledge on DATA ends first: about 2 ms)
-       dex
        bne -
        dey
        bne -
        php
        sei                     ; the stream: ATN released, the KERNAL's way of driving the lines
lb_rdy  ldx #0                  ; ($DD00 bits 3-5: 1 asserts): the receiver runs (DATA asserted,
-       bit $dd00               ; 256 samples in a row)
        bmi lb_rdy
        dex
        bne -
        lda $dd00
        ora #$10                ; CLK asserted: seen
        sta $dd00
-       bit $dd00               ; the receiver listens (DATA released)
        bpl -
        lda $dd00
        and #$ef                ; CLK released
        sta $dd00
        ldx #20                 ; (it waits for that)
-       dex
        bne -
        lda $dd00
        and #$20
        sta lb_dt
        lda lb_left
        jsr lb_byte
        lda lb_left + 1
        jsr lb_byte
        ldy #0
lb_lp   lda (lb_src),y
        jsr lb_byte
        inc lb_src
        bne +
        inc lb_src + 1
+       lda lb_left
        bne +
        dec lb_left + 1
+       dec lb_left
        lda lb_left
        ora lb_left + 1
        bne lb_lp
        lda $dd00               ; all released; the framework's convention from here
        and #3
        sta $dd00
        lda #$3f
        sta $dd02
        plp
        rts

; lb_byte: A to the receiver, LSB first: CLK = the bit (asserted: 1), DATA changes with each (a
; bit about 38 cycles: the drive takes one in about 17 us)
lb_byte sta lb_v
        ldx #8
-       lda lb_dt
        eor #$20
        sta lb_dt
        lda $dd00
        and #$cf
        lsr lb_v
        bcc +
        ora #$10
+       eor lb_dt
        sta $dd00
        dex
        bne -
        rts

; ld_mw: lb_left bytes from (lb_src) to page A on drive lb_dev, 32 a command (M-W)
ld_mw   sta lb_a + 1
        lda #0
        sta lb_a
lm_lp   lda lb_left + 1
        bne +
        lda lb_left
        beq lm_out
        cmp #32
        bcc ++
+       lda #32
+       sta lb_n
        jsr lb_cmd
        lda #$4d                ; "M-W" (bytes: the same with 64tass -a)
        jsr $ffa8
        lda #$2d
        jsr $ffa8
        lda #$57
        jsr $ffa8
        lda lb_a
        jsr $ffa8
        lda lb_a + 1
        jsr $ffa8
        lda lb_n
        jsr $ffa8
        ldy #0
-       lda (lb_src),y
        jsr $ffa8
        iny
        cpy lb_n
        bne -
        jsr $ffae               ; UNLISTEN: the drive takes it
        lda lb_n
        clc
        adc lb_src
        sta lb_src
        bcc +
        inc lb_src + 1
+       lda lb_n
        clc
        adc lb_a
        sta lb_a
        bcc +
        inc lb_a + 1
+       lda lb_left
        sec
        sbc lb_n
        sta lb_left
        bcs lm_lp
        dec lb_left + 1
        jmp lm_lp
lm_out  rts
; ld_me: M-E at page A on drive lb_dev
ld_me   sta lb_a + 1
        jsr lb_cmd
        lda #$4d                ; "M-E"
        jsr $ffa8
        lda #$2d
        jsr $ffa8
        lda #$45
        jsr $ffa8
        lda #0
        jsr $ffa8
        lda lb_a + 1
        jsr $ffa8
        jmp $ffae
lb_cmd  lda lb_dev              ; LISTEN, the command channel
        jsr $ffb1
        lda #$6f
        jmp $ff93

; the receiver (a drive in its DOS runs it with M-E): DATA asserted (it runs), until CLK is
; asserted, DATA released, until CLK is released; then the length (a word) and the bytes, a bit at
; each change of CLK or DATA (Krill's DRIVEGETBYTE 1581), to $0300 on; then into them
lb_rcv
        .logical LB_AT
        sei
        lda #$02
        sta LB_PORT
-       lda LB_PORT
        and #$04
        beq -
        lda #0
        sta LB_PORT
-       lda LB_PORT
        and #$04
        bne -
        jsr rc_gb
        sta rc_n
        jsr rc_gb
        sta rc_n + 1
        ldy #0
rc_lp   jsr rc_gb
rc_st   sta $0300,y
        iny
        bne +
        inc rc_st + 2
+       lda rc_n
        bne +
        dec rc_n + 1
+       dec rc_n
        lda rc_n
        ora rc_n + 1
        bne rc_lp
        jmp $0300
rc_gb   lda #$80
rc_g1   pha
        lda LB_PORT
        and #$05
        sta rc_l
-       lda LB_PORT
        and #$05
        cmp rc_l
        beq -
        and #$04
        cmp #$04
        pla
        ror a
        bcc rc_g1
        rts
rc_n    .word 0
rc_l    .byte 0
        .cerror * > LB_AT + $100, "the receiver runs past its page"
        .endlogical
lb_rcv_end

lb_d    .word 0
lb_left .word 0
lb_a    .word 0
lb_n    .byte 0
lb_dev  .byte 0
lb_v    .byte 0
lb_dt   .byte 0
