# Memory maps

What Wulf64 uses on the C64 and on each drive.

## The C64

| What | Where | Size | Notes |
| --- | --- | --- | --- |
| resident part (`wulf64-c64.prg`) | `WF_RESIDENT`, your choice | about 7–14 KB including working buffers | stays while the cluster runs. Switch out any ROMs or I/O that cover it |
| setup part (`wfsetup-c64.prg`) | `WF_SETUP`, your choice | about 4 KB | free once `wf_install` returns |
| zero page | `WF_ZP` .. + 7 (default `$F8`-`$FF`) | 8 bytes | no other code may use them while a frame runs |
| park flag | `WF_PARKFLAG` (`$033B`) | 1 byte | read by `wf_adopt`, written by `wf_park` |
| free mode package (`wffree.bin`) | anywhere | about 3 KB | only for `WF_FREE` jobs, while you use them |
| stream overlay (`wfstream.bin`) | anywhere | 359 bytes in the default build | only for `WF_STREAM` jobs |
| loader C64 side (`src/c64/ldr.s`) | `LDR_AT` (default `$CA00`) | under 1 KB (256 with `LDR_MINI`) | + 12 bytes of zero page at `LDR_ZP` (default `$E0`) |
| marker timer | CIA 2 timer A (or `wf_mtimer`'s choice) | | only while a job with a marker runs ([background](background.md#the-marker)) |
| CIA 2 timers A and B | | | with feature `stats` only: `wf_stats`'s clock, from the first frame on |
| `$DD00`, `$DD02` | CIA 2 port A | | the bus: see the interrupt rules in [the C64 API](c64-api.md#conventions) |

`python3 tools/build.py --map` prints the ranges to reserve. The default build uses `$6000`–`$951A` for
the resident part (13,595 bytes, of which 872 are working buffers beyond the loaded PRG),
`$5000`–`$5FA4` for setup (4,005 bytes) and `$F8`–`$FF` for zero page. Leave out what you do not use:

| Features | Resident including buffers |
| --- | ---: |
| `none` | 7,188 bytes |
| `eor` | 8,106 bytes |
| `stream,eor` | 9,273 bytes |
| `free,stream,eor` | 11,698 bytes |
| `plan,free,stream,eor,cols`, the default | 13,595 bytes |
| the default with `park,hook,stats` | 14,507 bytes |
| `disk` | 8,932 bytes |
| `diskonly` | 3,414 bytes |

These sizes are for the default addresses; page alignment makes them vary a little.

## The 1541 family (1541, 1570, 1571)

| Range | Use |
| --- | --- |
| `$00`-`$3F` | the core's variables (`wfn_*` at `$00`, `$20`-`$38`) |
| `$40`-`$83`, `$93`-`$FF` | the kernel's zero page (177 bytes); libraries take some (`idle41.inc` 8 bytes below `WFK_ZPEND`, the exchange 8 more) |
| `$84`-`$92` | the core's |
| `$0100`-`$01FF` | stack (32 bytes for the kernel) and core code |
| `$0200`-`$02FF` | core: job tables, the plan (`wfn_plen` `$0220`, `wfn_pflg` `$0240`) |
| `$0300`-`$03FF` | the send queue (one page); between frames the scratch page the C64 fills and calls |
| `$0400`-`$06BF` | **the kernel** (`WFK_START`-`WFK_END`, 704 bytes) |
| `$06C0`-`$07FF` | the core: `wfn_emit` at `$0700`, `getbyte` at `$07ED` |

The core is about 660 bytes in six places around the drive's dispatch pages. Free mode replaces
`$0131`-`$01CE` and `$0700`-`$07EC` with its own code while it runs; the kernel window stays whole.

## The 1581

| Range | Use |
| --- | --- |
| `$00`-`$3F` | the core's variables (`wfn_*`); libraries: the peer and exchange libraries `$10`-`$17`, `idle81.inc` `$19`-`$1F`, the broadcast receiver `$20`-`$25` between frames |
| `$40`-`$FF` | the kernel's zero page (192 bytes) |
| `$0100`-`$01FF` | stack (32 bytes for the kernel) and core code |
| `$0200`-`$025F` | core: job data, the plan (`wfn_plen` `$0220`, `wfn_pflg` `$0240`), the bus key `$021E` |
| `$0260`-`$02FF` | the kernel's (`WFK_P2`, 160 bytes) |
| `$0300`-`$06FF` | the send queue (four pages); with `WF_JF_Q1` one page and `$0380`/`$0400`-`$06FF` the kernel's |
| `$0700`-`$08FF` | the kernel's tables (`WFK_TAB`, 512 bytes) |
| `$0900`-`$0BFF` | the core: `wfn_emit` `$0900`, `wfn_full` `$0910`, the broadcast receiver `$0B76`, `getbyte` `$0BE0` |
| `$0C00`-`$1FFF` | **the kernel** (`WFK_START`-`WFK_END`, 5 KB) |

Free mode puts its code at `$0220`-`$03FF` (the queue is then three pages); streaming its overlay at
`$0220`-`$04FF` with the queue at `$0500`. The big kernel window (`WF_KS_BIG81`) replaces the core
with the free mode core and gives the kernel `$0100`-`$01CF`, `$0200`-`$02FF`, `$0400`-`$08FF`,
`$0B28`-`$0B75` and `$0BF7`-`$0BFF` as well ([free mode](free-mode.md#the-big-kernel-window)).

The boot receiver (`src/drive/boot81.s`, 160 bytes) waits at `$0300`; the loader's drive program
(`src/drive/ldr81.s`) runs at `$0300`-`$06FF`.
