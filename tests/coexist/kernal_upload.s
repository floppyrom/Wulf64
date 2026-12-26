; kernal_upload.s - put drive code into a drive with the KERNAL serial routines, then start it.
; Used before anything takes the bus over (KERNAL ROM on, KERNAL IRQ may run).
;
;   lda #9 : sta up_dev                         ; device
;   lda #<code : sta up_src : lda #>code : sta up_src + 1
;   lda #<$0500 : sta up_dst : lda #>$0500 : sta up_dst + 1
;   lda #16 : sta up_n                          ; 32-byte pieces (16 = 512 bytes)
;   jsr up_write                                ; "M-W" per piece; returns KERNAL STATUS in A
;   lda #<$0500 : ldx #>$0500 : jsr up_exec      ; "M-E"
;
; The DOS commands are plain PETSCII: assemble with 64tass -a and keep the letters lower case
; in the source ("m-w" becomes $4d $2d $57).

LISTEN  = $ffb1
SECOND  = $ff93
CIOUT   = $ffa8
UNLSN   = $ffae
STATUS  = $90

up_src  = $fb           ; zeropage pointer, 2 bytes
up_dst  = $fd           ; 2 bytes

up_write
-       jsr up_listen
        lda #"m"
        jsr CIOUT
        lda #"-"
        jsr CIOUT
        lda #"w"
        jsr CIOUT
        lda up_dst
        jsr CIOUT
        lda up_dst + 1
        jsr CIOUT
        lda #32
        jsr CIOUT
        ldy #0
-       lda (up_src),y
        jsr CIOUT
        iny
        cpy #32
        bne -
        jsr UNLSN
        clc
        lda up_src
        adc #32
        sta up_src
        bcc +
        inc up_src + 1
+       clc
        lda up_dst
        adc #32
        sta up_dst
        bcc +
        inc up_dst + 1
+       dec up_n
        bne --
        lda STATUS
        rts

up_exec sta up_tmp
        stx up_tmp + 1
        jsr up_listen
        lda #"m"
        jsr CIOUT
        lda #"-"
        jsr CIOUT
        lda #"e"
        jsr CIOUT
        lda up_tmp
        jsr CIOUT
        lda up_tmp + 1
        jsr CIOUT
        jmp UNLSN

up_listen
        lda up_dev
        jsr LISTEN
        lda #$6f                ; secondary address 15, the command channel
        jmp SECOND

up_dev  .byte 0
up_n    .byte 0
up_tmp  .word 0
