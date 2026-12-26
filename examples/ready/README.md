# ready: the ready-made drive programs at work

A C64 program for each of the [ready-made drive programs](../../docs/ready-made.md). There is no code for
the drives in here.

![Points in 3D, balls sorted by depth, a rotozoomer, the Mandelbrot set, a fountain of
particles](../../docs/images/ready-made.png)

| File | What you see |
| --- | --- |
| `points3d.s` | a double helix of 64 dots that turns |
| `balls3d.s` | eight balls at the corners of a cube, as sprites; the near ones cover the far ones |
| `rotozoom.s` | a floppy disk, turning and zooming over the whole screen |
| `fractal.s` | a flight into the Mandelbrot set and back |
| `particles.s` | a fountain; the joystick in port 2 moves it, fire makes it lighter |

```sh
python3 tools/easy.py examples/ready/rotozoom.s rotozoom       # build/rotozoom.prg, .d64, .d81
python3 tests/ready/run.py rotozoom                            # in x64sc, every byte checked
```

`dots.inc` draws the dots of `points3d.s` and `particles.s`. A key ends each program. The release has them
all ready to run.
