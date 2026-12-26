# Getting started

A walk through `examples/hello`, a complete Wulf64 program with every call written out: up to four
drives draw an animated pattern into the C64's screen, column by column, and the C64 only shows it. The
[short form](short-form.md) writes most of this for you, and is the quicker way to a first program of
your own. This page shows what is behind it.

![The hello example](images/hello-shaded.gif)

The kernel, `examples/hello/kernel.s`, adds up three sine waves for every character and turns the sum
into a shade. The C64 program, `examples/hello/hello.s`, starts the drives, asks for frames and shows
what arrives.

## 1. Set up the tools

```sh
sudo apt-get install 64tass cc65 build-essential flex bison xa65 pkg-config \
    zlib1g-dev dos2unix texinfo unzip python3 python3-pip git curl golang
pip install py65
sh tools/setup.sh          # VICE 3.11's x64sc, cc1541, TSCrunch into .tools/ (a few minutes)
. .tools/env.sh            # run this in every new shell
```

Only `64tass` and Python are needed to build programs. The rest is for running them in the emulator
and for the tests. To look at a program in your own VICE, take 3.11 or later ([why](testing.md#the-emulator)).

## 2. Build and run the example

```sh
python3 examples/hello/build.py       # build/hello/hello.prg, hello.d64, hello.d81
python3 examples/hello/run.py         # x64sc with four 1581s; checks every character
python3 examples/hello/run.py --types 1541,1571,1581   # any mix, one to four drives
```

`run.py` runs the program for 20 frames, then compares all 1000 screen characters with a Python model
of the kernel (`model.py`) and prints `PASS`. In another emulator or on real drives (not tested yet:
[testing](testing.md#real-drives)), put `hello.d64` (or `hello.d81` for a 1581) in drive 8, switch on
drives 9-11 if you have them, then `LOAD"HELLO",8,1` and `RUN`. A key ends it.

## 3. The files

| File | What |
| --- | --- |
| `kernel.s` | the drive side: computes one screen column per unit |
| `hello.s` | the C64 side: sets the cluster up and runs frames |
| `build.py` | builds the framework, the kernel for each drive family and the program |
| `model.py` | the kernel's result in Python, for the test |
| `test_kernel.py` | the kernel against the model without an emulator |
| `run.py` | runs the program in x64sc and checks the screen |

## 4. The kernel (`kernel.s`)

A kernel is ordinary 6502 code that the framework uploads to every drive. It is assembled once per
drive family, because the memory maps differ:

```asm
        .weak
WF_TYPE = WF_1541                ; build.py sets WF_1541 or WF_1581
        .endweak
        .include "wfkernel.inc"  ; the memory map and the wfn_* variables of WF_TYPE
```

`wfkernel.inc` defines where the kernel lives (`WFK_START` to `WFK_END`), the zero page it may use
(`WFK_ZP` up), and the variables the core sets for it (`wfn_frame`, `wfn_first`, ...). A kernel that
fits the 1541's 704 bytes fits every drive type.

Every kernel binary starts with its load address and three jumps, the **header**:

```asm
        * = WFK_START - 2
        .word WFK_START
        jmp k_init              ; once, after the upload
        jmp k_frame             ; once per run of units (one or more times per frame)
        jmp k_begin             ; once per frame, before the first k_frame
```

- `k_init` runs once after `wf_kernel` uploads the kernel: build tables here.
- `k_begin` runs once per frame on every node: per-frame work shared by all units goes here. The
  hello kernel works out `f`, `2f` and `3f` from the frame number `wfn_frame`.
- `k_frame` computes a **run** of units: `wfn_count` units from `wfn_first`. For each unit it
  emits exactly `wfn_bytes` bytes (25 here) through `jsr wfn_emit`, which keeps X and Y.

```asm
k_frame lda wfn_first           ; the first column of this run
        sta col
        lda wfn_count           ; how many
        sta left
k_col   ...                     ; per column, then per row:
        lda ramp,x              ; the character for this row
        jsr wfn_emit            ; one result byte
        ...
        rts
```

The kernel never deals with the bus, other drives or where its bytes go in C64 memory. Which node
computes which columns is up to the framework; the kernel only computes what it is given. That is
the [workload contract](concepts.md#the-workload-contract): a column's characters depend only on
the column, the row and the frame number.

The bytes are character codes `$40`-`$4f`. `build.py` draws those 16 characters, multicolour dithers
from black through purple and pink to yellow, and `hello.s` copies them to a character set at `$3800`.

## 5. The C64 program (`hello.s`)

The program includes the framework's API:

```asm
        .include "wulf64.inc"   ; the jump table and the constants
```

`build.py` passes `WF_RESIDENT` and `WF_SETUP`, the addresses of the two framework parts, to 64tass.
The end of `hello.s` places both parts there:

```asm
        * = WF_SETUP
        .binary SETUPPRG, 2     ; wfsetup-c64.prg, without its load address
        * = WF_RESIDENT
        .binary RESPRG, 2       ; wulf64-c64.prg
```

### Step 1: find the drives and start the cluster

```asm
        jsr wf_detect           ; scans devices 8-11, fills wf_devices
        jsr wf_install          ; a node core on every drive switched on
        bcs fail                ; C = 1: A = the error code (WF_ERR_*)
```

`wf_detect` reads each drive's ROM to learn its type and switches on every drive it can use. A
program with a setup screen would show `wf_devices` and let the user switch drives off before
`wf_install`. From `wf_install` until `wf_uninstall` the cluster owns the serial bus.

### Step 2: choose the transfer timing

```asm
        lda #WF_D8_ALONE
        jsr wf_wake
```

`wf_wake` picks the fastest gather loop the installed drives allow (set `wf_timing` before it to
choose one yourself, see [gather performance](gather.md)). Call it once after `wf_install`.

### Step 3: upload the kernel

```asm
        ldx #<kset
        ldy #>kset
        jsr wf_kernel
        ...
kset    .byte 2                                             ; two variants
        .byte 1 << WF_1541 | 1 << WF_1570 | 1 << WF_1571    ; drive types it serves
        .word k41, k41_end - k41                            ; where it is, how long
        .byte 1 << WF_1581
        .word k81, k81_end - k81
```

A **kernel set** lists the builds of your kernel and the drive types each one serves. Every node
gets the build for its type; a build no node needs is not sent. `wf_kernel` then runs `k_init` on
every node.

### Step 4: describe the job

```asm
        ldx #<job
        ldy #>job
        jsr wf_job
        ...
job     .byte 40                ; +0  units per frame: the 40 screen columns
        .byte 25                ; +1  bytes per unit: the 25 rows
        .byte 0                 ; +2  parameter bytes per frame
        .byte WF_LOCKSTEP       ; +3  transfer mode
        .byte WF_COLUMNS        ; +4  layout: byte r of unit u to dest + u + r * stride
        .word SCREEN            ; +5  destination
        .byte 40                ; +7  stride
        .byte 0                 ; +8  (0)
        .byte WF_RANGES         ; +9  assignment: one range of columns per node, by speed
        .byte 0                 ; +10 chunk (interleaved jobs only)
        .byte 0                 ; +11 flags
        .byte 0                 ; +12 role mask
        .word 0                 ; +13 free mode package
```

The **layout** `WF_COLUMNS` puts each unit's bytes down a screen column: the kernel emits a
column top to bottom and the framework scatters it, 40 bytes apart. The layout needs the optional
feature `cols`, which `build.py` builds in. `wf_job` splits the 40 columns over the nodes by
their speed and sends each node its share. Every field is described in [jobs](jobs.md).

### Step 5: run frames

```asm
frame   ldx #<fblock            ; frame number (word), then the parameter bytes
        ldy #>fblock
        jsr wf_frame            ; the drives start computing; it returns at once
-       jsr wf_service          ; receive what is ready
        bcc -                   ; C = 1: the frame is complete
        inc fblock              ; next frame number
        ...
        jmp frame
```

`wf_frame` returns as soon as the drives have the frame. Between `wf_service` calls the C64 is
free: a real program plays music, runs raster effects and reads input here. `wf_service` never
waits for a drive that is still computing.

The bytes go straight into screen RAM as they arrive, so you may see a frame being drawn. Use two
screens and `wf_dest` to switch the destination between frames for double buffering.

### Step 6: stop

```asm
stop    jsr wf_uninstall        ; every node resets into its DOS, the bus goes back to the KERNAL
        rts
```

## 6. How it was built (`build.py`)

```python
import build as wulf64  # tools/build.py

fw = wulf64.build(OUT, resident=0x8000, setup=0x6000, features=('cols',))
kernel, labels = wulf64.kernels('kernel.s', OUT)  # {'1541': path, '1581': path}
```

`build()` assembles the framework for the addresses and the optional features you ask for and returns
the paths of what it wrote. The program is then assembled with those paths and addresses. See
[tools](tools.md#buildpy) for every option.

Choose the addresses so that neither part lies under the BASIC ROM, the I/O area or the KERNAL
(`$A000`-`$BFFF`, `$D000`-`$FFFF`): both parts read their own data with the CPU. `build()` refuses
such addresses unless you pass `allow_rom=True` (for programs that switch the ROMs out).

## 7. Your own program

```sh
python3 tools/new_project.py ../plasma --name "Plasma"
cd ../plasma
python3 build.py            # build/plasma.prg, .d64, .d81
python3 test.py             # the kernel against the model: a few seconds, no emulator
python3 run.py              # the whole program in x64sc
```

This makes a small program that works. Then go in small steps:

1. Change `model.py`: what should unit *u* of frame *f* be? A Python formula is quick to try and to
   look at.
2. Change `kernel.s` until `test.py` agrees. It compares every byte, names the first wrong one, says
   where a kernel wrote or read memory that is not its own, and prints the cycles of a unit and the
   frame rate to expect ([`kernelsim.py`](tools.md#kernelsimpy)).
3. Change `main.s`, which is in the [short form](short-form.md): the job, the display, music, the
   joystick.
4. `run.py --types 1541`, `--types 1581,1581,1581,1581`, `--types 1541,1571,1581`: the same bytes on
   every set of drives.

## 8. Where to go next

The [index](index.md) lists every page. For a first effect of your own, [patterns](patterns.md) helps with
the idea, and [which call do I need?](which-call.md) says what to add for more.
