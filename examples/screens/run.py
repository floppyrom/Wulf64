"""Run the screens example in x64sc and check it: the last two frames in their screens, character
for character against model.py, the tune's interrupt running all along, the right screen on view,
and wf_stats's record of the last frame.

    . .tools/env.sh && python3 examples/screens/run.py [--types 1581,1581,1581,1581] [--frames 30]
"""

import argparse
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, '..', '..'))
sys.path.insert(0, os.path.join(ROOT, 'tools'))
sys.path.insert(0, HERE)
import model
from bypath import load
from mon import Mon

build = load('examples/screens/build.py')


RES = 0xC000
SCREENS = (0x0400, 0x0C00)


def number(data, at, size=2):
    return int.from_bytes(data[at : at + size], 'little')


def main():
    ap = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    ap.add_argument('--types', default='1581,1581,1581,1581')
    ap.add_argument('--frames', type=int, default=30)
    a = ap.parse_args()
    prg = build.build(a.frames)
    types = a.types.split(',')
    m = Mon(drives={8 + i: t for i, t in enumerate(types)}, autostart=prg, inject=True)
    try:
        r = m.wait_for(RES, 32, lambda r: r[0] == 0xAA or 0 < r[1] < 9, step=1)
        if r[1]:
            sys.exit(f'FAIL: a call returned error {r[1]}')
        if r[0] != 0xAA:
            sys.exit('FAIL: not done after 300 s')
        nodes, frames, last, ticks, shown = r[2], number(r, 3), r[5], number(r, 6), r[8]
        bad = 0
        for f in (last, last - 1):
            got = m.mem(SCREENS[f & 1], 960)
            bad += sum(x != y for x, y in zip(got, model.screen(f)))
        # wf_stats's record, at +16 (docs/c64-api.md)
        cycles, inside, ready = number(r, 16, 3), number(r, 19, 3), number(r, 26, 3)
        waits, timed = number(r, 24), number(r, 29)
        print(
            f'{a.types}: {nodes} nodes, {frames} frames, {ticks} tune ticks, screen {shown} on '
            f'view; the last two frames: {bad} of 1920 characters wrong'
        )
        print(
            f'wf_stats, the last frame: {cycles} cycles, ready at {ready}, {inside} inside the '
            f'calls, {waits} waits; {timed} frames timed'
        )
        ok = (
            bad == 0
            and nodes == len(types)
            and frames == a.frames
            and ticks >= frames
            and shown == last & 1
            and timed == frames
            and 0 < ready <= cycles
            and inside <= cycles
        )
        print('PASS' if ok else 'FAIL')
        sys.exit(0 if ok else 1)
    finally:
        m.close()


main()
