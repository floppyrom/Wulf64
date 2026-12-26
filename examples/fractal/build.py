"""Build the fractal example: the framework (features free and stats), the kernel for each drive
family and the C64 program.

    python3 examples/fractal/build.py [--frames N] [--mode 0|1|2]

Writes build/fractal/fractal.prg and the disk images fractal.d64, fractal.d81 (LOAD"FRACTAL",8,1,
RUN; a key ends it). --frames N stops after N frames (the test, run.py). --mode: 0 free mode (the
default), 1 lockstep ranges, 2 lockstep interleaved (fractal.s)."""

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

OUT = os.path.join(ROOT, 'build', 'fractal')
RESIDENT, SETUP = 0x7000, 0x6000
SETUP_CHAIN = 0x5000  # with WFF_BOOT81 the setup part is larger


def build(frames=0, mode=0, out=OUT, chain=0):
    """returns the PRG's path; chain=1: the second part of examples/chain, into out"""
    os.makedirs(out, exist_ok=True)
    # With chain, the setup part sends the core to drives that wait in the boot receiver
    # (WFF_BOOT81). The resident part's 8 bytes of zero page at $f0 (zp=), so that fractal.s keeps
    # $fb-$fd.
    setup = SETUP_CHAIN if chain else SETUP
    fw = wulf64.build(
        out,
        resident=RESIDENT,
        setup=setup,
        zp=0xF0,
        features=('free', 'stats'),
        setup_defines=(('WFF_BOOT81', 1),) if chain else (),
    )
    kernel, _ = wulf64.kernels(os.path.join(HERE, 'kernel.s'), out)
    sh = write_shades(os.path.join(out, 'shades.bin'), blank=True)
    for drive, path in kernel.items():
        check_kernel(path, drive)
    prg = os.path.join(out, 'fractal.prg')
    defines = {
        'WF_RESIDENT': f'${RESIDENT:04x}',
        'WF_SETUP': f'${setup:04x}',
        'K41BIN': f'"{kernel["1541"]}"',
        'K81BIN': f'"{kernel["1581"]}"',
        'SETUPPRG': f'"{fw["setup"]}"',
        'RESPRG': f'"{fw["resident"]}"',
        'FREEPKG': f'"{fw["free"]}"',
        'FRAMES': frames,
        'MODE': mode,
        'CHAIN': chain,
        'SHADESBIN': f'"{sh}"',
    }
    wulf64.tass(
        os.path.join(HERE, 'fractal.s'),
        prg,
        defines.items(),
        labels=os.path.join(out, 'fractal.lbl'),
        prg=True,
    )
    if chain:
        return prg
    data = open(prg, 'rb').read()
    diskimg.write_d64(os.path.join(out, 'fractal.d64'), 'wulf64 fractal', [('fractal', data)])
    diskimg.write_d81(os.path.join(out, 'fractal.d81'), 'wulf64 fractal', [('fractal', data)])
    return prg


if __name__ == '__main__':
    ap = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    ap.add_argument('--frames', type=int, default=0)
    ap.add_argument('--mode', type=int, default=0, choices=(0, 1, 2))
    a = ap.parse_args()
    p = build(a.frames, a.mode)
    print(f'{os.path.relpath(p, ROOT)} ({os.path.getsize(p)} bytes), disk images beside it')
