# screens: double buffering, music and timing

The step after [hello](../hello/README.md). The drives fill one screen while the C64 shows the
other, a raster interrupt plays a small tune and flips to the new screen below the picture, and the
bottom row shows where each frame's time went, from `wf_stats`.

![The screens example: the drives fill the hidden screen, wf_stats on the bottom row](../../docs/images/screens-shaded.gif)

```sh
. .tools/env.sh
python3 examples/screens/build.py                     # build/screens/screens.prg, .d64, .d81
python3 examples/screens/test_kernel.py               # the kernel in py65 against the model
python3 examples/screens/run.py                       # x64sc, four 1581s: every character, the tune, the stats
python3 examples/screens/run.py --types 1541,1571,1581,1570
```

On real drives: `LOAD"SCREENS",8,1` and `RUN`; a key ends it.

What it shows:

- **`wf_dest` between frames.** Frame f goes into screen f & 1 (`$0400` or `$0C00`); the interrupt
  sets `$D018` only once the frame is complete, at raster line 250, so nothing is ever drawn into
  the screen on view.
- **Parameter bytes.** Two per frame: a sway the C64 computes from a sine table, and a scroll. The
  kernel reads them from `wfn_param`.
- **Interrupts during transfers.** The tune's interrupt runs all the time; it never touches `$DD00`
  ([the rules](../../docs/c64-api.md#conventions)).
- **`wf_stats`** (build feature `stats`). Row 24 reads `FRAME ffffff READY rrrrrr WAITS ww` in hex:
  C64 cycles from `wf_frame` to the last byte, when the drives were ready, and how many
  `wf_service` calls found them busy. See [profiling](../../docs/c64-api.md#wf_stats).

Measured in x64sc (30 frames, the last frame's numbers):

| Drives | Cycles a frame | Ready at | Waits |
| --- | --- | --- | --- |
| four 1581s | 104 417 | 15 885 | 28 |
| 1541, 1571, 1581, 1570 | 117 108 | 111 085 | 41 |
| one 1541 | 224 372 | 201 090 | 267 |

On four 1581s the drives are done early and the transfer sets the pace; with a 1541 in the cluster the
computing does.

| File | What |
| --- | --- |
| `kernel.s` | the drive side: one column of 24 rows per unit, three sines and a ramp of shades |
| `screens.s` | the C64 side: two screens, the interrupt, the tune, the stats row |
| `build.py`, `model.py` | the build; the kernel's result in Python |
| `test_kernel.py`, `run.py` | the kernel without an emulator; the program in x64sc |
