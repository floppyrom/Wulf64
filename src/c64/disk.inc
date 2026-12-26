; disk.inc - disk streams (feature 'disk', docs/disk-streams.md): a WF_DISK job on a cluster of
; 1581s. The nodes run the disk package (src/drive/disk81.s, wfdisk.bin at job +13) and read
; their own disks; the C64 takes their pages into one ring per stream. Job +5 points to the
; stream table: a count (1-4), then a record of WF_DK_LEN bytes per stream (wfdefs.inc WF_DK_*).
;
;   dk_job (wf_job): every node a 1581, each stream on its own node, rings of 2 pages or more;
;       the package to every node.
;   dk_prime (wf_frame): the records reset (write and read page 0, pages to come, status), the
;       package started (WFP_CALL), a START per stream.
;   dk_step (wf_service): a CENSUS, then the next stream in turn whose node has pages and whose
;       ring has room: a READ of at most that many pages (20 at most). Every stream done or
;       failed: EXIT (the nodes back in their cores), C = 1.
; A ring of n pages holds n - 1: the page at the write index is never the program's.

FS_DISK = 5

dk_bad  jmp jb_bad
dk_job  lda fbigk               ; (not on the big free mode core)
        bne dk_bad
        lda jfpkg
        ora jfpkg + 1
        beq dk_bad
        ldx wf_nnodes           ; every node a 1581
-       lda wf_ntype - 1,x
        cmp #WF_1581
        bne dk_bad
        dex
        bne -
        lda jdest               ; the stream table
        sta zptr2
        lda jdest + 1
        sta zptr2 + 1
        ldy #0
        lda (zptr2),y
        beq dk_bad
        cmp #WFP_MAXNODES + 1
        bcs dk_bad
        sta dkn
        lda #0
        sta dkmask
        ldx #0
dj_rec  inc zptr2               ; (records from table + 1 on)
        bne +
        inc zptr2 + 1
+       lda zptr2
        sta dkrl,x
        lda zptr2 + 1
        sta dkrh,x
        ldy #WF_DK_DEV
        lda (zptr2),y
        jsr dk_node             ; its node's slot
        bcs dk_bad
        sta dkslot,x
        tay
        lda tbit,y              ; one stream per node
        and dkmask
        bne dk_bad
        lda tbit,y
        ora dkmask
        sta dkmask
        ldy #WF_DK_RLEN
        lda (zptr2),y
        cmp #2
        bcc dj_bad
        sbc #1                  ; C set: the last ring page must fit without wrapping into zero page
        dey                     ; WF_DK_RING
        clc
        adc (zptr2),y
        bcs dj_bad
        ldy #WF_DK_PAGES
        lda (zptr2),y
        iny
        ora (zptr2),y
        beq dj_next             ; no START for a zero-page stream
        ldy #WF_DK_TRACK
        lda (zptr2),y
        .if WFF_DKMAP
        and #~WF_DK_MAP & $ff   ; (the node's map: not part of the track)
        .endif
        beq dj_bad
        cmp #81
        bcs dj_bad
        iny                     ; WF_DK_SECTOR: 40 would leave a running drive with no pages
        lda (zptr2),y
        cmp #40
        bcc dj_next
dj_bad  jmp jb_bad
dj_next lda zptr2               ; the next record (- 1: the inc above)
        clc
        adc #WF_DK_LEN - 1
        sta zptr2
        bcc +
        inc zptr2 + 1
+       inx
        cpx dkn
        bne dj_rec
        lda #0
        sta jfree
        sta fsafe
        lda #$ff
        sta nmrole
        lda #1 << WF_1581
        jsr nodemask
        sta kmask
        lda jfpkg
        ldx jfpkg + 1
        jsr fupnl
        .if !WFF_DKXOR
        lda #$ff                ; (the receiver's bus constant: patched at the first READ)
        sta dkrxk
        .endif
        lda jfill + 1           ; job +15: an unrolled page receiver to write there (0: none)
        beq +
        jsr dk_gen
+       clc
        rts

; dk_node: A = a device: its node's slot (device - 8) and C = 0, or C = 1 when no node has it. Keeps
; X
dk_node ldy wf_nnodes
-       cmp wf_ndev - 1,y
        beq +
        dey
        bne -
        sec
        rts
+       sec
        sbc #8
        clc
        rts

; dk_rec: zptr2 = stream X's record. Keeps X
dk_rec  lda dkrl,x
        sta zptr2
        lda dkrh,x
        sta zptr2 + 1
        rts

dk_prime
        ldx #0                  ; the records: write and read 0, pages to come, the status
dp_rec  jsr dk_rec
        lda #0
        ldy #WF_DK_WRITE
        sta (zptr2),y
        ldy #WF_DK_READ
        sta (zptr2),y
        ldy #WF_DK_PAGES
        lda (zptr2),y
        ldy #WF_DK_LEFT
        sta (zptr2),y
        ldy #WF_DK_PAGES + 1
        lda (zptr2),y
        ldy #WF_DK_LEFT + 1
        sta (zptr2),y
        dey
        ora (zptr2),y
        beq +
        lda #0                  ; pages to come: running
        .byte $2c
+       lda #WF_DK_DONE         ; none: done at once
        ldy #WF_DK_STAT
        sta (zptr2),y
        inx
        cpx dkn
        bne dp_rec
        jsr x_ready             ; the package on every node
        lda #WFP_CALL
        jsr x_send
        lda #<FREEORG
        jsr x_send
        lda #>FREEORG
        jsr x_send
        jsr x_end
        ldy #2
        jsr delayms
        ldx #0
dp_start
        stx dks
        jsr dk_rec
        ldy #WF_DK_STAT
        lda (zptr2),y
        bne dp_next             ; (no pages: no START)
        lda #20
        sta dktry
dp_try  ldx dks
        lda dkslot,x
        ora #FC_START
        jsr dk_mark
        jsr fpoll
        bcs dp_ack
        dec dktry
        bne dp_try
        lda #WF_DK_ERROR        ; no answer: the stream fails
        ldy #WF_DK_STAT
        sta (zptr2),y
        jmp dp_next
dp_ack  ldy #WF_DK_TRACK        ; track, sector, pages (fbyte keeps Y)
-       lda (zptr2),y
        jsr fbyte
        iny
        cpy #WF_DK_PAGES + 2
        bne -
dp_next ldx dks
        inx
        cpx dkn
        bne dp_start
        lda #0
        sta dkcur
        lda #FS_DISK
        sta fstate
        clc
        rts

dk_step lda #CLOCK_ATN_HI
        sta x_atnhi
        ldx #0                  ; every stream over?
-       jsr dk_rec
        ldy #WF_DK_STAT
        lda (zptr2),y
        beq ds_run
        inx
        cpx dkn
        bne -
        lda #FC_EXIT            ; yes: the nodes back in their cores, the frame complete
        jsr dk_mark
        ldy #1
        jsr delayms
        lda #FS_IDLE
        sta fstate
        inc fdone
        sec
        rts
ds_run  jsr dk_census
        .if WFF_DKPRIO
        lda dkn                 ; (feature diskprio) of the running streams whose node is ready, the
        sta zt0                 ; one with the most room in its ring, the first in turn on a tie
        lda #0
        sta dkbest
        ldx dkcur
ds_look cpx dkn
        bcc +
        ldx #0
+       jsr dk_rec
        ldy #WF_DK_STAT
        lda (zptr2),y
        bne ds_skip
        ldy dkslot,x
        lda tbit,y
        and dkready
        beq ds_skip
        jsr dk_room
        cmp dkbest
        bcc ds_skip
        beq ds_skip
        sta dkbest
        stx dkbx
ds_skip inx
        dec zt0
        bne ds_look
        lda dkbest
        bne +
        clc                     ; none this time
        rts
+       ldx dkbx
        jsr dk_rec
        lda dkbest
        jmp ds_read
dkbest  .byte 0
dkbx    .byte 0
        .else
        lda dkn                 ; the next running stream in turn, its node ready, room in its ring
        sta zt0
        ldx dkcur
ds_look cpx dkn
        bcc +
        ldx #0
+       jsr dk_rec
        ldy #WF_DK_STAT
        lda (zptr2),y
        bne ds_skip
        ldy dkslot,x
        lda tbit,y
        and dkready
        beq ds_skip
        jsr dk_room
        bne ds_read
ds_skip inx
        dec zt0
        bne ds_look
        clc                     ; none this time
        rts
        .endif

; ds_read: stream X (zptr2), A = room in its ring: a READ of at most that many pages (20 at most,
; and at most job +4 when it is not 0)
ds_read stx dks
        cmp #21
        bcc +
        lda #20
+       ldy jlayout             ; job +4: the most pages a step (0: 20), for wf_poll's short steps
        beq dr_max
        cmp jlayout
        bcc dr_max
        lda jlayout
dr_max  sta dkkmax
        .if WFF_DKXOR
        lda #0                  ; (feature diskxor: the data comes xored with the bus constant
                                ; already)
        .else
        lda CIA2_PRA            ; the bus constant the eor loop takes off (as xeor.s xe_bank): the
                                ; VIC
        and #7                  ; bank's and the RS-232 output's bits, the ATN input at pairs 2, 4
        sta dkk + 1
        lsr a
        lsr a
        eor dkk + 1
        eor #8
        .endif
        sta dke_j0 + 1
        sta dke_j1 + 1
        sta dke_j2 + 1
        sta dke_j3 + 1
        .if !WFF_DKXOR
        ldy jfill + 1           ; the unrolled receiver's copy of it, when it changed
        beq +
        cmp dkrxk
        beq +
        jsr dk_patch
        ldx dks
        .endif
+       lda dkslot,x
        ora #FC_READ
        jsr dk_mark
        jsr fpoll
        bcs +
        clc                     ; (no answer after all: the next call)
        rts
+       lda dkkmax
        jsr fbyte
        ldx #8                  ; the node asserts DATA (busy) after the byte
-       dex
        bne -
        lda #<dkk               ; its count: a block of one byte
        ldx #>dkk
        ldy #1
        jsr dk_block
        ldx dks
        jsr dk_rec
        lda dkk
        beq ds_err              ; (0, more than asked, or $ff: the drive could not read)
        cmp dkkmax
        beq ds_page
        bcs ds_err
ds_page ldy #WF_DK_WRITE        ; the page: ring + write
        lda (zptr2),y
        ldy #WF_DK_RING
        clc
        adc (zptr2),y
        sta dkpg
        lda jfill + 1           ; (zptr2: the receive's pointer meanwhile)
        bne +
        jsr dk_page
        jmp ++
+       jsr dk_pagef
+
        ldx dks
        jsr dk_rec
        ldy #WF_DK_WRITE        ; write + 1, around the ring
        lda (zptr2),y
        clc
        adc #1
        ldy #WF_DK_RLEN
        cmp (zptr2),y
        bcc +
        lda #0
+       ldy #WF_DK_WRITE
        sta (zptr2),y
        ldy #WF_DK_LEFT         ; a page less to come
        lda (zptr2),y
        sec
        sbc #1
        sta (zptr2),y
        iny
        lda (zptr2),y
        sbc #0
        sta (zptr2),y
        dey
        ora (zptr2),y
        bne +
        lda #WF_DK_DONE
        ldy #WF_DK_STAT
        sta (zptr2),y
+       dec dkk
        bne ds_page
        inx                     ; the next turn starts after this stream
        stx dkcur
        clc
        rts
ds_err  lda #WF_DK_ERROR
        ldy #WF_DK_STAT
        sta (zptr2),y
        clc
        rts

; dk_room: A = free pages in stream zptr2's ring (length - 1 - used); Z set when none
dk_room ldy #WF_DK_WRITE
        lda (zptr2),y
        ldy #WF_DK_READ
        sec
        sbc (zptr2),y
        bcs +
        ldy #WF_DK_RLEN
        adc (zptr2),y           ; (C = 0)
+       sta zt1
        ldy #WF_DK_RLEN
        lda (zptr2),y
        clc
        sbc zt1                 ; length - used - 1
        rts

; dk_block: Y bytes (1-128) to A/X: DATA released (the node's sender is ready), the go edge, x_block
dk_block
        sta dkb
        stx dkb + 1
        sty dkbn
-       bit CIA2_PRA
        bpl -
        ldx #XG_G1
-       dex
        bne -
        lda #CLOCK_ATN_LO
        sta CIA2_DDRA
        ldx #XG_G2
-       dex
        bne -
        lda dkb                 ; xb_store = dest + n - 256, Y = 255 - n
        clc
        adc dkbn
        sta xb_store + 1
        lda dkb + 1
        adc #0
        sec
        sbc #1
        sta xb_store + 2
        lda #255
        sec
        sbc dkbn
        tay
        jmp x_block

; dk_page: a page (one 256-byte block) to page dkpg with the loader's eor loop (src/c64/ldr.s e_*,
; from xeor.s): 64 cycles a byte against x_block's 72. The node's sender is disk81.s's (ldr81.s's),
; whose answers the loop's 12-cycle edges allow (x64sc-validated with the loader). Out: after the
; final edge (ATN asserted), as x_block
dk_page lda #$100 - $37         ; the pointer: destination - $37 (Y = CLOCK_ATN_HI = $37)
        sta zptr2
        ldx dkpg
        dex
        stx zptr2 + 1
        lda #256 / 4
        sta dkec
-       bit CIA2_PRA            ; DATA released: the node has the block
        bpl -
        ldx #XG_G1
-       dex
        bne -
        lda #CLOCK_ATN_LO       ; the go edge
        sta CIA2_DDRA
        ldx #4                  ; (the node's first pair)
-       dex
        bne -
        ldx #CLOCK_ATN_LO
        ldy #CLOCK_ATN_HI
        lda CIA2_PRA            ; the first pair
        sty CIA2_DDRA           ; edge 1
        jmp dke_c0
; the loop: four bytes a round; samples shifted two places and xored into the last, the bus
; constant off with one eor. In: zptr2, dkec rounds, X/Y the two ATN states, A the first pair
dke_b0  lda CIA2_PRA
        sty CIA2_DDRA
dke_c0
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
dke_j0 eor #0
        sta (zptr2),y
        inc zptr2
        bne +
        inc zptr2 + 1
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
dke_j1 eor #0
        sta (zptr2),y
        inc zptr2
        bne +
        inc zptr2 + 1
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
dke_j2 eor #0
        sta (zptr2),y
        inc zptr2
        bne +
        inc zptr2 + 1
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
dke_j3 eor #0
        sta (zptr2),y
        inc zptr2
        bne +
        inc zptr2 + 1
+
        dec dkec
        beq +
        jmp dke_b0
+       lda CIA2_PRA
        sty CIA2_DDRA           ; the final edge
        rts
        .cerror CLOCK_ATN_HI != $37, "dk_page takes Y = CLOCK_ATN_HI as the store offset $37"

; ---- the unrolled page receiver (job +15): WF_DK_RXLEN bytes written by dk_gen, 256 times the
; eor loop's byte (dk_page's, with no loop or round counter), the pointer's carry in place after
; byte 54 (destination - $37 crosses its page there: the destination is a page), then the final
; edge. 57 cycles a byte against dk_page's 64; the edges as the eor loop's, 12 cycles apart, each
; read 8 after its edge, and 21 between a byte's last edge and the next one's first. With feature
; diskxor the data on the disks is xored with the bus constant already (diskimg.py bus_constant): no
; eor, WF_DK_RXLENX bytes, 55 cycles a byte, 19 between a byte's last edge and the next one's first
DKT_K   = 31                    ; the bus constant's place in a byte's code
dkt     lda CIA2_PRA            ; pair 1, then edge 1 (ATN asserted)
        sty CIA2_DDRA
        lsr a
        lsr a
        eor CIA2_PRA            ; pair 2
        stx CIA2_DDRA
        lsr a
        lsr a
        eor CIA2_PRA            ; pair 3
        sty CIA2_DDRA
        lsr a
        lsr a
        eor CIA2_PRA            ; pair 4
        stx CIA2_DDRA
        .if !WFF_DKXOR
dkt_eor eor #0                  ; the bus constant (patched)
        .endif
        sta (zptr2),y
        inc zptr2
dkt_end
        .if WFF_DKXOR
        .cerror dkt_end - dkt != 34, "the receiver's byte code"
        .else
        .cerror dkt_end - dkt != 36 || dkt_eor + 1 - dkt != DKT_K, "the receiver's byte code"
        .endif
dkt_fin lda CIA2_PRA            ; the final edge
        sty CIA2_DDRA
        rts
dkt_fin_end
        .cerror 256 * (dkt_end - dkt) + 2 + dkt_fin_end - dkt_fin != (WFF_DKXOR ? WF_DK_RXLENX : WF_DK_RXLEN), "WF_DK_RXLEN"

; dk_gen: the receiver at job +15 (zptr2 the write pointer, X the byte)
dk_gen  lda jfill
        sta zptr2
        lda jfill + 1
        sta zptr2 + 1
        ldx #0
dg_byte ldy #0
-       lda dkt,y
        sta (zptr2),y
        iny
        cpy #dkt_end - dkt
        bne -
        tya
        jsr dg_skip
        cpx #54                 ; after byte 54: inc zptr2 + 1
        bne +
        ldy #0
        lda #$e6
        sta (zptr2),y
        iny
        lda #zptr2 + 1
        sta (zptr2),y
        lda #2
        jsr dg_skip
+       inx
        bne dg_byte
        ldy #dkt_fin_end - dkt_fin - 1
-       lda dkt_fin,y
        sta (zptr2),y
        dey
        bpl -
        rts
dg_skip clc                     ; zptr2 + A
        adc zptr2
        sta zptr2
        bcc +
        inc zptr2 + 1
+       rts

        .if !WFF_DKXOR
; dk_patch: A = the bus constant into all 256 bytes' code (dkrxk keeps it). Keeps A
dk_patch
        sta dkrxk
        ldy jfill
        sty zptr2
        ldy jfill + 1
        sty zptr2 + 1
        ldx #0
-       ldy #DKT_K
        sta (zptr2),y
        pha
        lda #36
        cpx #54
        bne +
        lda #38
+       jsr dg_skip
        pla
        inx
        bne -
        rts
        .endif

; dk_pagef: a page to page dkpg through the unrolled receiver (as dk_page)
dk_pagef
        lda #$100 - $37         ; the pointer: destination - $37 (Y = CLOCK_ATN_HI = $37)
        sta zptr2
        ldx dkpg
        dex
        stx zptr2 + 1
-       bit CIA2_PRA            ; DATA released: the node has the block
        bpl -
        ldx #XG_G1
-       dex
        bne -
        lda #CLOCK_ATN_LO       ; the go edge
        sta CIA2_DDRA
        ldx #4                  ; (the node's first pair)
-       dex
        bne -
        ldx #CLOCK_ATN_LO
        ldy #CLOCK_ATN_HI
        jmp (jfill)             ; (its rts returns from dk_pagef)

; dk_mark: fmark; with WF_JF_IDLE (the nodes compute in their waits: disk81.s IDLE) a slow marker:
; ATN asserted, then each of its CLK phases held about 100 cycles, so that a node that looks at
; the bus only between its idle steps (100 drive cycles at most) sees every one. Keeps Y
dk_mark pha
        lda jflags
        and #WF_JF_IDLE
        bne +
        pla
        jmp fmark
+       pla
        sta fhdr
        lda #DDRA_CLEAR
        sta CIA2_DDRA
        jsr dk_wait
        ldx #6
-       lda #DDRA_CLEAR & ~SER_CLK_OUT
        sta CIA2_DDRA
        jsr dk_wait
        lda #DDRA_CLEAR
        sta CIA2_DDRA
        jsr dk_wait
        dex
        bne -
        jmp fmark_hdr
dk_wait sty dksy                ; about 100 cycles. Keeps X and Y
        ldy #DK_SLOW
-       dey
        bne -
        ldy dksy
        rts
DK_SLOW = 15                    ; (dk_wait: about 100 cycles with its call)

dk_census
        lda #FC_CENSUS          ; which nodes have pages
        jsr dk_mark
        lda #0
        sta zt0
        sta dkready
-       jsr fpoll
        ror dkready
        inc zt0
        lda zt0
        cmp #WFP_MAXNODES
        bne -
        lda dkready             ; (slot 0 in bit 4: down to bit 0)
        lsr a
        lsr a
        lsr a
        lsr a
        sta dkready
        rts

; dk_uninstall (wf_park, wf_uninstall): diskend.inc, after the transfer code (its page-aligned
; loops keep their places)

dkn     .byte 0                 ; streams
dkmask  .byte 0                 ; their nodes' slots
dkrl    .fill WFP_MAXNODES      ; each stream's record
dkrh    .fill WFP_MAXNODES
dkslot  .fill WFP_MAXNODES      ; its node's slot
dkcur   .byte 0                 ; the stream to look at first
dks     .byte 0
dkready .byte 0
dktry   .byte 0
dkkmax  .byte 0
dkk     .byte 0, 0           ; the count block; +1 scratch
dkec    .byte 0                 ; the eor loop's rounds
dkrxk   .byte 0                 ; the bus constant in the unrolled receiver
dksy    .byte 0
dkpg    .byte 0
dkb     .word 0
dkbn    .byte 0
