; diskend.inc - disk streams (feature disk): stopping them at wf_park and wf_uninstall. Included
; by resident.s after xfer.s, so that this code, run once at the end, never moves the transfer
; loops that must not cross a page.

; A drive reading a side cannot hear EXIT. At wf_park or wf_uninstall wait for every
; running stream to report a buffered page or a read error. Neither needs a free ring
; slot. Completed streams and failed STARTs have nothing to report. A node that never
; answers (switched off, unplugged) bounds the wait: after DU_WRAPS wraps of the raster
; line's low byte (two a frame: about 10 s) EXIT goes anyway, as it did before the wait,
; and a node still reading misses it.
DU_WRAPS = 1024                 ; (a multiple of 256)
dk_uninstall
        inc fbusy               ; wf_poll must not start a READ after the census
        lda fstate
        cmp #FS_DISK
        bne du_idle
        lda #0
        sta duf
        sta dulin
        lda #>DU_WRAPS
        sta duf + 1
du_wait lda $d012               ; the raster line's low byte lower than last time: a wrap
        cmp dulin
        sta dulin
        bcs +
        inc duf
        bne +
        dec duf + 1
        beq du_exit
+       jsr dk_census
        ldx #0
-       jsr dk_rec
        ldy #WF_DK_STAT
        lda (zptr2),y
        bne +
        ldy dkslot,x
        lda tbit,y
        and dkready
        beq du_wait
+       inx
        cpx dkn
        bne -
du_exit lda #FC_EXIT
        jsr dk_mark
        ldy #2
        jsr delayms
        lda #FS_IDLE
        sta fstate
du_idle dec fbusy
        rts
duf     .word 0                 ; dk_uninstall: the wraps left (counting down)
dulin   .byte 0                 ; and the raster line's low byte last seen
