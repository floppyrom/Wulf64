# Tools

Everything in `tools/`, for Python 3.10 or later. Each tool says how to use it at the top of its file;
`. .tools/env.sh` first for those that need the emulator.

| Tool | What |
| --- | --- |
| [`easy.py`](#easypy) | builds a program in the [short form](short-form.md) with one command |
| [`new_project.py`](#new_projectpy) | starts a program of your own |
| [`kernelsim.py`](#kernelsimpy) | tests a kernel without an emulator |
| [`build.py`](#buildpy) | builds the framework, for your addresses and features |
| [`mon.py`](#monpy) | runs a program in x64sc from Python |
| [`diskimg.py`](#diskimgpy) | writes `.d64` and `.d81` images |
| `setup.sh` | fetches and builds x64sc, cc1541 and TSCrunch into `.tools/` |
| `ready.py` | builds the [ready-made drive programs](ready-made.md) as files |
| `raster.py` | generates a [raster chain](raster.md) |
| `sidreloc.py` | moves a SID tune to another page and checks that it sounds the same |
| `hwkit.py`, `diagnose.py` | tests for [real drives](testing.md#real-drives) |
| `wfprofile.py` | decodes a [`wf_stats`](c64-api.md#wf_stats) record |
| `check_kernel.py` | checks a kernel's address, header and size |
| `flog.py` | shows a free mode frame as a timeline |

The rest works for the framework itself: `xchggen.py` and `peergen.py` generate the timed drive to drive
code, `mpu6502x.py` is py65 with the undocumented opcodes, `release.py` makes the release.

## easy.py

```sh
python3 tools/easy.py hello.s kernel.s                         # build/hello.prg, .d64, .d81
python3 tools/easy.py hello.s kernel.s --features cols,stats   # with other optional parts
python3 tools/easy.py hello.s kernel.s --resident 0x9000 --setup 0x7000 --name PLASMA
```

It needs only 64tass and Python. In a script: `easy.build(main, kernel, out)` returns the program's path,
`easy.kernels(kernel, out)` builds the drive side alone, `easy.labels(prg)` reads the program's labels.

## new_project.py

```sh
python3 tools/new_project.py ../plasma --name "Plasma"
cd ../plasma
python3 build.py            # build/plasma.prg, .d64, .d81
python3 test.py             # the kernel against its model, no emulator
python3 run.py              # the program in x64sc (after . .../.tools/env.sh)
```

A small program that works, in a directory of its own. The project finds the framework through the
environment variable `WULF64`, or at the path it had when the project was made.

## kernelsim.py

Runs a kernel in Python (py65), in seconds, and compares it with a model of what it should compute:

```python
from kernelsim import check  # with tools/ on sys.path


def unit(frame, u):  # the model: the bytes of unit u
    return bytes(u * 29 + r * 7 + frame & 255 for r in range(25))


check(
    {'1541': 'k41.bin', '1581': 'k81.bin'},
    unit,
    units=40,
    nbytes=25,
    frames=range(70),
    params=lambda frame: [],
    labels={'1581': 'k81.lbl'},
)
```

It checks every byte, on each build, with the units shared out in several ways and different garbage in the
drive's RAM. It also stops when a kernel writes outside its memory, touches the bus port or the timers, uses
too much stack, never returns, or reads memory that it never set; the message has the nearest label. And it
prints the cycles of a unit, and the time on one drive and on four.

Without a model, and where the time goes:

```sh
python3 tools/kernelsim.py build/k81.bin --units 40 --bytes 25 --params 3 --labels build/k81.lbl --profile
```

Kernels that call the in-frame exchange or the background libraries need the real cores: test them in
x64sc.

## build.py

```sh
python3 tools/build.py --map        # build/wulf64, resident part $6000, setup part $5000
python3 tools/build.py build/mypart --features cols,stats --resident 0x7000 --setup 0x6000 --zp 0xf0
```

The default features are `plan`, `free`, `stream`, `eor` and `cols`; a list replaces them ([what each one
adds](c64-api.md#building-and-including)). Set `WF_RESIDENT` and `WF_SETUP` in your program to match the
addresses. `--map` prints the memory it takes, with the working buffers.

In a script, `build.build(outdir, resident=0x8000, setup=0x6000, zp=0xF8, features=(), ...)` returns a dict
of paths: `resident`, `setup`, `free`, `stream`, `disk` and the drive code. More arguments:

| Argument | What |
| --- | --- |
| `defines`, `setup_defines` | (name, value) pairs for the resident and the setup part. For the setup part: `('WFF_BOOT81', 1)` (1581s get their core all at once), `('WFF_FAMILY', 0)` (no 1541-family cores, 2 KB less), `('WFF_INSTALL', 0)` (`wf_detect` alone, 544 bytes, for a setup screen that comes before the part) |
| `allow_rom` | allow addresses under the ROMs and I/O, for programs that switch them out |
| `disk_idle`, `disk_map` | disk streams: [work in the waits](disk-streams.md#computing-while-waiting), [a map in the drives](disk-streams.md#a-map-in-the-drives) |

And more functions: `kernels(source, outdir)` assembles a kernel for both drive families, `tass(...)` runs
64tass, `xchg()`, `xchg2()` and `peer()` make the code for [drive to drive](drive-to-drive.md) transfers,
`nonlinear_regions()` and `bigkset()` a kernel set for the [big window](free-mode.md#the-big-kernel-window).

## mon.py

`Mon(drives={8: '1581', 9: '1541'}, disks={8: image}, autostart=prg, inject=True)` starts x64sc in warp mode
with true drive emulation; `inject=True` puts the program straight into RAM.

| Method | What |
| --- | --- |
| `run(seconds)` | let the machine run that long (wall time), then stop it |
| `mem(addr, n, dev='c')` | read memory: the C64 (`'c'`) or a drive (8-11) |
| `pc(dev='c')` | the program counter |
| `wait_for(addr, n, done, timeout=300)` | run until `done(bytes)` is true of those *n* bytes |
| `c(command)` | send a VICE monitor command, return its answer |
| `close()` | stop the emulator |

`Frames` does the same for a program in the short form and stops at each complete frame. In the
environment, `MON_MODEL=ntsc` picks another C64, and `MON_RAMFILL=<hex>` fills its RAM at power-on, to catch
code that reads memory it never wrote.

## diskimg.py

```python
import diskimg

diskimg.write_d64('out.d64', 'disk name', [('file', prg_bytes)], disk_id='WF')
diskimg.write_d81('out.d81', 'disk name', [('file', prg_bytes)])
diskimg.write_d81('out.d81', 'disk name', [], raw=[(1, 0, data)])  # data from track 1 sector 0 on
```

Raw data go to logical sectors (tracks 1-80, sectors 0-39) that are marked used in the BAM.
