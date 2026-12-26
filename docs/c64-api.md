# The C64 API

Every call of the C64 side, in the order a program uses them. The job descriptor has its own page,
[jobs](jobs.md); the constants are in [`include/wfdefs.inc`](../include/wfdefs.inc).

## Contents

- [Conventions](#conventions)
- [Building and including](#building-and-including)
- [Setup calls](#setup-calls): `wf_detect`, `wf_install`, `wf_devices`
- [Starting a cluster](#starting-a-cluster): `wf_wake`, `wf_kernel`, `wf_job`
- [Frames](#frames): `wf_frame`, `wf_service`, `wf_wait`, `wf_wait_for`, `wf_poll`, `wf_dest`
- [Ending](#ending): `wf_uninstall`, `wf_park`
- [Data for the nodes](#data-for-the-nodes): `wf_bcast`, `wf_state`, `wf_data`, `wf_slot`
- [Drive to drive](#drive-to-drive): `wf_peer`, `wf_peer_wait`
- [Planning](#planning): `wf_budget`, `wf_plan`
- [Profiling](#profiling): `wf_stats`
- [Streaming](#streaming): `wf_stream_next`
- [Variables](#variables): every byte of the resident part a program reads or sets
- [Errors](#errors)
- [Reserved calls](#reserved-calls)

## Conventions

- **PAL and NTSC.** `wf_install` notices an NTSC C64 and `wf_wake` then picks a timing its drives can
  keep: nothing to do for your program. Cycle counts and frame rates in these pages are PAL's (312
  lines of 63 cycles, 985,248 a second; NTSC: 263 of 65, 1,022,727). On a PAL-N Drean, which looks
  like PAL but runs at NTSC's clock, set `wf_timing` to `WF_T_SAFE` when a 1541 takes part.
- **Calls**: `jsr wf_name`. Values in A, X, Y; a pointer in X (low byte) and Y (high byte).
  On return **C = 1 means an error** and A holds its code ([errors](#errors)); C = 0 means
  success. Registers are not kept unless a call says so.
- **The bus**: between `wf_install` and `wf_uninstall` (or `wf_park`) the cluster owns the serial
  bus. Do not call KERNAL disk or serial routines (LOAD, OPEN, CHROUT to a drive) in between.
- **Interrupts may stay on** (music, raster splits) with two rules:
  1. An interrupt handler must not write `$DD02` (the data direction of CIA 2 port A).
  2. When a handler switches the VIC bank through `$DD00`, it writes bits 2-7 as 0 (a plain
     `lda #bank : sta $dd00` with bank 0-3 is safe at any time). Do not read-modify-write
     `$DD00` in an interrupt.

  The eor gather loop (`WF_T_EOR`) adds a third rule: no interrupt may change `$DD00` *during* a
  block, see [gather performance](gather.md#the-eor-loop).
- **Zero page**: the resident part uses 8 bytes at `WF_ZP` (`$F8`-`$FF` by default; `zp=` in
  `tools/build.py`). Nothing else may use them while a frame runs, interrupts included.
- **Where the framework lives**: both parts read their own data with the CPU, so they must not lie
  under the BASIC ROM, the I/O area or the KERNAL (`$A000`-`$BFFF`, `$D000`-`$FFFF`) unless your
  program switches those out (`allow_rom=True`). A page start is always fine; the builder refuses the
  few other addresses that do not work.

## Building and including

`tools/build.py` assembles the two C64 parts for the addresses you choose and the drive code they
carry ([tools](tools.md#buildpy)):

```python
import build  # tools/build.py

fw = build.build('build/mypart', resident=0x8000, setup=0x6000, features=('cols',))
```

| File | What |
| --- | --- |
| `wulf64-c64.prg` | the runtime, transfers, layouts and the nodes' job code. Reserve about 7–14 KB including working buffers. See [memory maps](memory-maps.md) for measured sizes |
| `wfsetup-c64.prg` | the setup part: detection, install and the node cores (about 4 KB); not needed once the cluster runs |
| `wffree.bin` | the free mode package, for `WF_FREE` jobs ([free mode](free-mode.md)) |
| `wffree-big81.bin` | the package for the 1581 big kernel window |
| `wfstream.bin` | the 1581 streaming overlay, for `WF_STREAM` jobs ([streaming](streaming.md)) |
| `wfdisk.bin` | the 1581 disk package, for `WF_DISK` jobs ([disk streams](disk-streams.md)) |

The features are optional resident code:

| Feature | Size | What it adds |
| --- | --- | --- |
| `cols` | about 850 bytes (1 KB with `free`) | the layouts `WF_COLUMNS` and `WF_CHARCOL` |
| `free` | about 2.9 KB (2.5 with `stream` or `disk`, which bring its wire helpers) | free mode (`WF_FREE`), `wf_job2`, `wf_dest2`, the big 1581 kernel window, the adapters `WF_CHARCOL` and `WF_RUNS` |
| `stream` | about 1.1 KB | streaming (`WF_STREAM`, `wf_stream_next`) |
| `disk` | about 1.8 KB | [disk streams](disk-streams.md) (`WF_DISK`) |
| `diskonly` | the whole resident part about 3.3 KiB | disk streams and nothing else ([a streams-only build](disk-streams.md#a-streams-only-build)) |
| `diskprio` | depends on page alignment, with `disk` | each step serves the ready stream with the most room ([streams played together](disk-streams.md#streams-played-together)) |
| `diskxor` | about 80 bytes less, with `disk` | data stored xored with the bus constant ([faster receiving](disk-streams.md#faster-receiving)) |
| `diskmap` | 2 bytes, with `disk` | [a map in the drives](disk-streams.md#a-map-in-the-drives) |
| `eor` | about 900 bytes | the eor gather loop `WF_T_EOR` (without it, `WF_T_EOR` means `WF_T_FAST`) |
| `plan` | about 800 bytes | `wf_budget`, `wf_plan` |
| `park`, `park81` | about 440 bytes, 320 with `park81` | `wf_park` (`park81`: for clusters of 1581s only) |
| `hook` | 11 bytes | `wf_bghook`: your code runs while the nodes are being set up |
| `timeout` | 60 to 110 bytes | `wf_wait_for` and resumable DATA waits after a read acknowledgement |
| `stats` | about 480 bytes | `wf_stats`: every frame timed, to see where the time goes; takes CIA 2's two timers |

Your program then includes the API, with the addresses the parts were built for:

```asm
WF_RESIDENT = $8000
WF_SETUP    = $6000
        .include "wulf64.inc"   ; the calls, the variables and wfdefs.inc's constants
```

and puts the two parts at those addresses: load them as files, or link them into your program
without their load addresses (`examples/hello/hello.s` does `* = WF_SETUP` and
`.binary "wfsetup-c64.prg", 2`, then the same for the resident part).

### Using another assembler

The framework itself is built with 64tass (`tools/build.py`), but your program can be written in
any assembler: the two parts are plain binaries with a jump table. Ready-made includes, with the
same names and values as the 64tass ones:

| Assembler | C64 program | Kernel (drive side) |
| --- | --- | --- |
| KickAssembler | `include/kickass/wulf64.asm` | `include/kickass/wfkernel41.asm` (1541, 1570, 1571), `wfkernel81.asm` (1581) |
| ca65 (cc65) | `include/ca65/wulf64.inc` | `include/ca65/wfkernel41.inc`, `wfkernel81.inc` |

```kickass
.const WF_RESIDENT = $6000      // where the two parts were built (tools/build.py)
.const WF_SETUP    = $5000
#import "wulf64.asm"            // (KickAss.jar ... -libdir include/kickass)
        jsr wf_wake
        lda wf_nnodes
```

```ca65
WF_RESIDENT = $6000             ; where the two parts were built (tools/build.py)
WF_SETUP    = $5000
        .include "wulf64.inc"   ; (ca65 -I include/ca65)
        jsr wf_wake
        lda wf_nnodes
```

For KickAssembler there is also the [short form](short-form.md#the-same-for-kickassembler): macros for a
whole program, which build the drive side too. The other 64tass macros have no counterpart: `wf_adopt` ([parking](loader.md#parking)), the generated loops
of `wfxloop.inc`, and `wfk_put` and `wfk_slot` in `wfkernel.inc`. A program in another assembler
writes their few lines itself.

For any other assembler (ACME, DASM, ...), [`docs/api.json`](api.json) lists what an include file needs:
every call and variable with its offset (a call is `jsr WF_RESIDENT + offset`, or `WF_SETUP + offset`),
every constant, the job descriptor, and the drive side's addresses for each drive family.

## Setup calls

The setup part (`wfsetup-c64.prg`, at `WF_SETUP`) is needed only until `wf_install` returns.

### `wf_detect`

Scans devices 8 to 11 with the KERNAL and fills `wf_devices`.

| | |
| --- | --- |
| In | nothing |
| Out | A = the number of devices that answered |

Each device's type comes from its DOS ROM. A device that is no 1541, 1570, 1571 or 1581 is
`WF_FOREIGN` and stays off. A 1541 must also pass a short probe of its VIA1 port A, which old 1541
Ultimate firmware and some parallel cables fail: it gets `WF_F_NOFOLLOW` and stays off. Every other
drive is switched on (`WF_F_ON`), with a speed of 16 (1541) or 32 (1570, 1571, 1581).

You may also fill `wf_devices` yourself, or change it after `wf_detect`: a setup screen that lets the
user switch drives off, say.

### `wf_devices`

Four entries of four bytes, at `WF_SETUP + 12`:

| Offset | Content |
| --- | --- |
| +0 | device number (0: an empty entry) |
| +1 | drive type: `WF_1541`, `WF_1570`, `WF_1571`, `WF_1581`, `WF_FOREIGN` |
| +2 | flags: `WF_F_ON` ($01) takes part; `WF_F_LOADER` ($02) device 8; `WF_F_NOFOLLOW` ($04) a 1541 that cannot follow the lockstep gather; `WF_F_PARKED` ($08) a 1581 the previous part left waiting ([parking](loader.md#parking)) |
| +3 | speed relative to a 1541, times 16 (16 = a 1541, 32 = a 2 MHz drive): a first guess that measured weights refine |

### `wf_install`

Starts the node core on every drive switched on, then takes the bus over.

| | |
| --- | --- |
| In | `wf_devices` filled |
| Out | A = the number of nodes; C = 1 with `WF_ERR_NODRIVE` (none switched on) or `WF_ERR_UPLOAD` (a drive did not answer, or a [parked](loader.md#parking) one cannot be given the core) |

After an error the bus is still the KERNAL's, but the drives that did start stay in their core: ask for
them to be switched off and on before another try. A drive that you switched off in `wf_devices` stays in
its DOS and blocks the cluster's bus: do not leave one attached while the cluster runs.

**Faster on 1581s.** With the setup part built with `WFF_BOOT81 = 1` (`setup_defines` in `build()`) and
only 1581s on the bus, all of them get the core at once: four start in about 1.7 s instead of 7.0 s.

Results: `wf_nnodes`, `wf_ndev`, `wf_ntype`, `wf_nspeed` ([variables](#variables)) list the nodes
in **unit order**, the order in which they get units.

## Starting a cluster

### `wf_wake`

Chooses the gather loop and the command timing for the installed nodes. Call it once after
`wf_install`, before the first `wf_kernel`.

| | |
| --- | --- |
| In | A = drive 8 switch: `WF_D8_NEVER`, `WF_D8_ALONE`, `WF_D8_ALWAYS` (reserved: every installed drive takes part today) |
| Out | A = the number of nodes |

It reads `wf_timing` (set it before calling) and picks the loop the drives allow:

| `wf_timing` | Loop | C64 cycles per byte in the loop | Taken when |
| --- | --- | --- | --- |
| `WF_T_AUTO` (0, default) | fast or normal | | fast when every node and every drive on the bus is a 1570, 1571 or 1581 |
| `WF_T_FAST` (1) | Krill's loop, one branch a byte | 69 | 1570, 1571 and 1581 nodes; with a 1541 it falls back to normal |
| `WF_T_NORMAL` (2) | Krill's `RECEIVE` | 72 | any cluster; on an NTSC C64 with a 1541 it becomes safe |
| `WF_T_SAFE` (3) | every read 4 cycles later, slow command timing | 88 | real setups that fail at normal timing (long or poor cables); an NTSC C64 with a 1541 |
| `WF_T_EOR` (4) | the eor-chain loop (feature `eor`) | about 59 | 1581 nodes only (else fast or normal); see its rules in [gather performance](gather.md#the-eor-loop) |

The loop chosen is in `wf_xtype`.

### `wf_kernel`

Uploads your kernel set and runs each node's `k_init`.

| | |
| --- | --- |
| In | X/Y = the kernel set |
| Out | C = 1 with `WF_ERR_NODRIVE` without nodes, `WF_ERR_STATE` during a frame, before a stream is drained, or when the set cannot run on these nodes (a `WF_KS_BIG81` set on a cluster with other than 1581s) |

The kernel set:

| Offset | Content |
| --- | --- |
| +0 | number of variants (1-63); bit 7 (`WF_KSET_ROLES`): each record has a role mask; bit 6 (`WF_KS_BIG81`): the big kernel window on 1581s, then +1 is the free mode package (word) and the records start at +3 |
| +1 | per variant, 5 bytes (6 with role masks): the drive types it serves (bit *n* = type *n*; bit 7 `WF_KV_X2` marks a kernel using the 2-bit exchange), its address in C64 memory (word), its length (word), and with `WF_KSET_ROLES` its role mask (bit *r* = role *r*) |

A variant is a kernel binary as assembled (its load address first, then the header). Every node
whose type and role match a variant receives it; a variant no node needs is not sent. On a
cluster of 1581s only, variants travel through the cores' broadcast receiver at about 93 C64
cycles per byte; otherwise as command bytes at about 370. See [writing kernels](kernels.md) for
the kernel itself and [roles](planning.md#roles) for role masks.

### `wf_job`

Describes the work of one frame and shares the units out. See **[jobs](jobs.md)** for the job
descriptor, the layouts, the assignments and the flags.

| | |
| --- | --- |
| In | X/Y = the job descriptor |
| Out | C = 1 with `WF_ERR_JOB` for an invalid descriptor or a plan over 32 blocks, `WF_ERR_NODRIVE` with no nodes or `WF_ERR_STATE` for an active frame, an undrained stream or an incompatible core |

**Change jobs between frames.** During a frame, `wf_job` returns `WF_ERR_STATE` and changes nothing. For
streaming, [drain the pipeline](streaming.md#the-pipeline) first.

A later `wf_job` replaces the job. A new `wf_kernel` keeps it (but the big window's core,
`WF_KS_BIG81`, takes the job with the core it replaces). **After an error there is no job**: a
descriptor refused with `WF_ERR_JOB` has replaced the old one, and `wf_frame`, `wf_dest` and
`wf_job2` return `WF_ERR_STATE` until `wf_job` accepts one.

### `wf_job2`

(feature `free`) A second `WF_FREE` job for the same frames: see
[free mode](free-mode.md#two-jobs-in-one-frame).

## Frames

### `wf_frame`

Starts a frame.

| | |
| --- | --- |
| In | X/Y = the frame block: frame number (word), then the job's parameter bytes |
| Out | C = 1 with `WF_ERR_STATE` while the previous frame is still being received, or without a job that `wf_job` accepted |

It sends the frame number and parameters to every node with the compute signal and returns; the
nodes compute. For a measured job it may first resplit the units ([jobs](jobs.md#measured-weights)).

The frame number is yours: the kernel reads it as `wfn_frame`. Most programs count it up by one.

### `wf_service`

Receives what is ready. Call it from your main loop until it returns C = 1.

| | |
| --- | --- |
| Out | C = 1 when the frame is complete, or no frame was started; C = 0 when there is more to come |

It never waits for a node that is still computing. What one call does depends on the transfer
mode: in lockstep it receives every ready block of the current pass (or at most `wf_rxlimit`
bytes, below); in free mode one step (one node's run); in streaming one node's block.

**`wf_rxlimit`** (resident + 65): the most bytes one lockstep call receives. 0 (the default) receives the
whole ready pass in one call; with 1-255 a call returns when the limit is reached, and the next one goes on
from there. Nodes wait while you are not calling, so keep calling.

### `wf_wait`

Calls `wf_service` until the frame is complete. For programs with nothing to do meanwhile.

### `wf_wait_for`

(feature `timeout`; the entry is absent in builds without it, the default one included) `wf_wait`
with a limit.

Pass the most `wf_service` calls in X (low byte) and Y (high byte). C = 0 means the frame is complete,
C = 1 with A = `WF_ERR_TIMEOUT` that it is still active.

Then try again, or go on with `wf_service`; leave the job and the destination alone meanwhile. The budget
counts calls, not time.

### `wf_poll`

`wf_service` for an interrupt handler that runs with interrupts enabled, a raster chain's ticks
for example (`tools/raster.py`, `poll=True`). It lets the cluster be served while your main
program runs long code of its own. It is made for free mode jobs, where each step is short and a
node that finishes a run gets its next one at once (that is what the tests cover).

- One step per call; it returns at once when no frame runs or when the main program is inside
  `wf_service`, `wf_wait`, `wf_wait_for`, `wf_frame`, `wf_job`, `wf_job2`, `wf_dest` or `wf_dest2`
  (those are guarded). Call other calls (`wf_bcast`, ...) only between frames.
- A census (asking every node whether results wait) costs about 2,000 C64 cycles. After a census
  that finds no node ready, the next `wf_pollcen` (resident + 118, default 0) polls return at once.
- The handler saves A, X and Y. The resident part's zero page must not be used by code that runs
  while a frame runs.

### `wf_dest`

A new destination for the job, between frames: a second screen for double buffering, for example.

| | |
| --- | --- |
| In | X/Y = the destination |
| Out | C = 1 with `WF_ERR_STATE` during a frame (during a gather for a stream job) or without a job, `WF_ERR_NODRIVE` with no installed nodes |

It takes about 2,000 cycles for the column layouts, whose copy code it writes again. `wf_dest2`
(feature `free`) does the same for the second job of a two-job frame.

## Ending

### `wf_uninstall`

Every node resets into its DOS and the C64 gives the bus back to the KERNAL. Call it before your
program ends, also when a call failed: without a cluster it returns at once. A frame still running
is finished first, into the job's destination (so is a `WF_STREAM` job's last frame): keep that
memory until it returns. `wf_park` does the same. For
[disk streams](disk-streams.md#the-calls) both stop the job early.

A reset button resets the drives too, through the bus's reset line. A software reset (`jmp
$FCE2`) or a freezer does not: the nodes stay in their cores until the drives are switched off
and on.

### `wf_park`

(feature `park` or `park81`) Ends a part but keeps the 1581 nodes other than drive 8 for the next
part: they wait in a boot receiver, invisible on the bus, also to the KERNAL and Krill's Loader.

| | |
| --- | --- |
| In | X/Y = drive 8's program descriptor (+0 its address in C64 memory, +2 its length), or Y = 0: drive 8 resets into its DOS |

See [loading and parking](loader.md) for the whole cycle: `wf_park`, the loader, `wf_adopt` in the
next part.

## Data for the nodes

These calls send data to the nodes between frames (every node idle). During a frame, or before a
stream is drained, they return C = 1 with `WF_ERR_STATE`; without nodes `WF_ERR_NODRIVE`.

### `wf_bcast`

(1581 nodes) Bytes from C64 memory to every node at once, 2 bits per ATN edge, through the
broadcast receiver every 1581 core has.

| | |
| --- | --- |
| In | X/Y = +0 the address on the nodes (word), +2 the source in C64 memory (word), +4 the length (word, 1-65535), +6 the nodes (bit *n*: device 8 + *n*; `$FF` every node) |

A zero length returns `WF_ERR_DATA`, a cluster with other than 1581s `WF_ERR_STATE`: every node runs
the receiver, also those outside the mask. `wf_data` works on any cluster.

About 93 C64 cycles per byte plus about 3,000 for the command (command bytes cost about 370 each). The
receiver uses the nodes' zero page `$20`-`$25` (`wfn_param`, free between frames).

### `wf_state`, `wf_data`, `wf_slot`

Versioned state on the nodes: two or four versions of your data at once, so frame *n* can use
version *n* while version *n* + 1 arrives. See [state and planning](planning.md#versioned-state).

| Call | In | Out |
| --- | --- | --- |
| `wf_state` | X/Y = +0 the area's address on the 1541 family (word), +2 on the 1581 (word), +4 the slot size (word), +6 slots (1, 2 or 4) | C = 1, `WF_ERR_DATA` for another slot count |
| `wf_data` | X/Y = +0 version, +1 offset in the slot (word), +3 source in C64 memory (word), +5 length (word, 1–65535), +7 the nodes (bit mask, `$FF` all) | C = 1, `WF_ERR_DATA` for zero length or data past the slot |
| `wf_slot` | A = version, X = drive type | X/Y = that version's slot address on such nodes |

## Drive to drive

### `wf_peer`, `wf_peer_wait`

(1581 nodes with the peer library) A peer window: one node sends bytes to all the others, drive to
drive, without the C64. See [drive to drive](drive-to-drive.md#peer-windows).

| Call | In |
| --- | --- |
| `wf_peer` | X/Y = +0 the peer library's address on the nodes (word), +2 the talker (node number, unit order), +3 the address on the nodes (word, page aligned), +5 bytes (0: 256) |
| `wf_peer_wait` | returns once the window is over, ready for the next command |

`wf_peer` returns `WF_ERR_STATE` during a frame or on a cluster with other than 1581s.

## Planning

(feature `plan`) `wf_budget` measures how many cycles your main program gets per frame, and
`wf_plan` chooses where each stage of your effect runs (on the C64 or on a coordinator node). See
[state and planning](planning.md#the-planner).

## Profiling

### `wf_stats`

(feature `stats`) The timing record of the last complete frame: where the time went, so you know
whether your program waits for the drives (more drives, faster kernels and better balance help) or
for the bus (only fewer bytes help).

| | |
| --- | --- |
| Out | X/Y = the record, C = 0. Without the feature: C = 1, `WF_ERR_STATE` |

The record, all times in C64 cycles (24-bit values, low byte first):

| Offset | Size | What |
| --- | --- | --- |
| +0 | 3 | **frame**: from the start of the `wf_frame` call that started the frame to the end of the `wf_service` (or `wf_poll`) call that completed it |
| +3 | 3 | **inside**: the time spent inside `wf_frame`, `wf_service` and `wf_poll` during the frame; the rest of the frame was your program's |
| +6 | 2 | **calls**: `wf_service` and `wf_poll` calls during the frame |
| +8 | 2 | **waits**: calls that found every node still computing (lockstep), or whose census found no node ready (free mode) |
| +10 | 3 | **ready**: lockstep only (0 otherwise): from the frame's start to the start of the call that found the first pass ready, that is, when the slowest node of the first pass had finished computing it (no later than this) |
| +13 | 2 | frames completed since the program started |

`tools/wfprofile.py` decodes a saved record.

**Reading it**: in a lockstep frame of one pass, *ready* is about the nodes' computing time and
*frame* - *ready* about the transfer. Many *waits*: the drives' computing sets the pace. *inside* close to
*frame* with few *waits*: the bus does.

**What it costs**: about 480 bytes, about 150 cycles per call and both timers of CIA 2, which your program
must leave alone ([the marker](background.md#the-marker) then uses CIA 1 timer B). A stream job's frames are
timed from `wf_stream_next` to the end of their gather.

## Streaming

`wf_stream_next` (feature `stream`): the next frame of a stream job. See
[streaming](streaming.md).

## Variables

Bytes of the resident part your program reads or sets, at `WF_RESIDENT` + offset. Names are in
`wulf64.inc`.

| Name | Offset | Size | What |
| --- | --- | --- | --- |
| `wf_nnodes` | +39 | 1 | the number of nodes |
| `wf_ndev` | +40 | 4 | their device numbers, in unit order |
| `wf_ntype` | +44 | 4 | their drive types |
| `wf_nspeed` | +48 | 4 | their speeds (16 = a 1541); measured jobs update them |
| `wf_ntime` | +52 | 4 words | each node's kernel time in the last frame, in units of 256 drive cycles (jobs with `WF_JF_TIMES` or `WF_JF_MEASURED`) |
| `wf_nunits` | +60 | 4 | units per frame of each node |
| `wf_resplits` | +64 | 1 | how often a measured job was resplit |
| `wf_rxlimit` | +65 | 1 | set: the most bytes per `wf_service` call (0: a whole pass) |
| `wf_nrole` | +66 | 4 | set before `wf_kernel`: each node's role 0-7 ([roles](planning.md#roles)) |
| `wf_cbudget` | +94 | word | `wf_budget`'s result |
| `wf_place` | +96 | 1 | the placement `wf_plan` chose |
| `wf_pest` | +97 | 4 words | `wf_plan`'s estimates |
| `wf_jdone` | +111 | 1 | two-job frames: bit *j* set once job *j*'s results are all in |
| `wf_pollcen` | +118 | 1 | set: polls skipped after an empty census |
| `wf_timing` | +122 | 1 | set before `wf_wake`: the gather timing |
| `wf_bus81` | +123 | 1 | bits: `$80` every drive on the bus is a 1581; `$40` every one is a 1570, 1571 or 1581; `$20` an NTSC C64 |
| `wf_gate` | +124 | word | set: a routine called before each block of a lockstep gather ([gather](gather.md#gates)) |
| `wf_blkmax` | +126 | 1 | set before `wf_job`: the largest block, whole units (default 255) |
| `wf_gwin` | +127 | 4 words | `wf_gwait`'s two raster windows |
| `wf_gtimer` | +135 | word | `wf_gwait`'s timer limit |
| `wf_gwait` | +137 | jmp | a ready-made gate |
| `wf_xloop` | +140 | word | your own receive loop ([gather](gather.md#your-own-receive-loop)) |
| `wf_xdest` | +142 | 1 | for `wf_xloop`: the block's destination low byte minus `$37` |
| `wf_xlen` | +143 | 1 | for `wf_xloop` with `WF_JF_VARLEN`: the block's data bytes |
| `wf_bkey` | +144 | 1 | set before `wf_job`: your 1581 kernels xor their bytes with the bus key ([gather](gather.md#the-bus-key)) |
| `wf_bkeyv` | +145 | 1 | the key `wf_job` gave the nodes |
| `wf_mtimer` | +146 | 1 | set before `wf_job`: the CIA timer the marker uses ([background](background.md#the-marker)) |
| `wf_xtype` | +147 | 1 | the loop a cached plan's gather takes (set by `wf_wake`) |
| `wf_xkind` | +148 | 1 | `wf_xloop`'s kind (set by `xl_make`) |
| `wf_xdeb` | +149 | 1 | not 0: a lockstep frame ends only when DATA stays released (the 2-bit exchange; `wf_kernel` sets it) |
| `wf_bghook` | +150 | word | (feature `hook`) your routine, called while nodes are set up |
| `wf_bgcall` | +152 | jmp | calls `wf_bghook` |

The setup part has `wf_devices` at `WF_SETUP + 12`.

## Errors

| Code | Name | Meaning |
| --- | --- | --- |
| 1 | `WF_ERR_NODRIVE` | no drive switched on (`wf_install`), no nodes (every call that needs them) |
| 2 | `WF_ERR_UPLOAD` | a drive did not answer during `wf_install`, or a parked one cannot be given the core |
| 3 | `WF_ERR_TIMEOUT` | `wf_wait_for` exhausted its budget with an active frame |
| 4 | `WF_ERR_STATE` | the call is not possible now (during a frame, before a job, a feature not built in, the wrong drive types for it) |
| 5 | `WF_ERR_NOREU` | reserved |
| 6 | `WF_ERR_DRIVE8` | reserved |
| 7 | `WF_ERR_JOB` | the job does not fit: a value out of range, more than 32 blocks a frame, a mode or layout not built in or not possible on these drives |
| 8 | `WF_ERR_DATA` | invalid slot count, empty transfer or data past a slot |

A call at the wrong time returns its error before it touches the bus or your memory
(`tests/api/misuse.py` checks each one in each state), so a program can show the code and go on.

## Reserved calls

`wf_join8`, `wf_leave8`, `wf_store_init` and `wf_store_get` return `WF_ERR_STATE`; `wf_reu` and
`wf_calibrate` do nothing.
