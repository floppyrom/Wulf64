; rotozoom.s - a floppy disk, turning and zooming over the whole screen, with the ready-made drive
; program rotozoom. A key ends it.
;
;       python3 tools/easy.py examples/ready/rotozoom.s rotozoom

        .include "wfeasy.inc"
        .include "wfready.inc"

CHARSET = $2000
SCREENS = $3000                 ; two of them, $3000 and $3400: one is shown, one is drawn
GETIN   = $ffe4                 ; KERNAL: a key (0: none)

        #wulf_basic start
start   jsr screen_on
        #wulf_start                     ; find the drives, start them, send the drive program
        #rotozoom_texture disk          ; the texture: 16 x 16 points
        #rotozoom SCREENS               ; a frame: a screen of characters
loop    #wulf_frame
        #wulf_wait
shown   lda wulf_number                 ; show it, and draw into the other one next
        and #1
        bne +
        lda #$c8                        ; the screen at $3000, the characters at $2000
        sta $d018
        #wulf_dest SCREENS + $400
        jmp ++
+       lda #$d8
        sta $d018
        #wulf_dest SCREENS
+       lda rotozoom_angle
        clc
        adc #3
        sta rotozoom_angle
        inc rotozoom_x
        lda wulf_number                 ; in and out
        and #63
        tax
        lda zooms,x
        sta rotozoom_zoom
        jsr GETIN
        beq loop
        #wulf_stop
        jmp $ff81

screen_on
        #rotozoom_characters CHARSET
        lda #0
        tax
-       sta SCREENS,x
        sta SCREENS + $100,x
        sta SCREENS + $200,x
        sta SCREENS + $300,x
        inx
        bne -
        lda #8                  ; multicolour, %11 black
-       sta $d800,x
        sta $d900,x
        sta $da00,x
        sta $dae8,x
        inx
        bne -
        lda #6                  ; %00 blue, the ground
        sta $d020
        sta $d021
        lda #14                 ; %01 light blue, the disk
        sta $d022
        lda #1                  ; %10 white, its label
        sta $d023
        lda #$18                ; multicolour characters
        sta $d016
        lda #$c8
        sta $d018
        rts

zooms   .byte 70 - 50 * cos(range(64) * pi / 32)

        .enc "texture"
        .cdef "..", $00
        .cdef "oo", $55
        .cdef "::", $aa
        .cdef "##", $ff
disk    .text "................"
        .text ".oooooooooooooo."
        .text ".o##ooooooo##oo."
        .text ".o##ooo##oo##oo."
        .text ".o##ooo##oo##oo."
        .text ".o##ooo##oo##oo."
        .text ".o##ooooooo##oo."
        .text ".oooooooooooooo."
        .text ".oooooooooooooo."
        .text ".oo::::::::::oo."
        .text ".oo:########:oo."
        .text ".oo::::::::::oo."
        .text ".oo:######:::oo."
        .text ".oo::::::::::oo."
        .text ".oo::::::::::oo."
        .text "................"
        .enc "none"

        .include "wfend.inc"
