# streams: a digi and pictures from three disks at once

Three 1581s read their own disks at the same time ([disk streams](../../docs/disk-streams.md)).
Drives 8 and 9 each hold half of a 30-second digi (the even and the odd pages), which an NMI
plays at 5 kHz through the SID's volume register, a page from each in turn. Drive 10 holds six
pictures, which the main loop puts into the hidden one of two bitmaps and shows, one every four
seconds or so. Nothing is loaded first: the digi starts as soon as both its rings hold 16 pages.

![The six pictures, screenshots from x64sc](../../docs/images/streams-pictures.gif)

```sh
. .tools/env.sh
python3 examples/streams/build.py        # build/streams/streams.prg, streams8.d81, streams9.d81, streams10.d81
python3 examples/streams/run.py          # x64sc, three 1581s: checks what was played and shown
python3 examples/streams/run.py --corrupt   # one sample changed on drive 9's disk: must FAIL
python3 examples/streams/run.py --plain     # the build that ships (no checksum), every other check
```

On real drives: `streams8.d81` in drive 8, `streams9.d81` in drive 9, `streams10.d81` in drive 10,
then `LOAD"STREAMS",8,1` and `RUN`. The digi is written to the SID's volume register, which a 6581
plays loudly and an 8580 only faintly.

| File | What |
| --- | --- |
| `build.py` | builds the framework (feature `diskonly`: disk streams only, a 3.3 KiB resident part), synthesizes the digi, draws the pictures from formulas, assembles the program, writes the three disks with the data on tracks 1-8 outside the file system (`tools/diskimg.py`, `raw=`) |
| `streams.s` | the C64 side: install, a `WF_DISK` job with three streams, `wf_service` in the main loop, the pictures, the NMI player |
| `run.py` | runs it in x64sc and checks every sample played and the last picture |

## How it works

- **The job** (`job` and `table` in `streams.s`): three stream records, one per drive, each with
  its first track and sector, its page count and its ring. The digi's rings have 21 pages (a side
  and one), the pictures' 10.
- **The main loop** calls `wf_service`. Each call takes up to 20 pages from one drive into its
  ring. Between calls it copies waiting picture pages into the hidden bitmap; once a picture is
  complete and the one before has been up for 250 jiffies, it switches the VIC bank. A full ring
  is skipped: the pictures wait while the digi goes on.
- **The NMI** (CIA 2 timer A, every 197 cycles) writes a sample to `$D418`. At a page's end it
  advances that ring's read page (`WF_DK_READ`) and moves to the other drive's ring. It never calls
  the framework.
- **The VIC bank** is switched with a plain store to `$DD00`, never a read-modify-write: while the
  framework drives the bus its lines read back as 1, and writing them back breaks the bus (the
  rule in [the C64 API](../../docs/c64-api.md#conventions)). The switch happens between
  `wf_service` calls, as disk streams require.
