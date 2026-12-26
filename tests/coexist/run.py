"""Krill's Loader on drive 8 while the other drives are parked on the bus.

    . .tools/env.sh
    python3 tests/coexist/run.py

Builds everything into build/coexist and runs these cases in x64sc:

  bare      drive 8 only                                   install OK, both loads exact
  dos       drives 9-11 in DOS (Krill parks them itself)   install OK, both loads exact
  parked    our park code on 9-11                          install OK, loads exact, 9-11 untouched
  swap      parked + two swapdrvcod/restoreldr cycles      same, swaps OK, load after them exact
  late      park code 4 cycles late (SLOW=2)               must fail: the first load hangs or
                                                           ends with an error

Exit status 0 when every case behaves as listed.
"""

import os
import random
import subprocess
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path[:0] = [str(ROOT / 'tests'), str(ROOT / 'tools')]
from mon import Mon

OUT = ROOT / 'build' / 'coexist'
KRILL = os.environ.get('KRILL_LOADER') or sys.exit('KRILL_LOADER not set: . .tools/env.sh')
CC1541 = os.environ['CC1541']
DATA = {'data1': 0x3000, 'data2': 0x5000}
# case: (drives 9 on, host.s's options, the park code, whether it must work)
CASES = {
    'bare': (0, [], 'park.bin', True),
    'dos': (3, ['-D', 'NOUPLOAD=1'], 'park.bin', True),
    'parked': (3, [], 'park.bin', True),
    'swap': (3, ['-D', 'SWAP=1'], 'park.bin', True),
    'late': (3, [], 'park_late.bin', False),
}


def sh(*command):
    subprocess.run(command, check=True, cwd=HERE, stdout=subprocess.DEVNULL)


def build():
    """the drive code, the two files to load, and per case a disk with the host and the files"""
    OUT.mkdir(parents=True, exist_ok=True)
    sh('64tass', '-q', '-a', '-b', '-o', OUT / 'park.bin', 'park.s')
    sh('64tass', '-q', '-a', '-b', '-D', 'SLOW=2', '-o', OUT / 'park_late.bin', 'park.s')
    include = []
    for path in (ROOT / 'third_party' / 'krill_loader', KRILL + '/include', KRILL + '/../shared'):
        include += ['-I', path]
    sh('ca65', *include, 'cd8.s', '-o', OUT / 'cd8.o')
    sh('ld65', '-C', 'cd8.cfg', '-o', OUT / 'cd8.bin', OUT / 'cd8.o')
    files = []
    for name, address in DATA.items():
        rnd = random.Random(name)
        body = bytes(rnd.randrange(256) for _ in range(8192))
        prg = OUT / (name + '.prg')
        prg.write_bytes(address.to_bytes(2, 'little') + body)
        files += ['-f', name, '-w', prg]
    for case, (_, options, park, _) in CASES.items():
        prg, d64 = OUT / f'host_{case}.prg', OUT / f'{case}.d64'
        binaries = [f'PARKBIN="{OUT / park}"', '-D', f'CD8BIN="{OUT / "cd8.bin"}"']
        sh('64tass', '-q', '-a', '-Wno-portable', '-D', *binaries, *options, '-o', prg, 'host.s')
        d64.unlink(missing_ok=True)
        disk = ['-n', 'cluster coexist', '-i', 'wf', '-f', 'host', '-w', prg]
        sh(CC1541, '-q', *disk, *files, d64)


def pattern(dev, page):
    return bytes((i * 7 + page * 13 + dev * 29) & 255 for i in range(256))


def run(case):
    """one case in x64sc: a dict of what is seen"""
    others, _, _, works = CASES[case]
    drives = dict.fromkeys(range(8, 9 + others), '1541')
    d64 = str(OUT / f'{case}.d64')
    m = Mon(drives=drives, disks={8: d64}, autostart=d64)
    try:
        done = m.wait_byte(0xC000, 0xAA, timeout=120 if works else 45)
        res = m.mem(0xC000, 0x20)
        exact = []
        for name, address in DATA.items():
            want = (OUT / (name + '.prg')).read_bytes()[2:]
            exact.append(m.mem(address, len(want)) == want)
        # per swapdrvcod/restoreldr cycle: C, A and the jiffies of both calls
        swaps = [
            (r[1], r[2], (r[3] - r[0]) & 255, (r[5] - r[4]) & 255)
            for r in (res[0x10:0x18], res[0x18:0x20])
        ]
        park = (OUT / 'park.bin').read_bytes()[:0x9A]
        parked = {}  # per drive: pc, whether it holds the park code, its pages left alone
        for dev in range(9, 9 + others):
            intact = m.mem(0x0500, len(park), dev=dev) == park
            pages = sum(m.mem(p * 256, 256, dev=dev) == pattern(dev, p) for p in (3, 4, 7))
            parked[dev] = (m.pc(dev=dev), intact, pages)
        return dict(
            done=done,
            install=(res[1], res[2]),
            loads=(res[4], res[5], res[6], res[7]),
            exact=exact,
            swaps=swaps,
            parked=parked,
            pc8=m.pc(dev=8),
        )
    finally:
        m.close()


def main():
    build()
    ok = True
    for case, (*_, works) in CASES.items():
        start = time.time()
        r = run(case)
        good = r['done'] and not any(r['install']) and not any(r['loads']) and all(r['exact'])
        line = f'{case:7s} {time.time() - start:4.0f} s  done {r["done"]}, '
        line += f'install {r["install"]}, loads {r["loads"]}, exact {r["exact"]}'
        if case == 'swap':
            line += f', swaps (C, A, jiffies) {r["swaps"]}'
            good = good and not any(carry or error for carry, error, *_ in r['swaps'])
        if case in ('parked', 'swap'):
            line += ''.join(
                f', {dev}: ${pc:04x} code {intact} pages {pages}'
                for dev, (pc, intact, pages) in r['parked'].items()
            )
            good = good and all(
                0x0600 <= pc < 0x0700 and intact and pages == 3
                for pc, intact, pages in r['parked'].values()
            )
        if case == 'dos':  # Krill's own park code
            good = good and all(0x0400 <= pc < 0x0500 for pc, *_ in r['parked'].values())
        if case == 'late':
            line += f', drive 8 at ${r["pc8"]:04x}'
        # the control fails at the edge of the timing margin: how varies with when the harness
        # stops the emulator to look (a hang, or loads with wrong data or an error), so any
        # failure counts
        passed = good == works
        print(('PASS ' if passed else 'FAIL ') + line, flush=True)
        ok &= passed
    sys.exit(0 if ok else 1)


if __name__ == '__main__':
    main()
