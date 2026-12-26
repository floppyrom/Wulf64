# kickass: two programs for KickAssembler

`hello.asm` is [`examples/hello`](../hello/README.md) again, the same picture, in the [short
form](../../docs/short-form.md#the-same-for-kickassembler) for KickAssembler (5.25), with both sides in one
file. `rotozoom.asm` uses a [ready-made drive program](../../docs/ready-made.md) and has no code for the
drives. One command makes `hello.prg` and `hello.d64`:

```sh
java -jar KickAss.jar hello.asm -libdir ../../include/kickass -libdir ../../prebuilt
```

`prebuilt` has the framework and the ready-made drive programs as finished files; it comes with the
[release](https://github.com/floppyrom/Wulf64/releases). In a clone of the repository, `python3
tools/build.py prebuilt` and `python3 tools/ready.py prebuilt` make it (with 64tass).

Put the disk in drive 8, switch on drives 9 to 11 if you have them, then `LOAD"HELLO",8,1` and `RUN`. A
key ends it. To start a program of your own, copy one of the two.

`tests/short/run.py --kickass` and `tests/ready/run.py rotozoom --kickass` check the two in x64sc, every
byte.
