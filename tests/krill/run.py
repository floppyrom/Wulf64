"""Krill's loader on drive 8 in x64sc: the loader for the 1541 family (faster there than the
framework's, docs/loader.md), and on a 1581 for comparison with tests/loader/run.py.
12,000 bytes as one file (cc1541), loaded with loadraw after a small file (the motor running)
and timed as tests/loader times the framework's loader.

    . .tools/env.sh && python3 tests/krill/run.py [--type 1541|1570|1571|1581] [--irq] [--il N]

1581: Krill's build for all drives (KRILL_ALL=1 KRILL_OUT=.tools/krill_all sh tools/build_krill.sh)
and a D81. The program takes the resident part for its C64 (src/c64/krill.inc); it must be PAL's on
PAL and NTSC's on NTSC."""

import argparse
import os
import random
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path[:0] = [str(ROOT / 'tests'), str(ROOT / 'tools')]
from harness import PAL_CLOCK, elapsed
from mon import Mon

OUT = ROOT / 'build' / 'krill-test'
CC1541 = os.environ.get('CC1541') or sys.exit('CC1541 not set: . .tools/env.sh')
NTSC = os.environ.get('MON_MODEL') in ('ntsc', 'oldntsc')
CLOCK = 1022727 if NTSC else PAL_CLOCK


def write_disk(data, d81, interleave):
    """a disk with the file, and another to load first; returns its path"""
    files = []
    for name, address, content in (('warm', 0x8000, bytes(300)), ('data', 0x3000, data)):
        prg = OUT / f'{name}.prg'
        prg.write_bytes(address.to_bytes(2, 'little') + content)
        files += ['-f', name, '-w', prg]
    disk = OUT / ('krill.d81' if d81 else 'krill.d64')
    disk.unlink(missing_ok=True)
    options = ['-n', 'krill', '-i', 'kl', *([] if d81 else ['-S', str(interleave)])]
    subprocess.run([CC1541, '-q', *options, *files, disk], check=True, stdout=subprocess.DEVNULL)
    return str(disk)


def main():
    ap = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    ap.add_argument('--type', default='1541')
    ap.add_argument('--irq', action='store_true')
    ap.add_argument(
        '--il',
        type=int,
        default=4,
        help="sector interleave (4: what Krill's 1541 code expects on tracks 1-17)",
    )
    a = ap.parse_args()
    OUT.mkdir(parents=True, exist_ok=True)
    d81 = a.type == '1581'
    loader = ROOT / ('.tools/krill_all' if d81 else 'third_party/krill_loader')
    if not (loader / 'loader-c64.prg').exists():
        build = 'KRILL_ALL=1 KRILL_OUT=.tools/krill_all sh tools/build_krill.sh'
        sys.exit(f'no build for all drives: {build}')
    prg = OUT / 'krill.prg'
    defines = ['-D', f'IRQ={int(a.irq)}', '-D', f'KDIR="{loader}"']
    source = HERE / 'krill.s'
    subprocess.run(['64tass', '-q', '-a', '-Wno-portable', *defines, '-o', prg, source], check=True)
    rnd = random.Random(41)
    data = bytes(rnd.randrange(256) for _ in range(12000))
    disks = {8: write_disk(data, d81, a.il)}
    m = Mon(drives={8: a.type}, disks=disks, autostart=str(prg), inject=True)
    try:
        res = m.wait_for(0xC000, 8, lambda r: r[0] in (0xAA, 0xEE, 0xEF))
        ok = res[0] == 0xAA and m.mem(0x3000, len(data)) == data
        # the installer writes the drive's track and the like into the resident part: the receive
        # loop must be this machine's
        part = loader / ('loader-ntsc-c64.prg' if NTSC else 'loader-c64.prg')
        want = part.read_bytes()[2:]
        own = res[1] == NTSC and sum(x != y for x, y in zip(m.mem(0xCA00, len(want)), want)) < 8
        cycles = elapsed(res, 3)
        print(
            f'Krill, {a.type}, {"NTSC" if NTSC else "PAL"}: {len(data)} bytes in {cycles} cycles, '
            f'{len(data) / (cycles / CLOCK) / 1024:.2f} KB a second'
            + (' (with the interrupt)' if a.irq else '')
            + f'; {"exact" if ok else "WRONG"} (status ${res[0]:02x}), '
            f'{"its own" if own else "THE WRONG"} resident part'
        )
        sys.exit(0 if ok and own else 1)
    finally:
        m.close()


if __name__ == '__main__':
    main()
