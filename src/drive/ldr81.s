; ldr81.s - the framework's file loader on a 1581 (drive 8): wf_park puts it in the scratch page
; instead of the DOS (X/Y: a part's exit), so the drive keeps going without a reset or
; another loader's install. It reads the disk with the WD1772 itself (the DOS's memory is the
; core's by now) and sends with the core's 2bit+ATN loop (src/c64/ldr.s receives).
;
; Commands (getbyte, ATN asserted, CLK = bit, a DATA toggle per bit):
;   'L' track (1-80), sector (0-39), length (word): the bytes from that logical sector on, in
;       logical order (sectors 0-19 on side 0, 20-39 on side 1, then the next track), in blocks of
;       at most 128 bytes. Before each block DATA is released; the C64 gives the go edge (ATN
;       released) and takes the block (x_block); at the block's final edge DATA is asserted again.
;   'P' park: the motor off, the boot receiver (boot81.s) into this page, and into it: the next
;       part's wf_install finds the drive waiting there, as the others (or ld_wake starts this
;       program again).
;   'D' (or any byte but 'L' and 'P') the motor off, then back to the DOS (a reset) once ATN is
;       released.
; A command comes with ATN asserted all through: between commands the loader waits for ATN, and
; ATN released in a byte drops it (getbyte). Changes of CLK and DATA with ATN released (the boot
; receiver's go and image for drives parked in it, src/c64/ldr.s ld_wake's or a part's own) pass
; it by, so drives 9-11 can take an image while drive 8 keeps the loader.
;
; A side (ten 512-byte sectors, 5 KB) is read into $0c00-$1fff, the sectors the request wants in
; the order they pass (a whole side in one turn), then sent.
; x64sc-validated only.

        .cpu "6502i"
        .weak
STATS   = 0                     ; 1 (tests/loader): milliseconds reading sides at $4d (word), sides
        .endweak                ; read at $4f, sector reads tried again at $50
PORT    = $4001                 ; the bus: DATA in 1, DATA out 2, CLK in 4, CLK out 8, ATNA 16, ATN
                                ; in $80
PRA     = $4000                 ; bit 0 side (1: logical sectors 20-39), bit 2 motor (1: off), bit 6
                                ; LED
FDC     = $6000                 ; WD1772: command/status, track, sector, data
DATA_OUT = $02
ATNA_EN = $10
READY   = 0
BUSY    = DATA_OUT
BUF     = $0c00                 ; a side: ten sectors of 512 bytes
BOOTAT  = $0300

track   = $40                   ; the request: logical track, sector, bytes left (word)
sector  = $41
left    = $42
cyl     = $44                   ; where the head is
inbuf   = $45                   ; the side in BUF: cylinder * 2 + side ($ff: none)
want    = $46
psec    = $47
ptr     = $48                   ; word
n       = $4a
tries   = $4b
nsec    = $52
idbuf   = $53                   ; 6 bytes
lo      = $59
nwant   = $5a
gbsp    = $5b                   ; the stack at cmdlp

        * = $0300
        jmp start
; ---- the core's send loop (core1581.s sendblk), from (ptr), n bytes (1-128, in one page): waits for the go
; edge, a bit pair after every ATN edge; at the last byte's last edge DATA is asserted (BUSY), then
; the final edge ----
sendblk lda ptr                 ; (the bytes are in one page: its base in the operands, Y from ptr's
                                ; low byte
        tay                     ; on, so that no read crosses a page. The one past the last byte
                                ; did, a cycle
        clc                     ; more before the last pair: too late for an NTSC C64)
        adc n
        sec
        sbc #1
        sta slast + 1
        lda ptr + 1
        sta sld + 2
        sta sld2 + 2
        sta sld3 + 2
sld     lda $ff00,y
sendlp  and #$0f
        tax
        lda STAB,x
-       bit PORT
        bmi -
        sta PORT
        asl a
        and #~ATNA_EN & $ff
        tax
sld2    lda $ff00,y
        lsr a
        lsr a
        lsr a
        lsr a
-       bit PORT
        bpl -
        stx PORT
        tax
        lda STAB,x
-       bit PORT
        bmi -
        sta PORT
        asl a
        and #~ATNA_EN & $ff
        tax
slast   cpy #0
        iny
sld3    lda $ff00,y
-       bit PORT
        bpl -
        stx PORT
        bcc sendlp
-       bit PORT
        bmi -
        lda #BUSY
        sta PORT
-       bit PORT
        bpl -
        rts
STAB    .byte ((range(16) & 1) << 3 | (range(16) & 8) >> 3 | (range(16) & 6)) ^ 15
        .cerror (>sendblk) != (>STAB + 15), "the send loop or its table crosses a page"

start   sei
        lda #BUSY
        sta PORT
        .if STATS
        lda #0
        sta $4d
        sta $4e
        sta $4f
        sta $50
        lda #<1999              ; CIA timer A: a millisecond (2 MHz), timer B counts them down
        sta $4004
        lda #>1999
        sta $4005
        lda #$ff
        sta $4006
        sta $4007
        lda #$51
        sta $400f
        lda #$11
        sta $400e
        .endif
        lda PRA
        and #~$04 & $ff         ; motor on, the LED on
        ora #$40
        sta PRA
        lda FDC + 1             ; the head is where the DOS left it: the WD1772's track register
        sta cyl                 ; still says where (a read error goes back to track 0: rdside)
-       bit PORT                ; the C64 asserts ATN before its first command
        bpl -

cmdlp   lda #READY
        sta PORT
        tsx                     ; (getbyte comes back here when ATN is released in a byte)
        stx gbsp
-       bit PORT                ; a command comes with ATN asserted: src/c64/ldr.s's ready asserts
                                ; it,
        bpl -                   ; send keeps it through every byte
        jsr getbyte
        cmp #'L'
        beq lcmd
        tax                     ; 'P' or 'D' (or any other): the motor and the LED off
        lda PRA
        ora #$04
        and #~$40 & $ff
        sta PRA
        cpx #'P'
        bne +
        jmp park
+       jmp dos
lcmd    ldx #0                  ; track, sector, length (getbyte keeps X)
-       jsr getbyte
        sta track,x
        inx
        cpx #4
        bne -
        lda #BUSY
        sta PORT
        lda #$ff                ; (BUF holds only what the last request wanted)
        sta inbuf

nextsec lda left
        ora left + 1
        beq cmdlp
        lda track               ; the side this sector is on
        asl a
        sec
        sbc #2
        ldx sector
        cpx #20
        bcc +
        ora #1
+       sta want
        cmp inbuf
        beq +
        jsr rdside
+       lda sector              ; its place in BUF: (sector mod 20) * 256
        cmp #20
        bcc +
        sbc #20
+       clc
        adc #>BUF
        sta ptr + 1
        lda #0
        sta ptr
        jsr half                ; two blocks of 128 bytes
        lda #$80
        sta ptr
        jsr half
        inc sector
        lda sector
        cmp #40
        bcc nextsec
        lda #0
        sta sector
        inc track
        jmp nextsec

; up to 128 bytes from (ptr) as one block
half    lda left + 1
        bne +
        lda left
        beq h_out
        cmp #128
        bcc ++
+       lda #128
+       sta n
        sec                     ; left -= n
        lda left
        sbc n
        sta left
        bcs +
        dec left + 1
+       lda #READY
        sta PORT
        jsr sendblk
h_out   rts

; side want into BUF: seek, side, the sectors of it the request wants, in the order they pass
; (each tried again on an error)
rdside
        .if STATS
        lda $4006
        sta $51
        inc $4f
        .endif
        lda want
        lsr a
        cmp cyl
        beq +
        sta FDC + 3
        sta cyl
        lda #$18                ; seek
        jsr fcmd
+       lda PRA
        and #$fe
        sta PRA
        lda want
        and #1
        ora PRA
        sta PRA
        lda #$c8                ; read address: the sector passing now; start with the next one (the
        sta FDC                 ; side goes into BUF in any order: no wait for sector 1)
        jsr fwait
        ldy #0
-       lda FDC
        lsr a
        bcc +                   ; done
        lsr a
        bcc -
        lda FDC + 3
        sta idbuf,y
        iny
        bne -
+       lda idbuf + 2           ; (track, side, sector, size, CRC)
        cmp #10
        bcc +
        lda #0
+       sta psec                ; (sector + 1, 1-10: sector 10 wraps to 1)
        inc psec
        lda sector              ; the 512-byte sectors the request wants here: from lo + 1 on,
        cmp #20                 ; nsec of them
        bcc +
        sbc #20
+       tax
        lsr a
        sta lo
        lda left                ; C: a part sector at the end
        cmp #1
        txa
        adc left + 1
        bcs +
        cmp #21
        bcc ++
+       lda #20
+       lsr a                   ; (the last 256-byte one + 1, halved up)
        adc #0
        sec
        sbc lo
        sta nsec
        sta nwant
rs_sec  lda psec                ; one of them?
        clc
        sbc lo
        cmp nwant
        bcs rs_next
        lda psec                ; its place: BUF + (sector - 1) * 512
        asl a
        clc
        adc #(>BUF) - 2
        sta ptr + 1
        lda #0
        sta ptr
        lda #8
        sta tries
rs_try  lda psec
        sta FDC + 2
        lda #$88                ; read sector (no spin-up wait)
        sta FDC
        jsr fwait
        ldy #0
-       lda FDC
        lsr a
        bcc rs_end              ; not busy: the sector is over
        lsr a
        bcc -                   ; no byte yet
        lda FDC + 3
        sta (ptr),y
        iny
        bne -
        inc ptr + 1
        bne -
rs_end  lda FDC
        and #$1c                ; not found, CRC, lost data
        beq rs_ok
        lda ptr + 1             ; again: back to the sector's start
        and #$fe
        sta ptr + 1
        .if STATS
        inc $50
        .endif
        dec tries
        bne rs_try
        lda #$08                ; then back to track 0 and the seek again
        jsr fcmd
        lda #0
        sta cyl
        lda #$ff
        sta inbuf
        jmp rdside
rs_ok   dec nsec
        beq rs_done
rs_next inc psec
        lda psec
        cmp #11
        bcc rs_sec
        lda #1
        sta psec
        bne rs_sec
rs_done
        lda want
        sta inbuf
        .if STATS
        lda $51                 ; (timer B's low byte: sides take well under 256 ms)
        sec
        sbc $4006
        clc
        adc $4d
        sta $4d
        bcc +
        inc $4e
+
        .endif
        rts

; A = a type I command: then until the WD1772 is done
fcmd    sta FDC
        jsr fwait
-       lda FDC
        lsr a
        bcs -
        rts
fwait   ldx #40                 ; (the status is valid some microseconds after a command)
-       dex
        bne -
        rts

; ---- Krill's DRIVEGETBYTE 1581 (core1581.s getbyte), a change of CLK or DATA only: the C64
; changes ATN between its commands (wf_park's end, ready). ATN released in a byte: no command
; (the last load's ATN clock may end asserted, then another drive's stream comes with ATN
; released: the boot receiver's go and image), back to cmdlp to wait for ATN ----
getbyte lda #%10000000
gb      pha
        lda PORT
        and #$05
        sta gbl
-       lda PORT
        bpl gbq                 ; (2 cycles a look more: a change is still taken within 16)
        and #$05
        cmp gbl
        beq -
        and #$04
        cmp #$04
        pla
        ror a
        bcc gb
        rts
gbl     = $4c
gbq     ldx gbsp
        txs
        jmp cmdlp

; ---- park: the motor off, the boot receiver into $0300, into it ----
park    ldx #0
-       lda bootimg,x
        sta BOOTAT,x
        inx
        cpx #bootend - bootimg
        bne -
        jmp BOOTAT
        .cerror park < BOOTAT + (bootend - bootimg), "the park copy runs over itself"
dos     lda #READY                ; the DOS once ATN is released
        sta PORT
-       bit PORT
        bmi -
        jmp ($fffc)
bootimg .binary BOOT81BIN
bootend
        .cerror * > $0700, "the loader runs past $06ff"
