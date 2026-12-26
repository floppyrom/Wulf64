"""The test kit for real drives: tests/api/host.s built with SHOW=1 (the result on the screen, the
border green or red) for a set of cases, written to disk images. The C64 program finds the drives
itself (wf_detect), so every case runs on any set of drives at devices 8 to 11: one drive or four,
any mix of 1541, 1541-II, 1570, 1571 and 1581.

    python3 tools/hwkit.py [outdir]                 # build/hwkit
    . .tools/env.sh
    python3 tools/hwkit.py --check TYPES [outdir]

Writes drvtest.d81 with every case and drvtest-1.d64, drvtest-2.d64, ... with as many cases as fit a
1541 disk each. docs/testing.md, "Real drives", is the test plan.

--check runs the kit in x64sc on the drives TYPES ('1541,1581,1571', from device 8 up): each program
loaded from the image in drive 8, as on real drives; a case passes when the screen says PASS and the
border is green.
"""

import argparse
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(ROOT / 'tests' / 'api'), str(ROOT / 'tools')]
import run
from diskimg import blocks, write_d64, write_d81

# file name | units x bytes | what it tests | settings of tests/api/run.py
CASES = """
lockstep  |   8 x 100 | lockstep gather: two passes on one drive |
columns   |  40 x 25  | columns layout (a screen) | LAYOUT=1
table     |  10 x 25  | table layout | LAYOUT=2
irq       |  40 x 25  | a raster IRQ with a music load and VIC bank switches, columns | IRQ=1 LAYOUT=1
compute   |   8 x 50  | kernels computing 6,400 cycles a unit | DELAY=5
measured  |  40 x 4   | the nodes report times, the C64 resplits | MEASURED=1 SLOPE=2 ROUNDS=8
free      |  40 x 25  | free mode: runs handed out as nodes finish | MODE=1
switch    |  40 x 25  | lockstep, then free mode | SWITCH=1 ROUNDS=4
idle      |   4 x 64  | background work between frames, a wait before the gather | IDLE=1 ROUNDS=6 WAITF=12
idle-cmd  |   4 x 64  | the same, a wait before the next command too | IDLE=1 ROUNDS=6 WAITC=12 WAITF=6
idle-pass |   8 x 200 | background work, passes, measured | IDLE=1 MEASURED=1 ROUNDS=6 WAITF=12
atomic    |   4 x 100 | atomic blocks (no IRQ inside a block) with the IRQ load | ATOMIC=1 IRQ=1
gate      |   4 x 64  | pauses before blocks (wf_gate) | GATE=100
blkmax    |  16 x 16  | wf_blkmax 40: several blocks a node | BLKMAX=40
gwait     |   8 x 64  | wf_gwait: raster windows and the timer, background work | IDLE=1 GWAIT=2 ROUNDS=6
q1        |  12 x 100 | the 1581 kernel checks $0400-$06ff stays its own (WF_JF_Q1) | Q1=1
joberr    | 255 x 255 | a plan too long: wf_job must refuse it (PASS when it does) | SHOW=2
"""
D64_BLOCKS = 664


def read_cases():
    """[(file name, what it tests, settings, units, bytes)]"""
    cases = []
    for line in CASES.strip().splitlines():
        name, size, what, settings = (part.strip() for part in line.split('|'))
        units, nbytes = map(int, size.split('x'))
        env = {'SHOW': '1', **dict(s.split('=') for s in settings.split())}
        cases.append((name, f'{what}, {units} x {nbytes}', env, units, nbytes))
    return cases


def build(out):
    """the programs and the disk images; returns {case: its .d64}"""
    run.OUT = str(out / 'obj')  # not build/api: a sweep may be using it
    files = []
    for name, what, env, units, nbytes in read_cases():
        # SHOW packs the two parts behind the test before copying them into place.
        # Leave room for the free mode package there and keep the resident below BASIC.
        prg = run.prepare(units, nbytes, env, name=name + '.prg', resident=0x6A00, setup=0x5A00)
        data = Path(prg).read_bytes()
        files.append((name, data))
        print(f'{name:10} {blocks(len(data)):4} blocks  {what}')
    write_d81(out / 'drvtest.d81', 'DRIVE TEST', files)
    disks, used = [[]], 0
    for name, data in files:
        n = blocks(len(data))
        if used + n > D64_BLOCKS:
            disks.append([])
            used = 0
        disks[-1].append((name, data))
        used += n
    where = {}
    for i, disk in enumerate(disks, 1):
        path = out / f'drvtest-{i}.d64'
        write_d64(path, f'DRIVE TEST {i}', disk)
        where.update({name: path for name, _ in disk})
    print(f'{out}: drvtest.d81 ({len(files)} files), {len(disks)} .d64 images')
    return where


def check(types, out, disks):
    """every case from its image in x64sc"""
    from mon import Mon

    drives = run.drives({'TYPES': types, 'NINST': str(len(types.split(',')))})
    cases, bad = read_cases(), 0
    for name, what, *_ in cases:
        image = out / 'drvtest.d81' if drives[8] == '1581' else disks[name]
        m = Mon(drives=drives, disks={8: str(image)}, autostart=f'{image}:{name}')
        try:
            result = m.wait_for(0xC000, 1, lambda r: r[0] in (0xAA, 0xEE), timeout=400, step=1)[0]
            m.run(2)  # the result on the screen
            border = m.mem(0xD020, 1)[0] & 15
        finally:
            m.close()
        ok = result == 0xAA and border == 5
        bad += not ok
        print(
            f'{"PASS" if ok else "FAIL"} {name:10} {what}'
            + ('' if ok else f' (done ${result:02x}, border {border})')
        )
    print(f'{len(cases) - bad}/{len(cases)} on {types}')
    return bad == 0


def main():
    ap = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    ap.add_argument('outdir', nargs='?', type=Path, default=ROOT / 'build' / 'hwkit')
    ap.add_argument('--check', metavar='TYPES', help='run every case in x64sc on these drives')
    a = ap.parse_args()
    out = a.outdir.resolve()
    disks = build(out)
    if a.check and not check(a.check, out, disks):
        sys.exit(1)


if __name__ == '__main__':
    main()
