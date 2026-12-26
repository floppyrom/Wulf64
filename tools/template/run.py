"""The whole program in the x64sc emulator with true drive emulation, its screen against model.py.

    . $WULF64/.tools/env.sh && python3 run.py [--types 1581,1581,1581,1581] [--frames 20]

--types: the drives from device 8 up, one to four of 1541, 1570, 1571, 1581. env.sh comes from
Wulf64's tools/setup.sh (sh tools/setup.sh --vice-only and vice-env.sh are enough)."""

import argparse
import sys

import build  # first: it finds the framework
import easy
import model
from mon import Frames  # Wulf64's tools/mon.py


def main():
    ap = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    ap.add_argument('--types', default='1581,1581,1581,1581')
    ap.add_argument('--frames', type=int, default=20)
    a = ap.parse_args()
    prg, types = build.build(), a.types.split(',')
    m = Frames(prg, types, easy.labels(prg))
    try:
        wrong = 0
        for _ in range(a.frames):
            frame = m.frame()
            wrong += m.mem(0x0400, 1000) != model.screen(frame)
        nodes = m.nodes()
    finally:
        m.close()
    print(f'{a.types}: {nodes} drives, {a.frames} frames, {wrong} wrong')
    sys.exit('FAIL' if wrong or nodes != len(types) else print('PASS'))


main()
