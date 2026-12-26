"""Run the disk streams example in x64sc on three 1581s and check what it played and showed.

    . .tools/env.sh && python3 examples/streams/run.py [--corrupt] [--plain] [--shots DIR]

The test build (build.py --check) sums the samples as the NMI plays them. The run must end with
all six pictures shown, no gap in the digi, the sum equal to the digi's (every sample played, in
order), every stream done, and the last picture's bitmap, screen and colours exact in memory.
--corrupt changes one sample on drive 9's disk: the sum must then differ (the test must fail).
--plain runs the build that ships (no checksum), with every other check.
--shots DIR saves a screenshot (BMP) of each picture as it is shown.
"""

import argparse
import os
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, '..', '..'))
sys.path.insert(0, os.path.join(ROOT, 'tools'))
from build import label
from bypath import load
from mon import Mon  # tools/mon.py: x64sc through its remote monitor

build = load('examples/streams/build.py')


RES = 0x0340


def fletcher(data):
    a = b = 0
    for v in data:
        a = (a + v) & 255
        b = (b + a) & 255
    return a, b


def word(b, at):
    return b[at] | b[at + 1] << 8


def play(m, shots):
    """runs the program to its end; returns its result bytes. shots: a directory for a screenshot
    of each picture, or None"""
    end = time.monotonic() + int(os.environ.get('STREAMS_TIMEOUT', 900))
    shown = 0
    while True:
        m.run(0.2 if shots else 1)
        r = m.mem(RES, 16)
        if shots and r[3] > shown:
            shown = r[3]
            os.makedirs(shots, exist_ok=True)
            path = os.path.abspath(os.path.join(shots, f'picture{shown}.bmp'))
            m.c(f'screenshot "{path}" 0', 1)
        if r[0] in (0xAA, 0xEE) or time.monotonic() > end:
            return r


def explain(m, out, r):
    """for a run that stopped: the streams' records, the C64's variables, the drives"""
    labels = os.path.join(out, 'streams.lbl')
    table = m.mem(label(labels, 'table'), 37)
    for i in range(3):
        rec = table[1 + 12 * i :][:12]
        print(
            f'  stream {i}: status ${rec[7]:02x} write {rec[8]} read {rec[9]} left {word(rec, 10)}'
        )
    names = ('ppage', 'dstart', 'ndone')
    values = ' '.join(f'{n} {m.mem(label(labels, n), 1)[0]}' for n in names)
    print(f'  C64 pc ${m.pc():04x}; {word(r, 4)} gaps; {values}')
    for dev in (8, 9, 10):
        v = m.mem(0x40, 26, dev=dev)  # src/drive/disk81.s
        print(
            f'  drive {dev}: pc ${m.pc(dev=dev) or 0:04x} track {v[0]} sector {v[1]} left '
            f'{word(v, 2)} cylinder {v[4]} wanted {v[5]} error {v[25]}'
        )


def last_picture(m, pictures):
    """compares the last picture's three parts with memory; returns the bytes wrong"""
    n = len(build.PICTURES)
    want = pictures[(n - 1) * 10240 :]
    # pictures 1, 3, 5 are in VIC bank 2; 2, 4, 6 in bank 3
    bitmap, screen = (0xA000, 0x8400) if n % 2 else (0xE000, 0xCC00)
    wrong = 0
    m.c('bank ram', 0.3)
    for name, address, data in (
        ('bitmap', bitmap, want[:8000]),
        ('screen', screen, want[8192:9192]),
        ('colours', 0xC000, want[9216:10217]),
    ):
        got = m.mem(address, len(data))
        bad = [i for i in range(len(data)) if got[i] != data[i]]
        if bad:
            print(f'  {name}: {len(bad)} wrong from +{bad[0]} to +{bad[-1]}')
        wrong += len(bad)
    m.c('bank cpu', 0.3)
    return wrong


def main():
    ap = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    ap.add_argument('--corrupt', action='store_true')
    ap.add_argument('--shots', metavar='DIR')
    ap.add_argument('--plain', action='store_true')
    a = ap.parse_args()
    prg = build.build(check=not a.plain)
    disks = {d: os.path.join(build.OUT, f'streams{d}.d81') for d in (8, 9, 10)}
    if a.corrupt:
        with open(disks[9], 'r+b') as f:  # drive 9's fourth page, byte 77
            f.seek(((build.TRACK - 1) * 40 + 3) * 256 + 77)
            byte = f.read(1)[0]
            f.seek(-1, os.SEEK_CUR)
            f.write(bytes([byte ^ 1]))
    with open(os.path.join(build.OUT, 'digi.bin'), 'rb') as f:
        want = fletcher(f.read())
    with open(os.path.join(build.OUT, 'pictures.bin'), 'rb') as f:
        pictures = f.read()
    m = Mon(drives=dict.fromkeys(disks, '1581'), disks=disks, autostart=prg, inject=True)
    try:
        r = play(m, a.shots)
        nodes, shown, gaps, played, status = r[2], r[3], word(r, 4), tuple(r[6:8]), r[8:11]
        if r[0] != 0xAA:
            explain(m, build.OUT, r)
            sys.exit(f'FAIL: state ${r[0]:02x}, code ${r[1]:02x}, {nodes} nodes, {shown} pictures')
        sums = f"the played samples' sum {bytes(played).hex()} (the digi's {bytes(want).hex()})"
        print(
            f'{nodes} nodes; {shown} of {len(build.PICTURES)} pictures shown; {gaps} gaps in the '
            f'digi; {"no sum kept (--plain)" if a.plain else sums}; statuses {status.hex(" ")}'
        )
        wrong = last_picture(m, pictures)
        print(f'the last picture in memory: {wrong} of 10001 bytes wrong')
        ok = (
            nodes >= 3
            and shown == len(build.PICTURES)
            and gaps == wrong == 0
            and (a.plain or played == want)
            and status == bytes([0x80] * 3)
        )
        print('PASS' if ok else 'FAIL')
        sys.exit(0 if ok else 1)
    finally:
        m.close()


if __name__ == '__main__':
    main()
