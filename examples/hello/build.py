"""Build the hello example: the framework, the kernel for each drive family and the C64 program.

    python3 examples/hello/build.py [--frames N]

Writes build/hello/hello.prg (LOAD"HELLO",8,1 then RUN) and the disk images hello.d64 and hello.d81
with it, for real drives or an emulator. --frames N stops after N frames (the test, run.py); by
default it runs until a key is pressed."""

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

OUT = os.path.join(ROOT, 'build', 'hello')
RESIDENT, SETUP = 0x8000, 0x6000  # where the two framework parts go in C64 memory


def build(frames=0):
    os.makedirs(OUT, exist_ok=True)
    # The framework: the resident part at $8000, the setup part at $6000, with the optional
    # feature 'cols' (the WF_COLUMNS layout this job uses). Returns the paths of what it built.
    fw = wulf64.build(OUT, resident=RESIDENT, setup=SETUP, features=('cols',))
    # The kernel, once per drive family: the 1541 build also serves the 1570 and 1571.
    kernel, _ = wulf64.kernels(os.path.join(HERE, 'kernel.s'), OUT)
    sh = write_shades(os.path.join(OUT, 'shades.bin'))
    for drive, path in kernel.items():
        check_kernel(path, drive)
    prg = os.path.join(OUT, 'hello.prg')
    # The program: a PRG (64tass's default output: load address first), the framework's include
    # files from include/, its parts and kernels by the names hello.s expects.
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
        os.path.join(HERE, 'hello.s'),
        prg,
        defines.items(),
        labels=os.path.join(OUT, 'hello.lbl'),
        prg=True,
    )
    data = open(prg, 'rb').read()
    diskimg.write_d64(os.path.join(OUT, 'hello.d64'), 'wulf64 hello', [('hello', data)])
    diskimg.write_d81(os.path.join(OUT, 'hello.d81'), 'wulf64 hello', [('hello', data)])
    return prg


if __name__ == '__main__':
    ap = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    ap.add_argument('--frames', type=int, default=0)
    a = ap.parse_args()
    p = build(a.frames)
    print(f'{os.path.relpath(p, ROOT)} ({os.path.getsize(p)} bytes), disk images beside it')
