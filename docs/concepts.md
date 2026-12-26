# Concepts

The ideas that the rest of the documentation builds on.

## The cluster

Every Commodore disk drive has its own 6502 CPU and RAM. Wulf64 uses up to four of them, at
devices 8 to 11, as coprocessors. The drives together are the **cluster**; each drive in it is a
**node**.

| Drive | CPU | RAM | Room for your code (kernel) | Speed vs. a 1541 |
| --- | --- | --- | --- | --- |
| 1541, 1541-II | 6502, 1 MHz | 2 KB | 704 bytes + 177 bytes of zero page | 1x |
| 1570, 1571 | 6502, 2 MHz | 2 KB | 704 bytes + 177 bytes of zero page (the 1541's map) | 2x |
| 1581 | 6502, 2 MHz | 8 KB | 5 KB + 512 bytes of tables + 192 bytes of zero page (up to 6.9 KB, see [free mode](free-mode.md)) | 2x |

Drives without a 6502 (SD2IEC and similar) answer on the bus but cannot run code. Wulf64 detects
them and leaves them out (`WF_FOREIGN`).

Any combination works: one 1541, four 1581s, or a mix. The 1570 and 1571 share the 1541's memory
map, so one build of your code serves all three (the *1541 family*); the 1581 gets its own build.

## Two halves: the C64 side and the drive side

```
C64                                               each drive
+---------------------------------------+         +--------------------------------+
| your program                          |         | your kernel                    |
|   calls wf_job, wf_frame, wf_service  |         |   k_init, k_begin, k_frame     |
+---------------------------------------+         |   emits result bytes           |
| Wulf64 resident part (wulf64-c64.prg) |  bus    +--------------------------------+
|   jobs, frames, transfers, layouts    | <-----> | Wulf64 node core (per type)    |
+---------------------------------------+         |   commands, upload, send queue |
| Wulf64 setup part (wfsetup-c64.prg)   |         +--------------------------------+
|   detect, install; discarded after    |
+---------------------------------------+
```

- **The setup part** (`wfsetup-c64.prg`, about 4 KB) finds the drives (`wf_detect`) and starts
  the node core on each (`wf_install`). Once the cluster runs you may overwrite it.
- **The resident part** (`wulf64-c64.prg`, [about 7–14 KB including working buffers](memory-maps.md))
  stays in memory while the cluster runs. You call it through a jump table.
- **The node core** runs on each drive: it takes commands from the C64, receives uploads, calls
  your kernel and sends its results back. There is one core per drive type, uploaded by
  `wf_install`.
- **Your kernel** is plain 6502 code that runs on the drives and computes. It knows nothing about
  the bus: it hands each result byte to the core (`wfn_emit`), and the framework does the rest.

## Jobs, units and frames

Wulf64 knows nothing about what your kernel computes. It only needs the work cut into pieces:

- A **unit** is the smallest piece of work: a screen column, a sprite, a line of a picture, a
  particle. Each unit produces a fixed number of bytes (or, with variable-length jobs, up to that
  many).
- A **job** describes the work of one frame: how many units, how many bytes each, where the bytes
  go in C64 memory (the **layout**), how the units are shared out (the **assignment**), and how
  they travel (the **transfer mode**). You set it once with `wf_job`.
- A **frame** is one round of the job. `wf_frame` starts it with a frame number and up to 16
  parameter bytes; every node computes its share, and the results arrive in C64 memory.

```
frame 7:  units 0 .. 39   (40 screen columns, 25 bytes each)
          node 8: units 0-9    node 9: units 10-19   node 10: 20-29   node 11: 30-39
                 |                    |                   |                 |
                 +---------- results gathered into screen RAM -----------+
```

### The workload contract

This is the one rule your kernel must follow for everything else to work:

> **A unit's bytes depend only on the unit number, the frame number, the frame's parameters and
> data every node holds.** Not on which node computes it, not on the drive type, not on other
> units of the same frame.

Because of it, Wulf64 can give any unit to any node and move work from slow drives to fast ones, and
a program looks the same on every cluster: only its speed differs.

## How a frame runs

```
C64:     wf_frame ----> (your own work) ... wf_service, wf_service ... complete
                |                              ^          ^
                v                              |          |
nodes:   compute units ---- queue full or done ---> send blocks ---> idle
```

1. `wf_frame` sends the frame number and parameters to every node and returns. The nodes compute.
2. Each node runs your `k_begin` once, then `k_frame` for its units. Every byte your kernel emits
   goes into the node's send queue.
3. You call `wf_service` from your main loop (or `wf_poll` from an interrupt). It never waits for a
   computing drive: it receives what is ready and returns. It returns with C = 1 once the frame
   is complete.
4. Results land in C64 memory in unit order, whichever node computed them.

## The bus is the limit

The C64 receives at about 59 to 88 cycles per byte depending on the drives and the timing chosen
(see [gather performance](gather.md)). With the screen on, that is at most about 240 bytes per
PAL frame if the C64 does nothing else. No number of drives raises that ceiling.

So design your effect around a **compact result**: packed pixels, character codes, sprite data,
vertex positions, deltas, table updates. The best workloads compute a lot per byte they send.

## Transfer modes

| Mode | How it works | Good for |
| --- | --- | --- |
| **Lockstep** (`WF_LOCKSTEP`) | Every node computes its share, then the C64 gathers each node's blocks in turn. The default, any drive types. | Even costs, most effects. |
| **Free** (`WF_FREE`) | Units are handed out in runs as nodes finish; the C64 reads one node while the others compute. | Uneven or unknown costs; mixed clusters without calibration. |
| **Stream** (`WF_STREAM`, 1581s) | Each node starts its next frame the moment its result is read: frames overlap. | High frame rates on 1581 clusters. |

Details in [jobs](jobs.md), [free mode](free-mode.md) and [streaming](streaming.md).

## Drive to drive

Some workloads need the nodes to share results with each other (a simulation where bodies on
different nodes collide, say). 1581s and the 1541 family can exchange bytes inside a frame without
the C64, and 1581s can open longer peer windows and listen in on each other's results while the
C64 gathers them. See [drive to drive](drive-to-drive.md).

## While the drives wait

In lockstep a node spends part of each frame waiting: for the C64 to start the gather, for the
next command. With background work (`WF_JF_IDLE`) your kernel uses that time for a task of its own
(precomputing the next frame, say). See [background work](background.md).

## Between parts

Wulf64 can park 1581 nodes between two parts of a demo, load the next part with its own 1581 loader,
and hand the parked drives to it. See [loading and parking](loader.md).

## What you need to remember

- PAL and NTSC both work. Between `wf_install` and `wf_uninstall` the cluster owns the serial bus:
  no KERNAL disk calls. Interrupts may stay on (music), with two rules about `$DD00` (see [the C64
  API](c64-api.md#conventions)).
- Every call takes its pointer in X (low) and Y (high), and returns C = 1 with an error code in A
  when it fails.
- A kernel never touches the drive's bus port or interrupt setup, and keeps to its memory.

Next: [getting started](getting-started.md).
