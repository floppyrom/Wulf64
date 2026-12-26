# Wulf64 documentation

## Start here

These pages are all you need for a first program.

1. **[The short form](short-form.md)**: a whole program in about 20 lines, for 64tass or KickAssembler.
2. **[Ready-made drive programs](ready-made.md)**: points in 3D, a rotozoomer, a fractal and more, without
   writing a line for the drives.
3. **[Concepts](concepts.md)**: nodes, kernels, units and frames, and why the bus is the limit.
4. **[Patterns](patterns.md)**: is my idea a good one, and which shape fits it?
5. **[Which call do I need?](which-call.md)**: the eight calls every program uses, and what to add for more.

`python3 tools/new_project.py ../plasma` gives you a project to start from. When something goes wrong:
[troubleshooting](troubleshooting.md).

## Look it up

| Page | What |
| --- | --- |
| [Getting started](getting-started.md) | [`examples/hello`](../examples/hello/README.md) line by line, with every call written out |
| [The C64 API](c64-api.md) | every call, variable, error and build feature |
| [Jobs](jobs.md) | the job descriptor: layouts, assignment, flags, limits |
| [Writing kernels](kernels.md) | the drive side: variables, memory, rules |
| [Performance](performance.md), [memory maps](memory-maps.md) | what things cost, and where they are |
| [Tools](tools.md), [testing](testing.md) | the builder, the test bench for kernels, the emulator, real drives |

The constants (`WF_*`) are in [`include/wfdefs.inc`](../include/wfdefs.inc), each with a comment. For other
assemblers, [`api.json`](api.json) has every call, variable and constant with its number.

## Special features

You need none of these pages until you want what they describe.

| Page | What |
| --- | --- |
| [Free mode](free-mode.md) | units handed out as the drives finish |
| [Streaming](streaming.md) | the next frame computed while this one arrives (1581s) |
| [Background work](background.md) | drives that compute while they wait |
| [Gather performance](gather.md) | the last cycles of the transfer |
| [Drive to drive](drive-to-drive.md) | drives that exchange bytes without the C64 |
| [State, roles and planning](planning.md) | data in versions, drives with different jobs |
| [Disk streams](disk-streams.md) | sound and pictures from several disks at once (1581s) |
| [Loading and parking](loader.md) | several parts in a row |
| [The raster chain](raster.md) | generated raster interrupts |
| [The protocol](protocol.md), [prior art](prior-art.md) | how it works on the bus, and whose ideas it builds on |
