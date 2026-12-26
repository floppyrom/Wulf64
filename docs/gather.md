# Gather performance

The **gather** is the transfer of results from the drives into C64 memory. It is the one thing more
drives cannot speed up (about 240 bytes per PAL frame at most), so it is where a demanding program
spends its effort.

## How the gather works

Wulf64's gather is the 2bit+ATN transfer of Krill's Loader: the C64 toggles ATN, and on every edge
the sending drive puts two bits on CLK and DATA. Four edges make a byte. The C64 sets the pace, so
an interrupt on the C64 simply pauses the transfer; nothing is lost.

In lockstep the nodes send in turn, block by block. 1541-family nodes that are not sending must
follow ATN within a few cycles (so they do not compute meanwhile); 1581s stay off the bus and keep
working. [Performance](performance.md#the-transfer) has the measured speeds.

## Choosing the timing

`wf_wake` picks the fastest loop that is safe for the drives installed; the choices are in [the C64
API](c64-api.md#wf_wake). You ask for two of them yourself, with `wf_timing`: the eor loop below, and
`WF_T_SAFE` for long or poor cables, which reads every bit 4 cycles later and uses slower command
timing.

## The eor loop

`WF_T_EOR` (feature `eor`, 1581 nodes only) builds each byte from four `$DD00` samples, each shifted
two places and xored into the last, so there is no masking per bit pair: about 59 C64 cycles per
byte in the loop, against 69 for the fast loop. Edges come 12 cycles apart and each read 8 cycles
after its edge; the 1581's send loop answers within 6.5.

It applies to jobs with a **cached plan**: one block per node, `WF_LINEAR`, no measured times. Every
other gather falls back to the fast loop.

**Its rule**: the other bits of `$DD00` (the VIC bank and the RS-232 output) add a constant to
every sample, which the loop removes with one `eor`. The resident part reads `$DD00` at the start of
every block. An interrupt that changes those bits *during* a block (a VIC bank split, say)
corrupts the block. A program with such an interrupt keeps `WF_T_FAST`, or uses `WF_JF_ATOMIC` so
interrupts come only between blocks. That is why `WF_T_AUTO` never picks the eor loop.

## The bus key

The eor loop ends every byte with an `eor` of the bank's constant. With the **bus key** your 1581
kernels remove it for the C64: they xor every byte of their blocks with `wfn_bkey` before emitting
it, and the C64 takes a copy of the loop without the `eor` (2 cycles a byte less).

1. Set `wf_bkey` (resident + 144) to any value but 0 before `wf_job`.
2. `wf_job` writes the constant for the VIC bank in use to every 1581 node's `wfn_bkey` when the
   job takes the eor loop on a cluster of 1581s, else 0. `wf_bkeyv` holds what it sent.
3. Your kernel xors every byte with `wfn_bkey` (a no-op when it is 0).

The bytes stay right after a bank change. Kernels that do not xor must not have `wf_bkey` set.

## Your own receive loop

`wf_xloop` (word at resident + 140): with `WF_T_EOR`, your own loop for every block of the gather
(0, the default: the framework's eor loop). A loop with fixed destinations can be unrolled with
absolute stores and save the indexing.

The resident part sets `wf_xdest` to the block's destination low byte minus `$37` and jumps to your
loop as to its own (`src/c64/xeor.s`): A holds the first sample, edge 1 has been given, X and Y hold
the two ATN states (`$3F`, `$37`). Your loop takes the whole block, keeps the edges 12 cycles apart
and every read at least 8 cycles after its edge, and ends as the eor loop does:
`lda $dd00`, `sty $dd02`, `rts`. With `WF_JF_VARLEN` the resident receives the length itself and
your loop gets the *n* bytes after it, *n* in `wf_xlen`.

You rarely need to write one: `include/wfxloop.inc` generates them.

## Generated unrolled loops

`include/wfxloop.inc` writes one unrolled receive routine per block at run time: every byte through
absolute stores, 52 C64 cycles a byte (50 with the bus key) against the eor loop's 61 including
its overhead.

```asm
XL_N    = 4                     ; blocks (one routine each), in the order of the plan
XL_DEST = [buf0, buf1, buf2, buf3]      ; their destinations (the length byte's with XL_VARLEN)
XL_MAX  = [64, 64, 64, 64]      ; their most bytes
XL_VARLEN = 0
XL_REG  = [$c000]               ; memory to write the routines to, and its end
XL_REGE = [$cc00]
XL_TAB  = $cc00                 ; 512 bytes a block, page aligned: the routines' places by byte
XL_ZP   = $fb                   ; two bytes of zero page for xl_make
XL_NOP  = 1                     ; 1 on 1581s when interrupts can come inside a block
        .include "wfxloop.inc"
        ...
        jsr wf_job              ; first the job
        jsr xl_make             ; then, with the VIC bank the gather will have: C = 1 if it fails
        bcs no_xloop
        lda #<xl_ent
        sta wf_xloop
        lda #>xl_ent
        sta wf_xloop + 1
```

Each routine takes (36 + 2 `XL_NOP`) bytes per byte plus 13 per block, chained across regions by
`jmp`. A region too small for a byte's code and a `jmp` stays unused. Call `xl_make` again after
changing the VIC bank. A block shorter than its routine gets a `jmp` to the end put in for the call
and taken out after (about 60 cycles).

**Two kinds.** `xl_make` writes the kind `wf_xtype` names: with `WF_T_EOR` the eor kind (above);
with `WF_T_FAST` on a 2 MHz cluster (1570, 1571, 1581) the fast kind, the fast loop unrolled: 46
bytes of code a byte, 64 C64 cycles a byte against 69, 63 with `XL_ATNZP` = the resident's `WF_ZP`.
Normal and safe timing, or any 1541 in the cluster: `xl_make` returns C = 1 and the gather fills
the job's places as usual.

Options (64tass constants before the include, all optional):

| Option | What |
| --- | --- |
| `XL_RIGHT = 1` | (with `XL_VARLEN`) a block's *n* bytes end at its place + its most bytes, and the call enters the routine at byte `XL_MAX` - *n*: nothing is put in or taken out (about 60 cycles a block less). Read the bytes from there |
| `XL_TW` | the width of the place tables (default 256); at least the most bytes + 1 of every block. `XL_TAB` then needs 2 `XL_TW` bytes a block and no page alignment |
| `XL_FAST = 0` | the eor kind only, about 90 bytes less |
| `XL_MAKESEC = 1` | `xl_make` and what only it uses go to the section `xl_makesec`, which you place with `.dsection xl_makesec` in memory you need only until `xl_make` returns |
| `XL_MAP = 1` | every byte to a place of its own: byte *i* of block *u* to `XL_MAPB[u]` + the *i*-th byte of the table at `XL_MAPT[u]` (offsets 0-255), at the same cost a byte: sprite data in any order, say |
| `XL_ATNZP` | the resident's `WF_ZP`: the fast kind reads `$37` from zero page (1 cycle a byte less) |
| `XL_LAZY = 1` | (with `XL_VARLEN`, eor kind) a shorter block's `jmp` stays in until the length changes: about 200 cycles a call less when lengths repeat |
| `XL_HOOK = 1` | `xl_make` calls `wf_bghook` every byte (feature `hook`): keep a screen going while it works |

Use `XL_NOP = 1` whenever interrupts can come inside a block: without it a bit pair can then come in
late now and then.

## Gates

**`wf_gate`** (word at resident + 124): a routine `wf_service` calls before each block of a lockstep
gather, with A = the block's length and interrupts on. The block starts when it returns. The
default returns at once.

The sender of a block waits through every pause *inside* its block, so start blocks where the C64
can run them at full speed: not under a sprite multiplexer, say. With [background
work](background.md) a wait *before* a block costs the nodes nothing.

**`wf_gwait`** (resident + 137) is a ready-made gate: a block starts only at a raster line inside
one of two windows, `wf_gwin` (four words: first and last line of each, 0-311; first > last means
none; default 0-311 and none), and, when `wf_gtimer` is not 0, only while CIA 1's timer A (its high
byte) is at least `wf_gtimer`'s, so that its next underflow (a music interrupt, say) is at least
that far away. Set the windows to your quiet lines less one block's lines.

```asm
        lda #<wf_gwait
        sta wf_gate
        lda #>wf_gwait
        sta wf_gate + 1
```

## Smaller blocks and byte limits

- **`wf_blkmax`** (resident + 126, default 255, set before `wf_job`): the largest block in bytes
  (whole units, at least one). Smaller blocks fit between your interrupts, at the price of more
  passes once a node has more blocks than queue pages.
- **`wf_rxlimit`** (resident + 65): the most bytes one `wf_service` call receives
  ([the C64 API](c64-api.md#wf_service)). Not used with variable-length blocks or free mode.

## Interrupts during the gather

- Interrupts may run at any time: the C64 sets the pace, so a pause only slows the transfer. But the
  sending drive waits through the pause, and in lockstep so does the whole cluster.
- With `WF_JF_ATOMIC` each block is received with interrupts off; they run between blocks. A block
  of *n* bytes holds them up to about 60 *n* cycles (eor loop) or 75 *n*.
- The `$DD00` rules in [the C64 API](c64-api.md#conventions), and the eor loop's rule above.
