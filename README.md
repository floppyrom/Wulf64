<p align="center"><img src="docs/images/wulf64-logo.png" alt="The Wulf64 logo: a wolf's head" width="200"></p>

# Wulf64 - Work Unloading to Legacy Floppies

*Can you imagine a Beowulf cluster of these?*

**Wulf64 turns the disk drives on a Commodore 64's serial bus into coprocessors.**

> **Status: 0.9.0, x64sc-validated.** Everything here is tested in VICE's x64sc with true drive
> emulation; nothing has been run on real drives yet. Reports from real hardware are very welcome
> ([testing](docs/testing.md#real-drives)).

A 1541, 1571 or 1581 is a complete computer: a 6502 CPU, 2 to 8 KB of RAM and a serial link to
the C64. Wulf64 uploads your code into up to four drives (devices 8 to 11), splits the work between
them, and brings the results back into C64 memory, while the C64 keeps running its own code,
music and raster effects.

It stands on forty years of fast loaders, above all on [Krill's Loader](https://csdb.dk/release/?id=226124):
the transfer is Krill's 2bit+ATN ([what Wulf64 took from whom](docs/prior-art.md)).

```
     C64                                        drives 8-11
+----------------------+                  +-----------------------+
| your program         |   serial bus     | your kernel (6502)    |
|  wf_job, wf_frame,   | <--------------> |  k_init, k_begin,     |
|  wf_service ...      |  results back,   |  k_frame -> wfn_emit  |
+----------------------+  commands out    +-----------------------+
| Wulf64 resident part |                  | Wulf64 node core      |
+----------------------+                  +-----------------------+
```

- **Any mix of drives**: one to four of 1541, 1541-II, 1570, 1571 and 1581, at devices 8-11. Work is
  shared by each drive's speed.
- **You write the kernel**; Wulf64 finds the drives, uploads the code, splits the work into units,
  transfers the results and puts every byte in place.
- **The C64 stays free**: calls return at once, results arrive in slices from your main loop or an
  interrupt, and interrupts stay on throughout, so music keeps playing.
- **The bus is the limit**: a result byte costs 59 to 88 C64 cycles depending on the drives, about 240
  bytes per PAL frame at most, however many drives there are. Effects that compute a lot for each byte
  gain the most ([is my idea a good one?](docs/patterns.md#is-my-idea-a-good-one)).
- **More on 1581s**: they talk to each other drive to drive, work in the background while they wait,
  overlap frames, and stream data from their own disks.
- **Between parts**: a loader for a 1581 that needs no DOS, while the other drives wait parked for the
  next part ([loading and parking](docs/loader.md)).

Every feature has a test that runs in VICE's x64sc and checks every result byte.

## What you need

- A C64 (PAL or NTSC) or x64sc from [VICE](https://vice-emu.sourceforge.io) 3.11 or later, whose
  drives run in step with each other, as real ones do ([why](docs/testing.md#the-emulator)). Drives
  without a 6502 (SD2IEC and similar) are detected and left out.
- To build: [64tass](https://sourceforge.net/projects/tass64/) and Python 3.10+, or KickAssembler alone
  with the release. ca65 and [other assemblers](docs/c64-api.md#using-another-assembler) work too.

## Quick start

With 64tass and Python:

```sh
python3 tools/easy.py examples/short/hello.s examples/short/kernel.s
```

With [KickAssembler](https://theweb.dk/KickAssembler/) and the
[release](https://github.com/floppyrom/Wulf64/releases), which has the framework ready built:

```sh
java -jar KickAss.jar examples/kickass/hello.asm -libdir include/kickass -libdir prebuilt
```

Either way you get `hello.prg` and a disk image: `LOAD"HELLO",8,1` and `RUN`, with one to four drives
switched on. The drives draw an animated pattern into the C64's screen, a column each time, and the C64
only shows it.

![The hello example: the drives compute every character of an animated pattern](docs/images/hello-shaded.gif)

A program of your own, with a test for its drive code that needs no emulator:

```sh
python3 tools/new_project.py ../plasma --name "Plasma"
```

For the tests in the emulator, and to work on Wulf64 itself:

```sh
sudo apt-get install 64tass cc65 build-essential flex bison xa65 pkg-config \
    zlib1g-dev dos2unix texinfo unzip python3 python3-pip git curl golang
pip install py65
sh tools/setup.sh                 # builds VICE 3.11's x64sc, cc1541, TSCrunch into .tools/
. .tools/env.sh                   # in every shell: tool paths
python3 examples/hello/run.py     # hello in x64sc on four 1581s, every character checked
```

## A program

The C64 side:

<!-- check: skip -->
```asm
        .include "wfeasy.inc"
        #wulf_basic start
start   #wulf_start                     ; find the drives, start them, send the kernel
        #wulf_columns $0400, 40, 25     ; a frame: 40 columns of 25 rows, into the screen
loop    #wulf_frame                     ; the drives compute the next frame
        #wulf_wait                      ; it is on the screen
        jmp loop
        .include "wfend.inc"            ; the last line
```

The drive side, a *kernel*, computes one unit at a time, here a screen column:

<!-- check: skip -->
```asm
        .include "wfkeasy.inc"
k_unit  clc
        adc wfn_frame                   ; the frame number: the pattern moves
        tax
        ldy wfn_bytes                   ; 25 rows
row     txa                             ; the character: column + frame + row
        jsr wfn_emit                    ; one byte (X and Y are kept, A is not)
        inx
        dey
        bne row
        rts
```

That is a whole program. [The short form](docs/short-form.md) explains it, and [which call do I
need?](docs/which-call.md) shows on one page what to add for more.

Or write nothing for the drives at all: there are [ready-made drive programs](docs/ready-made.md) for points
in 3D, balls sorted by depth, a rotozoomer, the Mandelbrot set and particles. You send a few parameters a
frame and get the results.

![Points in 3D, balls sorted by depth, a rotozoomer, the Mandelbrot set, a fountain of
particles](docs/images/ready-made.png)

## Examples

| Example | What |
| --- | --- |
| [`short`](examples/short/README.md), [`kickass`](examples/kickass/README.md) | hello in the short form, for 64tass and for KickAssembler |
| [`ready`](examples/ready/README.md) | the five ready-made drive programs at work |
| [`hello`](examples/hello/README.md) | the same program with every call written out ([getting started](docs/getting-started.md) goes through it) |
| [`screens`](examples/screens/README.md) | double buffering, a tune in a raster interrupt, `wf_stats` on the screen |
| [`fractal`](examples/fractal/README.md) | free mode against lockstep on uneven work, measured |
| [`chain`](examples/chain/README.md) | two parts on four 1581s: park, load with the framework's loader, adopt |
| [`streams`](examples/streams/README.md) | disk streams: a digi from two 1581s and pictures from a third, at once |

## Made with Wulf64

- **[DRIVE BY](https://github.com/floppyrom/DriveBy)** (2026), a demo for a C64 and four 1581s: a film
  with a 114-second digi streamed from two drives, a joystick in 3D, soft bodies, a flock of 192 birds
  at 50 frames a second, a glass lens. [Patterns](docs/patterns.md) says which part uses which
  feature.

Made something with Wulf64? Open an issue, and it goes on this list.

## Documentation

**[docs/index.md](docs/index.md)** starts with the five pages for a first program and lists the rest.
When something goes wrong: [troubleshooting](docs/troubleshooting.md). To work on Wulf64 itself, or to
report how it runs on your drives, read [CONTRIBUTING.md](CONTRIBUTING.md).

## Credits and license

Concept and design by Mihai Barbat, developed with Claude. The logo, a wolf's head, was drawn with AI.

Wulf64 is free to use in your productions; see [LICENSE](LICENSE). Please credit "Wulf64" in your
release's notes, readme, info file or directory.

Wulf64 stands on the work of the C64's fast loaders: see [prior art](docs/prior-art.md) for what it
took from Krill's Loader, Spindle, Sparkle, BitFire and BoozeLoader. Its gather follows
the 2bit+ATN transfer of Krill's Loader (Gunnar Ruthenberg), whose
`sendbyte`/`getbyte` routines and timing it builds on; the coexistence tests use Krill's Loader
itself (`third_party/krill_loader`, "Loader by Krill"). The loader unpacks with a port of
Antonio Savona's TSCrunch decruncher (`third_party/tscrunch`, Apache License 2.0). The tests
run in the [VICE](https://vice-emu.sourceforge.io) team's emulator (GPL).
