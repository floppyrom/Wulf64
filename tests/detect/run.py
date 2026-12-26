"""Drive detection: wf_detect against mixes of drive types on devices 8-11.

    . .tools/env.sh && python3 tests/detect/run.py [--detector]

--detector: the setup part built with WFF_INSTALL = 0 (wf_detect without wf_install and the cores).

Every case boots x64sc with the listed drives in true drive emulation and checks the type, the flags
and the speed that wf_detect reports for each device. VICE does not emulate a 1541-II's grounded
port A bit, so every emulated 1541 passes the port A probe; the last case fails it on purpose with
VICE's parallel cable on drive 9 and the C64's user port driven low."""

import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path[:0] = [str(ROOT / 'tests'), str(ROOT / 'tools')]
from build import build, tass
from mon import Mon, vice_version

OUT = ROOT / 'build' / 'detect'
RESIDENT, SETUP = 0x8000, 0x6000
TYPE = {'1541': 1, '1541-II': 1, '1570': 2, '1571': 3, '1581': 4}
SPEED = {1: 16, 2: 32, 3: 32, 4: 32}
CASES = [
    ('four types', {8: '1541', 9: '1541-II', 10: '1571', 11: '1581'}),
    ('1570, gap at 9', {8: '1570', 10: '1581', 11: '1541'}),
    ('a lone 1581', {8: '1581'}),
    ('no drive 8', {9: '1571', 11: '1541'}),
    ('four 1581s', {8: '1581', 9: '1581', 10: '1581', 11: '1581'}),
    ('no drives', {}),
    (
        'port A held low',
        {8: '1541', 9: '1541', 10: '1541'},
        ['-parallel9', '1', '-userportdevice', '21'],
        {9},
    ),
]


def expected(drives, nofollow):
    rows = []
    for dev in range(8, 12):
        if dev not in drives:
            rows.append((0, 0, 0, 0))
            continue
        t = TYPE[drives[dev]]
        on = 4 if dev in nofollow else 1  # WF_F_NOFOLLOW instead of WF_F_ON
        rows.append((dev, t, on | (2 if dev == 8 else 0), SPEED[t]))
    return rows


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    detector = (('WFF_INSTALL', 0),) if '--detector' in sys.argv[1:] else ()
    parts = build(OUT, RESIDENT, SETUP, setup_defines=detector)
    defines = [
        ('WF_RESIDENT', f'${RESIDENT:04x}'),
        ('WF_SETUP', f'${SETUP:04x}'),
        ('SETUPPRG', f'"{parts["setup"]}"'),
    ]
    prgs = [
        tass(HERE / 'host.s', OUT / f'host{low}.prg', [*defines, ('PORTLOW', low)], prg=True)
        for low in (0, 1)
    ]
    print(vice_version(), flush=True)
    ok = True
    for name, drives, *rest in CASES:
        extra, nofollow = rest or ((), set())
        prg = prgs[1 if nofollow else 0]
        m = Mon(drives=drives, autostart=str(prg), inject=True, extra=extra)
        try:
            res = m.wait_for(0xC000, 20, lambda r: r[0] == 0xAA, timeout=120)
        finally:
            m.close()
        got = [tuple(res[4 + 4 * i : 8 + 4 * i]) for i in range(4)]
        want = expected(drives, nofollow)
        good = res[0] == 0xAA and res[1] == len(drives) and res[2] == 0 and got == want
        ok &= good
        print(
            f'{"PASS" if good else "FAIL"} {name:16s} found {res[1]}  '
            + '  '.join(f'{d}:{t:02x}/{f:02x}/{s}' for d, t, f, s in got if d)
            + ('' if good else f'   expected {want}'),
            flush=True,
        )
    sys.exit(0 if ok else 1)


if __name__ == '__main__':
    main()
