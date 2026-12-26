; bcast81.inc - the broadcast receiver, part of the 1581 core at WFP_BCAST81: bytes from the C64
; to the nodes at once, 2 bits per ATN edge (DATA and CLK set with the edge), about 85 C64 cycles
; per byte against 370 for command bytes. The C64 starts it with WFP_CALL to WFP_BCAST81 (wf_bcast,
; wf_kernel and wf_data on clusters of 1581s), then sends the node mask, the address, the length
; (low byte, pages counting a partial one) and the bytes. Nodes outside the mask take the bytes at
; the same pace and write them into ROM ($c000 up, so up to 16 KB). No handshake: the C64 leaves at
; least 16 cycles between edges and 32 after a byte's last one; a 1581 needs about 12 us per edge,
; 19 us after the second and 30 us after the last (2 MHz).
;
; 1581 only: on the 1541 family the ATN acknowledge circuit pulls DATA whenever ATN differs from
; the drive's acknowledge bit, so a stream that toggles ATN would have the drive corrupt the DATA
; bits it reads.
;
; Needs PORT ($4001), getbyte (keeps X and Y) and myslot. Zero page $20-$25 (wfn_param: free
; between frames).

bptr    = $20
bcnthi  = $22
bpor    = $23                   ; $c0 when the bytes are not for this node: ROM
incom   = $24
bpair   = $25

        jsr getbyte             ; node mask
        ldx myslot
-       lsr a                   ; C = this node's bit
        dex
        bpl -
        lda #0
        bcs +
        lda #$c0                ; not for this node: into ROM
+       sta bpor
        jsr getbyte             ; address
        sta bptr
        jsr getbyte
        ora bpor
        sta bptr + 1
        jsr getbyte             ; length: low byte, pages
        tax
        jsr getbyte
        sta bcnthi
        ldy #0
b_byte  lda #2                  ; two pairs of edges per byte
        sta bpair
b_pair
-       bit PORT                ; edges 0, 2: ATN released
        bmi -
        lda PORT
        lsr a
        ror incom
        lsr a
        lsr a
        ror incom
-       bit PORT                ; edges 1, 3: ATN asserted
        bpl -
        lda PORT
        lsr a
        ror incom
        lsr a
        lsr a
        ror incom
        dec bpair
        bne b_pair
        lda incom
        sta (bptr),y
        iny
        bne +
        inc bptr + 1
+       dex
        bne b_byte
        dec bcnthi
        bne b_byte
; The final payload may already release DATA while CLK is still asserted.
; Wait for the sender's idle transition before getbyte can sample it as a bit.
        lda #CLK_IN
-       bit PORT
        bne -
        rts                     ; the core's command loop takes over
