# Ready-made drive programs

Five programs for the drives, ready to use: you send them a few parameters for each frame and get the
results back in C64 memory. No code for the drives to write, and all of them run on every drive type.

![Points in 3D, balls sorted by depth, a rotozoomer, the Mandelbrot set, a fountain of
particles](images/ready-made.png)

| Name | What the drives compute | You get |
| --- | --- | --- |
| [`points3d`](#points3d) | up to 64 points in space, turned about three axes, in perspective | x, y and depth of each point |
| [`balls3d`](#balls3d) | the same for up to 32, in order, the nearest first | x, y, depth and number: for sprites |
| [`rotozoom`](#rotozoom) | a texture, turned and zoomed | a text screen of 80 x 50 points in four colours |
| [`fractal`](#fractal) | the Mandelbrot set, any part of it | a text screen, a character for each number of steps |
| [`particles`](#particles) | a fountain of up to 255 particles | x, y and age of each particle |

[`examples/ready`](../examples/ready/README.md) has a program for each of them, with its disk image in
the release.

## Using one

In a program in the [short form](short-form.md), include `wfready.inc` too. This turns 64 points:

<!-- check: skip -->
```asm
        .include "wfeasy.inc"
        .include "wfready.inc"
RESULT  = $5000
        #wulf_basic start
start   #wulf_start                     ; find the drives, start them, send the drive program
        #points3d_object object, 64     ; your object, once
        #points3d RESULT, 64            ; a frame: 64 points, to RESULT
        lda #128
        sta points3d_size               ; the parameters: set them before a frame
        sta points3d_x
        lda #100
        sta points3d_y
loop    #wulf_frame
        #wulf_wait                      ; x, y and depth of every point are at RESULT
        jsr draw                        ; your own routine
        inc points3d_turn + 1           ; turn it for the next frame
        jmp loop
draw    rts
object  .char -50, 0, 50                ; three signed bytes a point ...
        .fill 63 * 3, 0
        .include "wfend.inc"
```

Its name goes where your own `kernel.s` would:

```sh
python3 tools/easy.py main.s points3d
```

In **KickAssembler** `wfready.asm` has the same macros and names; the drive programs come as files from
the release's `prebuilt` folder. At the top of your program, before the rest of the short form:

```c
#define WULF_READY
.const wulf_ready = "points3d"
#import "wfeasy.asm"
#import "wfready.asm"
```

[`examples/kickass/rotozoom.asm`](../examples/kickass/rotozoom.asm) is a complete one. For **any other
assembler** put `points3d1541.bin` and `points3d1581.bin` into a kernel set ([`wf_kernel`](c64-api.md#wf_kernel)),
describe the frame with [`wf_job`](c64-api.md#wf_job) and send the object with
[`wf_state` and `wf_data`](c64-api.md#wf_state-wf_data-wf_slot); the numbers you need are below.
`python3 tools/ready.py prebuilt` makes the files in a clone of the repository.

## How fast they are

Frames a second, measured in x64sc on a PAL C64 with the programs of `examples/ready`: from the start of
a frame to its last byte.

| Program | One 1541 | Four 1541s | One 1581 | Four 1581s |
| --- | --- | --- | --- | --- |
| `points3d`, 64 points | 5.3 | 15 | 21 | 38 |
| `balls3d`, 8 balls | 26 | 42 | 82 | 98 |
| `rotozoom` | 2.7 | 5.7 | 4.7 | 7.8 |
| `fractal`, the whole set, 31 steps | 0.1 | 0.4 | 0.4 | 1.4 |
| `particles`, 85 particles | 8.8 | 21 | 16 | 30 |

Two things to know before you choose. The bus is the limit: `rotozoom` sends 1,000 bytes a frame, and with
four 1581s most of its time goes into that, so more drives help it little. And where little is computed for
each byte, a C64 program written for the purpose can be as fast alone. `fractal` is the other extreme:
there the drives do nearly all the work. In every case the C64 is free while the drives compute
([`#wulf_work`](short-form.md#the-c64-side)).

## The programs

Parameters are bytes; an angle of 256 is a full circle. *Data* is sent once with the macro, or again
whenever it changes, between two frames.

### points3d

| | |
| --- | --- |
| Frame | `#points3d to, points`: up to 64 units of 3 bytes, 6 parameters |
| Result | x, y (255: off the screen), depth (128: the middle, more is nearer) |
| Data | `#points3d_object from, points`: three signed bytes a point (x, y, z), at most 120 from the middle. At `$0600` on the 1541 family, `$1F00` on the 1581 |

| Parameter | What |
| --- | --- |
| `points3d_turn` (3) | the angles about the x, the y and the z axis |
| `points3d_size` | 128: a point 100 from the middle is some 60 pixels away on the screen |
| `points3d_x`, `points3d_y` | the middle of the object on the screen |

x is a byte, so the picture is up to 256 pixels wide: add an offset to put it into the middle of the
screen.

### balls3d

As `points3d`, with `balls3d` in the names, for up to 32 points: `#balls3d to, points` has units of 4 bytes
and 7 parameters (the last is the number of points; the macro sets it). The first unit is the nearest
point, and the fourth byte is the point's number in your object. Put the units into sprites 0, 1, 2 ... as
they come and near ones cover far ones. Its data is at `$0640` on the 1541 family, `$1F00` on the 1581.

### rotozoom

| | |
| --- | --- |
| Frame | `#rotozoom to`: a text screen at `to`, 40 columns of 25 bytes, 4 parameters |
| Result | characters of 2 x 2 points: two bits each for top left, top right, bottom left and bottom right |
| Data | `#rotozoom_texture from`: 16 x 16 points, 256 bytes, row by row; a point is `$00`, `$55`, `$AA` or `$FF`. At `$05C0` on the 1541 family, `$1F00` on the 1581 |

| Parameter | What |
| --- | --- |
| `rotozoom_angle` | the angle |
| `rotozoom_zoom` | the zoom: 64, a point of the texture is about as large as a character; less is larger |
| `rotozoom_x`, `rotozoom_y` | the place in the texture that is in the middle of the screen, 16 a point |

`#rotozoom_characters place` makes the character set for it (2 KB). Use it with multicolour characters:
the four values are `$D021`, `$D022`, `$D023` and colour RAM.

### fractal

| | |
| --- | --- |
| Frame | `#fractal to`: a text screen at `to`, 40 columns of 25 bytes, 7 parameters |
| Result | how many steps a point took to get out, 1 to the limit; 0: it stays in the set |

| Parameter | What |
| --- | --- |
| `fractal_left`, `fractal_top` (words) | the top left corner, 12 bits after the point: `$1000` is 1.0, `$D99A` is -2.4 |
| `fractal_step` (word) | the distance from one character to the next: 348 shows the whole set |
| `fractal_limit` | the most steps |

Make characters 0 to the limit into shades, as `examples/ready/fractal.s` does. Columns through the set cost
much more than others, so the macro deals them out in turn (`WF_INTERLEAVED`).

### particles

| | |
| --- | --- |
| Frame | `#particles to, count`: up to 255 units of 3 bytes, 5 parameters |
| Result | x, y (255: off the screen), age (0-63 frames) |

| Parameter | What |
| --- | --- |
| `particles_x`, `particles_y` | where they come out |
| `particles_power` | how fast they rise |
| `particles_spread` | how far they get to the sides, in pixels |
| `particles_gravity` | how strongly they are pulled down |

## Making them your own

They are kernels like any other: copy `kernels/points3d.s`, change it and give `easy.py` the path of your
copy. `kernels/models.py` has the arithmetic of each in a few lines of Python, and `tests/ready/offline.py`
compares the two without an emulator. [Writing kernels](kernels.md) has the rules.
