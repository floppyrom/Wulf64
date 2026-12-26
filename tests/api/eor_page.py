"""Check the EOR jump vector at two page-end layouts, optionally on four emulated 1581s.

python3 tests/api/eor_page.py [--x64sc]
"""

import argparse
import tempfile
from pathlib import Path

import run
from build import build, label
from py65.devices.mpu6502 import MPU


def check(out, features):
    fw = build(out, run.RESIDENT, run.SETUP, features=features)
    labels = out / 'resident.lbl'
    addr = label(labels, 'xev')
    cpu = MPU()
    code = Path(fw['resident']).read_bytes()[2:]
    cpu.memory[run.RESIDENT : run.RESIDENT + len(code)] = code
    cpu.pc = label(labels, 'xe_jmp')
    cpu.memory[addr : addr + 2] = [0x34, 0x12]
    cpu.step()
    if addr & 255 == 255 or cpu.pc != 0x1234:
        raise AssertionError(f'JMP (${addr:04x}) landed at ${cpu.pc:04x}')
    print(f'PASS JMP (${addr:04x})', features)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--x64sc', action='store_true')
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as work:
        for config in (
            ('free', 'park', 'plan', 'eor', 'hook'),
            ('free', 'park81', 'plan', 'cols', 'eor', 'stats'),
        ):
            check(Path(work), config)
            if args.x64sc:
                run.FEATURES = config
                run.OUT = work
                run.run_case(4, 64, dict(TYPES='1581', TIMING='4'))
