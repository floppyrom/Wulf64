"""Run the chain example in x64sc on four 1581s and check it: part 1's frames, the switch (park,
load and unpack part 2 with the framework's loader, adopt the parked drives), part 2's last frame
character for character against examples/fractal/model.py, and the time the switch took.

    . .tools/env.sh && python3 examples/chain/run.py [--frames 20] [--frames2 6] [--disk]

--disk: part 1 loads from chain.d81 through the DOS (LOAD"CHAIN",8,1 and RUN), as on real drives;
without it part 1 is put straight into memory (faster). Part 2 always comes from the disk.
"""

import argparse
import os
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, '..', '..'))
sys.path.insert(0, os.path.join(ROOT, 'tools'))
sys.path.insert(0, os.path.join(ROOT, 'examples', 'fractal'))
import model
from bypath import load
from mon import Mon

build = load('examples/chain/build.py')


RES, PRES = 0xC000, 0xC100
WHITE = 1  # colour RAM: multicolour, %11 white (fractal.s colours)


def state(r):
    """a part's result bytes"""
    return dict(done=r[0] == 0xAA, error=r[1], nodes=r[2], frames=r[3] | r[4] << 8)


def jiffies(b):
    return int.from_bytes(b, 'little')


def main():
    ap = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    ap.add_argument('--frames', type=int, default=20)
    ap.add_argument('--frames2', type=int, default=6)
    ap.add_argument('--disk', action='store_true')
    a = ap.parse_args()
    b = build.build(a.frames, a.frames2)
    m = Mon(
        drives={d: '1581' for d in range(8, 12)},
        disks={8: b['d81']},
        autostart=b['d81'] if a.disk else b['prg'],
        inject=not a.disk,
    )
    try:
        part1 = part2 = dict(done=False, error=0, nodes=0, frames=0)
        end = time.monotonic() + 600
        while time.monotonic() < end:
            m.run(1)
            p, r = m.mem(PRES, 16), m.mem(RES, 256)
            if p[15] != 0x5A:  # part 1 has not started: still loading
                continue
            part1, part2 = state(p), state(r)
            if 0 < part1['error'] < 9:
                break
            if part1['done'] and (part2['done'] or 0 < part2['error'] < 9):
                break
        for part, result in ((1, part1), (2, part2)):
            if result['error']:
                sys.exit(f'FAIL: part {part}: a call returned error {result["error"]}')
            if not result['done']:
                sys.exit(f'FAIL: part {part} not done after 600 s ({part1["frames"]} frames)')
        last = model.screen(part2['frames'] - 1 & 255)
        bad = sum(x != y for x, y in zip(m.mem(0x0400, 1000), last))
        colours = sum((c & 15) != 8 | WHITE for c in m.mem(0xD800, 1000))
        # the KERNAL's clock at part 1's end and at part 2's start
        switch = (jiffies(r[0xF8:0xFB]) - jiffies(p[8:11])) / 60
        print(
            f'part 1: {part1["nodes"]} nodes, {part1["frames"]} frames; the switch (park, load '
            f'and unpack {b["packed"]} bytes, adopt, install): {switch:.1f} s; part 2: '
            f'{part2["nodes"]} nodes, {part2["frames"]} frames, the last frame: {bad} of 1000 '
            f'characters wrong, {colours} colours wrong'
        )
        ok = (
            part1['nodes'] == part2['nodes'] == 4
            and part1['frames'] == a.frames
            and part2['frames'] == a.frames2
            and bad == colours == 0
            and 0 < switch < 30
        )
        print('PASS' if ok else 'FAIL')
        sys.exit(0 if ok else 1)
    finally:
        m.close()


main()
