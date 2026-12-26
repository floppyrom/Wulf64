; particles.s - a fountain of 85 particles, with the ready-made drive program particles. The
; joystick in port 2 moves it, fire makes it rise higher. A key ends it.
;
;       python3 tools/easy.py examples/ready/particles.s particles

        .include "wfeasy.inc"
        .include "wfready.inc"

COUNT   = 85
new     = $5000                 ; the particles as the drives send them: x, y, age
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
        #particles new, COUNT           ; a frame: 85 particles
        lda #128
        sta particles_x
        lda #196
        sta particles_y
        lda #130
        sta particles_spread
        lda #235
        sta particles_gravity
        lda #245
        sta particles_power
loop    #wulf_frame
        #wulf_wait
shown   #dots new, old, COUNT, 0        ; large dots, all of them
        lda $dc00                       ; the joystick: left, right
        lsr
        lsr
        lsr
        ldx particles_x
        bcs +
        cpx #40
        bcc +
        dex
        dex
+       lsr
        bcs +
        cpx #216
        bcs +
        inx
        inx
+       stx particles_x
        ldx #235
        lsr
        bcs +                           ; fire: less gravity
        ldx #160
+       stx particles_gravity
        jsr GETIN
        beq loop
        #wulf_stop
        jmp $ff81

        .include "dots.inc"
; one colour a row, * 16
dot_colours .byte $10, $10, $10, $10, $10, $10, $10, $10, $10, $d0, $d0, $30, $30
        .byte $30, $30, $30, $e0, $e0, $e0, $e0, $e0, $e0, $60, $60, $60

        .include "wfend.inc"
