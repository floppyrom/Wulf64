# chain: two parts on four 1581s

A demo is a chain of parts. This example is the smallest such chain: part 1 draws hello's pattern
on four 1581s, then hands over to part 2 (the [fractal](../fractal/README.md)) without a single
drive going back to its DOS:

1. `wf_park`: drives 9-11 wait in the boot receiver, invisible on the bus; drive 8 gets the
   framework's loader (`src/drive/ldr81.s`) instead of a reset.
2. The exit (copied above `$C800` with the loader's C64 side at `$CA00`) calls `ld_lunp`: part 2,
   packed with TSCrunch, comes from raw sectors on track 61 and is unpacked while it loads. Then
   `ld_park` puts drive 8 in the boot receiver too, and `WF_PARKMARK8` goes to `WF_PARKFLAG`.
3. Part 2 runs `wf_detect`, `#wf_adopt` (all four drives, parked) and `wf_install`, which sends the
   core to all four receivers at once (its setup part is built with `WFF_BOOT81 = 1`).

```sh
. .tools/env.sh
python3 examples/chain/build.py                 # build/chain/chain.d81 (needs TSCrunch: tools/setup.sh)
python3 examples/chain/run.py                   # x64sc, four 1581s: both parts and the switch
python3 examples/chain/run.py --disk            # part 1 loaded through the DOS, as on real drives
```

On real drives (four 1581s at devices 8-11): `chain.d81` in drive 8, `LOAD"CHAIN",8,1` and `RUN`.
Part 1 runs 100 frames (`--frames`), part 2 until a key (`--frames2`).

Measured in x64sc (`run.py`, both ways): the switch, from `wf_park` to part 2's installed cluster,
takes **3.1 seconds** with 12,292 packed bytes (36,451 unpacked); part 2's last frame is checked
character for character against the fractal's model.

Things to know:

- **Only 1581s.** The loader is the 1581's; on the 1541 family use Krill's Loader between parts
  ([loading and parking](../../docs/loader.md#krills-loader)).
- **Raw sectors are outside the DOS.** `build.py` writes part 2 from track 61 on and marks those
  sectors used in the BAM, so files saved to the disk go elsewhere.
- **Where the exit lives.** Everything from `$0801` up may be overwritten while part 2 loads (its
  packed bytes go to `$6660`-`$9663`, over part 1's framework), so the exit and the loader's C64
  side sit above `$C800`, where part 2 does not load.
- **`WFF_BOOT81 = 1` in the next part.** Without it `wf_install` counts the parked drives but sends
  them nothing ([parking](../../docs/loader.md#parking)).

| File | What |
| --- | --- |
| `part1.s` | part 1: hello's kernel and job, then the exit (copy, `wf_park`, `ld_lunp`, `ld_park`, jump) |
| `build.py` | both parts, the loader (C64 and drive side), TSCrunch, `chain.d81` |
| `run.py` | runs the chain in x64sc and checks both parts and the switch's time |

Part 2 is `examples/fractal/fractal.s` built with `CHAIN = 1`: the only difference is `#wf_adopt`
after `wf_detect` (and a time stamp for the test).
