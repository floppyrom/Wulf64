# fractal: free mode against lockstep

The Mandelbrot set, 40 x 25 characters, one screen row per unit, with an iteration limit that grows
each frame. Rows cost very different amounts (a middle row about 238,000 drive cycles at the
highest limit, a top row 32,000), and no one knows which before computing them: the case
[free mode](../../docs/free-mode.md) is for. The same program builds with three ways of sharing the
rows out, and `wf_stats` times every frame of each.

![The fractal example: the iteration limit grows each frame](../../docs/images/fractal-shaded.gif)

```sh
. .tools/env.sh
python3 examples/fractal/build.py [--mode 0|1|2]       # build/fractal/fractal.prg, .d64, .d81
python3 examples/fractal/test_kernel.py --costs        # the kernel in py65 against the model
python3 examples/fractal/run.py                        # x64sc, four 1581s, free mode: every character
python3 examples/fractal/run.py --compare --types 1541,1571,1581,1570
```

`--mode`: 0 free mode (`WF_FREE`, the default), 1 lockstep with ranges (each node one range of
rows, sized by its speed), 2 lockstep interleaved with chunk 1 (row r to node r mod nodes).

## Measured

x64sc, 32 frames (limits 4 to 35), the C64 cycles of all frames from `wf_stats`, every character of
the last frame checked in each run (`run.py --compare`):

| Cluster | Free mode | Lockstep, ranges | Lockstep, interleaved |
| --- | ---: | ---: | ---: |
| four 1581s | 10,186,322 | 14,601,085 (1.43 x) | 10,783,238 (1.06 x) |
| 1541, 1571, 1581, 1570 | 15,916,555 | 16,935,907 (1.06 x) | 13,196,139 (0.83 x) |

With ranges the node with the middle rows sets the pace. On 1581s free mode wins. With a 1541 in the
cluster its transfers are slower, and interleaving wins here because the cost changes smoothly from row to
row ([when to use which](../../docs/free-mode.md#when-to-use-it)).

## The arithmetic

Integers with 5 bits after the point; squares come from a table, and 2xy is (x + y)² - x² - y², so the
kernel needs no multiplication and fits the 1541. `model.py` does the same arithmetic in Python. For a
fractal with a zoom, see the [ready-made one](../../docs/ready-made.md#fractal).

| File | What |
| --- | --- |
| `kernel.s` | the drive side: one row of 40 points per unit |
| `fractal.s` | the C64 side: the job in three modes, each frame's time from `wf_stats`; with `CHAIN = 1` the second part of `examples/chain` |
| `build.py`, `model.py` | the build; the kernel's result in Python |
| `test_kernel.py`, `run.py` | the kernel without an emulator; the program in x64sc |
