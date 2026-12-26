; disk81.s - disk streams on the 1581 core (docs/disk-streams.md): the node reads raw sectors
; from its own disk, a side at a time, and sends them to the C64 page by page on request, while
; the other nodes read or send theirs. Uploaded to the nodes as wfdisk.bin (non-linear) and
; started with WFP_CALL $0220; it answers free mode's marker and headers (free.inc) until EXIT,
; then the motor goes off and the node is back in the core's command loop.
;
; Headers (a marker, then the header and its complement; n = device - 8):
;   $40 | n  START: ack, then the stream: logical track (1-80), sector (0-39), pages (word). The
;            node turns the motor on (the first time: a restore and the spin-up), reads the side
;            the stream starts on, and is invisible while it reads. With MAP, bit 7 of the track
;            (WF_DK_MAP) puts each byte of the stream through the map as it comes off the disk
;   $80 | n  READ: ack if pages wait (or a side failed), then a byte from the C64: the most pages
;            it takes (1-20);
;            the node sends a 1-byte block (the count k), then k pages, a 256-byte block each
;            (Krill's 2bit+ATN: DATA released when a block is ready, the C64's go edge, the
;            block, DATA asserted at its final edge). An empty buffer and pages to come: the node
;            reads its next side at once. A side that could not be read: the count is $ff, no
;            pages, and the stream is over
;   $c0      CENSUS: a node answers in its slot while pages wait (free.inc)
;   $c4      EXIT: the motor off, back to the core
;
; The side in the buffer ($0c00-$1fff, ten 512-byte sectors in the order of their numbers) holds
; logical sectors 0-19 or 20-39 of a track; its page p is logical sector p (+ 20). The sectors are
; read in the order they pass under the head (no wait for sector 1). A sector that fails eight
; times sends the head back to track 0 and the side is read again; a second round of failures
; ends the stream (derr).
; x64sc-validated only (tests/disk).

        .cpu "6502i"
WF_TYPE = WF_1581
        .weak
SAFE    = 0
IDLE    = 0                     ; 1: IDLE_INC (a file of yours) has idle_init and idle_step, which
                                ; runs while the node waits for the C64 (docs/disk-streams.md)
MAP     = 0                     ; 1: MAP_BIN (a file of yours, 256 bytes) is the map at MAPTAB, for
MAP_BIN = ""                    ; the streams whose START asks for it (feature diskmap)
        .endweak
FIDLE   = IDLE
        .include "../../include/wfkernel.inc"
        .include "core1581.inc"

PORT    = $4001                 ; DATA in 1, DATA out 2, CLK in 4, CLK out 8, ATNA 16, ATN in $80
PRA     = $4000                 ; bit 0 side (1: logical sectors 20-39), bit 2 motor (1: off), bit 6
                                ; LED
FDC     = $6000                 ; WD1772: command/status, track, sector, data
BASE    = 0
RDY     = 0                     ; DATA released: a block is ready
BUSY    = $02                   ; DATA asserted
ATNA_EN = $10
BUF     = $0c00                 ; one side: 20 pages

fq      = $10                   ; pages waiting in BUF (free.inc's census answers while it is not 0)
fcmd    = $11
fin     = $12
fslot   = $13

track   = $40                   ; the stream: the next side's logical track and sector,
sector  = $41
left    = $42                   ; pages still to read from the disk (word)
cyl     = $44                   ; where the head is
want    = $45                   ; the side to read: cylinder * 2 + side
psec    = $46                   ; the physical sector being read (1-10)
ptr     = $48                   ; word
n       = $4a                   ; sendblk's length (0: 256)
tries   = $4b
idbuf   = $4c                   ; 6 bytes: the read address's answer
rdpage  = $52                   ; the next page of BUF to send
kmax    = $53
kcnt    = $54                   ; the pages of this READ (sent to the C64 as the first block)
kleft   = $55
nsec    = $56
spun    = $57                   ; the motor ran up once
fails   = $58                   ; rounds of failed tries on this side
derr    = $59                   ; 1: a side could not be read (READ answers with a count of $ff)
mapon   = $5a                   ; (MAP) $80: this stream's bytes go through the map
MAPTAB  = $0600                 ; (MAP) the map: a byte off the disk is its index

        * = $0220
fentry  lda #0
        sta fq
        sta spun
        .if IDLE
        jsr idle_init
        .endif
        jsr ready               ; (until EXIT)
        lda PRA                 ; the motor and the LED off
        ora #$04
        and #~$40 & $ff
        sta PRA
        rts

        .include "free.inc"
        .include "freeio.inc"

f_start sec
        jsr f_ack
        lda #BASE
        sta PORT
        ldy #0                  ; track, sector, pages (fget keeps Y)
-       jsr fget
        sta track,y
        iny
        cpy #4
        bne -
        .if MAP
        lda track               ; bit 7: the map
        and #WF_DK_MAP
        sta mapon
        eor track
        sta track
        .endif
        lda #0
        sta fq
        sta derr
        jsr spinup
        jsr nextside
        jmp ready

f_read  lda fq
        bne +
        jmp ready
+       sec
        jsr f_ack
        lda #BASE               ; (the byte from the C64 comes on DATA and CLK)
        sta PORT
        jsr fget
        sta kmax
        lda #BUSY
        sta PORT
        lda derr                ; a side failed: the count $ff, and the stream is over
        beq +
        lda #$ff
        sta kcnt
        lda #<kcnt
        sta ptr
        lda #>kcnt
        sta ptr + 1
        lda #1
        sta n
        jsr sendone
        lda #0
        sta fq
        sta derr
        lda #BASE
        sta PORT
        jmp ready
+       lda kmax                ; k = min(waiting, most the C64 takes)
        cmp fq
        bcc +
        lda fq
+       sta kcnt
        sta kleft
        lda #<kcnt              ; the count first, as a block of one byte
        sta ptr
        lda #>kcnt
        sta ptr + 1
        lda #1
        sta n
        jsr sendone
        lda #0                  ; (sendblk: n = 0 is 256 bytes)
        sta n
        sta ptr
fr_page lda rdpage              ; each page as one block
        clc
        adc #>BUF
        sta ptr + 1
        jsr sendone
        inc rdpage
        dec fq
        dec kleft
        bne fr_page
        lda #BASE
        sta PORT
        lda fq
        bne +
        jsr nextside            ; the buffer empty: the next side now (invisible meanwhile)
+       jmp ready

sendone lda #RDY                ; DATA released: this block is ready
        sta PORT
        jmp sendblk

; nextside: the side (track, sector) is on into BUF, the pages of it the stream wants into fq
; (from rdpage on), then (track, sector) on to the next side. Nothing left: fq stays 0
nextside
        lda left
        ora left + 1
        beq ns_out
        lda track               ; the side: (track - 1) * 2, + 1 for sectors 20-39
        sec
        sbc #1
        asl a
        ldx sector
        cpx #20
        bcc +
        ora #1
+       sta want
        lda #0
        sta fails
        jsr rdside
        lda derr                ; it could not be read: nothing more from this stream, and the
        beq +                   ; census answers so the C64 hears of it
        lda #1
        sta fq
        lda #0
        sta left
        sta left + 1
        rts
+       lda sector              ; the stream's first page in it: sector mod 20
        cmp #20
        bcc +
        sbc #20
+       sta rdpage
        lda #20                 ; its pages: 20 - rdpage, at most what is left
        sec
        sbc rdpage
        ldx left + 1
        bne +
        cmp left
        bcc +
        lda left
+       sta fq
        lda left
        sec
        sbc fq
        sta left
        bcs +
        dec left + 1
+       lda sector              ; the next side: sector 20 of this track, or 0 of the next
        cmp #20
        lda #20
        bcc +
        inc track
        lda #0
+       sta sector
ns_out  rts

; spinup: the motor and the LED on; the first time a restore (track 0) and about half a second
; for the disk to come up to speed
spinup  lda PRA
        and #~$04 & $ff
        ora #$40
        sta PRA
        lda spun
        bne su_out
        inc spun
        lda #$08                ; restore
        jsr fdcmd
        lda #0
        sta cyl
        lda #3                  ; 3 x 256 x 256 x 5 cycles at 2 MHz: about half a second
        sta tries
su_t    ldy #0
su_y    ldx #0
-       dex
        bne -
        dey
        bne su_y
        dec tries
        bne su_t
su_out  rts

; rdside: side `want` into BUF, all ten sectors in the order they pass, each tried eight times
rdside  lda want
        lsr a
        cmp cyl
        beq +
        sta FDC + 3
        sta cyl
        lda #$18                ; seek
        jsr fdcmd
+       lda PRA
        and #$fe
        sta PRA
        lda want
        and #1
        ora PRA
        sta PRA
        lda #$c8                ; read address: the sector passing now; start with the next one
        sta FDC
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
        cpy #6
        bne -
-       lda FDC                 ; (the rest of the answer, if any)
        lsr a
        bcs -
+       lda idbuf + 2           ; (track, side, sector, size, CRC)
        cmp #10
        bcc +
        lda #0
+       sta psec                ; (sector + 1, 1-10: sector 10 wraps to 1)
        inc psec
        lda #10
        sta nsec
rs_sec  lda #8
        sta tries
rs_try  lda psec                ; its place: BUF + (sector - 1) * 512
        asl a
        clc
        adc #(>BUF) - 2
        sta ptr + 1
        lda #0
        sta ptr
        lda psec
        sta FDC + 2
        lda #$88                ; read sector (no spin-up wait)
        sta FDC
        jsr fwait
        ldy #0
        .if MAP
        bit mapon
        bmi rs_mloop            ; (the stream asks for the map)
        .endif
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
        dec tries
        bne rs_try
        inc fails               ; then back to track 0 and the whole side again, once
        lda fails
        cmp #2
        bcc +
        lda #1
        sta derr
        rts
+       lda #$08
        jsr fdcmd
        lda #0
        sta cyl
        jmp rdside
rs_ok   dec nsec
        beq rs_out
        inc psec
        lda psec
        cmp #11
        bcc rs_sec
        lda #1
        sta psec
        bne rs_sec
rs_out  rts
        .if MAP
rs_mloop                        ; rs_try's loop through the map: 4 cycles more a byte, well inside
-       lda FDC                 ; the 64 of the disk's byte time
        lsr a
        bcc rs_mend
        lsr a
        bcc -
        ldx FDC + 3
        lda MAPTAB,x
        sta (ptr),y
        iny
        bne -
        inc ptr + 1
        bne -
rs_mend jmp rs_end
        .endif

; A = a type I command: then until the WD1772 is done
fdcmd   sta FDC
        jsr fwait
-       lda FDC
        lsr a
        bcs -
        rts
fwait   ldx #40                 ; (the status is valid some microseconds after a command)
-       dex
        bne -
        rts
        .if IDLE
        .include IDLE_INC       ; idle_init, idle_step: from here to $06ff, zero page $60-$9f
        .endif
disk_end
        .cerror * > $0700, "the disk stream code runs into the sender's page"
        .if MAP
        .cerror disk_end > MAPTAB, "the disk stream code runs into the map at $0600"
        * = MAPTAB
        .binary MAP_BIN
        .cerror * != MAPTAB + 256, "the map is not 256 bytes"
        .endif

; ---- the send loop (ldr81.s sendblk, Krill's 2bit+ATN): n bytes (0: 256) from (ptr); waits for
; the go edge, a bit pair after every ATN edge; at the last byte's last edge DATA is asserted
; (BUSY), then the final edge. In a page of its own: the loop and its table never cross one ----
        * = $0700
sendblk ldy n
        dey
        sty slast + 1
        lda ptr
        sta sld + 1
        sta sld2 + 1
        sta sld3 + 1
        lda ptr + 1
        sta sld + 2
        sta sld2 + 2
        sta sld3 + 2
        ldy #0
sld     lda $ffff,y
sendlp  and #$0f
        tax
        lda STAB,x
-       bit PORT
        bmi -
        sta PORT
        asl a
        and #~ATNA_EN & $ff
        tax
sld2    lda $ffff,y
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
sld3    lda $ffff,y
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
        .cerror * > $0900, "the sender runs into the core"
