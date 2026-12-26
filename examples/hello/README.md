# hello: the first Wulf64 program

Up to four drives draw an animated pattern into the C64's screen, one screen column per unit, and
the C64 only shows it. The complete walkthrough is [docs/getting-started.md](../../docs/getting-started.md).

![The hello example](../../docs/images/hello-shaded.gif)

```sh
. .tools/env.sh
python3 examples/hello/build.py                        # build/hello/hello.prg, hello.d64, hello.d81
python3 examples/hello/run.py                          # x64sc, four 1581s: checks every character
python3 examples/hello/run.py --types 1541,1571,1581   # any mix, one to four drives
```

On real drives: `hello.d64` (or `hello.d81` on a 1581) in drive 8, drives 9-11 on if you have them,
then `LOAD"HELLO",8,1` and `RUN`. A key ends it.

| File | What |
| --- | --- |
| `kernel.s` | the drive side: three sine waves added up per character, one column per unit |
| `hello.s` | the C64 side: the shades' character set, then detect, install, wake, kernel, job, frames, uninstall |
| `build.py`, `model.py` | the build; the kernel's result in Python |
| `test_kernel.py`, `run.py` | the kernel without an emulator; the program in x64sc |

Ideas to try: other colours (`colours` in `hello.s`), another formula (in `kernel.s` and `model.py`), a
parameter byte that the C64 changes with the joystick, or a second screen and `wf_dest`.
