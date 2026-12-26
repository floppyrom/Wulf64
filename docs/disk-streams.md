# Disk streams

A **disk stream** reads raw sectors from the disk in a node and sends them to C64 memory, on
several nodes at once: while one drive reads its next side, another sends. A program asks for, say,
a sound track from drives 9 and 10 and pictures from drive 8, and takes pages from rings as they
fill. [`examples/streams`](../examples/streams/README.md) does that: a digi from two 1581s, played by
an NMI, while a third streams pictures.

1581s only: the WD1772 reads a side in one turn, and the kernel window holds exactly one side. The
cluster stays installed, so later jobs can compute on the same nodes.

## How it works

`wf_job` with mode `WF_DISK` uploads a small package to every node. It runs beside the node core and
uses the kernel window (`$0C00`-`$1FFF`) as its buffer: one side of a track, ten 512-byte sectors, 20
pages. A node that starts its stream reads its first side and is invisible on the bus meanwhile. The
C64 asks with one CENSUS which nodes have pages waiting, then reads pages from one of them into that
stream's ring. A node whose buffer is empty reads the next side by itself. A full ring is not read, and its node waits.

The data are in logical D81 order (track 1-80, sector 0-39), outside the file system:
`tools/diskimg.py` writes them with `write_d81(..., raw=[(track, sector, data)])`.

## The job

Build with the feature `disk` (`tools/build.py --features ...,disk`; about 1.8 KB, 1.4 on top of
`free`). The job mode is `WF_DISK` (3):

```text
job     .byte 0, 0, 0           ; units, bytes, parameters: unused (0)
        .byte WF_DISK           ; +3 transfer mode
        .byte 0                 ; +4 the most pages a step (1-20; 0: 20)
        .word streams           ; +5 the stream table
        .fill 4, 0              ; +7 .. +10 unused
        .byte 0                 ; +11 flags: WF_JF_IDLE when the package computes in its waits
        .byte 0                 ; +12 unused
        .word package           ; +13 wfdisk.bin
        .word 0                 ; +15 where to write the unrolled page receiver (0: none)

streams .byte n                 ; number of streams (1-4), then n records of WF_DK_LEN (12) bytes:
        .byte 9                 ;   WF_DK_DEV     device
        .byte 41, 0             ;   WF_DK_TRACK, WF_DK_SECTOR: the first logical track, sector
        .word 600               ;   WF_DK_PAGES   pages to read
        .byte >ring, 16         ;   WF_DK_RING, WF_DK_RLEN: the ring's first page, its length (2-255)
        .byte 0, 0, 0           ;   WF_DK_STAT, WF_DK_WRITE, WF_DK_READ (set by wf_frame)
        .word 0                 ;   WF_DK_LEFT    (set by wf_frame)
```

`wf_job` returns C = 1 with `WF_ERR_JOB` unless every node is a 1581, each stream names a different
node, every ring has at least 2 pages and ends at or below `$FF`, and a stream with pages starts on
track 1-80, sector 0-39. The big free mode window (`wf_bigk`) cannot be combined with streams.

## The calls

- **`wf_frame`** (any frame block) resets the records and starts every stream: each node seeks and
  reads its first side.
- **`wf_service`** does one step: a CENSUS, then the next stream in turn whose node has pages and
  whose ring has room takes up to that many pages (at most 20, one side, or job +4). A page takes
  about 16,400 cycles, a step about 6,000 more. It returns C = 1 once every stream is done or has
  failed; the nodes are then back in their cores.
- **`wf_poll`** does a step from an interrupt. Set job +4 to 1-4, so that a call takes one to four
  pages (about 0.9 to 3.5 frames). The program watches `WF_DK_STAT` for the end, then calls `wf_wait`
  once.
- **To stop early**, call `wf_park` or `wf_uninstall` between steps. A node that reads a side cannot
  hear EXIT, so the C64 waits for it: as long as the side takes with its retries, at most about 10
  seconds. A node that never answers does not hold the program. A stopped stream keeps its status 0.

## The rings

The framework writes the page at `WF_DK_WRITE` and advances it; the program reads the page at
`WF_DK_READ`, then advances it (wrapping at `WF_DK_RLEN`). Pages wait while the two differ, so a ring
of *n* pages holds *n* - 1. A destination that is never consumed is a ring as long as the stream plus
one page.

`WF_DK_STAT` is 0 while the stream runs, `WF_DK_DONE` ($80) once every page is in the ring, or
`WF_DK_ERROR` ($40) when the node could not read a side (two rounds of 8 reads with a restore between
them: about 16 s when a sector is not found) or did not answer its START. The pages before the failed
side are in the ring, and the other streams go on. A stream that runs past the disk's end ends that
way too. `WF_DK_LEFT` counts the pages still to come.

## Faster receiving

- **The unrolled page receiver** (job +15): `wf_job` writes `WF_DK_RXLEN` (9,225) bytes of code
  there, and every page comes through it at 57 cycles a byte instead of 64. Any RAM will do, also
  under the ROMs when they are banked out while `wf_service` runs, or the setup part's, which is not
  needed after `wf_install`.
- **Data stored xored** (feature `diskxor`): the disks hold the data already xored with the bus
  constant, and the unrolled receiver needs no `eor`: `WF_DK_RXLENX` (8,713) bytes, 55 cycles a byte.
  `tools/diskimg.py` has `bus_constant(dd00)`, for bits 0-2 of `$DD00` (the VIC bank and the RS-232
  output) as they stay while the streams run, and `xor_data(data, k)`. Every stream of the job is
  xored; the plain receiver takes the same disks.

## A map in the drives

With the feature `diskmap` the nodes put each byte of a stream through a 256-byte table as it comes
off the disk, at no cost to the C64: a sample converted for another SID, say. Build with `--features
...,diskmap --disk-map FILE` (`disk_map=` in `build()`). A stream asks for the map with `WF_DK_MAP`
(`$80`) in its `WF_DK_TRACK`, before `wf_job`; the others arrive as they are on the disk. The streams
are as fast with it. With `diskxor` the table maps the stored bytes: for a map `m` of the data, write
`m[r ^ k] ^ k` at `r`, with `k` the bus constant.

## Interrupts

Interrupts may run throughout, with two rules:

- The receive takes the VIC bank bits of `$DD00` as a constant for a step (as with `WF_T_EOR`). Change
  banks between steps, or in the handler that calls `wf_poll`. With `diskxor` the constant is on the
  disks: leave those bits alone while the streams run.
- An NMI handler that can outlast its period (at a page's end, say) is entered again before it
  returns. Keep A on the stack, not in a self-modified `lda #`, or the inner NMI overwrites it and
  the step goes on with a wrong A. `examples/streams` pushes A.

## A streams-only build

A program that only streams can build with `--features diskonly`: 3,414 bytes with its buffers
instead of 8,932 with `disk`. The jump table and the variables keep their places; every call that is
not there, and `wf_job` for any mode but `WF_DISK`, returns C = 1 with `WF_ERR_JOB`. It goes alone or
with these features:

| Features with `diskonly` | Resident including buffers |
| --- | ---: |
| none | 3,414 bytes |
| `park81` | 3,670 bytes |
| `diskprio,diskxor` | 3,303 bytes |
| `diskprio,diskxor,park81` | 3,670 bytes |

(`tools/build.py --map` at the default addresses; page alignment affects the totals.) Add `park81` to
hand the 1581s to the next part: call `wf_park` with drive 8's [loader descriptor](loader.md#parking)
in X/Y.

## Streams played together

When a program uses two streams at the same pace, a digi split over two drives, say, two things
decide whether the rings keep up:

- **Stagger the drives.** A node cannot send while it reads its next side (about 0.25 s). If both
  start at sector 0 of a side, both read at the same moment and neither ring gets pages meanwhile.
  Start the second stream half a side in (sector 10 or 30).
- **Serve the emptiest ring** (feature `diskprio`, 26 bytes). Taking turns lets the rings drift apart
  until the stagger is lost. With `diskprio` each step takes the ready stream with the most room in
  its ring.

Measured with an NMI every 126 cycles and effects that left the C64 about 55% of its time: with both, and
steps of 4 to 8 pages (job +4), no page was ever late; with only one of the two, up to 77 were.

## Computing while waiting

A node waits often: for its turn on the bus, for room in its ring, or all the time when it has no
stream. Build the package with a file of yours (`tools/build.py --disk-idle FILE`, `disk_idle=` in
`build()`) that defines two routines, and set `WF_JF_IDLE` in job +11:

```text
idle_init                       ; once, when wf_frame starts the package
        ...
        rts
idle_step                       ; called over and over while the node waits for the C64
        ...                     ; at most 100 drive cycles with its call: one small step of work
        rts
```

- The code goes into the package after its own (it must end below `$0700`: about 400 bytes) and may
  use zero page `$60`-`$9F` and A, X and Y. It must leave the bus port, the CIA and the disk
  controller alone.
- The results stay in the drive when the stream ends, and a later job's kernel can read them as long
  as nothing has written there (the core does not use `$60`-`$9F`; the send queue covers
  `$0300`-`$06FF`).
- `WF_JF_IDLE` makes the C64 send each marker slowly, some 1,300 cycles, so that a node that looks at
  the bus only between its steps sees every one. Without the flag the streams still complete, but at
  a third of the rate.

The streams are as fast as without it.

## Throughput

Measured in x64sc (`tests/disk/api.py --measure --pages 400`: 100 KB a stream). "Steady" is from the
first page on; "overall" includes the restore and the spin-up, about 1 s.

| Drives | Steady | Unrolled receiver | Overall | An interrupt taking 39% of the CPU |
| --- | --- | --- | --- | --- |
| 1 | 8.3 KB/s | 8.9 KB/s (9.2 with `diskxor`) | 7.7 KB/s | 5.9 KB/s |
| 2 | 13.1 KB/s (13.6 with 21-page rings) | 14.9 KB/s (15.5 with `diskxor`) | 12.7 KB/s | 8.0 KB/s; 9.6 / 12.3 KB/s by `wf_poll` in 1- / 4-page steps |
| 4 | 13.5 KB/s | 14.7 KB/s | 13.0 KB/s | |

- One drive cannot read and send at once, so it alternates: a side in about 0.2 s, its 20 pages in
  about 0.35 s.
- From two drives on, the C64 is the limit. A third or fourth drive adds streams, not speed.
- Rings of a side (21 pages) or more take up to 20 pages a step. With 3-page rings two drives gave
  12.1 KB/s.

## Inside

`src/drive/disk81.s` describes the protocol and how a side is read. `tests/disk` checks every byte against
the D81 images, on one to four drives and for every feature above. VICE's 1581 ignores a D81's error
table, so the only read failure tested is the end of the disk.
