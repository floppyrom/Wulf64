# Writing kernels

A **kernel** is the code your program runs on the drives. It is plain 6502 code with a three-jump
header; the node core calls it and sends whatever it emits back to the C64. In the [short
form](short-form.md) the header and the loop over the units are written for you, and a kernel is one
routine, `k_unit`; everything else on this page holds for it too.

## Contents

- [A complete kernel](#a-complete-kernel)
- [The header](#the-header)
- [What the core gives you](#what-the-core-gives-you)
- [Emitting results](#emitting-results)
- [Memory maps](#memory-maps)
- [Rules](#rules)
- [One source, every drive type](#one-source-every-drive-type)
- [Libraries](#libraries)
- [Kernel sets, roles and the big window](#kernel-sets-roles-and-the-big-window)
- [Building and testing](#building-and-testing)

## A complete kernel

```asm
        .weak
WF_TYPE = WF_1541               ; set by the build for each drive family
        .endweak
        .include "wfkernel.inc"

unit    = WFK_ZP                ; zero page the kernel may use starts at WFK_ZP
left    = WFK_ZP + 1
val     = WFK_ZP + 2

        * = WFK_START - 2
        .word WFK_START         ; the load address
        jmp k_init              ; once, after wf_kernel uploads it
        jmp k_frame             ; once per run of units
        jmp k_begin             ; once per frame, before the first k_frame

k_init  rts                     ; build tables here
k_begin rts                     ; per-frame work shared by all units here

; byte r of unit u in frame f: (u * 29 + r * 7 + f) & 255
k_frame lda wfn_first           ; copy the run: the wfn_* variables are read-only
        sta unit
        lda wfn_count
        sta left
next    lda unit                ; val = u * 29 + f
        asl
        asl
        asl
        sec
        sbc unit                ; u * 7
        asl
        asl                     ; u * 28
        clc
        adc unit                ; u * 29 (mod 256)
        clc
        adc wfn_frame           ; + f
        sta val
        ldy wfn_bytes           ; Y counts the bytes down
-       lda val
        jsr wfn_emit            ; one result byte; X and Y are kept (A is not)
        lda val
        clc
        adc #7                  ; the next row: + 7
        sta val
        dey
        bne -
        inc unit
        dec left
        bne next
        rts
```

`examples/hello/kernel.s` and `tests/api/testk.s` are complete, tested kernels.

## The header

A kernel binary is its load address (`WFK_START`) followed by the code, which starts with the
header:

| Entry | Address | Called |
| --- | --- | --- |
| `k_init` | `WFK_START` + 0 | once after `wf_kernel` uploads the kernel: build tables |
| `k_frame` | `WFK_START` + 3 | once per run of units, one or more times per frame |
| `k_begin` | `WFK_START` + 6 | once per frame on every node, before its first `k_frame`; also on a node with no units this frame (a coordinator) |
| `k_wait` | `WFK_START` + 9 | only with [background work](background.md): `jmp idle_wait` |

A node without units in a frame gets no `k_frame` call, but `k_begin` runs on every node every
frame. Put work that every node needs once per frame (a rotation matrix from the parameters, say)
in `k_begin`, not in `k_frame`, which may run several times.

## What the core gives you

Before `k_begin` and `k_frame` the core sets these zero page variables. Read them; never change
them.

| Variable | Address | What |
| --- | --- | --- |
| `wfn_frame` | `$30` (word) | the frame number from `wf_frame` |
| `wfn_param` | `$20` (up to 16) | the frame's parameter bytes |
| `wfn_bytes` | `$35` | bytes per unit |
| `wfn_layout` | `$36` | the job's layout (rarely needed: emit the same way whatever it is) |
| `wfn_index` | `$34` | this node's place in the job (unit order) |
| `wfn_devno` | `$00` | this drive's device number |
| `wfn_slot` | `$37` | device - 8 |
| `wfn_first` | `$32` | before each `k_frame`: the first unit of the run |
| `wfn_count` | `$33` | before each `k_frame`: units in the run (at least 1) |

More variables for the libraries (`wfn_plen`, `wfn_pflg`, `wfn_nplan`, `wfn_mflags`, `wfn_busy`,
...) are listed in `include/wfkernel.inc`.

## Emitting results

Pass every result byte to **`wfn_emit`**: A = the byte; X and Y are kept. Emit unit by unit, in
the order of the run, exactly `wfn_bytes` bytes per unit, whatever the job's layout: the C64 puts
them in place.

| | 1541 family | 1581 |
| --- | --- | --- |
| `wfn_emit` | `$0700`; about 45 drive cycles a byte (it encodes the byte for the send loop) plus the `jsr` | `$0900`; about 31 (a plain store; the send loop encodes through tables) plus the `jsr` |
| `#wfk_put` (macro) | `jsr wfn_emit` | `wfn_emit` inlined: 20 drive cycles a byte; X kept, **Y not** |

When the queue fills and more blocks follow, `wfn_emit` sends a pass to the C64 before it returns
(your kernel does not notice).

With the bus key (`wf_bkey`, [gather performance](gather.md#the-bus-key)) your 1581 kernel xors
every byte with `wfn_bkey` before emitting it.

## Memory maps

| | 1541 | 1570, 1571 | 1581 |
| --- | --- | --- | --- |
| clock | 1 MHz | 2 MHz | 2 MHz |
| code and tables (`WFK_START`-`WFK_END`) | `$0400`-`$06BF`, 704 bytes | as the 1541 | `$0C00`-`$1FFF`, 5 KB |
| more tables (`WFK_TAB`-`WFK_TAB_END`, filled by `k_init`) | none | none | `$0700`-`$08FF`, 512 bytes |
| page 2 after the plan (`WFK_P2`-`WFK_P2_END`) | none | none | `$0260`-`$02FF`, 160 bytes |
| zero page (`WFK_ZP`-`WFK_ZPEND` - 1, `WFK_ZP2`-`$FF`) | `$40`-`$83` and `$93`-`$FF`, 177 bytes | as the 1541 | `$40`-`$FF`, 192 bytes |
| `wfn_emit` | `$0700` | `$0700` | `$0900` |
| stack | 32 bytes | 32 bytes | 32 bytes |
| send queue | one page (`$0300`) | one page | four pages (`$0300`-`$06FF`) |
| with `WF_JF_Q1` | | | one queue page; the kernel also gets `WFK_Q1R`-`WFK_Q1_END` - 1 (`$0380`-`$06FF`; with `WF_JF_Q1L` only `$0400`-`$06FF`) |
| big window (`WF_KS_BIG81`) | | | also `WFK_B1`-`WFK_B5`: 6,951 bytes in all with the zero page |

The libraries a kernel includes take some of this (each library's page lists its zero page and
size).

## Rules

1. **Never touch the bus port** (`$1800` on the 1541 family, `$4001` on the 1581), the drive's
   timers or its interrupt setup. The core owns them. (The background and exchange libraries do
   this for you, by the core's rules.)
2. **Keep to your memory** (above) and to 32 bytes of stack.
3. **Follow the workload contract**: a unit's bytes depend only on the unit number, the frame
   number, the parameters and data every node holds. Not on the node, the drive type or other units
   of the same frame. Each type's build must produce the same bytes.
4. **Emit exactly `wfn_bytes` bytes per unit**, unit by unit, in run order (or the lengths your
   variable-length job declares).
5. **Do not change the `wfn_*` variables.**
6. Keep runs short on a 1541 in measured jobs (65 ms per `k_frame` call,
   [jobs](jobs.md#measured-weights)).

## One source, every drive type

Assemble the same source once per drive family with `WF_TYPE` set; `wfkernel.inc` gives each type's
addresses:

- The 1570 and 1571 have the 1541's memory map, so the 1541 build runs on them as it is. Give its
  variant the type mask of all three: `1 << WF_1541 | 1 << WF_1570 | 1 << WF_1571`.
- The 1581 needs its own build.
- A kernel that fits the 1541's window fits every type. When the 1581 build should do more (bigger
  tables, more precision), keep the results identical: the workload contract.

```asm
        .if WF_TYPE == WF_1581
        ...                     ; 1581-only code: wfk_put, bigger tables
        .else
        ...
        .endif
```

## Libraries

Wulf64 provides these libraries for kernels:

| Library | What | Page |
| --- | --- | --- |
| `src/drive/xchg81.inc`, `xchg81blk.inc` | the in-frame exchange: nodes send each other bytes inside a frame | [drive to drive](drive-to-drive.md#the-in-frame-exchange) |
| `src/drive/peer81.s` | peer windows (1581): drive to drive at 2 bits a cycle | [drive to drive](drive-to-drive.md#peer-windows) |
| `src/drive/idle81.inc`, `idle41.inc` | background work while the node waits; listening in on the gather | [background work](background.md) |
| `wfk_slot` (macro in `wfkernel.inc`) | the address of a version's slot of versioned state | [state and planning](planning.md#versioned-state) |

## Kernel sets, roles and the big window

`wf_kernel` takes a **kernel set**: a list of variants, each with the drive types it serves
([the C64 API](c64-api.md#wf_kernel)). Two more things a set can carry:

- **Roles**: with `WF_KSET_ROLES` each variant also has a role mask, and a node gets the variant of
  its type *and* role (`wf_nrole`). A coordinator node can thus run different code from the
  renderers. See [roles](planning.md#roles).
- **The big window** (`WF_KS_BIG81`, 1581 clusters, feature `free`): the 1581's lockstep core is
  replaced by the free mode core, and the kernel also gets the core's lockstep memory: 6,951 bytes
  in all. Free mode jobs only. See [free mode](free-mode.md#the-big-kernel-window).

## Building and testing

`tools/build.py` assembles a kernel for both families:

```python
import build  # tools/build.py

paths, labels = build.kernels('kernel.s', 'build')  # {'1541': ..., '1581': ...}
```

Test a kernel before it ever runs on a drive:

1. **Model it in Python** first: the exact bytes for any unit and frame.
2. **Run it in Python** with [`tools/kernelsim.py`](tools.md#kernelsimpy) (`pip install py65`): it
   calls the kernel as the core would, compares every unit with the model for several ways to share
   the work out, and reports a broken rule of this page with its address and label.
   `tools/check_kernel.py` checks the assembled file alone.
3. **Run it in x64sc** with the real cores, as `examples/hello/run.py` does, on the drive types
   you support.

`tools/kernelsim.py` prints the cycles of a unit and what they mean in milliseconds for one drive and
for four, on each type: the first number to look at when you decide what a frame can hold.
