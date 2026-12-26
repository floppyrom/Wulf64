"""Build the screens example: the framework (features cols and stats), the kernel for each drive
family and the C64 program.

    python3 examples/screens/build.py [--frames N]

Writes build/screens/screens.prg and the disk images screens.d64, screens.d81 (LOAD"SCREENS",8,1,
RUN; a key ends it). --frames N stops after N frames (the test, run.py).
"""

import argparse
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, '..', '..'))
sys.path[:0] = [os.path.join(ROOT, 'tools'), os.path.join(ROOT, 'examples')]
import diskimg
from bypath import load
from check_kernel import check_kernel
from shades import write_shades

wulf64 = load('tools/build.py')  # the framework's builder

OUT = os.path.join(ROOT, 'build', 'screens')
RESIDENT, SETUP = 0x7000, 0x6000  # with cols and stats the resident and its buffers reach $9167


def build(frames=0):
    os.makedirs(OUT, exist_ok=True)
    # The resident part's 8 bytes of zero page at $f0 (zp=), so that screens.s keeps $fb-$fc.
    fw = wulf64.build(OUT, resident=RESIDENT, setup=SETUP, zp=0xF0, features=('cols', 'stats'))
    kernel, _ = wulf64.kernels(os.path.join(HERE, 'kernel.s'), OUT)
    sh = write_shades(os.path.join(OUT, 'shades.bin'))
    for drive, path in kernel.items():
        check_kernel(path, drive)
    prg = os.path.join(OUT, 'screens.prg')
    defines = {
        'WF_RESIDENT': f'${RESIDENT:04x}',
        'WF_SETUP': f'${SETUP:04x}',
        'K41BIN': f'"{kernel["1541"]}"',
        'K81BIN': f'"{kernel["1581"]}"',
        'SETUPPRG': f'"{fw["setup"]}"',
        'RESPRG': f'"{fw["resident"]}"',
        'FRAMES': frames,
        'SHADESBIN': f'"{sh}"',
    }
    wulf64.tass(
        os.path.join(HERE, 'screens.s'),
        prg,
        defines.items(),
        labels=os.path.join(OUT, 'screens.lbl'),
        prg=True,
    )
    data = open(prg, 'rb').read()
    diskimg.write_d64(os.path.join(OUT, 'screens.d64'), 'wulf64 screens', [('screens', data)])
    diskimg.write_d81(os.path.join(OUT, 'screens.d81'), 'wulf64 screens', [('screens', data)])
    return prg


if __name__ == '__main__':
    ap = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    ap.add_argument('--frames', type=int, default=0)
    p = build(ap.parse_args().frames)
    print(f'{os.path.relpath(p, ROOT)} ({os.path.getsize(p)} bytes), disk images beside it')
