# short: hello in the short form

[`examples/hello`](../hello/README.md) again, the same picture, written with the macros of the [short
form](../../docs/short-form.md). It needs only 64tass and Python to build:

```sh
python3 tools/easy.py examples/short/hello.s examples/short/kernel.s
```

That writes `hello.prg`, `hello.d64` and `hello.d81` into `examples/short/build/`. Put the disk in drive
8, switch on drives 9 to 11 if you have them, then `LOAD"HELLO",8,1` and `RUN`. A key ends it.

| File | What |
| --- | --- |
| `hello.s` | the C64 side: 16 lines, and the colours and characters of the picture |
| `kernel.s` | the drive side: one screen column |

`tests/short/offline.py` checks the kernel without an emulator, `tests/short/run.py` the program in x64sc.
