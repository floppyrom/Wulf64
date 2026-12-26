"""Build the timing scan or verify it on one or more x64sc clusters, sequentially.

    python3 tools/diagnose.py
    python3 tools/diagnose.py --types 1541,1581 --types 1581,1581 --json

The program (build/diagnose: wfdiag.prg, .d64, .d81) runs six frames of 128 bytes for each timing and
checks every byte. Its screen, in hexadecimal: TYPE 01 is a 1541, 02 a 1570, 03 a 1571, 04 a 1581; REQ
and USED the timing asked for and taken (WF_T_*), BAD the wrong bytes; BEST TIMING the fastest one
without an error, FF if there is none. A red border: a failure in any row.

MON_MODEL=ntsc in the environment: on an NTSC C64 (tools/mon.py).
"""

import argparse
import json
import os
import sys
from pathlib import Path

from diskimg import write_d64, write_d81
from wfprofile import TIMINGS, drive_list

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'tests' / 'api'))
import run

KINDS = {'1541': 1, '1541-II': 1, '1570': 2, '1571': 3, '1581': 4}
ROUNDS = 6


def build_scan(out):
    """Build the same self-checking PRG for both disk formats, without an emulator."""
    out = out.resolve()
    run.OUT = str(out / 'obj')
    env = dict(SHOW='1', DIAG='1', ROUNDS=str(ROUNDS * len(TIMINGS)))
    prg = Path(run.prepare(4, 32, env, resident=0x6A00, setup=0x5A00))
    data = prg.read_bytes()
    (out / 'wfdiag.prg').write_bytes(data)
    for suffix, writer in (('d64', write_d64), ('d81', write_d81)):
        writer(out / f'wfdiag.{suffix}', 'WULF64 DIAG', [('wfdiag', data)])
    return out


def check(types, status, frames):
    """Independently verify all 30 frames, timing fallbacks, error counts and ranking."""
    kinds = [KINDS[t] for t in types]
    if status[0] != 0xAA or status[8:11] != bytes([len(types), 0, ROUNDS * len(TIMINGS)]):
        raise ValueError(f'incomplete scan, status {status[:11].hex()}')
    detected = {status[40 + i]: status[44 + i] for i in range(len(types))}
    if detected != dict(enumerate(kinds, 8)):
        raise ValueError(f'unexpected devices {detected}')
    ntsc = os.environ.get('MON_MODEL') in ('ntsc', 'oldntsc')
    normal = 3 if ntsc and 1 in kinds else 2  # wf_wake: safe with a 1541 on an NTSC C64
    fast = normal if 1 in kinds else 1
    choices = (fast, fast, normal, 3, 4 if set(kinds) == {4} else fast)
    expected = bytes(
        (29 * u + 7 * r + 1 + 3 * k + 0x5A + 17 * k) & 255
        for k in range(ROUNDS * len(TIMINGS))
        for u in range(4)
        for r in range(32)
    )
    if len(frames) != len(expected):
        raise ValueError('incomplete frame data')
    results = []
    eligible = []
    for mode, name in enumerate(TIMINGS):
        i = 64 + mode * 8
        used, count = status[i : i + 2]
        bad = int.from_bytes(status[i + 2 : i + 4], 'little')
        worst = int.from_bytes(status[i + 4 : i + 8], 'little')
        start = mode * ROUNDS * 128
        wrong = sum(frames[j] != expected[j] for j in range(start, start + ROUNDS * 128))
        if (used, count, bad) != (choices[mode], ROUNDS, wrong) or not worst:
            raise ValueError(
                f'{name} inconsistent record {status[i : i + 8].hex()}, {wrong} wrong bytes'
            )
        results.append(
            dict(requested=name, used=TIMINGS[used], frames=count, errors=bad, worst_cycles=worst)
        )
        if not bad and used == mode:
            eligible.append((worst, mode))
    selected = min(eligible)[1] if eligible else 255
    total = sum(row['errors'] for row in results)
    if selected != status[33] or total != int.from_bytes(status[1:3], 'little'):
        raise ValueError('incorrect timing recommendation or mismatch count')
    return dict(
        validation='x64sc',
        types=types,
        timings=results,
        errors=total,
        recommendation=TIMINGS[selected] if selected != 255 else None,
        checked_bytes=len(frames),
    )


def verify(types, out):
    from mon import Mon

    present = dict(enumerate(types, 8))
    disk = str(out / ('wfdiag.d81' if types[0] == '1581' else 'wfdiag.d64'))
    m = Mon(drives=present, disks={8: disk}, autostart=disk + ':wfdiag')
    try:
        status = m.wait_for(0xC000, 104, lambda s: s[0] in (0xAA, 0xEE), timeout=120)
        if status[0] not in (0xAA, 0xEE):
            raise TimeoutError('scan did not finish in 120 seconds')
        report = check(types, status, m.mem(0x4080, 128 * ROUNDS * len(TIMINGS)))
        m.run(0.5)
        screen = m.mem(0x400, 1000)
        text = f'BEST TIMING ${status[33]:02X}'
        if bytes(ord(c) & 63 for c in text) not in screen or (m.mem(0xD020, 1)[0] & 15) != (
            2 if report['errors'] else 5
        ):
            raise ValueError('unexpected timing display or border colour')
        return report
    finally:
        m.close()


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--out', type=Path, default=ROOT / 'build' / 'diagnose')
    parser.add_argument(
        '--types',
        type=drive_list,
        action='append',
        help='one to four drives, repeat for another bus',
    )
    parser.add_argument('--json', action='store_true')
    arg = parser.parse_args()
    folder = build_scan(arg.out)
    reports = [verify(types, folder) for types in arg.types or []]
    if arg.json:
        print(json.dumps(reports, indent=2))
    else:
        print(f'{folder}/wfdiag.prg and disk images')
        for report in reports:
            print(
                'x64sc',
                os.environ.get('MON_MODEL') or 'PAL',
                ','.join(report['types']),
                'recommended',
                report['recommendation'],
            )
            for row in report['timings']:
                print(
                    '  {requested:6} used {used:6}  {errors} errors  worst {worst_cycles} cycles'.format(
                        **row
                    )
                )
    sys.exit(int(any(r['errors'] for r in reports)))
