// wfready.asm - the C64 side of the ready-made drive programs (docs/ready-made.md) for
// KickAssembler, for programs in the short form. At the top of the program:
//
//      #define WULF_READY                      // a ready-made drive program, not one of your own:
//      .const wulf_ready = "points3d"          // points3d, balls3d, rotozoom, fractal or particles
//      #import "wfeasy.asm"
//      #import "wfready.asm"
//
// For each there is a macro with its frame, the names of its parameters (bytes that you set before
// wulf_frame) and, where it needs them, a macro that sends your object or texture. The programs
// themselves are in the release's prebuilt folder (tools/ready.py makes them).

#importonce

// ---- points3d ----
// Up to 64 points in space, turned about three axes, in perspective. Each comes back as x, y
// (255: off the screen) and depth (128: the middle, more is nearer)
.label points3d_turn = wulf_param        // three angles, 256 is the full circle
.label points3d_size = wulf_param + 3    // 128: a point 100 from the middle is about 60 pixels away
.label points3d_x = wulf_param + 4       // the middle on the screen
.label points3d_y = wulf_param + 5

.macro points3d(to, points) {
        .errorif points > 64, "points3d: at most 64 points, not " + points
        .eval wulf_params = 6
        wulf_linear(to, points, 3)
        .eval wulf_params = 0
}

// from: three signed bytes a point, at most 120 from the middle
.macro points3d_object(from, points) {
        wulf_send(from, 3 * (points), $0600, $1f00)
}

// ---- balls3d ----
// As points3d, for up to 32 points, in order: the nearest first, each with its number as a fourth
// byte
.label balls3d_turn = wulf_param         // as points3d's
.label balls3d_size = wulf_param + 3
.label balls3d_x = wulf_param + 4
.label balls3d_y = wulf_param + 5

.macro balls3d(to, points) {
        .errorif points > 32, "balls3d: at most 32 points, not " + points
        lda #points
        sta wulf_param + 6
        .eval wulf_params = 7
        wulf_linear(to, points, 4)
        .eval wulf_params = 0
}

.macro balls3d_object(from, points) {
        wulf_send(from, 3 * (points), $0640, $1f00)
}

// ---- rotozoom ----
// A texture of 16 x 16 points, turned and scaled, on a text screen: 80 x 50 points in four
// colours, a character is 2 x 2 of them
.label rotozoom_angle = wulf_param
.label rotozoom_zoom = wulf_param + 1    // 64: a point of the texture is about as large as a
.label rotozoom_x = wulf_param + 2       // character; the texture's place in the middle of the
.label rotozoom_y = wulf_param + 3       // screen, 16 a point

.macro rotozoom(to) {
        .eval wulf_params = 4
        wulf_columns(to, 40, 25)
        .eval wulf_params = 0
}

// from: 256 bytes, row by row// a point is $00, $55, $aa or $ff
.macro rotozoom_texture(from) {
        wulf_send(from, 256, $05c0, $1f00)
}

// the character set for it at place (2 KB, on a page): multicolour characters
.macro rotozoom_characters(place) {
        lda #>place
        sta store + 2
        ldx #0                          // the character
next:   txa                             // the top half: its bits 7-6 and 5-4, each point 4
        lsr                             // pixels wide
        lsr
        lsr
        lsr
        jsr half
        txa                             // the bottom half: 3-2 and 1-0
        and #15
        jsr half
        inx
        bne next
        jmp done
half:   tay
        lda pairs,y
        ldy #4
store:  sta place
        inc store + 1
        bne !+
        inc store + 2
!:      dey
        bne store
        rts
pairs:  .fill 16, (i >> 2) * $50 | (i & 3) * $05
done:
}

// ---- fractal ----
// The Mandelbrot set on a text screen. A character is how many steps its point took to get
// out, 0: it stays in
.label fractal_left = wulf_param         // words, $1000 is 1.0: the left edge, the top edge and
.label fractal_top = wulf_param + 2      // the distance from one character to the next
.label fractal_step = wulf_param + 4
.label fractal_limit = wulf_param + 6    // the most steps

.macro fractal(to) {
        .eval wulf_params = 7
        .eval wulf_assign = WF_INTERLEAVED
        wulf_columns(to, 40, 25)
        .eval wulf_params = 0
        .eval wulf_assign = WF_RANGES
}

// ---- particles ----
// A fountain of up to 255. Each comes back as x, y (255: off the screen) and its age (0-63
// frames)
.label particles_x = wulf_param          // where they come out
.label particles_y = wulf_param + 1
.label particles_power = wulf_param + 2  // how fast they rise
.label particles_spread = wulf_param + 3 // how far they go to the sides, in pixels
.label particles_gravity = wulf_param + 4

.macro particles(to, count) {
        .eval wulf_params = 5
        wulf_linear(to, count, 3)
        .eval wulf_params = 0
}
