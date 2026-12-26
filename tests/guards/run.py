"""Check transfer errors, the resident boundary and every byte on each drive in x64sc.

. .tools/env.sh && python3 tests/guards/run.py
"""

import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path[:0] = [str(ROOT / 'tests'), str(ROOT / 'tools')]
from build import FEATURES, build, label, tass
from harness import finished, placed
from mon import Mon


def check(types, features):
    out = ROOT / 'build' / 'guards'
    fw = build(out, 0x6000, 0x5000, features=features)
    end = label(out / 'resident.lbl', 'wf_resident_end')
    broadcast = all(t == '1581' for t in types)
    defines = {**placed(fw, 0x6000, 0x5000), 'ENDADDR': end, 'BCAST': int(broadcast)}
    host = tass(HERE / 'host.s', out / 'host.prg', defines.items(), prg=True)
    drives = dict(enumerate(types, 8))
    m = Mon(drives=drives, autostart=str(host), inject=True)
    try:
        status = m.wait_for(0xC000, 6 if broadcast else 5, finished, timeout=60)
        second = 1 if 'free' in features or 'stream' in features else 4
        expected = bytes([0xAA, 1, second, len(types), 8] + ([8] if broadcast else []))
        if status != expected or m.mem(end, 256) != b'\xa5' * 256:
            raise RuntimeError(
                f'{types} status {status.hex()}, expected {expected.hex()} and intact guard'
            )
        for d, kind in drives.items():
            dest = 0x1800 if kind == '1581' else 0x0500
            if m.mem(dest, 257, dev=d) != bytes((i * 29 + 7) & 255 for i in range(257)):
                raise RuntimeError(f'wf_data mismatch at device {d}')
            if broadcast and m.mem(0x1A00, 257, dev=d) != bytes(
                (i * 11 + 41) & 255 for i in range(257)
            ):
                raise RuntimeError(f'wf_bcast mismatch at device {d}')
        print('PASS', types, features or 'minimal', 'guard, errors and all transfer bytes')
    finally:
        m.close()


if __name__ == '__main__':
    for types in [('1541',), ('1581',), ('1581',) * 4, ('1541', '1570', '1571', '1581')]:
        for features in ((), FEATURES):
            check(types, features)
