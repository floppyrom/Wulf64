# Jobs

A job tells Wulf64 what one frame of work is: how many units, how many bytes each, where the bytes
go in C64 memory and how the units are shared out. [`wf_job`](c64-api.md#wf_job) sets or replaces it
between frames.

## Contents

- [The job descriptor](#the-job-descriptor)
- [Units, runs and blocks](#units-runs-and-blocks)
- [Layouts](#layouts): where the bytes go
- [Assignment](#assignment): who computes what
- [Measured weights](#measured-weights)
- [Flags](#flags)
- [Variable-length blocks](#variable-length-blocks)
- [Limits](#limits)
- [Choosing a job](#choosing-a-job)

## The job descriptor

| Offset | Size | Field | Values |
| --- | --- | --- | --- |
| +0 | 1 | units per frame | 1-255 |
| +1 | 1 | bytes per unit | 1-255 (at most `WF_COLMAX` = 64 with `WF_COLUMNS`) |
| +2 | 1 | parameter bytes per frame | 0-16: the bytes after the frame number in `wf_frame`'s block, `wfn_param` on the nodes |
| +3 | 1 | transfer mode | `WF_LOCKSTEP` (0), `WF_FREE` (1, [free mode](free-mode.md)), `WF_STREAM` (2, [streaming](streaming.md)), `WF_DISK` (3, [disk streams](disk-streams.md)) |
| +4 | 1 | layout | `WF_LINEAR` (0), `WF_COLUMNS` (1), `WF_TABLE` (2); free mode also `WF_CHARCOL` (3), `WF_RUNS` (4); `WF_DISK`: the most pages a step (0: 20) |
| +5 | 2 | destination | the address the layout starts at; for `WF_TABLE` the table's address; for `WF_DISK` the stream table |
| +7 | 1 | stride | `WF_COLUMNS`: bytes from one row to the next (40 for screen RAM) |
| +8 | 1 | reserved | 0 |
| +9 | 1 | assignment | `WF_RANGES` (0), `WF_INTERLEAVED` (1); ignored by free mode (`WF_DYNAMIC`) |
| +10 | 1 | chunk | `WF_INTERLEAVED`: units per round per unit of weight (0 = 1); free mode: the smallest run (0 = 1) |
| +11 | 1 | flags | `WF_JF_*`, [below](#flags) |
| +12 | 1 | role mask | with `WF_JF_ROLES`: the roles that get units (bit *r* = role *r*) |
| +13 | 2 | package | `WF_FREE`: the free mode package (`wffree.bin`); `WF_STREAM`: the stream overlay (`wfstream.bin`); `WF_DISK`: the disk package (`wfdisk.bin`); else 0 |
| +15 | 2 | fill codes | `WF_CHARCOL` only: the address of one fill code per row; `WF_DISK`: where `wf_job` writes the unrolled page receiver (`WF_DK_RXLEN` bytes; 0: none) |

The frame block that `wf_frame` takes is the frame number (a word) followed by the job's parameter
bytes (+2 of them).

## Units, runs and blocks

- A node computes its units in **runs**: `wfn_count` units from `wfn_first`, one call of your
  `k_frame` each. With `WF_RANGES` a node has one run per frame; with `WF_INTERLEAVED` several.
- Its result bytes travel in **blocks** of up to 255 bytes (whole units, at most `wf_blkmax`).
- Blocks wait in the node's **send queue**: one page on the 1541 family, four on a 1581 (one with
  `WF_JF_Q1`). A node with more blocks than queue pages sends in several **passes**, and every pass
  costs the cluster a barrier: keep a node's share within its queue where you can.
- Results always arrive in C64 memory in unit order, whichever node computed them.

## Layouts

The layout says where byte *r* of unit *u* goes. Your kernel emits the same bytes in the same order
whatever the layout: unit by unit, `wfn_bytes` bytes each.

| Layout | Byte *r* of unit *u* goes to | Notes |
| --- | --- | --- |
| `WF_LINEAR` | `dest + u * bytes + r` | the fastest; required by the eor loop, variable-length lockstep blocks and streaming |
| `WF_COLUMNS` | `dest + u + r * stride` | screen columns: a unit is a column, top to bottom. At most 64 bytes a unit. The C64 receives into a staging page and copies with generated code, about 10 cycles per byte. Needs feature `cols` |
| `WF_TABLE` | `table[u] + r` | the destination is a table of one address (word) per unit: sprites, scattered buffers |
| `WF_CHARCOL` | screen column *u* | free mode, variable length: a column's fill rows from a table, then its codes ([free mode](free-mode.md#adapters)). Needs `cols` |
| `WF_RUNS` | records: *n*, an offset from dest (word), *n* bytes | free mode, variable length: changed bytes only ([free mode](free-mode.md#adapters)) |

`wf_dest` changes the destination between frames, for double buffering.

## Assignment

| Assignment | How | Use it when |
| --- | --- | --- |
| `WF_RANGES` | each node gets one contiguous range of units, sized by its weight | every unit costs about the same |
| `WF_INTERLEAVED` | rounds of units dealt out: in each round a node gets `chunk * weight / smallest weight` units (rounded) | the cost varies across the units (a fractal's columns near the set, a landscape over hills) |
| free mode (`WF_DYNAMIC`) | runs handed out as nodes finish | costs are uneven and not known in advance, or the cluster is mixed and uncalibrated |

A node's **weight** is its speed in `wf_nspeed` (16 = a 1541, 32 = a 2 MHz drive), scaled so that
the fastest node is 64. The C64 needs about 350 cycles to place each run, so with even costs ranges
are cheaper: four nodes, 40 units of 25 bytes take 101,207 C64 cycles a frame in ranges and
115,528 in runs of one unit (measured).

## Measured weights

With `WF_JF_MEASURED` each node times its kernel and sends the time after its last unit. Before the
next frame, `wf_frame` compares the times: when the slowest node is more than 1/16 over the
average, it moves every weight halfway to the measured rate and, if the split changes, sends the
job again (about 60,000 C64 cycles). `wf_resplits` counts how often. `WF_JF_TIMES` reports the
times in `wf_ntime` without resplitting.

The timers have limits: a 1541 times with VIA1's timer 1, which covers 65,536 cycles (65 ms) per
`k_frame` call. A longer run is counted short, so keep runs short on 1541s (interleaved jobs help).
The 1570 and 1571 cascade their CIA's timers (up to 8.4 s), the 1581 its CIA's.

Weights belong to the job: a rate measured on one kernel says nothing about the next.

## Flags

| Flag | Value | Modes | What it does |
| --- | --- | --- | --- |
| `WF_JF_MEASURED` | $01 | lockstep | the nodes time their kernels; the C64 resplits by the times |
| `WF_JF_TIMES` | $02 | lockstep | the nodes time their kernels (`wf_ntime`), no resplit |
| `WF_JF_ROLES` | $04 | all | only the roles in +12 get units; nodes of other roles run only `k_begin` ([roles](planning.md#roles)) |
| `WF_JF_VARLEN` | $08 | all | variable-length blocks ([below](#variable-length-blocks); free mode: variable-length runs) |
| `WF_JF_Q1` | $10 | lockstep | 1581 nodes keep one queue page; their kernel also gets `$0380`-`$06FF` (blocks at most 128 bytes) |
| `WF_JF_IDLE` | $20 | lockstep, `WF_DISK` | background work while the nodes wait ([background](background.md)); disk streams: the package computes in its waits, the C64 sends slow markers ([disk streams](disk-streams.md#computing-while-waiting)) |
| `WF_JF_ATOMIC` | $40 | lockstep | the C64 receives each block with interrupts off; they come between blocks |
| `WF_JF_Q1L` | $80 | lockstep | with `WF_JF_Q1`: blocks up to 255 bytes in the one queue page; the kernel keeps `$0400`-`$06FF` |

`WF_JF_ATOMIC` holds interrupts up to the length of a block (about 60 cycles a byte with the eor
loop, 75 otherwise), so use it only when your interrupts are not timing-critical during the
gather. In exchange an interrupt may write `$DD00` between blocks even with the eor loop.

## Variable-length blocks

With `WF_JF_VARLEN` on a lockstep job each node's block is a length *n* followed by *n* bytes; the
rest of its place in C64 memory is left as it was. Only 1 + *n* bytes cross the bus, so the gather
takes as long as the data needs.

- The job must have a **cached plan**: one block per node, `WF_LINEAR`, no measured times.
  Otherwise `wf_job` returns `WF_ERR_JOB`.
- Any drive types and any gather timing.
- The kernels do the bookkeeping: before the gather every node sets every block's length in the
  plan (`wfn_plen` + block = 1 + *n*, the same values on every node: by a rule they all know, or
  agreed through the [in-frame exchange](drive-to-drive.md#the-in-frame-exchange)), and puts *n*
  as its block's first byte. *n* is at most the planned block length minus 1.
- Each block is received whole: `wf_rxlimit` does not apply.

In free mode `WF_JF_VARLEN` means variable-length runs (up to 253 bytes) placed by an adapter; in
streaming the node only puts *n* first ([streaming](streaming.md#variable-length-blocks)).

## Limits

| Limit | Value |
| --- | --- |
| units per frame | 255 |
| bytes per unit | 255 (64 with `WF_COLUMNS`) |
| parameter bytes | 16 |
| blocks per frame (the whole cluster) | 32 |
| block size | 255 bytes, whole units (`wf_blkmax`) |
| nodes | 4 |

## Choosing a job

- **Start simple**: lockstep, `WF_LINEAR` or the layout your display needs, `WF_RANGES`.
- **Costs vary across units**: `WF_INTERLEAVED` with a small chunk, or free mode.
- **Mixed cluster, kernel speed unknown**: free mode balances in the first frame; measured weights
  need a few frames and follow a change a frame late.
- **Every cycle counts on 1581s**: one block per node, `WF_LINEAR`, the eor loop and the bus key
  ([gather performance](gather.md)); then consider [streaming](streaming.md).
- **Results that change in size**: `WF_JF_VARLEN`.
