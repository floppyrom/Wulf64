; peer81.s - the peer library for the 1581: drive to drive windows
; (docs/drive-to-drive.md). Every node of the cluster has it at the same address in its kernel
; memory (a variant of the kernel set, type 1581, every role); the C64 opens a window with wf_peer
; (WFP_CALL to PEERORG, then talker slot, address, count) and keeps every line released: the
; talker sends count bytes (0: 256) from address, the others store them at the same address. Then
; every node returns to the core's command loop and the lines are quiet; wf_peer_wait sees that.
;
; Build: tools/build.py peer(org): PEER_TALK and PEER_LIST are tools/peergen.py's block code,
; PEERB bytes per block. The address must be page aligned on the talker (lax (zp),y).

        .cpu "6502i"
        .weak
PEERORG = $1e00
PEERB   = 32
        .endweak
WF_TYPE = WF_1581
        .include "wfkernel.inc"

PORT    = $4001                 ; bit 0 DATA in, 1 DATA out, 2 CLK in, 3 CLK out
myslot  = $37                   ; src/drive/corejob.inc: device - 8
getbyte = WFP_GETBYTE81

wend    = $10                   ; zero page $10-$17: free beside the 1581 core
wtalk   = $11
t       = $12
u       = $13
hidx    = $14
bptr    = $15                   ; 2 bytes
ptr     = bptr
bcnt    = $17

        * = PEERORG - 2
        .word PEERORG
        jsr getbyte             ; the window: talker slot, address, count
        sta wtalk
        jsr getbyte
        sta bptr
        jsr getbyte
        sta bptr + 1
        jsr getbyte
        sta bcnt
        lda #2                  ; not ready yet: DATA low
        sta PORT
        ldy #0
        lda wtalk
        cmp myslot
        beq w_send
        lda #4                  ; a listener: until the C64 has released the lines
-       bit PORT
        bne -
w_rb    jsr w_len
        lda #0                  ; ready: DATA released
        sta PORT
        lda #4
-       bit PORT                ; the sync edge (CLK low)
        beq -
        .include PEER_LIST      ; the block, then DATA low (busy)
w_lend
        .cerror (>ll5) != (>w_lend), "the listener's loop crosses a page"
        cpy bcnt
        beq w_done
        jmp w_rb
w_send  lda #0                  ; ready myself
        sta PORT
w_tb    jsr w_len
        lax (bptr),y            ; byte Y prepared (peergen.PREP)
        lsr a
        lsr a
        lsr a
        lsr a
        sta hidx
        lda #$0f
        sbx #0
-       lda PORT                ; until every listener is ready and the C64 has let go
        lsr a
        bcs -
        lda #8                  ; the sync edge
        sta PORT
        .include PEER_TALK      ; the block; the lines released at its end
w_tend
        .cerror (>tl5) != (>w_tend), "the talker's loop crosses a page"
        cpy bcnt
        beq w_done
        jmp w_tb
w_done  lda #0                  ; lines released; the core's command loop takes over
        sta PORT
        rts

; wend = Y + this block's length: PEERB, or what is left of the count (0: 256)
w_len   sty t
        lda bcnt
        sec
        sbc t
        beq +                   ; 256 left
        cmp #PEERB
        bcc ++
+       lda #PEERB
+       clc
        adc t
        sta wend
        rts
        .align 16               ; no indexed read crosses a page
PE0     .byte ((range(16) & 5) << 1)
PE1     .byte (((range(16) >> 1) & 5) << 1)
PHI     .byte range(16) << 4
        .cerror (>PE0) != (>(PHI + 15)), "the peer tables cross a page"
peer_end
        .cerror peer_end > WFK_END, "the peer library runs past the kernel memory"
