# Performance

Numbers to design with, measured in x64sc on PAL with every result byte checked. Real hardware has not
been measured yet ([testing](testing.md#real-drives)).

## The budget

- A PAL frame has 19,656 C64 cycles; with the screen on, about 1,000 go to badlines. An NTSC frame has
  17,095, 60 a second.
- The C64 can receive about 240 bytes per PAL frame if it does nothing else. More drives do not change
  that. Design around it.
- A 1541 runs at 1 MHz (about 20,000 cycles per PAL frame); the 1570, 1571 and 1581 at 2 MHz.

## What four drives buy

A frame costs the commands (about 3,000 C64 cycles), the computing of the slowest node and the transfer.
Three things decide what more drives gain:

1. **Balance**: a lockstep frame waits for its slowest node. With a cost that grows along the units,
   ranges left the slowest of four 1541s 72 percent over the average, interleaved runs 1 percent.
2. **Overlap**: free mode and streaming let drives compute while others send.
3. **Bytes**: once the bus is the limit, the result's format matters more than the drives. With light
   work (about 75 drive cycles a byte), a 40 x 25 screen took 155,000 cycles on one 1541 and 112,000 on
   four: the 78,000 cycles of transfer do not shrink.

## The transfer

C64 cycles per byte for a whole frame of 4 x 255 bytes, screen on:

| Cluster | Normal | Fast | Safe | Eor |
| --- | --- | --- | --- | --- |
| four 1581s | 85.1 | 82.1 | 103.3 | 72.4 |
| four 1571s | 87.6 | 84.5 | | |
| four 1541s, or 1541/1581/1571/1570 | 97.2 | | 115.2 | |

The loop alone takes 72, 69, 88 and about 59 cycles; [generated unrolled
loops](gather.md#generated-unrolled-loops) 50 to 64.

## What things cost

| On the C64 | Cycles |
| --- | --- |
| a lockstep frame on four 1581s with 4 / 64 / 128 / 256 bytes in all | 4,468 / 9,603 / 14,758 / 25,336 |
| `wf_frame` alone, 3 parameters | about 1,800 |
| placing a run (lockstep) | about 350 |
| a free mode run; starting free mode in a frame | about 2,000; about 6,000 |
| `wf_dest` with columns | about 2,000 |
| sending data to the drives (`wf_data`, `wf_kernel`) | about 370 a byte; on 1581s about 93, and 3,000 a call |
| `wf_install`, four 1581s | about 7 s; 1.7 s with `WFF_BOOT81` |

| On the drives | Cycles |
| --- | --- |
| `wfn_emit` | about 45 a byte on the 1541 family, 31 on a 1581, plus the `jsr`; `#wfk_put` 20 on a 1581 |
| the in-frame exchange | 130 a byte; 109 with the 2-bit variant |
| a peer window | about 11,400 C64 cycles for 256 bytes |
