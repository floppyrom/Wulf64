# Free mode

In lockstep every node computes its share, then the C64 gathers them in turn: the frame waits for
the slowest node. In **free mode** (`WF_FREE`, feature `free`) the C64 hands out units in runs as
nodes finish and reads one node while the others keep computing. Nothing waits for the slowest
node, and the work balances itself in the first frame on any mix of drives.

## When to use it

Free mode costs about 2,000 C64 cycles per run (more on clusters with a 1541 family drive), so:

- **Use it** when unit costs are uneven and not known in advance (a fractal, a raytracer), or when
  the cluster is mixed and its speeds are not calibrated: free mode balances in the first frame,
  where measured weights need several frames and follow a change one frame late.
- **Prefer lockstep** when costs are even: ranges are cheaper. When the cost follows the unit
  number, interleaved lockstep balances as well.

## Setting it up

1. Build the framework with the feature `free`. `tools/build.py` writes the **free mode package**
   `wffree.bin` (about 3 KB): free mode's drive code for every type, and the 1541 family's core code
   it replaces.
2. Include the package anywhere in C64 memory and keep it there while you use free jobs and until
   your next lockstep `wf_job` or `wf_kernel` (those put the 1541 family's code back from it).
3. Give the job the mode and the package:

```asm
job     .byte 40, 25, 0         ; units, bytes, parameter bytes
        .byte WF_FREE           ; +3
        .byte WF_LINEAR         ; +4 (or WF_COLUMNS, WF_TABLE, WF_CHARCOL, WF_RUNS)
        .word dest              ; +5
        .byte 0, 0              ; +7 stride, +8
        .byte 0                 ; +9 assignment: ignored (WF_DYNAMIC)
        .byte 1                 ; +10 the smallest run (0 = 1)
        .byte 0, 0              ; +11 flags, +12 role mask
        .word package           ; +13 the free mode package
        ...
package .binary "wffree.bin"
```

The kernel is the same as in lockstep: it computes the run it is given.

## How a frame runs

Each `wf_frame` starts free mode on every node (about 6,000 C64 cycles, with the 2 ms the nodes
need). Then each `wf_service` call does **one step**:

1. a node whose results wait is read, and given its next run in the same transfer;
2. else a node that has had no run this frame is started (with the job's description, the frame
   number and parameters; its `k_begin` runs then);
3. else, while nodes compute, a census asks which are done;
4. else the frame is complete: the nodes leave free mode and `wf_service` returns C = 1.

A run is `ceil(left * share)` units, where *left* is the units not handed out yet and *share* the
node's weight over twice the sum of the weights; at least the chunk byte, at most 255 units and
what one transfer holds (three blocks of up to 255 bytes on a cluster of 1581s, one block
otherwise). Units are handed out in unit order, so put the units you want first at low numbers.

`wf_rxlimit` does not apply: a step receives one node's whole run. `WF_JF_MEASURED` and
`WF_JF_TIMES` do nothing in free mode. A frame is complete only when no units are left; if no node
answers a start, `wf_service` returns C = 0 and tries again at the next call.

## Adapters

With `WF_JF_VARLEN` a unit emits any number of bytes up to the job's bytes per unit, and a run at
most 253. The node sends the run's length first, then its bytes; the C64 receives them into a
staging page and an **adapter** puts them in place:

- **`WF_CHARCOL`** (feature `cols`): unit *u* is screen column *u*. The unit's first byte is `$80` +
  *n* when its top *n* rows take the fill codes (job + 15: one code per row), then the other rows'
  codes follow; a column without fill rows starts with a code below `$80`. The C64 writes it with
  unrolled code that `wf_job` and `wf_dest` generate (13 bytes per row). At most `WF_CHARMAX` (29)
  rows. Good for landscapes and anything with a solid top or bottom.
- **`WF_RUNS`**: changed bytes only, as records of *n* (1-255), an offset from the destination
  (word) and *n* bytes.

## Two jobs in one frame

`wf_job2` (resident + 108), after `wf_job`: a second `WF_FREE` job for the same frames. A node gets
runs of the second job once the first has none left to hand out, so per node the first job's runs
come first and the second's follow without a wait. Put the work the C64 needs early in the first
job (a probe, say) and the bulk in the second.

- The frame block of `wf_frame` holds the first job's frame number and parameters, then the
  second's. Each job has its own frame number, and a node's `k_begin` runs once per job, with that
  job's layout in `wfn_layout`.
- `wf_jdone` (resident + 111) has bit *j* set once job *j*'s results are all in, so you can start on
  the first job's results while the second still runs.
- At most one of the two jobs may need generated placement code (`WF_COLUMNS`, `WF_CHARCOL`).
- With `WF_JF_ROLES` each job has its own role mask: a node gets runs only of the jobs it takes part in.
- `wf_job2` returns `WF_ERR_STATE` without a free first job and `WF_ERR_JOB` if the job does not fit
  or both need generated code; the first job then stays as it was, alone. During a frame, both job
  calls return `WF_ERR_STATE` and preserve both jobs. A successful `wf_job` between frames drops the
  second job.
- `wf_dest2` changes the second job's destination.

## Serving from an interrupt

`wf_poll` serves the frame from an interrupt handler, so a node that finishes a run gets its next
one even while your main program runs long code of its own. See
[the C64 API](c64-api.md#wf_poll) and [the raster chain](raster.md).

## The big kernel window

On a cluster of 1581s only, a kernel set with `WF_KS_BIG81` (feature `free`) replaces the lockstep
core with the 1581 free mode core (`src/drive/freecore81.s`) on every node, and the kernel also
gets the core's lockstep memory: 1,831 bytes more than the 5 KB, 6,951 bytes in all with the
zero page.

| Range | Constant |
| --- | --- |
| `$0100`-`$01CF` | `WFK_B1` (the stack's free part: 48 bytes of stack stay for the core and the kernel) |
| `$0200`-`$02FF` | `WFK_B2` |
| `$0400`-`$08FF` | `WFK_B3` |
| `$0B28`-`$0B75` | `WFK_B4` |
| `$0BF7`-`$0BFF` | `WFK_B5` |
| `$0C00`-`$1FFF` | the usual window |

The free mode core has a one-page queue (`$0300`), one block per run (at most 255 bytes, 253 with
`WF_JF_VARLEN`), Krill's sender with one 16-byte table, and the broadcast receiver and `getbyte`
at their usual addresses. From then on `wf_job` takes `WF_FREE` jobs only (another returns
`WF_ERR_STATE`) until `wf_uninstall`. Jobs on this core need no package (job + 13 may be 0);
`build()` also writes `wffree-big81.bin`, a package with only this core, for the kernel set's
header.

The kernel set: `.byte WF_KS_BIG81 | n`, `.word package`, then the records. A kernel spread over
several ranges is several records of type `1 << WF_1581`, one per range: assemble it with
`--nonlinear` and let `tools/build.py`'s `nonlinear_regions()` and `bigkset()` turn the file into a
kernel set ([tools](tools.md#buildpy)). `wf_kernel` returns `WF_ERR_STATE` when a node is not a
1581.

## Measured

C64 cycles per frame in x64sc, every byte checked, against lockstep:

| Cluster | Job | Ranges | Interleaved | Free |
| --- | --- | ---: | ---: | ---: |
| four 1581s | 40 x 25, no computing | 101,034 | | 156,556 |
| four 1581s | 160 x 2, uneven | 724,176 | 507,208 | 473,524 |
| four 1541s | 40 x 25, no computing | 101,025 | | 369,113 |
| 1541/1581/1571/1570 | 160 x 2, uneven | 812,704 | 548,208 | 551,401 |
