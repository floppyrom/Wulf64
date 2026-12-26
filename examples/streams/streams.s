; streams.s - disk streams (docs/disk-streams.md): three 1581s read their own disks at once. Drives
; 8 and 9 hold a digi, the even and the odd pages, which an NMI plays from their two rings in
; turn; drive 10 holds six pictures, which the main loop copies into the hidden one of two
; bitmaps and shows, one every few seconds. The main loop calls wf_service; the NMI only reads
; and advances the rings.
;
; Memory: the program below $1200, the framework's setup part from $1200 and its resident part
; from $2200, the digi's rings after it (build.py: RINGA, RINGB), the pictures' ring at RINGP
; ($8800). Picture A: screen $8400, bitmap
; $a000 (VIC bank 2); picture B: screen $cc00, bitmap $e000 (bank 3), both under the ROMs, which
; stay in. The next picture's colours wait at $c000 until it is shown.
;
; Results at RES for the test (run.py): +0 $aa done ($ee: an error, +1 its code), +2 nodes,
; +3 pictures shown, +4/5 gaps in the digi (a ring found empty), +6/7 the checksum of the played
; samples (CHECK), +8.. the streams' statuses.

        .cpu "6502"
        .include "wulf64.inc"

        .weak
CHECK   = 0                     ; 1: a checksum of the played samples (Fletcher, 8-bit sums)
        .endweak

RES     = $0340
COLBUF  = $c000                 ; the next picture's colour RAM, +1000 its background
SCRA    = $8400
BMPA    = $a000
SCRB    = $cc00
BMPB    = $e000
SHOW    = 250                   ; jiffies (60 a second) a picture stays at least
PRIME   = 16                    ; pages in each digi ring before the digi starts

src     = $fb                   ; 2: the copy's source
dst     = $fd                   ; 2: its destination

; the streams' records in the table below
RA      = table + 1             ; the digi's even pages (drive 8)
RB      = RA + WF_DK_LEN        ; its odd pages (drive 9)
RP      = RB + WF_DK_LEN        ; the pictures (drive 10)

        * = $0801
        .word +, 2026
        .null $9e, format("%d", start)
+       .word 0

start   ldx #15
        lda #0
-       sta RES,x
        dex
        bpl -
        sta $d020
        sta $d021
        ldx #<title
        ldy #>title
        jsr print
        jsr wf_detect
        jsr wf_install
        sta RES + 2
        bcs err
        cmp #3
        bcs +
        lda #$ff                ; (fewer than three nodes)
        bne err
+       lda #WF_D8_ALONE
        jsr wf_wake
        ldx #<job
        ldy #>job
        jsr wf_job
        bcs err
        ldx #<fblock
        ldy #>fblock
        jsr wf_frame
        bcs err

main    jsr wf_service          ; a step: pages from one drive into its ring
        php
        jsr pics                ; between steps: the pictures (and the VIC bank)
        jsr dgo
        plp
        bcc main
fin     jsr pics                ; every page is in a ring: the rest of the pictures and the digi
        jsr dgo
        lda shown
        cmp #NPICS
        bcc fin
        lda ndone
        beq fin
        lda #$01                ; (the NMI is off already)
        sta $dd0d
        lda #0
        sta $dd0e
        lda RA + WF_DK_STAT
        sta RES + 8
        lda RB + WF_DK_STAT
        sta RES + 9
        lda RP + WF_DK_STAT
        sta RES + 10
        jsr wf_uninstall
        jsr text
        ldx #<done
        ldy #>done
        jsr print
        lda #$aa
        sta RES
        rts

err     sta RES + 1
        jsr text
        ldx #<failed
        ldy #>failed
        jsr print
        lda #$ee
        sta RES
        rts

; ---- the pictures: waiting pages copied into the hidden picture; a complete one shown when the
; one before has been up SHOW jiffies ----
pics    lda RP + WF_DK_READ
        cmp RP + WF_DK_WRITE
        beq pi_full             ; (nothing waits)
        lda ppage
        cmp #PIC_PAGES
        bcs pi_full             ; complete: it waits for its turn, and its pages for room
        lda RP + WF_DK_READ     ; the source: the ring's read page
        clc
        adc #>RINGP
        sta src + 1
        lda ppage               ; the destination: bitmap pages 0-31, screen 32-35, colours 36-39
        cmp #32
        bcs +
        adc hbmp                ; (C = 0)
        jmp pi_dst
+       cmp #36
        bcs +
        sec
        sbc #32
        clc
        adc hscr
        jmp pi_dst
+       sbc #36
        clc
        adc #>COLBUF
pi_dst  sta dst + 1
        ldy #0
        sty src
        sty dst
-       lda (src),y
        sta (dst),y
        iny
        bne -
        inc ppage
        lda RP + WF_DK_READ     ; the page free again
        clc
        adc #1
        cmp #RLEN_P
        bcc +
        lda #0
+       sta RP + WF_DK_READ
        jmp pics
pi_full lda ppage
        cmp #PIC_PAGES
        bne pi_ret
        lda shown               ; the first picture at once, the others after SHOW jiffies
        beq pi_show
        lda $a2
        sec
        sbc tshow
        cmp #SHOW
        bcs pi_show
pi_ret  rts
pi_show
-       lda $d011               ; below the picture
        bmi -
-       lda $d012
        cmp #250
        bcc -
        lda hbank               ; its VIC bank: a plain store, bits 2-7 at 0 (never a read-modify-
        sta $dd00               ; write: the bus lines read back as 1), between wf_service steps
        lda hd018
        sta $d018
        lda #$3b                ; multicolour bitmap
        sta $d011
        lda #$18
        sta $d016
        lda COLBUF + 1000
        sta $d021
        ldx #0                  ; its colours
-       lda COLBUF,x
        sta $d800,x
        lda COLBUF + 250,x
        sta $d800 + 250,x
        lda COLBUF + 500,x
        sta $d800 + 500,x
        lda COLBUF + 750,x
        sta $d800 + 750,x
        inx
        cpx #250
        bne -
        lda $a2
        sta tshow
        inc shown
        lda shown
        sta RES + 3
        lda #0                  ; the next picture into the other one
        sta ppage
        lda hidden
        eor #1
        sta hidden
        tax
        lda bmps,x
        sta hbmp
        lda scrs,x
        sta hscr
        lda banks,x
        sta hbank
        lda d018s,x
        sta hd018
pi_out  rts

PIC_PAGES = 40
hidden  .byte 0                 ; the picture being filled: 0 A, 1 B
hbmp    .byte >BMPA
hscr    .byte >SCRA
hbank   .byte %01
hd018   .byte $18
bmps    .byte >BMPA, >BMPB
scrs    .byte >SCRA, >SCRB
banks   .byte %01, %00          ; $dd00 bits 0-1: bank 2, bank 3
d018s   .byte $18, $38          ; screen $0400 / $0c00 in the bank, bitmap $2000
ppage   .byte 0                 ; the hidden picture's pages so far
shown   .byte 0
tshow   .byte 0

; ---- the digi ----
; dgo: once both digi rings hold PRIME pages (or their streams are over), the NMI starts:
; CIA 2 timer A every PERIOD cycles
dgo     lda dstart
        bne dg_out
        ldx #0
        jsr dg_ready
        bcc dg_out
        ldx #WF_DK_LEN
        jsr dg_ready
        bcc dg_out
        inc dstart
        lda #0
        sta ncur
        sta nstall
        sta nsrc + 1
        lda #>RINGA             ; (stream A's read page is 0)
        sta nsrc + 2
        lda #<nmi
        sta $0318
        lda #>nmi
        sta $0319
        lda #<(PERIOD - 1)
        sta $dd04
        lda #>(PERIOD - 1)
        sta $dd05
        lda #%00010001          ; continuous, force load, start
        sta $dd0e
        lda #$81                ; timer A's NMI on
        sta $dd0d
dg_out  rts
; dg_ready: stream X (record offset): C = 1 when it holds PRIME pages or is over
dg_ready
        lda RA + WF_DK_STAT,x
        bne dr_yes
        lda RA + WF_DK_WRITE,x  ; pages waiting: write - read, around the ring
        sec
        sbc RA + WF_DK_READ,x
        bcs +
        adc #RLEN_D
+       cmp #PRIME
        rts
dr_yes  sec
        rts

; nmi: a sample to the volume register; at a page's end that page is free again and the other
; stream's next page plays. An empty ring: the sample stays (a gap, counted); over and empty: the
; end. ~47 cycles a sample, ~90 at a page's end
nmi     pha
        lda $dd0d               ; (acknowledged)
        lda nstall
        bne nretry
nsrc    lda $ffff
        sta $d418
        .if CHECK
        clc
        adc ck1
        sta ck1
        clc
        adc ck2
        sta ck2
        .endif
        inc nsrc + 1
        beq npage
        pla
        rti
npage   txa
        pha
        ldx ncur
        lda RA + WF_DK_READ,x   ; the page free again
        clc
        adc #1
        cmp #RLEN_D
        bcc +
        lda #0
+       sta RA + WF_DK_READ,x
        txa                     ; the other stream
        eor #WF_DK_LEN
        sta ncur
        tax
        jmp nnext
nretry  txa
        pha
        ldx ncur
nnext   lda RA + WF_DK_READ,x
        cmp RA + WF_DK_WRITE,x
        beq nempty
        clc
        adc RA + WF_DK_RING,x
        sta nsrc + 2
        lda #0
        sta nstall
nout    pla
        tax
        pla
        rti
nempty  lda RA + WF_DK_STAT,x
        bne nend
        lda nstall
        bne nout
        inc nstall
        inc RES + 4
        bne nout
        inc RES + 5
        jmp nout
nend    lda #$01                ; over: the timer's NMI off
        sta $dd0d
        sta ndone
        sta nstall
        .if CHECK
        lda ck1
        sta RES + 6
        lda ck2
        sta RES + 7
        .endif
        jmp nout

dstart  .byte 0
ndone   .byte 0
ncur    .byte 0                 ; the stream playing: its record offset (0 or WF_DK_LEN)
nstall  .byte 0
ck1     .byte 0
ck2     .byte 0

; ---- text ----
text    lda #%11                ; VIC bank 0, the text screen (a plain store, as above)
        sta $dd00
        lda #$15
        sta $d018
        lda #$1b
        sta $d011
        lda #$c8
        sta $d016
        lda #0
        sta $d021
        rts
print   stx src
        sty src + 1
        ldy #0
-       lda (src),y
        beq +
        jsr $ffd2
        iny
        bne -
+       rts

title   .null $93, $05, "WULF64 DISK STREAMS", $0d, $0d, "THREE 1581S: 8, 9, 10", $0d
done    .null $93, $05, "DONE.", $0d
failed  .null $0d, "NEEDS THREE 1581S ON 8, 9 AND 10.", $0d

; ---- the job ----
job     .byte 0, 0, 0           ; units, bytes, parameters: unused
        .byte WF_DISK           ; +3
        .byte 0                 ; +4 the most pages a step: 20
        .word table             ; +5 the stream table
        .fill 6, 0              ; +7 .. +12
        .word package           ; +13 wfdisk.bin
        .word 0                 ; +15
fblock  .word 0
table   .byte 3
        .byte 8, TRACK, 0       ; drive 8: the digi's even pages
        .word DPAGES
        .byte >RINGA, RLEN_D
        .byte 0, 0, 0
        .word 0
        .byte 9, TRACK, 0       ; drive 9: its odd pages
        .word DPAGES
        .byte >RINGB, RLEN_D
        .byte 0, 0, 0
        .word 0
        .byte 10, TRACK, 0      ; drive 10: the pictures
        .word NPICS * PIC_PAGES
        .byte >RINGP, RLEN_P
        .byte 0, 0, 0
        .word 0
        .cerror * - table != 1 + 3 * WF_DK_LEN, "the stream records"
package .binary DISKBIN
        .cerror * > WF_SETUP, "the program runs into the framework"

        * = WF_SETUP
        .binary SETUPPRG, 2
        * = WF_RESIDENT
        .binary RESPRG, 2
