"""Run the fractal example in x64sc and check it: the last frame's screen character for character
against model.py, its colours, and wf_stats's time for every frame.

    . .tools/env.sh && python3 examples/fractal/run.py [--types 1541,1571,1581,1570] [--frames 32]
                                                       [--mode 0|1|2] [--compare]

--mode: 0 free mode (the default), 1 lockstep ranges, 2 lockstep interleaved. --compare runs all
three, one after the other, and prints their times side by side.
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

build = load('examples/fractal/build.py')


RES = 0xC000
MODES = ('free', 'lockstep ranges', 'lockstep interleaved')
WHITE = 1  # colour RAM: multicolour, %11 white (fractal.s colours)


def one(types, frames, mode):
    """runs one mode; returns (ok, the cycles of each frame)"""
    prg = build.build(frames, mode)
    m = Mon(drives={8 + i: t for i, t in enumerate(types)}, autostart=prg, inject=True)
    try:
        r = m.wait_for(RES, 256, lambda r: r[0] == 0xAA or 0 < r[1] < 9, timeout=600, step=1)
        if r[1] or r[0] != 0xAA:
            why = f'a call returned error {r[1]}' if r[1] else 'not done after 600 s'
            print(f'FAIL: {why}')
            return False, []
        nodes, done = r[2], r[3] | r[4] << 8
        last = done - 1 & 255
        bad = sum(x != y for x, y in zip(m.mem(0x0400, 1000), model.screen(last)))
        colours = sum((c & 15) != 8 | WHITE for c in m.mem(0xD800, 1000))
        cycles = [int.from_bytes(r[0x40 + 3 * i :][:3], 'little') for i in range(min(done, 64))]
        print(
            f'{",".join(types)}, {MODES[mode]}: {nodes} nodes, {done} frames; the last frame '
            f'(limit {model.limit(last)}): {bad} of 1000 characters wrong, {colours} colours '
            f'wrong; {sum(cycles)} C64 cycles in all, {max(cycles)} the slowest frame'
        )
        ok = bad == colours == 0 and nodes == len(types) and done == frames and r[5] == last
        return ok and all(c > 0 for c in cycles), cycles
    finally:
        m.close()


def main():
    ap = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    ap.add_argument('--types', default='1581,1581,1581,1581')
    ap.add_argument('--frames', type=int, default=32)
    ap.add_argument('--mode', type=int, default=0, choices=(0, 1, 2))
    ap.add_argument('--compare', action='store_true')
    a = ap.parse_args()
    types = a.types.split(',')
    if not a.compare:
        ok, _ = one(types, a.frames, a.mode)
        print('PASS' if ok else 'FAIL')
        sys.exit(0 if ok else 1)
    res = [one(types, a.frames, mode) for mode in (0, 1, 2)]
    print(
        f'\n{",".join(types)}, {a.frames} frames (limits {model.limit(0)} to {model.limit(a.frames - 1)}):'
    )
    base = sum(res[0][1])
    for mode, (ok, cycles) in enumerate(res):
        print(
            f'  {MODES[mode]:22} {sum(cycles):>10,} C64 cycles  {sum(cycles) / base:5.2f} x free mode'
        )
    ok = all(r[0] for r in res)
    print('PASS' if ok else 'FAIL')
    sys.exit(0 if ok else 1)


main()
