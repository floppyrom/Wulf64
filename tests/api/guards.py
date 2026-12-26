"""Check rejected transfers in py65, stopping before any bus access.

python3 tests/api/guards.py build/wulf64
"""

import sys
from pathlib import Path

from py65.devices.mpu6502 import MPU

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / 'tools'))
from build import label


def check(out):
    prg = (out / 'wulf64-c64.prg').read_bytes()
    base = int.from_bytes(prg[:2], 'little')

    def sym(name):
        return label(out / 'resident.lbl', name.lower())

    cases = [
        ('wf_dest', 105, 0, 'WF_ERR_NODRIVE'),
        ('wf_data', 82, 1, 'WF_ERR_DATA'),
        ('wf_data', 82, 4, 'WF_ERR_DATA'),
        ('wf_bcast', 76, 4, 'WF_ERR_DATA'),
    ]
    if sym('WFF_FREE'):
        cases.append(('wf_dest2', 112, 0, 'WF_ERR_NODRIVE'))
    ready = sym('x_ready')
    for name, offset, kind, expected in cases:
        cpu = MPU()
        m = cpu.memory
        m[base : base + len(prg) - 2] = prg[2:]
        m[sym('wf_nnodes')] = int(bool(kind))
        m[sym('wf_ntype')] = kind
        m[sym('wf_ndev')] = 8
        m[sym('stsz')] = 48
        if name == 'wf_dest2':
            m[sym('fjobs')] = 2
        m[0x3000:0x3008] = [0, 0, 0, 0, 0, 0, 0, 255]
        entry = base + offset
        m[0x200:0x203] = [0x20, entry & 255, entry >> 8]
        cpu.x, cpu.y, cpu.pc = 0, 0x30, 0x200
        before = m[base:]
        for _ in range(6000):
            if cpu.pc in (0x203, ready):
                break
            cpu.step()
        if cpu.pc != 0x203 or not cpu.p & 1 or cpu.a != sym(expected):
            raise AssertionError(f'{name} drive type {kind} should reject before bus access')
        if not kind and m[base:] != before:
            raise AssertionError(f'{name} changed memory without nodes')
    print(f'PASS {len(cases)} rejected calls')


if __name__ == '__main__':
    check(Path(sys.argv[1]))
