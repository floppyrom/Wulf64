# @NAME@

A program that computes on the disk drives of a Commodore 64, built on
[Wulf64](https://github.com/floppyrom/Wulf64).

| File | What |
| --- | --- |
| `kernel.s` | the drive side: what every drive computes, a screen column per unit |
| `main.s` | the C64 side: starts the drives, asks for frames, shows them |
| `model.py` | the kernel's results in Python, the reference for the tests |
| `build.py` | builds everything into `build/`: a PRG and disk images |
| `test.py` | the kernel against the model, without an emulator |
| `run.py` | the program in x64sc, its screen against the model |

```sh
python3 build.py
python3 test.py             # after every change of kernel.s
python3 run.py              # needs Wulf64's emulator: . $WULF64/.tools/env.sh
python3 run.py --types 1541
```

To make it yours: decide what a unit is and what bytes it gives, write that in `model.py`, then in
`kernel.s` until `test.py` passes. Change the job in `main.s` when the number of units, their size
or their place changes. Wulf64's docs: `docs/short-form.md` explains the macros, `docs/which-call.md` says
what to add for more, `docs/kernels.md` has the rules for the drive side.
