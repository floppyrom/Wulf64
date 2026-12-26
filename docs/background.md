# Background work

In lockstep a node spends much of each frame waiting: for the C64 to start the gather (it gathers
when it suits it, in the quiet part of the screen, say) and for the next command. With the job flag
**`WF_JF_IDLE`** your kernel runs a task of its own in those waits: precompute the next frame,
simulate ahead, refine a result.

Disk streams have [their own form of it](disk-streams.md#computing-while-waiting).

## On the 1581

The core calls the kernel's fourth entry, `k_wait` (`WFK_START` + 9), before the frame's first pass
(A = 0) and after its last (A = 1), with interrupts off; it returns once the C64's pulse has come.
The library `src/drive/idle81.inc` implements it and runs your `k_idle` meanwhile:

```asm
        jmp k_init              ; with jsr idle_init in it
        jmp k_frame
        jmp k_begin
        jmp idle_wait           ; k_wait
        ...
k_idle  ...                     ; your background task
        rts                     ; when there is nothing more to do
        .include "idle81.inc"
```

The C64 ends the task with an ATN pulse (release, assert): the drive's CIA latches it, and its
interrupt saves the task's stack frames and returns to the core within about 40 drive cycles. A
task that was cut off resumes at the next wait. While a node works in the background it holds DATA
low, so the C64 waits for it as for a computing node.

| Name | Use |
| --- | --- |
| `k_idle` (yours) | the background work. It runs with interrupts on, returns when done, may not touch the bus port or the CIA, uses at most `IDLE_STACK` (24) bytes of stack with the interrupt's frame, and must not keep stack addresses (its frames move between waits). Optional work after the needed part should stop when `idle_syncm` is not 0 |
| `idle_sync` | from `k_frame` or `k_begin`: finishes a cut-off task now, before you use its results |
| `idle_busy` | not 0 while a task is cut off |

The C64 needs nothing new: `wf_frame` and every other command pulse ATN, and `wf_service` pulses
once before the gather and before every block. So **call `wf_service` when you want the results,
not early**: the nodes work in the background until then.

In a one-pass frame the background also runs through the gather: the library counts the other
nodes' blocks under interrupt and sends this node's own block from the interrupt, so a pause of the
C64 *between* blocks (its interrupts, its own work, a [gate](gather.md#gates)) costs no node
anything. A pause *inside* a block still costs its sender. Multi-pass frames fall back to the core's
own gather. The library uses the zero page `$19`-`$1F`.

## On the 1541 family

On 1541s, 1570s and 1571s (alone or beside 1581s) `WF_JF_IDLE` runs `k_idle` after the frame's last
run, until the C64's pulse (once a frame, some 250 cycles after the compute signal at the
earliest). The 1541's ROM has no interrupt vector in RAM, so the task polls: VIA1 latches the pulse,
and `idle_poll` (`jsr`; changes A and the flags) ends the task when the pulse has come. The time
between two `idle_poll` calls is the longest the C64 waits for the node.

```asm
k_init  jsr idle_init
k_begin jsr idle_begin          ; first: clears the latch; on a node without units it is also the wait
k_frame jsr idle_sync           ; before using the task's results
        ...
        jmp idle_end            ; the background after the frame's last run
k_idle  ...                     ; calls jsr idle_poll often
        .include "idle41.inc"
```

On the 1570 and 1571 the pulse interrupts the task at once (the library points the ROM's
interrupt vector at itself), wherever it is; `idle_poll` still serves the 1541s of a mixed cluster.
On a cluster of 1541-family nodes only, the node also works in the wait before the next command.

The library: zero page `IDLE_ZP` .. + 7 (by default the kernel's last eight bytes below
`WFK_ZPEND`), `IDLE_STACK` (16) bytes of saved frames, about 270 bytes of code (about 40 more with
`IDLE_PASSES`). In measured or timed jobs the kernel's timer stops while the background runs, so
the times stay the computing's. Every kernel of the job's set must use its type's library.

## Frames of more than one pass

A node that fills its queue sends a pass from inside `k_frame`, and a node in a pass before the
frame's pulse would take the pulse for a go edge. With `IDLE_PASSES = 1` (the default, both
libraries) your bytes go out through `WFK_EMIT` (`jsr WFK_EMIT` instead of `jsr wfn_emit`;
`#wfk_put` does it), which runs the background until the pulse before the block that fills the
queue in the frame's first pass. `IDLE_PASSES = 0` saves the code (and about 25 cycles a byte on the
1541 family) for kernels whose frames are always one pass.

## Mixed clusters

On a cluster with 1541-family nodes beside 1581s, the 1581s release the port after the pass and
listen at once (a 1541-family node may already be waiting for a command, and takes any line change
for a bit), so their background runs before the gather only. A kernel that only ever runs on
1581-only clusters may set `IDLE_MIXED = 0` (about 30 bytes less).

## The marker

In a one-pass frame where some node sends no block (fewer units than nodes, or `WF_JF_ROLES`), the C64
ends the gather with a **marker** on the bus, timed with a CIA timer. That node then need not follow the
gather and spends nearly the whole frame on its task.

The only cost to you: **do not use the marker's timer while such a job runs**. It is CIA 2 timer A
by default; `wf_mtimer` (resident + 146, set before `wf_job`) picks another: 0 CIA 2 timer A, 1 CIA
2 timer B, 2 CIA 1 timer A, 3 CIA 1 timer B. In a build with `wf_stats` CIA 2's timers are taken, and
0 or 1 means CIA 1 timer B.

## Listening in

`IDLE_SNOOP = 1` (with `IDLE_MIXED = 0`, a node that sends blocks) records every other node's block
of a one-pass gather instead of only counting its edges: four port samples per byte into four
arrays of `IDLE_SNMAX` bytes from `IDLE_SNBUF` (both yours to set; pair *k* of byte *i* at
`IDLE_SNBUF + k * IDLE_SNMAX + i`). `idle_sny` holds how many bytes came, `idle_sno + s` where slot
*s*'s block starts. `idle_sndec` (from `k_frame`, `k_begin` or the background, after the gather)
turns them into bytes in place, about 55 drive cycles a byte: byte *i* at `IDLE_SNBUF + i`.

Keep the total under `IDLE_SNMAX` (at most 255) and read the bytes before the next gather starts.
The node spends about 88 drive cycles per byte it hears in its interrupt. Each sample is read
`IDLE_SNDLY` (10) drive cycles after the node sees the edge.

## Build options

| Option | Library | What |
| --- | --- | --- |
| `IDLE_PASSES` (1) | both | 0: frames are always one pass (less code) |
| `IDLE_MIXED` (1) | 1581 | 0: never beside the 1541 family (30 bytes less) |
| `IDLE_SECTIONS` (0) | 1581 | 1: the code in five 64tass sections (`idle_a` .. `idle_e`) to place with `.dsection` when your free memory is in pieces |
| `IDLE_NOBLK` (0) | 1581 | 1: for a node that never sends a block (with `IDLE_PASSES = 0`, `IDLE_MIXED = 0`): always waits for the marker; about 165 bytes less. Every job it runs must be one pass with a node without a block, on 1581s only |
| `IDLE_ALLBLK` (0) | 1581 | 1: for a node that sends a block in every pass: the marker code is left out |
| `IDLE_SNOOP` (0) | 1581 | 1: [listen in](#listening-in) |
| `IDLE_SAVEAT` (0) | 1581 | an address for the task's saved frames (20 bytes) when the code has no room: zero page, say |
| `IDLE_ZP` | 1541 family | the library's eight bytes of zero page |
