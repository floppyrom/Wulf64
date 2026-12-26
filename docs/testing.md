# Testing

Every feature of Wulf64 has a test that runs the real code in the VICE emulator with true drive emulation
and checks every result byte.

## The emulator

You need x64sc from [VICE](https://vice-emu.sourceforge.io) 3.11 or later; `tools/setup.sh` builds one
without a window for the tests. Since 3.11 VICE runs the drives in step, as real ones run. Older versions
run each drive ahead on its own, and drive to drive transfers fail there.

In your own VICE leave the drives' *Idle method* on *None*, its default: in 3.11 a 1581 does not load with
*Trap idle*, and drive to drive transfers can hang with *Frame idle*.

## Running the tests

```sh
python3 tests/run_all.py                  # what needs no emulator, about two minutes
. .tools/env.sh
python3 tests/run_all.py --x64sc          # that, then every suite in x64sc (about 20 minutes)
python3 tests/run_all.py --x64sc --ntsc   # the x64sc suites on an NTSC C64
python3 tests/run_all.py --x64sc --only disk,loader   # only the suites whose command contains these
python3 tests/run_all.py --list           # what there is
```

Each suite's output is in `build/test-logs`, and the top of each script says what it checks and what options
it has. The checks without an emulator run on GitHub at every push. The tests wait in real time, so a busy
machine can make one time out: use `--jobs 2`, more only with cores to spare.

## Testing your own program

[`tools/new_project.py`](tools.md#new_projectpy) makes a program with all of this in place:

1. **A Python model** of your kernel's results: the exact bytes for any unit and frame.
   [`kernelsim.py`](tools.md#kernelsimpy) compares the kernel with it, without an emulator.
2. **A `run.py`** that starts the program in x64sc and compares the results with the model, frame by frame.
   Run it on `1541` (the slowest), `1581`, four of each, and a mix.

## Real drives

Nothing here has run on real drives yet, and your report would help a lot. This makes the test disks:

```sh
python3 tools/hwkit.py                     # build/hwkit: drvtest.d81 and drvtest-N.d64
```

Each program on them finds the drives itself, checks every byte that comes back and shows `PASS` with a
green border or `FAIL` with a red one.

1. Write the image for drive 8: the `.d81` for a 1581, the `.d64` images for the 1541 family.
2. Connect the drives with their device numbers set (8 to 11; gaps are fine). Power-cycle them so
   that no fast loader is left in their RAM.
3. `LOAD"$",8` and `LIST` to see the programs, then for example `LOAD"LOCKSTEP",8,1` and `RUN`.
4. Write down the result, the numbers on the screen, the drives, and whether the C64 is PAL or NTSC.
5. Power-cycle the drives between programs: a failed one can leave a drive running our code.
6. Repeat with other drive sets, if you have them: one 1541 (the slowest timing), one 1581, four
   1541s, a 1571 or 1570 beside a 1581, every type at once.

If a program hangs, note what each drive's light does. With long cables, `WF_T_SAFE` may help.
`python3 tools/diagnose.py` makes one more disk, which tries every transfer speed on your drives.

Please open an issue with the "Real hardware report" template.
