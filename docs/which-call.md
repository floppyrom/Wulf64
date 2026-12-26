# Which call do I need?

The framework has 33 calls. A program needs eight of them, and two or three more when it wants something
special. This page is the short list; [the C64 API](c64-api.md) describes every call.

## The eight that every program uses

In this order. The macros of the [short form](short-form.md) write them for you.

| Call | What it does | Short form |
| --- | --- | --- |
| `wf_detect` | looks which drives are there | `wulf_start` |
| `wf_install` | starts Wulf64 on them; from now on the bus belongs to the cluster | `wulf_start` |
| `wf_wake` | picks the fastest transfer that these drives allow | `wulf_start` |
| `wf_kernel` | sends your kernel to every drive | `wulf_start` |
| `wf_job` | says what a frame is and where its bytes go | `wulf_columns`, `wulf_linear`, `wulf_table` |
| `wf_frame` | the drives start on a frame | `wulf_frame` |
| `wf_service` | takes the results that are ready; again and again until C = 1. `wf_wait` does that for you | `wulf_wait`, `wulf_work` |
| `wf_uninstall` | the drives back to their DOS | `wulf_stop` |

C = 1 after a call means an error, with its [number](c64-api.md#errors) in A. Only `wf_service` uses it
for something else: the frame is complete.

## If you want more

"Feature" is an optional part of the framework: `python3 tools/easy.py ... --features cols,stats`, or
`features=` in a [build script](tools.md#buildpy). The release's prebuilt parts have `cols`, `free`,
`stream`, `eor` and `plan`.

### Without writing code for the drives

Points in 3D, balls sorted by depth, a rotozoomer, the Mandelbrot set, particles: [ready-made drive
programs](ready-made.md).

### On the screen

| You want | Add | Feature | Read |
| --- | --- | --- | --- |
| screen columns | the layout `WF_COLUMNS` | `cols` | [layouts](jobs.md#layouts) |
| no half-drawn pictures | `wf_dest` between two frames: two screens in turn | | [wf_dest](c64-api.md#wf_dest) |
| music and raster effects | nothing: interrupts stay on, with two rules for `$DD00` and `$DD02` | | [the rules](c64-api.md#conventions) |
| the results taken in an interrupt | free mode, with `wf_poll` in place of `wf_service` | `free` | [wf_poll](c64-api.md#wf_poll) |
| only a little time in each call | `wf_rxlimit` | | [wf_service](c64-api.md#wf_service) |

### Faster

| You want | Add | Feature | Read |
| --- | --- | --- | --- |
| to see where the time goes: the drives or the bus | `wf_stats` | `stats` | [profiling](c64-api.md#profiling) |
| the fastest transfer, on 1581s | `wf_timing` = `WF_T_EOR` before `wf_wake` | `eor` | [the eor loop](gather.md#the-eor-loop) |
| to send only what changed | the flag `WF_JF_VARLEN` | | [variable length](jobs.md#variable-length-blocks) |
| units that take very different times | `WF_INTERLEAVED`, or free mode when you cannot know | `free` | [assignment](jobs.md#assignment), [free mode](free-mode.md) |
| the next frame computed while this one arrives, on 1581s | `wf_stream_next` | `stream` | [streaming](streaming.md) |
| drives that compute ahead while they wait | the flag `WF_JF_IDLE` | | [background work](background.md) |

### Data and drives

| You want | Add | Feature | Read |
| --- | --- | --- | --- |
| a few values to the drives with each frame | parameter bytes in the job, up to 16 | | [jobs](jobs.md#the-job-descriptor) |
| more data on the drives | `wulf_send` in the short form; `wf_state` and `wf_data`, `wf_bcast` on 1581s | | [data for the nodes](c64-api.md#data-for-the-nodes) |
| drives that need each other's results | the in-frame exchange; `wf_peer` on 1581s | | [drive to drive](drive-to-drive.md) |
| the user to choose the drives | change `wf_devices` between `wf_detect` and `wf_install` | | [wf_devices](c64-api.md#wf_devices) |
| to give up waiting after a while | `wf_wait_for` | `timeout` | [wf_wait_for](c64-api.md#wf_wait_for) |

### Disks and parts

| You want | Add | Feature | Read |
| --- | --- | --- | --- |
| sound or pictures from several 1581s | a `WF_DISK` job | `disk` | [disk streams](disk-streams.md) |
| another part after this one | `wf_park`, the framework's loader | `park` | [loading and parking](loader.md) |

Something hangs or a byte is wrong? [Troubleshooting](troubleshooting.md).
