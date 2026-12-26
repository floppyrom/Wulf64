; wfready.inc - the C64 side of the ready-made drive programs (docs/ready-made.md), for programs in
; the short form: include it after wfeasy.inc. The kernel is then the name of the one you use:
;
;       python3 tools/easy.py main.s points3d
;
; For each there is a macro with its frame, the names of its parameters (bytes that you set before
; wulf_frame) and, where it needs them, a macro that sends your object or texture.

; ---- points3d ----
; Up to 64 points in space, turned about three axes, in perspective. Each comes back as x, y
; (255: off the screen) and depth (128: the middle, more is nearer)
points3d_turn = wulf_param      ; three angles, 256 is the full circle
points3d_size = wulf_param + 3  ; 128: a point 100 from the middle is about 60 pixels away
points3d_x = wulf_param + 4     ; the middle on the screen
points3d_y = wulf_param + 5

points3d .macro to, points
        .cerror (\points) > 64, "points3d: at most 64 points, not ", \points
        #wulf_linear \to, \points, 3, 6
        .endm

; from: three signed bytes a point, at most 120 from the middle
points3d_object .macro from, points
        #wulf_send \from, 3 * (\points), $0600, $1f00
        .endm

; ---- balls3d ----
; As points3d, for up to 32 points, in order: the nearest first, each with its number as a fourth byte
balls3d_turn = wulf_param       ; as points3d's
balls3d_size = wulf_param + 3
balls3d_x = wulf_param + 4
balls3d_y = wulf_param + 5

balls3d .macro to, points
        .cerror (\points) > 32, "balls3d: at most 32 points, not ", \points
        lda #\points
        sta wulf_param + 6
        #wulf_linear \to, \points, 4, 7
        .endm

balls3d_object .macro from, points
        #wulf_send \from, 3 * (\points), $0640, $1f00
        .endm

; ---- rotozoom ----
; A texture of 16 x 16 points, turned and scaled, on a text screen: 80 x 50 points in four
; colours, a character is 2 x 2 of them
rotozoom_angle = wulf_param
rotozoom_zoom = wulf_param + 1  ; 64: a point of the texture is about as large as a character
rotozoom_x = wulf_param + 2     ; the texture's place in the middle of the screen, 16 a point
rotozoom_y = wulf_param + 3

rotozoom .macro to
        #wulf_columns \to, 40, 25, 4
        .endm

; from: 256 bytes, row by row; a point is $00, $55, $aa or $ff
rotozoom_texture .macro from
        #wulf_send \from, 256, $05c0, $1f00
        .endm

; the character set for it at place (2 KB, on a page): multicolour characters
rotozoom_characters .macro place
        lda #>(\place)
        sta _store + 2
        ldx #0                  ; the character
_next   txa                     ; the top half: its bits 7-6 and 5-4, each point 4 pixels wide
        lsr
        lsr
        lsr
        lsr
        jsr _half
        txa                     ; the bottom half: 3-2 and 1-0
        and #15
        jsr _half
        inx
        bne _next
        jmp _done
_half   tay
        lda _pairs,y
        ldy #4
_store  sta \place
        inc _store + 1
        bne +
        inc _store + 2
+       dey
        bne _store
        rts
_pairs  .byte (range(16) >> 2) * $50 | (range(16) & 3) * $05
_done
        .endm

; ---- fractal ----
; The Mandelbrot set on a text screen. A character is how many steps its point took to get out,
; 0: it stays in
fractal_left = wulf_param       ; words, $1000 is 1.0: the left edge, the top edge and the distance
fractal_top = wulf_param + 2    ; from one character to the next
fractal_step = wulf_param + 4
fractal_limit = wulf_param + 6  ; the most steps

fractal .macro to
        #wulf_columns \to, 40, 25, 7, 40, WF_INTERLEAVED
        .endm

; ---- particles ----
; A fountain of up to 255. Each comes back as x, y (255: off the screen) and its age (0-63
; frames)
particles_x = wulf_param        ; where they come out
particles_y = wulf_param + 1
particles_power = wulf_param + 2 ; how fast they rise
particles_spread = wulf_param + 3 ; how far they go to the sides, in pixels
particles_gravity = wulf_param + 4

particles .macro to, count
        #wulf_linear \to, \count, 3, 5
        .endm
