# The protocol

How the C64 and the drives talk. You do not need this page to use Wulf64; read it to understand the
costs, to debug, or to work on the framework itself. The sources carry the detail: `src/c64/xfer.s`
(the C64's transfers), `src/drive/core1541.s` and `core1581.s` (the cores), `src/drive/free.inc` (free
mode), `src/drive/stream81.s` (streaming), `src/drive/disk81.s` (disk streams), `tools/xchggen.py` and
`tools/peergen.py` (drive to drive).

## The serial bus

Three open-collector lines connect the C64 and the drives: **ATN**, **CLK** and **DATA**. Any device
can pull a line low; it reads high only when nobody pulls. Only the C64 drives ATN. On the C64 the
lines are CIA 2 port A (`$DD00`, outputs inverted, through the data direction register `$DD02`).

Every drive acknowledges ATN in hardware: on the 1541 family the acknowledge pulls DATA whenever
the drive's ATNA output differs from ATN; a 1581 pulls DATA only while its acknowledge is enabled
and ATN is asserted. This is why 1541-family drives that are not sending must *follow* ATN (keep
ATNA equal to it) during a transfer, and why a 1581 can stay invisible and keep computing.

**Rule**: outside peer windows and the in-frame exchange, every change a drive makes to the bus
answers an edge of the C64's. That makes the transfers immune to C64 interrupts: the C64 sets the
pace, and a pause only stretches it.

## Every transfer at a glance

| Transfer | Direction | Bits per edge | Drives | C64 cycles a byte |
| --- | --- | --- | --- | --- |
| command bytes (Krill's `getbyte`) | C64 to all nodes | 1 per strobe | all | about 370 (fewer on 2 MHz clusters) |
| frame block, SAFE pairs | C64 to all nodes | 2 per pair of ATN edges | any cluster with a 1541 family drive | |
| frame block, `WFP_FRAMEF` | C64 to all nodes | 2 per ATN edge | 1581 clusters | |
| broadcast (`wf_bcast`, kernel and data uploads) | C64 to all nodes | 2 per ATN edge | 1581 clusters | about 93 |
| **the gather**, normal / fast / safe loop | a node to the C64 | **2 per ATN edge** (Krill's 2bit+ATN) | **all**: 1541-family nodes that are not sending follow ATN | 72 / 69 / 88 |
| the gather, eor loop | a node to the C64 | 2 per ATN edge | 1581 nodes | about 59 |
| free mode, to the nodes | C64 to one node | 2 per ATN edge; SAFE pairs with a 1541 family drive | all | about 150; 230 |
| free mode, from a node | a node to the C64 | 2 per ATN edge; SAFE pairs with a 1541 family drive | all | about 80; 240 |
| streaming | both | 2 per ATN edge | 1581 clusters | |
| in-frame exchange | drive to drive | 1 per window (CLK) | all, any mix | 130 drive cycles a byte |
| in-frame exchange, 2-bit | drive to drive | 2 per window (CLK and DATA) | 1581 clusters | 109 drive cycles a byte |
| peer window | drive to drive | 2 per window | 1581s | about 11,400 C64 cycles per 256 bytes |
| the loader | drive 8 to the C64 | 2 per ATN edge, eor loop | 1581 at device 8 | 64 |

Some variants are for 1581s only: a 1581 can switch its ATN acknowledge off and ignore the bus, and its
CIA latches ATN edges. A 1541-family drive must keep its acknowledge in step with ATN all the time, and
cannot follow the eor loop's 12-cycle edges.

## Starting the cluster

1. `wf_install` writes each drive's core with the DOS's M-W and starts it with M-E (or, on a 1581
   bus with `WFF_BOOT81`, a 160-byte receiver per drive and then the core to all of them at once).
2. A started core follows ATN invisibly while the C64 still talks to the other drives' DOS.
3. The C64 takes the bus over: ATN asserted, CLK and DATA released for long enough that every core
   sees it. Every node goes to its command loop.

## Commands

A node listens with Krill's `getbyte`: ATN stays asserted, one bit per strobe, CLK carries the bit.
Before every command the C64 waits until every node listens (DATA released: `x_ready`). Command
bytes cost about 370 C64 cycles each on a cluster with a 1541; on clusters of 2 MHz drives the
C64 uses faster timing (26-27 cycles a bit) and shorter waits.

| Command | Code | What follows |
| --- | --- | --- |
| `WFP_UPLOAD` | 1 | a node mask (bit *n*: device 8 + *n*), the address, the length, the bytes |
| `WFP_CALL` | 2 | an address: the node calls it (and the code may read more bytes) |
| `WFP_INIT` | 3 | the compute signal, then every node runs `k_init` |
| `WFP_FRAME` | 4 | the frame number and parameters as SAFE pairs, then the compute signal |
| `WFP_EXIT` | 5 | the nodes reset into their DOS once the C64 releases ATN |
| `WFP_FRAMEF` | 6 | (1581 clusters) `WFP_FRAME` at 2 bits per ATN edge, decoded as it arrives |

**SAFE pairs** (frames on mixed clusters): each pair releases ATN, then asserts it with DATA and CLK
carrying the next two bits; receivers sample only while ATN is asserted.

**Jobs** reach the nodes as code: `wf_job` uploads the job code into each node's scratch page
(`WFP_SCRATCH`, `$0300`) and calls it with the job's record (bytes per unit, layout, the per-node
records `WFP_R_*`, the plan of blocks).

**Broadcast** (1581 clusters): `wf_bcast`, `wf_data` and `wf_kernel` call the 1581 core's broadcast
receiver (`WFP_BCAST81`), then send 2 bits per ATN edge with no handshake per byte (16 C64 cycles
between edges, 32 after a byte's last): about 93 C64 cycles per byte.

## A lockstep frame

1. **Frame**: the C64 sends `WFP_FRAME` (or `WFP_FRAMEF`) with the frame number and parameters.
2. **Compute signal**: the C64 pulses CLK. A node pulls DATA (busy) only after it has seen the
   pulse, then computes. DATA released means every node is done (or has filled its queue).
3. **Gather**: for each block of the plan, in order, the C64 gives the **go edge** (ATN released);
   the sender answers every following ATN edge with two bits on CLK and DATA, four edges a byte,
   and a final edge ends the block. The C64 reads each pair a fixed number of cycles after its edge
   (the receive loop: 59 to 88 cycles a byte). A node knows its turn from the plan: it counts the
   blocks before its own.
4. **Passes**: a node whose share needs more blocks than its queue holds sends in passes; between
   passes the C64 gives the compute signal again.

**Who follows**: 1541-family nodes that are not sending follow ATN in a tight loop (Krill's
`jmp ($1800)` dispatch: within 10 cycles of an edge), counting the edges. 1581s that are not sending
disable their acknowledge and count the edges by interrupt or poll, or compute on (background work).

**The marker**: when some node sends no block in a one-pass frame, the C64 ends the gather with a
pattern no block makes (CLK changing while ATN stays released), so that node need not count
([background work](background.md#the-marker)).

## Timing margins (measured in x64sc)

| What | Margin |
| --- | --- |
| a 1541 following ATN | answers within 10 cycles of an edge; Krill's dispatch has a 2-cycle margin |
| a 1571 follower, fast loop | may answer up to 7 C64 cycles late before bytes go wrong (6 with the normal loop) |
| the eor loop | edges 12 cycles apart, each read 8 cycles after its edge; the 1581 answers within 6.5 |
| a 1541's park code | 2 cycles late still passes, 4 fails (`tests/coexist`'s negative control) |
