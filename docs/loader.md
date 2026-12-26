# Loading and parking

Between the parts of a production the cluster has to get out of the way of loading, and ideally
stay ready, so that the next part does not pay for a full install. Wulf64 offers:

- [Parking](#parking): `wf_park` keeps the 1581 nodes waiting, invisibly, for the next part.
- [The loader](#the-loader): a small loader for a 1581 drive 8 that needs neither its DOS nor
  another loader.
- [Booting the loader](#booting-the-loader): `ld_boot` starts it from a production's boot.
- [Krill's Loader](#krills-loader): how the cluster lives beside it.

## Parking

`wf_park` (feature `park`, or `park81` for clusters of 1581s only, about 180 bytes smaller) ends a
part like `wf_uninstall`, but keeps the 1581 nodes other than drive 8:

1. It uploads the **boot receiver** (`src/drive/boot81.s`, 160 bytes) into their scratch page and
   starts it. They wait in it, invisible on the bus, also to the KERNAL and to Krill's Loader.
2. Drive 8 resets into its DOS (about 3 s in x64sc); or, with X/Y = a program descriptor, it runs
   that program instead: the loader, below.
3. The part stores `WF_PARKMARK` at `WF_PARKFLAG` (`$033B`) for the next part. `WF_PARKMARK8` says
   that drive 8 was parked too (by the loader's `ld_park`), `WF_PARKMARK1` drive 8 alone.

The **next part** runs the macro `wf_adopt` between `wf_detect` and `wf_install`:

```asm
        jsr wf_detect
        #wf_adopt               ; the drives the part before parked
        jsr wf_install
```

It enters devices 9-11 in `wf_devices`, where `wf_detect` cannot see them, and clears the flag.
`wf_install` then sends the core straight to the receivers. **The next part's setup part must be
built with `WFF_BOOT81 = 1`** (`setup_defines=(('WFF_BOOT81', 1),)` in `build()`), and only 1581s may
be on the bus; otherwise `wf_install` returns `WF_ERR_UPLOAD`.

A setup part built that way also installs faster from the DOS: about 1.7 s for four 1581s instead of
7.0 s ([the C64 API](c64-api.md#wf_install)).

## The loader

`src/c64/ldr.s` (the C64 side) and `src/drive/ldr81.s` (the drive side) load from a 1581 drive 8
between parts. `wf_park` hands the drive side to drive 8 in place of the reset, so there is no DOS
and no install in between. Drives 9-11 stay parked meanwhile, and `ld_park` parks drive 8 too when
the load is done, so the next part takes all four back with `wf_adopt`.

It takes raw sectors, not files, needs a 1581 at device 8, and unpacks TSCrunch while loading, at 7.2 KB/s
(5.4 under a heavy raster interrupt). Krill's Loader is as fast, loads files by name and knows every
drive type, but starts from the DOS.

On the 1541 family use [Krill's Loader](#krills-loader).

### The calls

A part's end calls `wf_park` with X/Y = a descriptor: the drive program's address in C64 memory and
its length. The C64 side is a small block (at `LDR_AT`, with 12 bytes of zero page at `LDR_ZP`) that
the part copies where the next part does not load.

| Entry | Call | What |
| --- | --- | --- |
| `LDR_AT + 0` | `ld_load` | X/Y = a request: the bytes from that sector on, in logical order |
| `LDR_AT + 3` | `ld_park` | drive 8 into the boot receiver |
| `LDR_AT + 6` | `ld_unpack` | X/Y = a TSCrunch file packed in place (`tscrunch -i`), unpacked to where its header says |
| `LDR_AT + 9` | `ld_lunp` | X/Y = a request for such a file: loaded and unpacked at once |
| `LDR_AT + 12` | `ld_wake` | (`LDR_WAKE = 1`) X/Y = `wf_park`'s descriptor: a drive 8 that `ld_park` left in the receiver runs the loader again (about 0.5 s) |
| `LDR_AT + 15` | `ld_dos` | (`LDR_WAKE = 1`) drive 8 back to its DOS (about 1.5 s until it answers) |

With `LDR_WAKE = 1`, `ld_wake` can also send an image to the 1581s parked at devices 9-11 while drive
8 keeps its loader. They return to the receiver after each image.

Build options (64tass constants):

| Option | What |
| --- | --- |
| `LDR_AT`, `LDR_ZP` | where it goes (default `$CA00`, `$E0`) |
| `LDR_WAKE = 1` | with `ld_wake` and `ld_dos` |
| `LDR_MINI = 1` | 256 bytes: `ld_load` takes its request at `LDR_AT + 6`, `LDR_AT + 3` is `ld_dos`; no unpacking. 6.9 KB/s, 4.9 with the interrupt |
| `LDR_HOOK = 1` | `LDR_AT + 12` is a word, `ld_hook`: a routine called before each block and each page the unpacker takes, at most some 25 ms apart, to keep a screen going. It may change A, X and Y and must leave the bus and `LDR_ZP` alone |

### Putting data on the disk

The loader reads raw sectors, so the build puts the data on the disk image itself. A request counts
the disk the way a `.d81` image stores it: tracks 1-80, 40 logical sectors of 256 bytes each. A load
runs on across sectors and tracks in that order.

The DOS keeps its directory on track 40 and fills a disk outwards from there, so data for the loader
goes at the far ends: tracks 61-80 (or 1-20). `write_d81` marks those sectors used in the BAM.

```python
import diskimg  # tools/diskimg.py

boot = open('part1.prg', 'rb').read()
part2 = open('part2.ts', 'rb').read()  # tscrunch -i: its first two bytes, the load address
diskimg.write_d81('demo.d81', 'my demo', [('demo', boot)], raw=[(61, 0, part2[2:])])
# the request: track 61, sector 0, len(part2) - 2 bytes, to part2[0] | part2[1] << 8
```

### A worked load

A request is 6 bytes: track, sector, length (a word), destination (a word). With `ld_lunp` the
destination is the packed file's load address; the file unpacks to the address in its header while
the rest comes in.

```asm
LDR_AT  = $ca00                 ; where the part copied src/c64/ldr.s
        ldx #<rq
        ldy #>rq
        jsr LDR_AT + 9          ; ld_lunp: loaded and unpacked at once
        jsr LDR_AT + 3          ; ld_park: drive 8 into the boot receiver, as drives 9-11
        lda #WF_PARKMARK8       ; for the next part's wf_adopt: all four drives wait
        sta WF_PARKFLAG
        jmp $0810               ; the next part
rq      .byte 61, 0             ; track, sector
        .word 12292, $6660      ; length, destination (the packed file's load address)
```

This code, the loader's C64 side and the request must lie where the load does not write:
[`examples/chain`](../examples/chain/README.md) copies them above `$C800` before `wf_park`. Several
loads can follow one another before `ld_park`.

### How it works

Drive 8 reads a whole side, 5 KB, in about one revolution (200 ms), sends it in 128-byte blocks, then
reads the next. A sector with an error is read again, up to 8 times. The C64 receives with the eor loop, and
`ld_lunp` unpacks between the blocks. Interrupts stay on, but for about 360 cycles at a request.
`src/drive/ldr81.s` has the details.

### Limits

- **A 1581 at device 8 only**, and nothing else talking on the bus: drives 9-11 parked or switched
  off. A drive still in its DOS answers ATN and breaks the transfer.
- **No file system**: the build keeps the map of what starts where.
- **No errors**: a sector that cannot be read stalls the load.
- **The bus is the loader's** during a load: an interrupt may change the VIC bank (bits 0-1 of
  `$DD00`) as long as it writes bits 3-5 as 0.

## Booting the loader

`src/c64/ldboot.s` starts the loader on a drive 8 that is still in its DOS: `ld_boot`, X/Y = the
program's descriptor, puts a small receiver into the drive by M-W and M-E and streams the program at
about 4 KB a second. Drives in their DOS must not stay on the bus once the loader runs, so `ld_mw`
and `ld_me` put the boot receiver into drives 9-11 first.

```
        ; (src/c64/ldboot.s included, src/c64/ldr.s copied to LDR_AT)
        ldx #<desc              ; drive 8: from its DOS straight into the loader
        ldy #>desc
        jsr ld_boot
        ldx #<rq                ; then load as from a part's exit
        ldy #>rq
        jsr LDR_AT + 0          ; ld_load
        ...
desc    .word ldr81, ldr81_end - ldr81  ; the drive program: src/drive/ldr81.s, built with BOOT81BIN
```

`tests/loader/run.py --boot` runs this way.

## Krill's Loader

Krill's Loader may be called between parts, with the cluster parked or uninstalled. Parked 1581s stay
invisible to it (`tests/coexist`).

- **Order**: run `wf_detect` and `wf_install`, or park the nodes, **before** Krill's install, so that
  it finds only drive 8.
- **PAL and NTSC**: include [`src/c64/krill.inc`](../src/c64/krill.inc) and call `krill_pick` before
  Krill's install. It looks which C64 it runs on and puts the right resident part to `$CA00`: PAL's at
  full speed, or NTSC's, whose reads come later.

```asm
        jsr krill_pick          ; Krill's resident part for this C64 to $CA00; C = 1 on NTSC
        lda #8
        sta $ba
        jsr $1000               ; Krill's install (install-c64.prg)
        ldx #<name
        ldy #>name
        jsr $ca00               ; loadraw
        ...
name    .null "part2"
        .include "../src/c64/krill.inc"
```
