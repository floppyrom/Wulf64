"""Build the chain example: part 1 (part1.s: hello's pattern, then the exit), part 2
(examples/fractal built with CHAIN = 1, packed in place with TSCrunch), and chain.d81: part 1 as the
file CHAIN, part 2 in raw sectors from track 61 on.

    . .tools/env.sh && python3 examples/chain/build.py [--frames N] [--frames2 N]

--frames: hello's frames before the switch (default 100; 0: until a key); --frames2: the fractal's
frames before it stops (default 0: until a key). Needs TSCrunch from tools/setup.sh.
On real drives (four 1581s, devices 8-11): chain.d81 in drive 8, LOAD"CHAIN",8,1 and RUN.
"""

import argparse
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, '..', '..'))
sys.path[:0] = [os.path.join(ROOT, 'tools'), os.path.join(ROOT, 'examples')]
import diskimg
from bypath import load
from shades import write_shades

wulf64 = load('tools/build.py')  # the framework's builder
fractal = load('examples/fractal/build.py')
TSCRUNCH = os.environ.get('TSCRUNCH', os.path.join(ROOT, '.tools', 'tscrunch', 'tscrunch'))

OUT = os.path.join(ROOT, 'build', 'chain')
RESIDENT, SETUP = 0x7000, 0x6000
P2TRACK = 61  # part 2's first track: the DOS fills a disk from track 40 outwards


def build(frames=100, frames2=0):
    """returns the paths of chain.d81 and of the labels of both parts"""
    os.makedirs(OUT, exist_ok=True)
    # part 2: the fractal, CHAIN = 1, packed in place (it loads at its packed address and unpacks
    # to $0801 while it loads)
    part2 = fractal.build(frames2, 0, out=os.path.join(OUT, 'part2'), chain=1)
    packed = os.path.join(OUT, 'part2.ts')
    subprocess.run([TSCRUNCH, '-q', '-i', part2, packed], check=True, stdout=subprocess.DEVNULL)
    with open(packed, 'rb') as f:
        address, data = int.from_bytes(f.read(2), 'little'), f.read()
    labels2 = os.path.join(OUT, 'part2', 'fractal.lbl')
    labels = os.path.join(OUT, 'chain.lbl')
    prg = build_part1(frames, address, len(data), wulf64.label(labels2, 'start'), labels)
    # the disk: part 1 as a file, part 2's packed bytes in raw sectors
    d81 = os.path.join(OUT, 'chain.d81')
    with open(prg, 'rb') as f:
        files = [('chain', f.read())]
    diskimg.write_d81(d81, 'wulf64 chain', files, raw=[(P2TRACK, 0, data)])
    return {
        'd81': d81,
        'prg': prg,
        'part2': part2,
        'packed': len(data),
        'lbl': labels,
        'p2lbl': labels2,
    }


def build_part1(frames, address, length, start, labels):
    """hello's kernel, the framework with cols and park81, the loader; the last four arguments
    are part 2's"""
    fw = wulf64.build(OUT, resident=RESIDENT, setup=SETUP, features=('cols', 'park81'))
    hello = os.path.join(ROOT, 'examples', 'hello', 'kernel.s')
    kernel, _ = wulf64.kernels(hello, OUT)
    shades = write_shades(os.path.join(OUT, 'shades.bin'))
    ldr81 = wulf64.tass(
        os.path.join(ROOT, 'src', 'drive', 'ldr81.s'),
        os.path.join(OUT, 'ldr81.bin'),
        [('BOOT81BIN', f'"{fw["boot81"]}"')],
    )
    ldr = wulf64.tass(
        os.path.join(ROOT, 'src', 'c64', 'ldr.s'), os.path.join(OUT, 'ldr.prg'), prg=True
    )
    defines = {
        'WF_RESIDENT': f'${RESIDENT:04x}',
        'WF_SETUP': f'${SETUP:04x}',
        'K41BIN': f'"{kernel["1541"]}"',
        'K81BIN': f'"{kernel["1581"]}"',
        'SETUPPRG': f'"{fw["setup"]}"',
        'RESPRG': f'"{fw["resident"]}"',
        'LDR81BIN': f'"{ldr81}"',
        'LDRPRG': f'"{ldr}"',
        'FRAMES': frames,
        'P2TRACK': P2TRACK,
        'P2LEN': length,
        'P2AT': f'${address:04x}',
        'P2START': f'${start:04x}',
        'SHADESBIN': f'"{shades}"',
    }
    return wulf64.tass(
        os.path.join(HERE, 'part1.s'),
        os.path.join(OUT, 'chain.prg'),
        defines.items(),
        labels=labels,
        prg=True,
    )


if __name__ == '__main__':
    ap = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    ap.add_argument('--frames', type=int, default=100)
    ap.add_argument('--frames2', type=int, default=0)
    a = ap.parse_args()
    r = build(a.frames, a.frames2)
    print(
        f'{os.path.relpath(r["d81"], ROOT)}: part 1 {os.path.getsize(r["prg"]) - 2} bytes, part 2 '
        f'{os.path.getsize(r["part2"]) - 2} bytes packed to {r["packed"]}'
    )
