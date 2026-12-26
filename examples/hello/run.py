"""Run the hello example in x64sc and check every character on the screen against model.py.

    . .tools/env.sh && python3 examples/hello/run.py [--types 1581,1581,1581,1581] [--frames 20]

--types lists the drives from device 8 up: 1541, 1570, 1571 or 1581, any mix, one to four.
The program stops after --frames frames; the screen must then hold exactly the last frame.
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
from mon import Mon  # tools/mon.py: x64sc through its remote monitor

build = load('examples/hello/build.py')


RES = 0xC000


def main():
    ap = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    ap.add_argument('--types', default='1581,1581,1581,1581')
    ap.add_argument('--frames', type=int, default=20)
    a = ap.parse_args()
    prg = build.build(a.frames)
    types = a.types.split(',')
    m = Mon(drives={8 + i: t for i, t in enumerate(types)}, autostart=prg, inject=True)
    try:
        # state, error, nodes, frames (word), the last frame
        r = m.wait_for(RES, 6, lambda r: r[0] == 0xAA or 0 < r[1] < 9, step=1)
        frames, last = r[3] | r[4] << 8, r[5]
        if r[1]:
            sys.exit(f'FAIL: a call returned error {r[1]} (include/wfdefs.inc WF_ERR_*)')
        if r[0] != 0xAA:
            sys.exit(f'FAIL: not done after 300 s ({frames} frames)')
        bad = sum(x != y for x, y in zip(m.mem(0x0400, 1000), model.screen(last)))
        print(
            f'{a.types}: {r[2]} nodes, {frames} frames; the screen against frame {last}: '
            f'{bad} of 1000 characters wrong'
        )
        ok = bad == 0 and r[2] == len(types)
        print('PASS' if ok else 'FAIL')
        sys.exit(0 if ok else 1)
    finally:
        m.close()


main()
