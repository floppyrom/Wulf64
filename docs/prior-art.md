# Prior art

Wulf64 is built on what the C64 scene learned about the serial bus in forty years of fast loaders.
This page says what it took from them.

## Krill's Loader

[Krill's Loader](https://csdb.dk/release/?id=226124) (Gunnar Ruthenberg) is the foundation:

- **The 2bit+ATN transfer**: the C64 toggles ATN and the sending drive answers each edge with two
  bits on CLK and DATA. Wulf64's gather is this transfer; its normal receive loop is Krill's
  `RECEIVE`, transcribed into `src/c64/xfer.s`.
- **`sendbyte` / `getbyte`**: the one-bit-per-strobe command transfer, used for every command.
- **Following ATN on a 1541** with an indirect `jmp ($1800)` dispatch, so a drive that is not
  sending keeps its acknowledge in step within 10 cycles: the 1541 family's core follows the gather
  this way.
- **Drive detection** by the DOS ROM's signatures read with M-R (`src/c64/setup.s`).
- **Coexistence**: Wulf64's nodes park the way Krill's install parks other drives, so Krill's Loader
  can share the bus with them (`tests/coexist`).

## Spindle, Sparkle, BitFire, BoozeLoader

From Spindle 3.1 (lft), Sparkle 3.4 (Sparta), BitFire 1.2 (Bitbreaker) and BoozeLoader 1.0 (HCL),
which all receive at 72 C64 cycles a byte, as Krill's does:

- **Timing chosen at install** (Spindle, BitFire): `wf_wake` patches the receive loop once, to one of
  several loops (`wf_timing`), instead of testing on every byte.
- **A fast loop that ends a byte with one branch**, as BitFire and BoozeLoader end theirs: Krill's
  loop turned around, 69 cycles a byte on clusters of 2 MHz drives.
- **A safe timing** (BitFire's notes: a long unshielded cable broke its 72-cycle transfer and a
  slower timing fixed it): four daisy-chained drives make a long bus, so `WF_T_SAFE` reads every bit
  4 cycles later (88 a byte).
- **BitFire's swap table** in the 1541 family's `wfn_emit`: the encoding for the send loop in 17
  drive cycles for every byte (19.5 on average before), its table squeezed into 5 bytes between
  other code.
- **One 16-byte send table** on the 1581 instead of two of 256 bytes (Krill's encoding works per
  nibble), which frees 512 bytes for kernels (`WFK_TAB`).

## Beyond loaders

A loader moves one drive's bytes to the C64; a cluster needs more. Wulf64 added:
the eor-chain receive loop (four samples per byte, each
shifted and xored into the last, no masking: about 59 cycles a byte on 1581s), the broadcast to all
nodes at once, free mode's marker and addressed headers, background work cut off by an ATN pulse,
the in-frame exchange that keeps DATA low while the drives talk on CLK, and the timed peer windows
that let drives talk to each other ([the protocol](protocol.md)).
