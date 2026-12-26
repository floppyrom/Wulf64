; tests/guards/host.s - reject invalid requests, then exercise the same paths with real data.
        .include "wulf64.inc"
RES     = $c000
        * = $0801
        .word +, 2026
        .null $9e, format("%d", start)
+       .word 0
start   lda #0
        sta RES
        ldx #0
        lda #$a5
-       sta ENDADDR,x           ; guard the page immediately after the resident
        inx
        bne -
        ldy #4
        jsr wf_dest
        sta RES + 1
        bcc fail
        ldx #0
        ldy #4
        jsr wf_dest2
        sta RES + 2
        bcc fail
        jsr wf_detect
        jsr wf_install
        bcs fail
        lda #WF_D8_ALONE
        jsr wf_wake
        sta RES + 3
        ldx #<state
        ldy #>state
        jsr wf_state
        bcs fail
        jsr send
        sta RES + 4
        bcc fail
        .if BCAST
        jsr cast
        sta RES + 5
        bcc fail
        .endif
        inc count               ; one byte and then an exact page
        jsr send
        bcs fail
        inc offset
        inc source
        dec count
        inc count + 1
        jsr send
        bcs fail
        .if BCAST
        inc length
        inc length + 1
        jsr cast
        bcs fail
        .endif
        lda #$aa
        bne done
fail    lda #$ee
done    sta RES
-       jmp -                   ; leave the drives installed for inspection
send    ldx #<data
        ldy #>data
        jmp wf_data
cast    ldx #<broadcast
        ldy #>broadcast
        jmp wf_bcast
state   .word $0500, $1800, 257
        .byte 1
data    .byte 0
offset  .word 0
source  .word $2000
count   .word 0
        .byte $ff
broadcast .word $1a00, $2200
length  .word 0
        .byte $ff

        * = $2000
        .byte (range(257) * 29 + 7) & 255
        * = $2200
        .byte (range(257) * 11 + 41) & 255
        * = WF_SETUP
        .binary SETUPPRG, 2
        * = WF_RESIDENT
        .binary RESPRG, 2
