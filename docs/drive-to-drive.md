# Drive to drive

Some workloads need the nodes to know each other's results: a simulation where bodies on different
nodes collide, say, or a coordinator that passes data on. There are four ways to share bytes.

| Way | Drives | When | C64 cost | Speed |
| --- | --- | --- | --- | --- |
| [In-frame exchange](#the-in-frame-exchange) | 1581 and the 1541 family, any mix | inside a lockstep frame | none | 130 drive cycles a byte (109 with the 2-bit variant on 1581s) |
| [Peer windows](#peer-windows) | 1581 | between frames | a command, then free | about 11,400 C64 cycles per 256 bytes |
| [Listening in on the gather](#listening-in-on-the-gather) | 1581 | during the gather | none | the gather's |
| [Broadcast](#broadcast) | 1581 | between frames | about 93 C64 cycles a byte | C64 to all nodes |

All of them need drives that run in step with each other. Real drives do, and
VICE's from version 3.11 on; in older versions these transfers fail ([testing](testing.md#the-emulator)).

## The in-frame exchange

Every node of a lockstep job sends some bytes to all the others **while the frame computes**. The
C64 does nothing: it just sees the nodes busy until the exchange is over too.

The kernel includes the library: `src/drive/xchg81.inc` (the calls, about 90 bytes) and
`src/drive/xchg81blk.inc` (the timed block code, about 250 bytes), with `XCHG_TALK` and `XCHG_LIST`
set to the block code `tools/build.py`'s `xchg()` generates:

```python
talk, lst = build.xchg(outdir, 32, '81')  # '81' for the 1581, '41' for the 1541 family
# a 1581 kernel that may run beside a 1541 also needs the slow code:
talks, lists = build.xchg(outdir, 32, '81', slow=True)
```

<!-- check: skip -->
```asm
XCHG_TALK = "..."               ; the generated files (pass them with -D)
XCHG_LIST = "..."
        .include "xchg81.inc"
        .include "xchg81blk.inc"
```

| Call | When | What |
| --- | --- | --- |
| `xchg_init` | from `k_init` | on the 1581: sets `wfn_busy`, so a node still computing never looks ready to the others |
| `xchg_begin` | first in `k_begin` (the 1541 family; on the 1581 it does nothing) | holds CLK low too; the exchange must then come at least some 200 drive cycles into the frame |
| `xchg` | once per frame on every node of the job, in `k_begin` or `k_frame` | `xc_buf` (2 bytes of zero page: `$10` on the 1581, `XG_ZP` on the 1541 family) = the buffer, A = bytes per node (1-255), X = nodes (2-4). Node *s* talks its bytes at `xc_buf` + *s* * A; every other node stores them at the same place. Nodes take turns in slot order (*s* = device - 8). The buffer lies in one page |

With `XCHG_VLEN = 1` (about 15 bytes more), A = 0 takes each slot's byte count from `xc_lens` + *s*
(0-255, 0: the slot does not talk); every node sets the same lengths.

**Rules**:

- Every node of the job calls `xchg` every frame. One that does not leaves the others waiting, and
  the C64 with them.
- The job sends its results in one pass (a pass inside the frame would release DATA during the
  exchange).
- Zero page: `$10`-`$17` on the 1581; `XG_ZP` .. + 7 on the 1541 family (default `WFK_ZPEND` - 16).
- Any mix of types exchanges. On a cluster with a 1541 the C64 sets `WFP_JF_SLOW` and every node
  keeps a 1541's timing: a 1570 or 1571 drops to 1 MHz for the exchange, a 1581 uses its slow block
  code (`XCHG_TALKS`, `XCHG_LISTS`). Without the slow code a 1581 cannot exchange beside a 1541.

Four nodes x 24 bytes take about 6,400 C64 cycles of the nodes' time on 1581s, 11,800 on 1541s and 5,900 on
1571s, and none of the C64's.

### The 2-bit variant

`XCHG_2BIT = 1` (clusters of 1581s only): 2 bits a window on CLK and DATA, 109 drive cycles a byte.
Generate the block code with `build.xchg2(outdir, 32)` (`XCHG_TALK2`, `XCHG_LIST2`). The calls,
rules and zero page stay the same (48 bytes of tables more).

Mark the kernel set's records of such kernels with `WF_KV_X2` ($80 in the type mask): the C64 must know
that DATA changes during the frame. It then uses [the marker's timer](background.md#the-marker). A frame
with four 1581s x 24 bytes takes 47,666 C64 cycles against 48,649 with the 1-bit code.

## Peer windows

`wf_peer` (1581 nodes) opens a window in which one node sends bytes to all the others, drive to
drive, at two bits per cycle. Between frames, every node idle.

Every node needs the peer library (`src/drive/peer81.s`, 320 bytes) at the same address. Build it
at an address of your choice and give it its own variant in the kernel set (type `1 << WF_1581`):

```python
path, end = build.peer(outdir, org=0x1E00)  # a kernel binary: load address first
```

```asm
        ldx #<window
        ldy #>window
        jsr wf_peer             ; about 3,000 C64 cycles, then the C64 is free
        ...                     ; your own work: leave the bus alone
        jsr wf_peer_wait        ; until the window is over
        ...
window  .word $1e00             ; +0 the library's address on the nodes
        .byte 0                 ; +2 the talker: node number in unit order
        .word $1800             ; +3 the address on the nodes (page aligned)
        .byte 0                 ; +5 bytes (0: 256)
```

The talker sends the bytes from that address; every other node stores them at the same address.
Interrupts may run on the C64 meanwhile. The library uses the nodes' zero page `$10`-`$17`.

A coordinator node can pass a version of [versioned state](planning.md#versioned-state) on to the
others this way (`wf_slot` gives the slot's address; slots for windows are multiples of 256).

## Listening in on the gather

In a one-pass lockstep gather every node's block passes every other 1581 on the bus. With the
background library built with `IDLE_SNOOP = 1`, a 1581 node **records the other nodes' blocks** as
they go to the C64: every node knows every other node's results of the frame with no C64 time and
no extra transfer. See [background work](background.md#listening-in).

## Broadcast

[`wf_bcast`](c64-api.md#wf_bcast) sends bytes from C64 memory to every 1581 node at once. `wf_kernel`
and `wf_data` use the same receiver on 1581 clusters.
