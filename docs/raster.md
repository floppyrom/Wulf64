# The raster chain

`tools/raster.py` generates a raster interrupt chain for programs that show double-buffered pictures
with raster splits while music plays several times per frame, and that may serve the cluster from
the music's ticks (`wf_poll`). It is not part of the resident part: you generate the 64tass source
and include it. One chain can serve PAL and NTSC C64s.

```python
import raster  # tools/raster.py

src = raster.chain(
    splits=[(50 + 8 * r, ('$d021',)) for r in range(25)],  # 25 splits, $d021 each
    ticks=8,  # 8 player calls a frame
    flip=251,  # the buffer flip line
    colram=True,  # colour RAM per row
    poll=True,  # wf_poll on each tick
    system='both',
    ntsc_skip=6,
)  # PAL and NTSC
open('build/chain.inc', 'w').write(src)
```

`chain(splits, ticks=8, flip=251, colram=False, pad=5, d011=$1B, poll=False, system='pal',
ntsc_skip=0)`:

| Argument | What |
| --- | --- |
| `splits` | a list of (raster line, registers): each split writes those registers |
| `ticks` | player calls per frame, evenly spaced |
| `flip` | the raster line where a requested buffer is shown |
| `colram` | with the 25 character rows' splits in order: each row's colour RAM value follows a row ahead of the beam on the frame of a flip, so a row never shows the other buffer's colours |
| `poll` | each tick calls `RC_POLL` (`wf_poll`) after the player, never nested |
| `system` | `'pal'` (312 lines), `'ntsc'` (263, and the old boards' 262) or `'both'` ([below](#pal-and-ntsc)) |
| `ntsc_skip` | on an NTSC C64 every so many-th tick leaves the player out: 6 plays a tune written for PAL's 50 frames a second at its own speed on NTSC's 60 |

The chain runs through the hardware IRQ vector (`$FFFE`), with `$01` = `$35` or `$34` and the CIA interrupts
off. The player runs with interrupts enabled, so the splits keep their lines. `tools/raster.py` explains the
rest.

## PAL and NTSC

With `system='both'` your program has one chain. `rc_init` looks which C64 it runs on (up to four
frames, by the raster lines) and on NTSC moves the ticks to that machine's lines, from a table of
the bytes that differ. It takes about 150 bytes more than a chain for one of them. The splits and
the flip keep their lines, because the picture is in the same place. `rc_ntsc` is 1 on an NTSC C64
from then on.

An event cannot lie past line 261 on NTSC. `chain()` raises `ValueError` if a split or the flip does.

## Using it

**You define** before including: `RC_PLAY` (the player's call, or an `rts`), `RC_VALS` (the value
table: two buffers of `RC_BUFLEN` bytes) and `RC_ZP` (3 bytes of zero page); with `poll=True` also
`RC_POLL`.

**The include gives**:

| Name | What |
| --- | --- |
| `rc_init` | starts the chain (call with interrupts disabled, then `cli`) |
| `rc_show` | A = the buffer (0, 1) to show from the next flip line; returns at once |
| `rc_frames` | frames since `rc_init` (word) |
| `rc_ticks` | player calls (word) |
| `rc_shown` | the buffer on screen |
| `rc_req` | `$80` while a show waits for the flip line |
| `rc_ntsc` | (`system='both'`) 1 on an NTSC C64, set by `rc_init` |

**The value table**, buffer *b* at `RC_VALS + b * RC_BUFLEN`: +0 `$D018`, then for split *k* its
registers' values at `RC_SPLITV + k * nregs + j`, and with `colram` each row's colour RAM value at
`RC_CRAM + r`.

