"""The drive package of the disk streams alone (src/drive/disk81.s, docs/disk-streams.md) with
hand-written C64 code (host.s), in x64sc on one to four 1581s. api.py tests the C64 API over it.

    . .tools/env.sh
    python3 tests/disk/run.py [--nodes 1-4] [--pages N] [--corrupt]

Each drive gets its own D81 whose every byte says where it is; each stream starts in the middle of a
side and runs over at least one side's end (one over a track's, one at the disk's end). Every
received byte is checked. Prints the pages, the time in PAL frames and the rate in KB/s.

--corrupt is the negative control: one byte changed on a disk must show as one wrong byte.
"""

import argparse
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path[:0] = [str(HERE.parent), str(ROOT / 'tools')]
from build import build, label, tass
from harness import differ, finished, placed, verdict, word
from mon import Mon

OUT = ROOT / 'build' / 'disk'
RESIDENT, SETUP = 0x6000, 0x5000
DEST = 0x8600
RESULT = 0x0400
STARTS = [(3, 15), (40, 38), (79, 10), (1, 5)]  # per node: first logical track, sector
INTERNALS = (
    'fupnl', 'kmask', 'x_ready', 'x_send', 'x_end', 'delayms', 'fmark', 'fbyte', 'fpoll', 'x_block',
    'xb_store', 'fsafe', 'nodemask', 'nmrole',
)  # fmt: skip


def byte(dev, track, sector, off):
    return (dev * 53 + track * 7 + sector * 13 + off * 3 + (off >> 5)) & 255


def d81(dev):
    img = bytearray(819200)
    for t in range(1, 81):
        for s in range(40):
            base = ((t - 1) * 40 + s) * 256
            img[base : base + 256] = bytes(byte(dev, t, s, o) for o in range(256))
    return bytes(img)


def expected(dev, track, sector, pages):
    out = bytearray()
    for _ in range(pages):
        out += bytes(byte(dev, track, sector, o) for o in range(256))
        sector += 1
        if sector == 40:
            sector, track = 0, track + 1
    return bytes(out)


def disk_image(dev, corrupt):
    """the drive's disk; corrupt: byte 77 of its stream's page 5 is changed"""
    image = bytearray(d81(dev))
    if corrupt:
        track, sector = STARTS[dev - 8]
        image[((track - 1) * 40 + sector + 5) * 256 + 77] ^= 0xFF
    path = OUT / f'stream{dev}.d81'
    path.write_bytes(image)
    return str(path)


def program(nodes, pages):
    parts = build(OUT, RESIDENT, SETUP, features=('free',))
    streams = [v for start in STARTS[:nodes] for v in (*start, pages & 255, pages >> 8)]
    defines = {
        **placed(parts, RESIDENT, SETUP),
        'WF_ZP': '$f8',
        'NODES': nodes,
        'PAGES': pages,
        'STREAMS': ', '.join(map(str, streams)),
        'DISKBIN': f'"{parts["disk"]}"',
        **{'R_' + n.upper(): f'${label(OUT / "resident.lbl", n):04x}' for n in INTERNALS},
    }
    return tass(
        HERE / 'host.s', OUT / 'host.prg', defines.items(), prg=True, labels=OUT / 'host.lbl'
    )


def main():
    ap = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    ap.add_argument('--nodes', type=int, default=4)
    ap.add_argument(
        '--pages', type=int, default=0, help='pages per stream (default: as many as fit)'
    )
    ap.add_argument(
        '--corrupt',
        action='store_true',
        help="negative control: one byte of the last drive's stream changed on its disk; must FAIL",
    )
    a = ap.parse_args()
    nodes = a.nodes
    pages = a.pages or min(70, (0xD000 - DEST) // 256 // nodes)
    assert nodes * pages * 256 <= 0xD000 - DEST, 'the streams do not fit $8600-$cfff'
    OUT.mkdir(parents=True, exist_ok=True)
    prg = program(nodes, pages)
    disks = {8 + i: disk_image(8 + i, a.corrupt and i == nodes - 1) for i in range(nodes)}
    m = Mon(drives=dict.fromkeys(disks, '1581'), disks=disks, autostart=str(prg), inject=True)
    try:
        res = m.wait_for(RESULT, 40, finished, step=1)
        census = word(res, 5)
        if res[0] != 0xAA:
            for dev in disks:
                print(
                    f'drive {dev}: pc ${m.pc(dev=dev) or 0:04x}, $10-$13 '
                    f'{m.mem(0x10, 4, dev=dev).hex()}, $40-$57 {m.mem(0x40, 24, dev=dev).hex()}'
                )
            sys.exit(
                f'FAIL: state ${res[0]:02x}, phase/error {res[1]}, pages in '
                f'{list(res[8 : 8 + nodes])} of {pages}, {census} census rounds'
            )
        m.c('bank ram', 0.3)
        bad = 0
        for i, (track, sector) in enumerate(STARTS[:nodes]):
            got = m.mem(DEST + i * pages * 256, pages * 256)
            want = expected(8 + i, track, sector, pages)
            wrong = differ(got, want)
            print(
                f'drive {8 + i}: track {track} sector {sector}, {pages} pages: {wrong} bytes wrong'
            )
            bad += wrong
        m.c('bank cpu', 0.3)
        frames, total = word(res, 2), nodes * pages * 256
        seconds = frames / 50.125
        print(
            f'{nodes} drives, {total} bytes in {frames} PAL frames ({seconds:.2f} s): '
            f'{total / seconds / 1024:.1f} KB/s; {census} census rounds'
        )
        verdict(not bad)
    finally:
        m.close()


if __name__ == '__main__':
    main()
