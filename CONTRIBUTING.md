# Contributing

Thank you for helping. **Reports from real drives** are the most valuable contribution right now:
[docs/testing.md](docs/testing.md#real-drives) says how, and there is an issue template for them.

## Setup

```sh
sh tools/setup.sh                 # once: x64sc, cc1541 and TSCrunch into .tools/ (a few minutes)
. .tools/env.sh                   # in every shell
python3 tests/run_all.py          # every check that needs no emulator
```

## Rules

Wulf64 is small enough that every change can be checked byte for byte; please keep it that way.

- **Tests first.** A change to code that runs on the C64 or the drives comes with a test that runs it in
  x64sc and checks every result byte against a Python model (`tests/<feature>/run.py`). Add a deliberate
  fault that the test must catch, where you can.
- **Run the suites your change touches** in x64sc (`tests/run_all.py --x64sc --only api,stream`), and all of
  them, on PAL and with `--ntsc`, before a change to the resident part or a core is done.
- **The offsets in `include/wulf64.inc` never move.** New entries go at the end. Run
  `python3 tools/gen_api.py` after changing an include file.
- **New optional code stays optional.** A build without a new feature must be byte-identical to the build
  before it.
- **Docs stay true.** Change the page that states a behaviour, a cost or a limit when you change it.
  `python3 tools/check_docs.py` checks the links and assembles every snippet.
- **Say what was measured where**: "x64sc-validated", or the machine and the drives.
- **Style**: `ruff check .` and `ruff format --check .` for Python. Assembly: code from column 8, comments
  from column 32, 100 columns; comments say why, not what.
- One topic per commit, with what changed and how it was tested.

## Where things are

| Path | What |
| --- | --- |
| `include/` | what programs and kernels include; `wulf64.inc` is the API, `wfkernel.inc` the drive side |
| `src/c64/` | `setup.s` (detection, install), `resident.s` (jobs, frames), `xfer.s` and `xeor.s` (the bus) |
| `src/drive/` | the cores (`core1541.s`, `core1581.s`), free mode, streaming, the loader, the libraries |
| `kernels/` | the ready-made drive programs, and their arithmetic in Python |
| `tools/`, `tests/` | [the tools](docs/tools.md); one test directory per feature |
