# The short form

Most programs do the same with Wulf64: start the drives, describe a frame, then ask for one frame
after the other. A few macros write that part for you, in 64tass or KickAssembler. They use the calls
of [the C64 API](c64-api.md) and cost nothing: a frame takes as long as in a program without them.

## A program

This is for 64tass; [KickAssembler](#the-same-for-kickassembler) comes next. The C64 side, `hello.s`:

<!-- check: skip -->
```asm
        .include "wfeasy.inc"
        #wulf_basic start
start   #wulf_start                     ; find the drives, start them, send the kernel
        #wulf_columns $0400, 40, 25     ; a frame: 40 columns of 25 rows, into the screen
loop    #wulf_frame                     ; the drives compute the next frame
        #wulf_wait                      ; it is on the screen
        jmp loop
        .include "wfend.inc"            ; the last line
```

The drive side, `kernel.s`, is one routine. It gets a unit's number in A, here the screen column, and
passes the unit's bytes to `wfn_emit`, one after the other:

<!-- check: skip -->
```asm
        .include "wfkeasy.inc"
k_unit  clc
        adc wfn_frame                   ; the frame number: the pattern moves
        tax
        ldy wfn_bytes                   ; 25 rows
row     txa                             ; the character: column + frame + row
        jsr wfn_emit                    ; one byte (X and Y are kept, A is not)
        inx
        dey
        bne row
        rts
```

One command builds both, for every drive type, with a `.d64` and a `.d81`:

```sh
python3 tools/easy.py hello.s kernel.s
```

[`examples/short`](../examples/short/README.md) is a complete program.

## The same for KickAssembler

Here both sides are in one file, and KickAssembler makes everything in one go: the program with its
drive code for every drive type, and a disk image if the file asks for one. No Python, no 64tass.

```kickass
#import "wfeasy.asm"
        BasicUpstart2(start)
start:  wulf_start()                    // find the drives, start them, send the kernel
        wulf_columns($0400, 40, 25)     // a frame: 40 columns of 25 rows, into the screen
loop:   wulf_frame()                    // the drives compute the next frame
        wulf_wait()                     // it is on the screen
        jmp loop

.macro wulf_kernel(wfn_emit) {          // the drive side
k_unit: clc                             // A = the column
        adc wfn_frame                   // the frame number: the pattern moves
        tax
        ldy wfn_bytes                   // 25 rows
row:    txa                             // the character: column + frame + row
        jsr wfn_emit                    // one byte (X and Y are kept, A is not)
        inx
        dey
        bne row
        rts
k_begin:                                // once a frame, before its units
k_init: rts                             // once, at the start
}
#import "wfend.asm"                     // the last line
```

```sh
java -jar KickAss.jar hello.asm -libdir wulf64/include/kickass -libdir wulf64/prebuilt
```

`prebuilt`, the framework itself, comes with the [release](https://github.com/floppyrom/Wulf64/releases);
in a clone of the repository `python3 tools/build.py prebuilt` makes it. With its working buffers it
takes `$5000`-`$951A`; `$5000`-`$5FFF` is free again once `wulf_start` is over, and your program goes
below. [`examples/kickass`](../examples/kickass/README.md) is a complete program with a disk image.

## The C64 side

| Macro | What it does |
| --- | --- |
| `#wulf_basic start` | the BASIC line that starts the program at `start` |
| `#wulf_start` | finds the drives, starts them and sends them the kernel |
| `#wulf_columns to, columns, rows` | a frame is `columns` units of `rows` bytes, each from top to bottom on the screen at `to` |
| `#wulf_linear to, units, bytes` | a frame is `units` units of `bytes` bytes, one after the other from `to` on: the fastest |
| `#wulf_table table, units, bytes` | the units go anywhere: `table` has an address for each |
| `#wulf_frame` | the drives start on the next frame |
| `#wulf_wait` | waits until the frame is complete |
| `#wulf_work work` | the same, and calls your routine `work` again and again meanwhile |
| `#wulf_dest to` | the next frames go to `to`: two screens in turn, for example |
| `#wulf_send from, bytes, at41, at81` | bytes from C64 memory to every drive, between two frames: to `at41` on the 1541 family, to `at81` on a 1581 |
| `#wulf_stop` | the drives go back to their DOS |

- **Another width.** Rows are 40 bytes apart; for another distance give it last:
  `#wulf_columns buffer, 32, 24, 0, 32`.
- **Parameters.** A fourth value after the size is the number of bytes that go to the drives with each
  frame: `#wulf_columns $0400, 40, 25, 2`. Put them into `wulf_param` before `#wulf_frame`; the kernel
  finds them at `wfn_param`.
- **Uneven units.** If some take much longer than others, deal them out in turn: `#wulf_columns $0400,
  40, 25, 0, 40, WF_INTERLEAVED`.
- **The frame number** is in `wulf_number` (a word: 0, 1, 2 ...), and in `wfn_frame` on the drives.
- **Errors.** A size that cannot work stops the assembler with a message. When a call fails on the C64,
  the program stops, says why in plain words (`SWITCH ON A 1541, 1570, 1571 OR 1581.`) and returns to
  BASIC. To do something else, define `wulf_fail`: the macros then go there, with the [error
  code](c64-api.md#errors) in A.

In KickAssembler the names are the same, with parentheses: `wulf_columns($0400, 40, 25)`. The
differences:

| 64tass | KickAssembler |
| --- | --- |
| `#wulf_basic start` | `BasicUpstart2(start)`, KickAssembler's own |
| parameters: `#wulf_columns $0400, 40, 25, 2` | `.eval wulf_params = 2` before it |
| another width: `#wulf_columns buffer, 32, 24, 0, 32` | `.eval wulf_stride = 32` before it |
| uneven units: `WF_INTERLEAVED` as the last value | `.eval wulf_assign = WF_INTERLEAVED` before it |
| your own `wulf_fail` | the same, with `#define WULF_FAIL` at the top |
| `k_begin` and `k_init` may be left out | they must be there, an `rts` is enough |

## The drive side

Do you need one of your own? There are [ready-made drive programs](ready-made.md) for points in 3D, a
rotozoomer, a fractal and more.

| Label | When it runs |
| --- | --- |
| `k_unit` | for each unit, its number in A |
| `k_begin` | optional: once a frame, before its units, for what they all share |
| `k_init` | optional: once, at the start, for tables |

Zero page from `WFK_ZP` to `wulf_unit - 1` is yours. Which drive computes which unit is not your
concern, and a unit's bytes may depend only on the unit, the frame number and the parameters. The other
rules: [writing kernels](kernels.md). [`new_project.py`](tools.md#new_projectpy) gives you a project
with a test for the drive side that needs no emulator.

## When you need more

Every call works beside the macros, so nothing has to be rewritten. [Which call do I
need?](which-call.md) says on one page what to add for what.
