# Patterns: shapes of effects that work

How the work of an effect can be cut, which mode carries it and what to watch. Each pattern names an
example in this repository or a part of [DRIVE BY](https://github.com/floppyrom/DriveBy), the first
demo made with Wulf64.

## Is my idea a good one?

Three questions, in this order:

1. **How many bytes does a picture need?** The bus carries about 240 bytes a PAL frame, at most,
   with any number of drives. A 40 x 25 screen of characters is four frames of nothing else. If the
   answer is too large, look for a smaller form of the same picture: characters instead of bitmap
   bytes, only what changed, object positions instead of pixels.
2. **How much computing is behind each byte?** With 75 drive cycles behind a byte the drives wait for
   the bus; with 1,000, four drives compute four times as much as one and the bus still keeps up.
   Looking up a table and sending the entry is work the C64 does faster by itself.
3. **Can it be cut into units** whose bytes depend only on the unit, the frame and what every node
   knows ([the workload contract](concepts.md#the-workload-contract))? If units need each other's
   results, see [a simulation every node knows](#a-simulation-every-node-knows).

Good: ray casting and rotated or lit objects, fractals, particles, soft bodies, flocks, lenses,
depth sorting, searching. Poor: scrolling, plasma from two tables, anything the VIC does by itself.

A lockstep frame takes, roughly, in C64 cycles: 3,000 for the commands, plus the slowest node's
drive cycles (half of them on a 2 MHz drive), plus 60 to 90 a byte ([performance](performance.md)).
[`tools/kernelsim.py`](tools.md#kernelsimpy) gives you the second term from the kernel alone, before
there is a C64 program.

## A picture in columns or rows

**Shape**: a unit is a screen column (or a row, or a cell block); every node draws its share.
Lockstep, `WF_COLUMNS` or `WF_LINEAR`, `WF_RANGES`.

This is [`examples/hello`](../examples/hello/README.md), and with two screens and `wf_dest`
[`examples/screens`](../examples/screens/README.md). Start here: `python3 tools/new_project.py`
makes a program of this shape.

- Compute what all units share once a frame in `k_begin`.
- Write to the screen that is not shown and flip when `wf_service` says the frame is complete.
- Rows of varying places in memory (a bitmap's lines, sprite images) go through `WF_TABLE`: one
  address a unit ([jobs](jobs.md)).

## Uneven work

**Shape**: some units cost ten times what others do (a fractal's inside, a wall close by).

A lockstep frame lasts as long as its slowest node. Three ways out, the simplest first:

- `WF_INTERLEAVED`: units dealt out like cards. It evens out a cost that changes slowly along the
  units.
- `WF_JF_MEASURED`: the nodes report their time and the C64 moves the borders between their ranges.
  For a cost that stays similar from frame to frame.
- [Free mode](free-mode.md): a node that is done gets the next units. For everything else.
  [`examples/fractal`](../examples/fractal/README.md) measures it against ranges and interleaved
  units on the same picture, on two clusters: free mode wins on four 1581s, interleaving on the
  mixed one.

## Send only what changed

**Shape**: one unit a node, as long as it needs to be
([`WF_JF_VARLEN`](jobs.md#variable-length-blocks)). The kernel keeps a copy of what the C64 has,
compares, and packs the difference.

*DRIVE BY's joystick*: a lit, shadowed stick in a 160 x 192 bitmap, 10 pictures a second while it
moves and 25 while it rests. Each drive owns every fourth of the cells that can change, renders the
ones the stick or its shadow may touch, and sends the changed ones: which cell, its colours if they
are new, its rows from the first to the last that differ.

- The C64 side becomes an unpacker. Give it an unrolled one ([`wf_xloop`](gather.md), or a copy
  after the gather).
- A block holds 254 bytes at most. The kernel must keep to that in the worst picture too: what does
  not fit waits for the next one.
- The kernel must know what the C64 has. Show every picture you gather, in order; a skipped one
  leaves its changes out for good.

## The next picture while this one is shown

**Shape**: the drives never wait. While the C64 gathers and shows picture *n*, they compute *n* + 1.

Two ways:

- **[Streaming](streaming.md)** (`WF_STREAM`, 1581s): the framework overlaps the frames for you. The
  joystick and the sand of DRIVE BY use it.
- **[Background work](background.md)** (`WF_JF_IDLE`): your kernel has a second task, `k_idle`, that
  runs in every wait. The flock, the jelly creatures and the end part of DRIVE BY use it: `k_frame`
  sends what `k_idle` finished, and the frame's parameters are those for the picture after.

Both cost latency: what the player does with the stick shows one or two pictures later. The flock
hides it by sending the hawk's place as it will be three steps on.

## A simulation every node knows

**Shape**: particles that react to each other. Every node holds all of them, moves its own share and
tells the others.

*DRIVE BY's flock*: 192 birds, 48 a drive, each looking at up to 7 neighbours in space. The step's
results are one byte a bird (its turn). At the start of a frame the four drives trade those bytes
with the [in-frame exchange](drive-to-drive.md#the-in-frame-exchange), drive to drive, all with all;
each applies all 192 moves, so all four hold the same flock again; the C64 gets its 256 bytes a
step.

- Exchange **decisions, not states**: a turn is one byte; a place, a depth and a direction would be
  several.
- Everything must be exact integers. Two nodes that round differently are two different flocks a
  minute later. Compare all nodes' memory in the test, not just what the C64 gets.
- Random numbers come from the frame number and the index, never from a node's own history.
- It pays when a decision costs much more than carrying it out: each node decides for its share, but
  moves every particle.

## Physics on some nodes, drawing on others

**Shape**: [roles](planning.md#roles). One kernel set, a role a node; units go only to the nodes
that draw.

*DRIVE BY's jelly creatures*: two drives run the physics of two soft bodies each and trade the
outlines on the bus; the two that draw listen to the same exchange and never ask the C64 for
anything. The C64 sends two parameter bytes a picture: tilt and jumps.

- Good when the drawing needs all of the physics' results, and the physics does not need the
  drawing's.
- With fewer than four drives a role may be missing. Give the variants to the roles from
  `wf_nnodes`, or ask for four.

## One drive thinks, the C64 replays

**Shape**: one node, a stream of small instructions, and a C64 loop that carries them out.

*DRIVE BY's sand*: the boot screen's grains fall, slide and pile up. Drive 8 moves every grain by
the rules; the C64 gets, a step, the list of cells to change. It needs a single drive: a 1581 has
twice the C64's cycles and nothing else to do.

- Choose the instructions for the C64's sake: offsets from the last place, runs, no arithmetic.
- Let the framework hold the pace: `wf_frame`, `wf_service`, one step a frame, streamed.
- The data to start from (here the screen itself) goes over with
  [`wf_bcast`](drive-to-drive.md#broadcast) or [`wf_data`](planning.md#versioned-state).

## Sound and pictures from several disks

**Shape**: [disk streams](disk-streams.md) (`WF_DISK`, 1581s): each node reads its own disk, the C64
takes pages into rings while an interrupt plays.

[`examples/streams`](../examples/streams/README.md) is the small form. *DRIVE BY's film* is the
large one: 114 seconds of digi at one sample every 126 cycles from drives 9 and 10, the
pictures from drive 8, and effects over all of it.

- A 1581 reads a side, then sends it, and gives about 8 KB a second. Sound that needs nearly that
  much goes on two drives, in alternate pages.
- The nodes have spare time while the bus is busy: [an idle
  task](disk-streams.md#computing-while-waiting) can compute the effects' numbers.
- Budget the C64 first: 55 to 64 cycles a byte to receive, plus your player.

## Several parts in a row

**Shape**: a part ends, the drives stay yours, the next part loads. [`wf_park`](loader.md), the
framework's 1581 loader, `wf_adopt`.

[`examples/chain`](../examples/chain/README.md) shows two parts. DRIVE BY goes from its film through
four more parts without returning to the drives' DOS: a teaser screen covers each load.

## Work for one to four drives

A program that runs on any set of drives needs little:

- Never assume a node count in the kernel. `wfn_first` and `wfn_count` say what to do, the framework
  shares the work by speed.
- Test on one 1541 first: 1 MHz, 704 bytes. If that is too slow to be fun, lower the picture rate or
  the detail when `wf_nnodes` is small, or ask for more drives on the setup screen.
- The drive to drive features and disk streams have their own [requirements](drive-to-drive.md). Say
  so in your release notes, and check with `wf_detect` before you start.
- Test the mixes: `python3 run.py --types 1541,1581` in a project made by
  [`new_project.py`](tools.md#new_projectpy).
