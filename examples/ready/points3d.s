; points3d.s - a double helix of 64 dots that the drives turn, with the ready-made drive program
; points3d. A key ends it.
;
;       python3 tools/easy.py examples/ready/points3d.s points3d

        .include "wfeasy.inc"
        .include "wfready.inc"

COUNT   = 64
new     = $5000                 ; the dots as the drives send them: x, y, depth
old     = $5100                 ; and those on the screen
GETIN   = $ffe4                 ; KERNAL: a key (0: none)

        #wulf_basic start
start   jsr dots_on
        ldx #0                  ; no dots on the screen yet
        lda #$ff
-       sta old,x
        inx
        bne -
        #wulf_start                     ; find the drives, start them, send the drive program
        #points3d_object object, COUNT   ; the object: three signed bytes a dot
        #points3d new, COUNT             ; a frame: 64 dots
        lda #150
        sta points3d_size
        lda #128                        ; the middle of the screen
        sta points3d_x
        lda #100
        sta points3d_y
loop    #wulf_frame
        #wulf_wait
shown   #dots new, old, COUNT, 128       ; the front half in large dots
        lda points3d_turn + 1           ; turn a little further
        clc
        adc #5
        sta points3d_turn + 1
        inc points3d_turn
        inc points3d_turn + 2
        jsr GETIN
        beq loop
        #wulf_stop
        jmp $ff81

        .include "dots.inc"
; one colour a row, * 16
dot_colours .byte $60, $60, $60, $e0, $e0, $e0, $e0, $30, $30, $30, $d0, $d0, $10
        .byte $d0, $d0, $30, $30, $30, $e0, $e0, $e0, $e0, $60, $60, $60

; two strands of 32 dots round the y axis
object  .for i := 0, i < COUNT, i += 1
around  := (i >> 1) * pi / 9 + (i & 1) * pi
        .char round(48 * cos(around)), (i >> 1) * 7 - 108, round(48 * sin(around))
        .endfor

        .include "wfend.inc"
